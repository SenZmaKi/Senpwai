@Tags(['local-http'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anilist/enums.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/planners/extension.dart';
import 'package:senpwai/downloads/source_resolver/extension.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/extensions/js/js_extension.dart';
import 'package:senpwai/sources/shared/shared.dart';

import '../support/support.dart';
import 'support/fixture_extension.dart';

void main() {
  late HttpServer server;
  late JsExtension extension;
  late ExtensionSourceClient client;
  late Directory folder;

  setUpAll(() async {
    await setupTestApp();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
  });

  tearDownAll(() => server.close(force: true));

  setUp(() async {
    final manifest = fixtureManifest();
    extension = JsExtension(manifest: manifest, bundle: fixtureBundle)
      ..settings = manifest.settingValues({
        'baseUrl': 'http://127.0.0.1:${server.port}',
      });
    client = ExtensionSourceClient(extension, manifest.sources.single);
    folder = await Directory.systemTemp.createTemp('senpwai-extension-');
  });

  tearDown(() async {
    extension.dispose();
    await folder.delete(recursive: true);
  });

  DownloadRequest request({
    Language language = Language.japanese,
    bool allowAudioFallback = true,
    bool allowQualityFallback = true,
  }) => DownloadRequest(
    anime: _series(),
    source: const SourceId('example/episodes'),
    startEpisode: 1,
    endEpisode: 3,
    downloadFolder: folder.path,
    fileTitle: 'Frieren',
    resolution: Resolution.res1080p,
    language: language,
    allowAudioFallback: allowAudioFallback,
    allowQualityFallback: allowQualityFallback,
  );

  String base() => 'http://127.0.0.1:${server.port}';

  ExtensionDownloadPlanner planner() => ExtensionDownloadPlanner(
    client,
    jobSource: const SourceId('example/episodes'),
  );

  group('extension source', () {
    test('lists, details and resolves through the host', () async {
      final results = await client.search('frieren');
      expect(results.single.id, '42');
      expect(results.single.title, 'Show Title');

      final detailed = await client.details(results.single);
      expect(detailed.altTitles, ['Sousou no Frieren', 'Frieren']);

      final episodes = await client.episodes(detailed, from: 1, to: 2);
      expect(episodes.map((e) => e.number), [1, 2, 2.5]);

      final links = await client.links(detailed, episodes.first);
      expect(links.map((l) => l.resolution), [
        Resolution.res720p,
        Resolution.res1080p,
      ]);
      final direct = await client.resolve(links.last);
      expect(direct.url, endsWith('e1-1080.mp4?sig=${_md5('e1')}'));
      expect(direct.headers['Referer'], 'http://127.0.0.1:${server.port}');
    });

    test('matches AniList titles using source details', () async {
      final matches = await ExtensionSourceResolver(client).match(_series());
      expect(matches.first.result.id, '42');
      expect(matches.first.score, 100);
    });

    test('plans the requested variant and skips recaps', () async {
      final batch = await ExtensionDownloadPlanner(
        client,
        jobSource: const SourceId('example/episodes'),
      ).plan(request: request(), anime: _anime());

      final jobs = batch.jobs.cast<PreparedHttpDownloadJob>();
      expect(jobs.map((j) => j.episodeNumber), [1, 2]);
      expect(jobs.first.recovery?.linkLocator, 'e1-1080');
      expect(jobs.first.recovery?.animeLocator, '42');
      expect(jobs.first.headers['Referer'], isNotNull);
      expect(jobs.first.totalBytes, 1000);
      expect(batch.unavailableEpisodeNumbers, [3]);
      expect(batch.notices, isEmpty);
    });

    test('refuses other audio when fallback is off', () async {
      await expectLater(
        ExtensionDownloadPlanner(
          client,
          jobSource: const SourceId('example/episodes'),
        ).plan(
          request: request(
            language: Language.english,
            allowAudioFallback: false,
          ),
          anime: _anime(),
        ),
        throwsA(isA<DownloadUserError>()),
      );
    });

    test('follows redirects only to declared hosts', () async {
      expect(await extension.invoke('site', 'fetch', ['${base()}/hop']), 200);
      await expectLater(
        extension.invoke('site', 'fetch', ['${base()}/escape']),
        throwsA(
          isA<ExtensionHostException>().having(
            (e) => e.message,
            'message',
            contains('localhost'),
          ),
        ),
      );
    });

    test('tries the next undeclared-quality link after a mismatch', () async {
      extension.settings = {...extension.settings, 'undeclaredQuality': true};
      final batch = await planner().plan(
        request: request(allowQualityFallback: false),
        anime: _anime(),
      );
      final jobs = batch.jobs.cast<PreparedHttpDownloadJob>();
      expect(jobs.map((j) => j.recovery?.linkLocator), [
        'e1.1080p',
        'e2.1080p',
      ]);
      expect(jobs.first.recovery?.resolution, Resolution.res1080p.name);
    });

    test('falls back to other audio when preferred links mismatch', () async {
      extension.settings = {...extension.settings, 'dubOnlyAt1080': true};
      final batch = await planner().plan(
        request: request(allowQualityFallback: false),
        anime: _anime(),
      );
      final jobs = batch.jobs.cast<PreparedHttpDownloadJob>();
      expect(jobs.map((j) => j.recovery?.linkLocator), ['e1.dub', 'e2.dub']);
    });

    test('refresh refuses a link that now describes another file', () async {
      final job =
          (await planner().plan(request: request(), anime: _anime())).jobs.first
              as PreparedHttpDownloadJob;
      extension.settings = {...extension.settings, 'relabel': true};
      await expectLater(
        planner().refresh(job),
        throwsA(
          isA<DownloadUserError>().having(
            (e) => e.title,
            'title',
            'Source file changed',
          ),
        ),
      );
    });

    test('refreshes the exact saved file', () async {
      final planner = ExtensionDownloadPlanner(
        client,
        jobSource: const SourceId('example/episodes'),
      );
      final batch = await planner.plan(request: request(), anime: _anime());
      final job = batch.jobs.first as PreparedHttpDownloadJob;
      final refreshed = await planner.refresh(job);
      expect(refreshed.resolvedUrl, job.resolvedUrl);
      expect(refreshed.recovery?.linkLocator, 'e1-1080');
      expect(refreshed.totalBytes, 1000);
    });
  });
}

ExtensionAnime _anime() => const ExtensionAnime(id: '42', title: 'Show Title');

String _md5(String text) => md5.convert(utf8.encode(text)).toString();

Future<void> _serve(HttpRequest request) async {
  final response = request.response;
  final path = request.uri.path;
  void html(String body) => response
    ..headers.contentType = ContentType.html
    ..write(body);
  switch (path) {
    case '/search':
      html('<div class="result"><a href="/anime/42">Show Title</a></div>');
    case '/hop':
      response
        ..statusCode = HttpStatus.found
        ..headers.set('location', '/search');
    case '/escape':
      response
        ..statusCode = HttpStatus.found
        ..headers.set(
          'location',
          'http://localhost:${request.connectionInfo!.localPort}/search',
        );
    case '/anime/42':
      html('<p class="alt">Sousou no Frieren, Frieren</p>');
    case '/anime/42/episodes':
      response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode([
            {'n': 1, 'key': 'e1'},
            {'n': 2, 'key': 'e2'},
            {'n': 2.5, 'key': 'recap'},
          ]),
        );
    case final file when file.startsWith('/files/'):
      final name = file.substring('/files/'.length);
      final key = name.split(RegExp('[-.]')).first;
      final signed =
          request.uri.queryParameters['sig'] == _md5(key) &&
          request.headers.value('referer') != null;
      if (name.endsWith('-1080.mp4') && !signed) {
        response.statusCode = HttpStatus.forbidden;
        break;
      }
      response
        ..statusCode = HttpStatus.partialContent
        ..headers.contentType = ContentType.binary
        ..headers.set('content-range', 'bytes 0-1/1000')
        ..headers.set('content-disposition', 'attachment; filename="$name"')
        ..add([0, 0]);
    default:
      response.statusCode = HttpStatus.notFound;
  }
  await response.close();
}

AnilistAnime _series() => const AnilistAnime(
  id: 154587,
  title: AnilistTitle(
    romaji: 'Sousou no Frieren',
    english: "Frieren: Beyond Journey's End",
    native: '葬送のフリーレン',
  ),
  format: AnilistFormat.tv,
  genres: [],
);
