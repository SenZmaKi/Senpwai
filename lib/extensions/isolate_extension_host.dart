import 'dart:async';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/nyaa_recovery.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/extension_worker.dart';
import 'package:senpwai/extensions/remote_browser_transport.dart';
import 'package:senpwai/extensions/source_extension_runtime.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/sources/animeheaven.dart' as animeheaven;
import 'package:senpwai/sources/animepahe.dart' as animepahe;
import 'package:senpwai/sources/tokyoinsider.dart' as tokyoinsider;

final _log = Logger('senpwai.extensions.isolate_host');

/// Runs extensions in a dedicated worker isolate, started on first use and
/// restarted on the next call after it stops.
class IsolateExtensionHost implements ExtensionHost {
  final ExtensionWorkerConfig config;
  final Future<ExtensionWorkerSettings> Function() readSettings;
  final BrowserTransport? browserTransport;
  final ExtensionWorkerBootstrap bootstrap;

  /// Receives the worker's offline notifications, which are debounced there.
  final void Function(DioException error)? onOffline;

  Future<_Worker>? _worker;
  var _disposed = false;

  IsolateExtensionHost({
    required this.config,
    required this.readSettings,
    this.browserTransport,
    this.bootstrap = bootstrapSourceExtensionWorker,
    this.onOffline,
  });

  @override
  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    AnimeSource source,
    SourcePreferences preferences,
  ) => _call(ResolveSourceCall(anime, source, preferences));

  @override
  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  ) => _call(ResolveAllCall(anime, preferences));

  @override
  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    animeheaven.AnimeResult? animeheavenMatch,
    animepahe.AnimeResult? animepaheMatch,
    tokyoinsider.AnimeResult? tokyoinsiderMatch,
    DownloadPlanningProgressCallback? onProgress,
  }) => _call(
    PlanCall(
      request: request,
      animeheavenMatch: animeheavenMatch,
      animepaheMatch: animepaheMatch,
      tokyoinsiderMatch: tokyoinsiderMatch,
    ),
    onProgress: onProgress,
  );

  @override
  Future<List<NyaaManualSearchCandidate>> searchNyaaManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    NyaaManualSearchFilters filters = const NyaaManualSearchFilters(),
  }) => _call(
    SearchNyaaCall(
      request: request,
      episodeNumber: episodeNumber,
      query: query,
      filters: filters,
    ),
  );

  @override
  Future<PreparedTorrentDownloadJob> planManualNyaaEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required NyaaManualSearchCandidate candidate,
  }) => _call(
    PlanManualNyaaCall(
      request: request,
      episodeNumber: episodeNumber,
      candidate: candidate,
    ),
  );

  @override
  Future<PreparedHttpDownloadJob> refreshHttp(PreparedHttpDownloadJob job) =>
      _call(RefreshHttpCall(job));

  @override
  Future<void> clearHttpCache() => _call(const ClearHttpCacheCall());

  @override
  Future<void> clearNetworkSession() => _call(const ClearNetworkSessionCall());

  /// Calls inside a [runWithRequestCancelToken] scope are cancelled in the
  /// worker when that scope's token is cancelled.
  Future<T> _call<T>(
    ExtensionCall<T> call, {
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    _throwIfDisposed();
    final cancelToken = currentRequestCancelToken();
    throwIfRequestScopeCancelled();
    final settings = call.needsSettings ? await readSettings() : null;
    final worker = await _ensureWorker();
    throwIfRequestScopeCancelled();
    return await worker.call(
          call,
          settings,
          onProgress: onProgress,
          cancelToken: cancelToken,
        )
        as T;
  }

  void _throwIfDisposed() {
    if (_disposed) throw StateError('Extension host was disposed.');
  }

  Future<_Worker> _ensureWorker() {
    // Disposal can happen while a call awaits its settings.
    _throwIfDisposed();
    final existing = _worker;
    if (existing != null) return existing;
    late final Future<_Worker> started;
    // Cleared synchronously as the worker stops, so the next call spawns a
    // replacement instead of reaching the stopped worker.
    void forget() {
      if (identical(_worker, started)) _worker = null;
    }

    started = _Worker.spawn(this, onStopped: forget);
    _worker = started;
    started.then(
      (_) {},
      onError: (Object error) {
        _log.warningWithMetadata(
          'Extension worker failed to start',
          metadata: {'error': '$error'},
        );
        forget();
      },
    );
    return started;
  }

  Future<void> dispose() async {
    _disposed = true;
    final worker = _worker;
    _worker = null;
    if (worker == null) return;
    try {
      await (await worker).stop();
    } on Object {
      // A worker that failed to start has nothing left to stop.
    }
  }
}

class _PendingCall {
  final completer = Completer<Object?>();
  final DownloadPlanningProgressCallback? onProgress;
  final CancelToken? cancelToken;

  _PendingCall(this.onProgress, this.cancelToken);
}

class _Worker {
  final ReceivePort _port;
  final Isolate _isolate;
  final SendPort _commandPort;
  final BrowserTransportServer _browser;
  final void Function() _onStopped;
  final void Function(DioException error)? _onOffline;
  final _calls = <int, _PendingCall>{};
  var _nextCallId = 0;

  _Worker._(
    this._port,
    this._isolate,
    this._commandPort,
    this._browser,
    this._onStopped,
    this._onOffline,
  );

