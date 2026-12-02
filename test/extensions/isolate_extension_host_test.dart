import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/extension_worker.dart';
import 'package:senpwai/extensions/isolate_extension_host.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/browser_transport/routing.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/sources/shared/shared.dart';

// These tests spawn a real worker isolate running a scripted host. Each
// scenario is selected by the anime title passed to `resolveSource`.

void main() {
  late _FakeBrowser browser;
  late IsolateExtensionHost host;
  var directoryVersion = 1;

  IsolateExtensionHost createHost({
    BrowserTransport? browserTransport,
    ExtensionWorkerBootstrap bootstrap = _scriptedBootstrap,
    Future<ExtensionWorkerSettings> Function()? readSettings,
    void Function(DioException error)? onOffline,
    void Function(String extensionId)? onSourceUnreachable,
  }) => IsolateExtensionHost(
    config: const ExtensionWorkerConfig(
      appDataRootPath: '',
      userAgent: 'test-agent',
    ),
    browserTransport: browserTransport,
    bootstrap: bootstrap,
    onOffline: onOffline,
    onSourceUnreachable: onSourceUnreachable,
    readSettings: readSettings ?? () async => _settings(directoryVersion),
  );

  Future<Object?> run(String command, [IsolateExtensionHost? target]) async =>
      (await (target ?? host).resolveSource(
        _anime(command),
        const SourceId('example/torrents'),
        const SourcePreferences(),
      )).result;

  setUp(() {
    directoryVersion = 1;
    browser = _FakeBrowser();
    host = createHost(browserTransport: browser);
  });

  tearDown(() => host.dispose());

  test('round-trips calls with the latest settings snapshot', () async {
    expect(await run('settings'), 'v1 example/torrents');
    directoryVersion = 2;
    expect(await run('settings'), 'v2 example/torrents');
  });

  test('keeps concurrent calls independent', () async {
    final results = await Future.wait([
      for (var i = 0; i < 20; i++) run('echo:$i'),
    ]);
    expect(results, [for (var i = 0; i < 20; i++) '$i']);
  });

  test('forwards planning progress before the result', () async {
    final progress = <String>[];
    final batch = await host.plan(
      request: _request([2, 3]),
      onProgress: (update) => progress.add(update.activity),
    );
    expect(progress, ['step 1', 'step 2', 'step 3']);
    expect(batch.unavailableEpisodeNumbers, [2, 3]);
  });

  test('cancels the worker call with its request scope', () async {
    await run('worker-id');
    final token = CancelToken();
    final pending = runWithRequestCancelToken(token, () => run('hang'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    token.cancel();
    await expectLater(pending, throwsA(isA<RequestScopeCancelled>()));
    await _eventually(() async => await run('was-cancelled') == true);
  });

  test('never dispatches an already cancelled scope', () async {
    final failing = createHost(bootstrap: _failingBootstrap);
    addTearDown(failing.dispose);
    final token = CancelToken()..cancel();
    await expectLater(
      runWithRequestCancelToken(token, () => run('echo:x', failing)),
      throwsA(isA<RequestScopeCancelled>()),
    );
  });

  test('keeps user errors and drops causes that cannot cross', () async {
    await expectLater(
      run('user-error'),
      throwsA(
        isA<DownloadUserError>()
            .having((e) => e.title, 'title', 'Nope')
            .having((e) => e.cause, 'cause', contains('_UnsendableCause')),
      ),
    );
  });

  test('reduces Dio errors to the fields retry handling reads', () async {
    await expectLater(
      run('dio-503'),
      throwsA(
        isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.badResponse)
            .having((e) => e.response?.statusCode, 'status', 503)
            .having(
              (e) => e.requestOptions.uri.toString(),
              'uri',
              'https://example.com/a',
            ),
      ),
    );
  });

  test('reports errors and results that cannot cross isolates', () async {
    await expectLater(
      run('unsendable-error'),
      throwsA(isA<ExtensionHostException>()),
    );
    await expectLater(
      run('unsendable-result'),
      throwsA(isA<ExtensionHostException>()),
    );
    expect(await run('echo:still-alive'), 'still-alive');
  });

  test('survives uncaught asynchronous errors in extensions', () async {
    final id = await run('worker-id');
    expect(await run('uncaught'), 'ok');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await run('worker-id'), id);
  });

  test('fails in-flight calls when the worker dies, then respawns', () async {
    final id = await run('worker-id');
    final hanging = expectLater(
      run('hang'),
      throwsA(isA<ExtensionHostException>()),
    );
    await expectLater(
      run('crash'),
      throwsA(
        isA<ExtensionHostException>().having(
          (e) => e.retryable,
          'retryable',
          isTrue,
        ),
      ),
    );
    await hanging;
    final replacement = await run('worker-id');
    expect(replacement, isNot(id));
  });

  test('proxies browser requests with body, headers and policy', () async {
    expect(await run('browser-echo'), '200 POST 1 payload');
    expect(browser.requests.single.onUserCancel, isNull);
    expect(await run('browser-policy'), 'true,false');
  });

  test('propagates browser cancellation from the worker', () async {
    expect(await run('browser-cancel'), 'BrowserTransportException');
    await _eventually(() async => browser.cancelled.length == 1);
  });

  test('delivers user cancellation back to the worker', () async {
    expect(await run('browser-user-cancel'), true);
  });

  test('surfaces browser failures through the extension', () async {
    await expectLater(
      run('browser-error'),
      throwsA(
        isA<BrowserTransportException>().having(
          (e) => e.message,
          'message',
          'blocked',
        ),
      ),
    );
  });

  test('reports a missing browser as unavailable', () async {
    final headless = createHost();
    addTearDown(headless.dispose);
    await expectLater(
      run('browser-echo', headless),
      throwsA(isA<BrowserUnavailableException>()),
    );
  });

  test('releases form-session batches, including a dead worker\'s', () async {
    expect(await run('batch'), 'ok');
    expect(browser.opened, ['forms.test']);
    expect(browser.closed, ['forms.test']);
    await expectLater(
      run('batch-leak'),
      throwsA(isA<ExtensionHostException>()),
    );
    await _eventually(() async => browser.closed.length == 2);
    expect(browser.opened, ['forms.test', 'forms.test']);
  });

  test('closing browser verification cancels the caller\'s scope', () async {
    final token = CancelToken();
    await expectLater(
      runWithRequestCancelToken(token, () => run('user-cancels-call')),
      throwsA(isA<RequestScopeCancelled>()),
    );
    expect(token.isCancelled, isTrue);
    // Without a caller scope it still surfaces as a cancellation.
    await expectLater(
      run('user-cancels-call'),
      throwsA(isA<RequestScopeCancelled>()),
    );
  });

  test('a throwing progress callback does not disconnect the worker', () async {
    final id = await run('worker-id');
    final batch = await host.plan(
      request: _request([1]),
      onProgress: (_) => throw StateError('listener bug'),
    );
    expect(batch.unavailableEpisodeNumbers, [1]);
    expect(await run('worker-id'), id);
  });

  test('clearing does not wait for the settings snapshot', () async {
    final blocked = Completer<ExtensionWorkerSettings>();
    final offlineHost = createHost(readSettings: () => blocked.future);
    addTearDown(offlineHost.dispose);
    await offlineHost.clearHttpCache().timeout(const Duration(seconds: 5));
    await offlineHost.clearNetworkSession().timeout(const Duration(seconds: 5));
  });

  test('disposal during settings acquisition prevents a spawn', () async {
    final blocked = Completer<ExtensionWorkerSettings>();
    final racing = createHost(readSettings: () => blocked.future);
    final pending = expectLater(
      run('echo:x', racing),
      throwsA(isA<StateError>()),
    );
    await racing.dispose();
    blocked.complete(_settings(1));
    await pending;
  });

  test('forwards worker offline notifications to the UI', () async {
    final offline = <DioException>[];
    final notifying = createHost(onOffline: offline.add);
    addTearDown(notifying.dispose);
    expect(await run('offline', notifying), 'ok');
    await _eventually(() async => offline.isNotEmpty);
    expect(offline.single.type, DioExceptionType.connectionError);
    expect(offline.single.requestOptions.uri.host, 'offline.test');
  });

  test('forwards unreachable sources to the UI', () async {
    final unreachable = <String>[];
    final notifying = createHost(onSourceUnreachable: unreachable.add);
    addTearDown(notifying.dispose);
    expect(await run('unreachable', notifying), 'ok');
    await _eventually(() async => unreachable.isNotEmpty);
    expect(unreachable, ['example']);
  });

  test('reloading lets in-flight calls finish before a new worker', () async {
    final id = await run('worker-id');
    final finished = <String>[];
    final slow = run('slow-worker-id').whenComplete(() => finished.add('old'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final reload = host.reloadExtensions();
    final next = run('worker-id').whenComplete(() => finished.add('new'));
    expect(await slow, id);
    expect(await next, isNot(id));
    await reload;
    expect(finished, ['old', 'new']);
  });

  test('reports startup failures on every call', () async {
    final failing = createHost(bootstrap: _failingBootstrap);
    addTearDown(failing.dispose);
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        run('echo:x', failing),
        throwsA(
          isA<DownloadUserError>().having(
            (e) => e.title,
            'title',
            'Bootstrap failed',
          ),
        ),
      );
    }
  });

  test('dispose stops a worker that is still retiring', () async {
    await run('worker-id');
    final hanging = expectLater(
      run('hang'),
      throwsA(isA<ExtensionHostException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    unawaited(host.reloadExtensions());
    await host.dispose();
    await hanging.timeout(const Duration(seconds: 5));
  });

  test('dispose fails pending calls and rejects new ones', () async {
    await run('worker-id');
    final hanging = expectLater(
      run('hang'),
      throwsA(isA<ExtensionHostException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await host.dispose();
    await hanging;
    await expectLater(run('echo:x'), throwsA(isA<StateError>()));
  });
}

Future<void> _eventually(Future<bool> Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Condition was not met in time.');
}

/// The live-search TTL in minutes stands in for a settings version.
ExtensionWorkerSettings _settings(int version) => ExtensionWorkerSettings(
  sources: const SourcePreferences(),
  liveSearchCacheTtl: Duration(minutes: version),
  catalogueCacheTtl: const Duration(minutes: 2),
  referenceCacheTtl: const Duration(minutes: 3),
);

AnilistAnime _anime(String title) => AnilistAnime(
  id: 1,
  title: AnilistTitle(romaji: title),
  genres: const [],
);

DownloadRequest _request(List<int> episodes) => DownloadRequest(
  anime: _anime('Plan'),
  source: const SourceId('example/torrents'),
  startEpisode: episodes.first,
  endEpisode: episodes.last,
  episodeNumbers: episodes,
  downloadFolder: '/anime',
  fileTitle: 'Plan',
  resolution: Resolution.res1080p,
  language: Language.japanese,
);

class _FakeBrowser implements BrowserTransport {
  final requests = <BrowserTransportRequest>[];
  final cancelled = <Uri>[];
  final opened = <String>[];
  final closed = <String>[];

  @override
  Future<BrowserTransportResponse> send(
    BrowserTransportRequest request, {
    Future<void>? cancelFuture,
  }) async {
    requests.add(request);
    switch (request.uri.path) {
      case '/echo':
        final body = utf8.decode(request.body ?? const []);
        return _response(
          request,
          '${request.method} ${request.headers['X']} $body',
        );
      case '/policy':
        final accepts = request.navigationPolicy!.accepts;
        return _response(
          request,
          '${accepts(Uri.parse('https://allowed.test/f'))},'
          '${accepts(Uri.parse('https://other.test/f'))}',
        );
      case '/wait-cancel':
        await cancelFuture;
        cancelled.add(request.uri);
        throw const BrowserTransportException('aborted');
      case '/user-cancel':
        request.onUserCancel!();
        return _response(request, 'ok');
      default:
        throw const BrowserTransportException('blocked');
    }
  }

  @override
  BrowserFormSessionBatch openFormSessionBatch(String host) {
    opened.add(host);
    return BrowserFormSessionBatch(() async => closed.add(host));
  }

  BrowserTransportResponse _response(
    BrowserTransportRequest request,
    String body,
  ) => BrowserTransportResponse(
    statusCode: 200,
    body: Uint8List.fromList(utf8.encode(body)),
    finalUri: request.uri,
    headers: const {},
  );
}

// Everything below runs inside the worker isolate.

Future<ExtensionWorkerRuntime> _scriptedBootstrap(
  ExtensionWorkerContext context,
) async {
  // The real bootstrap logs while starting; the handshake must tolerate it.
  context.forwardDiagnosticLog('scripted worker starting');
  return _ScriptedRuntime(
    _ScriptedHost(
      context.browserTransport,
      context.reportOffline,
      context.reportUnreachable,
    ),
  );
}

Future<ExtensionWorkerRuntime> _failingBootstrap(
  ExtensionWorkerContext context,
) async {
  context.forwardDiagnosticLog('failing worker starting');
  throw const DownloadUserError(
    title: 'Bootstrap failed',
    description: 'No runtime',
  );
}

class _ScriptedRuntime implements ExtensionWorkerRuntime {
  @override
  final _ScriptedHost host;

  _ScriptedRuntime(this.host);

  @override
  void applySettings(ExtensionWorkerSettings settings) =>
      host.settings = settings;
}

class _UnsendableCause {
  final RawReceivePort port = RawReceivePort()..close();

  @override
  String toString() => '_UnsendableCause';
}

bool Function(Uri) _hostPolicy(String host) =>
    (uri) => uri.host == host;

BrowserTransportRequest _browserRequest(
  String path, {
  String method = 'GET',
  Map<String, String> headers = const {},
  Uint8List? body,
  BrowserNavigationPolicy? navigationPolicy,
  void Function()? onUserCancel,
}) => BrowserTransportRequest(
  uri: Uri.parse('https://browser.test$path'),
  bootstrapUri: Uri.parse('https://browser.test/'),
  method: method,
  headers: headers,
  body: body,
  navigationPolicy: navigationPolicy,
  onUserCancel: onUserCancel,
  readyTimeout: const Duration(seconds: 5),
  timeout: const Duration(seconds: 5),
);

class _ScriptedHost extends Fake implements ExtensionHost {
  final BrowserTransport browser;
  final void Function(DioException error) reportOffline;
  final void Function(String extensionId) reportUnreachable;
  final workerId = Random().nextInt(1 << 32);
  ExtensionWorkerSettings? settings;
  var lastHangWasCancelled = false;

  _ScriptedHost(this.browser, this.reportOffline, this.reportUnreachable);

  @override
  Future<void> clearHttpCache() async {}

  @override
  Future<void> clearNetworkSession() async {}

  @override
  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    SourceId source,
    SourcePreferences preferences,
  ) async => SourceMatchState.matched(
    await _run(anime.title.romaji!, source, preferences),
  );

  Future<Object> _run(
    String command,
    SourceId source,
    SourcePreferences preferences,
  ) async {
    if (command.startsWith('echo:')) return command.substring(5);
    switch (command) {
      case 'settings':
        return 'v${settings!.liveSearchCacheTtl.inMinutes} ${source.value}';
      case 'worker-id':
        return workerId;
      case 'slow-worker-id':
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return workerId;
      case 'unreachable':
        reportUnreachable('example');
        return 'ok';
      case 'hang':
        await currentRequestCancelToken()?.whenCancel;
        lastHangWasCancelled = true;
        throw const RequestScopeCancelled();
      case 'was-cancelled':
        return lastHangWasCancelled;
      case 'user-error':
        throw DownloadUserError(
          title: 'Nope',
          description: 'Explained',
          cause: _UnsendableCause(),
        );
      case 'dio-503':
        final options = RequestOptions(
          path: 'https://example.com/a',
          extra: {'port': RawReceivePort()..close()},
        );
        throw DioException(
          requestOptions: options,
          response: Response<void>(
            requestOptions: options,
            statusCode: 503,
            statusMessage: 'Unavailable',
          ),
          type: DioExceptionType.badResponse,
        );
      case 'unsendable-error':
        throw _UnsendableCause();
      case 'unsendable-result':
        return RawReceivePort()..close();
      case 'uncaught':
        unawaited(Future<void>.error(StateError('stray')));
        return 'ok';
      case 'crash':
        Isolate.current.kill(priority: Isolate.immediate);
        return Completer<Object>().future;
      case 'browser-echo':
        final response = await browser.send(
          _browserRequest(
            '/echo',
            method: 'POST',
            headers: const {'X': '1'},
            body: Uint8List.fromList(utf8.encode('payload')),
          ),
        );
        return '${response.statusCode} ${utf8.decode(response.body)}';
      case 'browser-policy':
        final response = await browser.send(
          _browserRequest(
            '/policy',
            navigationPolicy: BrowserNavigationPolicy(
              accepts: _hostPolicy('allowed.test'),
            ),
          ),
        );
        return utf8.decode(response.body);
      case 'browser-cancel':
        final cancel = Completer<void>();
        Timer(const Duration(milliseconds: 50), cancel.complete);
        try {
          await browser.send(
            _browserRequest('/wait-cancel'),
            cancelFuture: cancel.future,
          );
          return 'not cancelled';
        } on Object catch (error) {
          return '${error.runtimeType}';
        }
      case 'browser-user-cancel':
        var userCancelled = false;
        await browser.send(
          _browserRequest(
            '/user-cancel',
            onUserCancel: () => userCancelled = true,
          ),
        );
        return userCancelled;
      case 'user-cancels-call':
        // Mirrors BrowserHttpClientAdapter: closing verification cancels
        // the request's scoped token.
        final token = currentRequestCancelToken()!;
        await browser.send(
          _browserRequest(
            '/user-cancel',
            onUserCancel: () =>
                token.cancel('Browser verification closed by the user.'),
          ),
        );
        throwIfRequestScopeCancelled();
        return 'not cancelled';
      case 'offline':
        reportOffline(
          DioException(
            requestOptions: RequestOptions(path: 'https://offline.test/a'),
            type: DioExceptionType.connectionError,
          ),
        );
        return 'ok';
      case 'browser-error':
        await browser.send(_browserRequest('/fail'));
        return 'unreachable';
      case 'batch':
        await browser.openFormSessionBatch('forms.test').close();
        return 'ok';
      case 'batch-leak':
        browser.openFormSessionBatch('forms.test');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        Isolate.current.kill(priority: Isolate.immediate);
        return Completer<Object>().future;
    }
    throw UnsupportedError(command);
  }

  @override
  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? match,
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    for (var step = 1; step <= 3; step++) {
      onProgress?.call(
        DownloadPlanningProgress(
          phase: DownloadPlanningPhase.discovering,
          completedItems: step,
          totalItems: 3,
          activity: 'step $step',
        ),
      );
    }
    return PreparedDownloadBatch(
      jobs: const [],
      unavailableEpisodeNumbers: request.episodeNumbers,
    );
  }
}
