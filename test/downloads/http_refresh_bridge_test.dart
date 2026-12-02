import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/http_refresh_bridge.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/runtime_codec.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';

const _job = PreparedHttpDownloadJob(
  source: SourceId('example/other'),
  animeTitle: 'Frieren',
  displayTitle: 'Frieren E02',
  destinationDirectory: '/anime/frieren',
  totalBytes: 123,
  resolvedUrl: 'https://cdn.example/expired.mp4',
  fileName: 'Frieren E02.mp4',
  episodeNumber: 2,
);

void main() {
  late _Extensions extensions;

  setUp(() => ExtensionHost.instance = extensions = _Extensions());

  Future<Map<String, Object?>> handle() async {
    Map<String, Object?>? reply;
    await HttpRefreshBridge.handle({
      'refreshId': 'refresh-1',
      'job': DownloadRuntimeCodec.encodePreparedJob(_job),
    }, (message) => reply = message);
    return reply!;
  }

  test('forwards refreshes to the extension host', () async {
    extensions.result = () async => const PreparedHttpDownloadJob(
      source: SourceId('example/other'),
      animeTitle: 'Frieren',
      displayTitle: 'Frieren E02',
      destinationDirectory: '/anime/frieren',
      totalBytes: 123,
      resolvedUrl: 'https://cdn.example/fresh.mp4',
      fileName: 'Frieren E02.mp4',
      episodeNumber: 2,
    );

    final reply = await handle();

    expect(extensions.refreshed?.resolvedUrl, _job.resolvedUrl);
    expect(reply['refreshId'], 'refresh-1');
    expect(reply['error'], isNull);
    final job =
        DownloadRuntimeCodec.decodePreparedJob(
              Map<Object?, Object?>.from(reply['job'] as Map),
            )
            as PreparedHttpDownloadJob;
    expect(job.resolvedUrl, 'https://cdn.example/fresh.mp4');
  });

  final retryable = <String, Object>{
    'browser unavailable': const BrowserUnavailableException('no UI'),
    'stopped runtime': const ExtensionHostException('stopped', retryable: true),
    'unreachable download server': const DownloadUserError(
      title: 'Download server unreachable',
      description: 'Try again later.',
      retryable: true,
    ),
    'server error': DioException(
      requestOptions: RequestOptions(path: 'https://source.test'),
      response: Response<void>(
        requestOptions: RequestOptions(path: 'https://source.test'),
        statusCode: 503,
      ),
      type: DioExceptionType.badResponse,
    ),
  };
  for (final MapEntry(key: name, value: error) in retryable.entries) {
    test('treats $name as retryable', () async {
      extensions.result = () async => throw error;
      final reply = await handle();
      expect(reply['retryable'], isTrue);
      expect(reply['error'], isNotNull);
    });
  }

  test('marks a missing browser as needing the app', () async {
    extensions.result = () async =>
        throw const BrowserUnavailableException('no UI');
    expect((await handle())['needsApp'], isTrue);
  });

  test('parks a refresh that needs the app', () async {
    late Map<String, Object?> sent;
    final bridge = HttpRefreshBridge((message) => sent = message);
    final refresh = bridge.refresh(_job);
    bridge.receive({
      'refreshId': sent['refreshId'],
      'needsApp': true,
      'retryable': true,
      'error': 'no UI',
    });
    await expectLater(refresh, throwsA(isA<SourceNeedsAppException>()));
  });

  test('reports user errors as final with their copy', () async {
    extensions.result = () async => throw const DownloadUserError(
      title: 'Download link expired',
      description: 'Choose it again from the anime page.',
    );
    final reply = await handle();
    expect(reply['retryable'], isFalse);
    expect(reply['title'], 'Download link expired');
    expect(reply['error'], 'Choose it again from the anime page.');
  });

  test('treats a broken extension runtime as final', () async {
    extensions.result = () async =>
        throw const ExtensionHostException('cannot cross isolates');
    expect((await handle())['retryable'], isFalse);
  });
}

class _Extensions extends Fake implements ExtensionHost {
  late Future<PreparedHttpDownloadJob> Function() result;
  PreparedHttpDownloadJob? refreshed;

  @override
  Future<PreparedHttpDownloadJob> refreshHttp(PreparedHttpDownloadJob job) {
    refreshed = job;
    return result();
  }
}
