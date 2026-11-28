import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickjs/quickjs.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/extensions/js/js_extension.dart';
import 'package:senpwai/extensions/js/js_host_api.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/sources/shared/shared.dart';

import 'support/fixture_extension.dart';

void main() {
  late JsExtension extension;

  /// Replaces the extension from [setUp].
  JsExtension create({
    String bundle = fixtureBundle,
    QuickJsEngine Function()? createEngine,
    JsHostApi Function(ExtensionManifest manifest)? host,
  }) {
    extension.dispose();
    final manifest = fixtureManifest();
    return JsExtension(
      manifest: manifest,
      bundle: bundle,
      host: host?.call(manifest) ?? JsHostApi(manifest, dio: Dio.new),
      createEngine: createEngine,
    );
  }

  Future<Object?> invoke(String op, [Object? argument]) =>
      extension.invoke('site', op, [argument]);

  setUp(() {
    final manifest = fixtureManifest();
    extension = JsExtension(
      manifest: manifest,
      bundle: fixtureBundle,
      host: JsHostApi(manifest, dio: Dio.new),
    );
  });
  tearDown(() => extension.dispose());

  test('reports the operations each source implements', () {
    expect(
      extension.operations('site'),
      containsAll(['search', 'details', 'episodes', 'links', 'resolveLink']),
    );
  });

  test('refuses a bundle that misses a required operation', () async {
    extension = create(
      bundle: 'registerExtension({sources: {site: {search() {}}}})',
    );
    await expectLater(
      invoke('search'),
      throwsA(
        isA<ExtensionHostException>().having(
          (e) => e.message,
          'message',
          contains('missing'),
        ),
      ),
    );
  });

  test('refuses a bundle that never registers', () async {
    extension = create(bundle: 'const x = 1;');
    await expectLater(invoke('echo'), throwsA(isA<ExtensionHostException>()));
  });

  test('passes JSON values through unchanged', () async {
    final value = {
      'text': 'héllo',
      'list': [1, 2.5, null, true],
    };
    expect(await invoke('echo', value), value);
  });

  test('selects HTML with field specs and nested selection', () async {
    final result = await invoke(
      'parse',
      '<ul><li data-n="1"><b> One </b><a href="/1">x</a></li>'
          '<li data-n="2"><b>Two</b></li></ul>',
    );
    expect(result, {
      'rows': [
        {'name': 'One', 'link': '/1', 'own': '1', 'missing': null},
        {'name': 'Two', 'link': null, 'own': '2', 'missing': null},
      ],
      'nested': 'One',
    });
  });

  test('computes digests', () async {
    expect(
      await invoke('digest', 'abc'),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('decrypts AES-CBC', () async {
    final algorithm = AesCbc.with128bits(macAlgorithm: MacAlgorithm.empty);
    final key = List.generate(16, (i) => i);
    final iv = List.generate(16, (i) => 16 - i);
    final box = await algorithm.encrypt(
      utf8.encode('secret link'),
      secretKey: SecretKey(key),
      nonce: iv,
    );
    expect(
      await invoke('aes', {
        'mode': 'cbc',
        'key': base64.encode(key),
        'iv': base64.encode(iv),
        'data': base64.encode(box.cipherText),
      }),
      'secret link',
    );
  });

  test('parses file names with the app parser', () async {
    final parsed = await invoke('parseNames', [
      '[SubsPlease] Sousou no Frieren - 08 (1080p) [ABCD1234].mkv',
      'Show - 03 [720p].mp4',
    ]);
    expect(parsed, [
      containsPair('episode', 8),
      containsPair('resolution', 720),
    ]);
    expect((parsed as List).first, containsPair('resolution', 1080));
  });

  test('refuses browser modes for hosts outside browserHosts', () async {
    await expectLater(
      invoke('submit', 'https://127.0.0.1/form'),
      throwsA(
        isA<ExtensionHostException>().having(
          (e) => e.message,
          'message',
          contains('browserHosts'),
        ),
      ),
    );
  });

  test('maps UserError to DownloadUserError', () async {
    await expectLater(
      invoke('userError'),
      throwsA(
        isA<DownloadUserError>()
            .having((e) => e.title, 'title', 'Region locked')
            .having((e) => e.description, 'description', 'Not available here.'),
      ),
    );
  });

  test('maps other errors to SourceException with metadata', () async {
    await expectLater(
      invoke('sourceError'),
      throwsA(
        isA<SourceException>()
            .having((e) => e.message, 'message', contains('Layout changed'))
            .having((e) => e.metadata['page'], 'page', 'search')
            .having((e) => e.metadata['extension'], 'extension', 'fixture'),
      ),
    );
  });

  test('rethrows a host failure the script did not handle unchanged', () async {
    await expectLater(invoke('badNode'), throwsArgumentError);
  });

  test('refuses requests to hosts the manifest does not declare', () async {
    await expectLater(
      invoke('fetch', 'https://undeclared.example/'),
      throwsA(
        isA<ExtensionHostException>().having(
          (e) => e.message,
          'message',
          contains('undeclared.example'),
        ),
      ),
    );
    expect(await invoke('swallowed'), 'HostError');
  });

  test('cancelling the request scope cancels the call', () async {
    final token = CancelToken();
    final call = runWithRequestCancelToken(token, () => invoke('sleep', 60000));
    token.cancel('stop');
    await expectLater(
      call.timeout(const Duration(seconds: 5)),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(await invoke('sleep', 1), 'woke');
  });

  test('a runaway script fails and the next call gets a new engine', () async {
    extension = create(
      createEngine: () =>
          QuickJsEngine(sliceLimit: const Duration(milliseconds: 50)),
    );
    final pending = expectLater(
      invoke('sleep', 60000),
      throwsA(isA<ExtensionHostException>()),
    );
    await expectLater(
      invoke('spin'),
      throwsA(
        isA<ExtensionHostException>().having(
          (e) => e.message,
          'message',
          contains('ran too long'),
        ),
      ),
    );
    await pending;
    expect(await invoke('echo', 1), 1);
  });

  test('turns malformed error metadata into SourceException', () async {
    await expectLater(
      invoke('malformedMetadata'),
      throwsA(
        isA<SourceException>().having(
          (e) => e.metadata['metadata'],
          'metadata',
          'not a map',
        ),
      ),
    );
  });

  test('reports errors whose properties throw', () async {
    await expectLater(
      invoke('unreadableError'),
      throwsA(
        isA<SourceException>().having(
          (e) => e.message,
          'message',
          contains('unreadable'),
        ),
      ),
    );
  });

  test('reports results that are not JSON', () async {
    await expectLater(
      invoke('cyclicValue'),
      throwsA(
        isA<SourceException>().having(
          (e) => e.message,
          'message',
          contains('circular'),
        ),
      ),
    );
  });

  test('fails a call that waits on nothing', () async {
    await expectLater(
      invoke('never').timeout(const Duration(seconds: 5)),
      throwsA(
        isA<SourceException>().having(
          (e) => e.message,
          'message',
          contains('never finished'),
        ),
      ),
    );
  });

  test('stopping the engine cancels its host work', () async {
    final host = _RecordingHost(fixtureManifest());
    extension = create(host: (_) => host);
    final pending = expectLater(
      invoke('sleep', 60000),
      throwsA(isA<ExtensionHostException>()),
    );
    await host.started.future;
    extension.dispose();
    await pending;
    expect(host.tokens.single.isCancelled, isTrue);
  });

  test('a cancel that starts in host work cancels the caller', () async {
    final host = _RecordingHost(fixtureManifest(), cancelHttp: true);
    extension = create(host: (_) => host);
    final caller = CancelToken();
    await expectLater(
      runWithRequestCancelToken(
        caller,
        () => invoke('fetch', 'http://127.0.0.1/'),
      ),
      throwsA(isA<DioException>()),
    );
    expect(caller.isCancelled, isTrue);
    expect(caller.cancelError?.error, 'Browser verification closed.');
  });

  group('torrent sources', () {
    JsExtension torrentExtension(String bundle) {
      extension.dispose();
      final manifest = fixtureManifest(capabilities: ['torrentSearch']);
      return JsExtension(
        manifest: manifest,
        bundle: bundle,
        host: JsHostApi(manifest, dio: Dio.new),
      );
    }

    String searching(String torrentUrl) =>
        '''
registerExtension({ sources: { site: {
  searchTorrents: (query) => [{
    title: '[Group] ' + query + ' - 01 (1080p).mkv',
    torrentUrl: '$torrentUrl',
    sizeBytes: 1024,
    publishedAt: 1700000000000,
    seeders: 3,
    leechers: 1,
  }],
} } });
''';

    test('only need searchTorrents', () async {
      extension = torrentExtension(
        searching('https://index.example/1.torrent'),
      );
      final search = ExtensionTorrentSearch(
        ExtensionSourceClient(extension, extension.manifest.sources.single),
      );
      final results = await search.search('Show');
      expect(results.single.title, '[Group] Show - 01 (1080p).mkv');
      expect(results.single.torrentUrl, 'https://index.example/1.torrent');
      expect(results.single.publishedAt.millisecondsSinceEpoch, 1700000000000);
      expect(results.single.magnetUrl, isNull);
    });

    test('refuse torrent URLs that are not downloadable', () async {
      extension = torrentExtension(searching('http://192.168.1.2/1.torrent'));
      final search = ExtensionTorrentSearch(
        ExtensionSourceClient(extension, extension.manifest.sources.single),
      );
      await expectLater(search.search('Show'), throwsA(isA<SourceException>()));
    });

    test('must implement searchTorrents', () async {
      extension = torrentExtension(
        'registerExtension({sources: {site: {search() {}, episodes() {}, '
        'links() {}}}})',
      );
      expect(
        () => extension.operations('site'),
        throwsA(
          isA<ExtensionHostException>().having(
            (e) => e.message,
            'message',
            contains('searchTorrents'),
          ),
        ),
      );
    });
  });

  group('manifest', () {
    Map<String, Object?> json() => {
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'apiVersion': 1,
      'hosts': ['example.com', '*.cdn.example.com'],
      'sources': [
        {'id': 'site', 'name': 'Site'},
      ],
    };

    test('matches exact and wildcard hosts', () {
      final manifest = ExtensionManifest.fromJson(json());
      expect(manifest.allowsHost('example.com'), isTrue);
      expect(manifest.allowsHost('a.cdn.example.com'), isTrue);
      expect(manifest.allowsHost('cdn.example.com'), isFalse);
      expect(manifest.allowsHost('evil-example.com'), isFalse);
    });

    test('rejects other API versions', () {
      expect(
        () => ExtensionManifest.fromJson({...json(), 'apiVersion': 2}),
        throwsFormatException,
      );
    });

    test('rejects browser hosts it does not declare', () {
      expect(
        () => ExtensionManifest.fromJson({
          ...json(),
          'browserHosts': ['other.com'],
        }),
        throwsFormatException,
      );
    });

    test('allows downloads from public or declared hosts only', () {
      final manifest = ExtensionManifest.fromJson(json());
      bool allows(String url) => manifest.allowsDownloadUri(Uri.parse(url));
      expect(allows('https://files.cdn-anything.net/a.mp4'), isTrue);
      expect(allows('https://93.184.216.34/a.mp4'), isTrue);
      expect(allows('http://127.0.0.1:8080/a.mp4'), isFalse);
      expect(allows('http://localhost/a.mp4'), isFalse);
      expect(allows('http://192.168.1.1/a.mp4'), isFalse);
      expect(allows('http://10.0.0.2/a.mp4'), isFalse);
      expect(allows('http://[::1]/a.mp4'), isFalse);
      expect(allows('http://[::ffff:127.0.0.1]/a.mp4'), isFalse);
      expect(allows('file:///etc/passwd'), isFalse);
      expect(
        fixtureManifest().allowsDownloadUri(Uri.parse('http://127.0.0.1/')),
        isTrue,
      );
    });

    test('keeps stored settings only when they fit the schema', () {
      final manifest = ExtensionManifest.fromJson({
        ...json(),
        'settings': [
          {
            'key': 'mirror',
            'type': 'select',
            'label': 'Mirror',
            'default': 'a',
            'options': {'a': 'A', 'b': 'B'},
          },
        ],
      });
      expect(manifest.settingValues({'mirror': 'b'}), {'mirror': 'b'});
      expect(manifest.settingValues({'mirror': 'c'}), {'mirror': 'a'});
    });
  });
}

/// Records each host call's cancel token. With [cancelHttp], HTTP requests
/// cancel themselves the way closing browser verification does.
class _RecordingHost extends JsHostApi {
  final bool cancelHttp;
  final tokens = <CancelToken>[];
  final started = Completer<void>();

  _RecordingHost(super.manifest, {this.cancelHttp = false});

  @override
  Future<Object?> handle(
    HtmlHandles handles,
    String op,
    Map<String, Object?> args,
  ) {
    final token = currentRequestCancelToken()!;
    tokens.add(token);
    if (!started.isCompleted) started.complete();
    if (cancelHttp && op == 'http') {
      token.cancel('Browser verification closed.');
      return Future.error(token.cancelError!);
    }
    return super.handle(handles, op, args);
  }
}