  static Future<_Worker> spawn(
    IsolateExtensionHost host, {
    required void Function() onStopped,
  }) async {
    final port = ReceivePort();
    final errors = RawReceivePort((Object? error) {
      final details = error is List ? error : [error, null];
      _log.warningWithMetadata(
        'Uncaught error in extension worker',
        metadata: {'error': '${details[0]}', 'stack': '${details[1]}'},
      );
    });
    final messages = StreamIterator<Object?>(port);
    final Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        extensionWorkerEntry,
        ExtensionWorkerSpawn(
          hostPort: port.sendPort,
          config: host.config,
          bootstrap: host.bootstrap,
        ),
        // Extension bugs must not take the runtime down with every
        // unawaited future; failures surface through their calls instead.
        errorsAreFatal: false,
        onExit: port.sendPort,
        onError: errors.sendPort,
        debugName: 'extensions',
      );
    } on Object {
      port.close();
      errors.close();
      rethrow;
    }

    // Bootstrap logging can arrive before the handshake.
    Object? handshake;
    while (await messages.moveNext()) {
      final message = messages.current;
      if (message is! WorkerLogMessage) {
        handshake = message;
        break;
      }
      receiveDiagnosticLog(message.text);
    }
    switch (handshake) {
      case WorkerReadyMessage(:final commandPort):
        final worker = _Worker._(
          port,
          isolate,
          commandPort,
          BrowserTransportServer(host.browserTransport, commandPort.send),
          onStopped,
          host.onOffline,
        );
        unawaited(worker._listen(messages, errors));
        return worker;
      case WorkerStartupFailedMessage(:final error, :final stackTrace):
        errors.close();
        await messages.cancel();
        Error.throwWithStackTrace(error, StackTrace.fromString(stackTrace));
      default:
        errors.close();
        await messages.cancel();
        isolate.kill(priority: Isolate.immediate);
        throw const ExtensionHostException(
          'The extension runtime stopped while starting.',
          retryable: true,
        );
    }
  }

  Future<Object?> call(
    ExtensionCall<Object?> call,
    ExtensionWorkerSettings? settings, {
    DownloadPlanningProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) {
    if (_shutdownFuture != null) {
      return Future.error(
        const ExtensionHostException(
          'The extension runtime stopped.',
          retryable: true,
        ),
      );
    }
    final id = _nextCallId++;
    final pending = _PendingCall(onProgress, cancelToken);
    _calls[id] = pending;
    try {
      _commandPort.send(CallMessage(id, call, settings));
    } on ArgumentError catch (error) {
      _calls.remove(id);
      return Future.error(
        ExtensionHostException(
          'The ${call.runtimeType} request cannot leave the UI isolate: '
          '$error',
        ),
      );
    }
    cancelToken?.whenCancel.then((_) {
      final cancelled = _calls.remove(id);
      if (cancelled == null) return;
      _commandPort.send(CancelCallMessage(id));
      cancelled.completer.completeError(const RequestScopeCancelled());
    });
    return pending.completer.future;
  }

  Future<void> _listen(
    StreamIterator<Object?> messages,
    RawReceivePort errors,
  ) async {
    try {
      while (await messages.moveNext()) {
        final message = messages.current;
        if (message == null) break;
        // A failing caller callback must not disconnect the worker.
        try {
          _handle(message as FromWorkerMessage);
        } on Object catch (error, stackTrace) {
          _log.warningWithMetadata(
            'Failed to handle an extension worker message',
            metadata: {'error': '$error', 'stack': '$stackTrace'},
          );
        }
      }
    } finally {
      errors.close();
      await messages.cancel();
      await _shutdown();
    }
  }

  void _handle(FromWorkerMessage message) {
    switch (message) {
      case CallResultMessage(:final id, :final value):
        _calls.remove(id)?.completer.complete(value);
      case CallFailureMessage(:final id, :final error, :final stackTrace):
        _calls
            .remove(id)
            ?.completer
            .completeError(error, StackTrace.fromString(stackTrace));
      case CallCancelledMessage(:final id):
        final call = _calls.remove(id);
        // Cancel the caller's scope as the in-isolate design did, so callers
        // treat it as a cancellation rather than a failure.
        final cancelToken = call?.cancelToken;
        if (cancelToken != null && !cancelToken.isCancelled) {
          cancelToken.cancel('Cancelled by the extension.');
        }
        call?.completer.completeError(const RequestScopeCancelled());
      case WorkerOfflineMessage(:final error):
        _onOffline?.call(error);
      case CallProgressMessage(:final id, :final progress):
        _calls[id]?.onProgress?.call(progress);
      case WorkerLogMessage(:final text):
        receiveDiagnosticLog(text);
      case BrowserSendMessage() ||
          BrowserCancelMessage() ||
          BrowserOpenBatchMessage() ||
          BrowserCloseBatchMessage():
        _browser.handle(message);
      case WorkerReadyMessage() || WorkerStartupFailedMessage():
        _log.warning('Ignoring a repeated extension worker handshake');
    }
  }

  Future<void>? _shutdownFuture;

  Future<void> _shutdown() => _shutdownFuture ??= _releaseResources();

  Future<void> _releaseResources() async {
    _onStopped();
    // The listener can stop before the isolate does; never leave it running.
    _isolate.kill(priority: Isolate.immediate);
    _port.close();
    final calls = _calls.values.toList();
    _calls.clear();
    for (final call in calls) {
      call.completer.completeError(
        const ExtensionHostException(
          'The extension runtime stopped unexpectedly.',
          retryable: true,
        ),
      );
    }
    await _browser.close();
  }

  Future<void> stop() => _shutdown();
}
