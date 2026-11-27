@Tags(['network'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/anilist/anilist.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/planners/animeheaven.dart';
import 'package:senpwai/downloads/source_resolver/animeheaven.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/net/download/download.dart';
import 'package:senpwai/shared/net/download/download_dio.dart';
import 'package:senpwai/shared/net/download/download_state.dart';
import 'package:senpwai/shared/net/download/shared.dart';
import 'package:senpwai/shared/net/user_agents.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/sources/animeheaven.dart' as animeheaven;
import 'package:senpwai/sources/shared/shared.dart';

import '../support/support.dart';

// Runs a locally checked-out extension through the production worker
// isolate and compares it with the built-in source it replaces:
// SENPWAI_EXTENSIONS=../senpwai-extensions \
//   flutter test test/extensions/installed_extension_test.dart \
//   --tags network --run-skipped

const _frierenAnilistId = 154587;

void main() {
  final extensions = Platform.environment['SENPWAI_EXTENSIONS'];
  group(
    'installed AnimeHeaven extension',
    skip: extensions == null ? 'Set SENPWAI_EXTENSIONS' : null,
    () {
      late AnilistAnime frieren;
      late Directory downloads;
      late ExtensionAnime match;

      setUpAll(() async {
        await setupTestApp();
        final installed = Directory(
          path.join(
            AppPersistence.paths.extensionsDirectory.path,
            'animeheaven',
          ),
        );
        await installed.create(recursive: true);
        for (final file in ['manifest.json', 'index.js']) {
          await File(
            path.join(extensions!, 'animeheaven', file),
          ).copy(path.join(installed.path, file));
        }
        frieren = (await AnilistUnauthenticatedClient().getAnimeById(
          _frierenAnilistId,
        ))!;
        downloads = await Directory.systemTemp.createTemp('senpwai-extension-');
      });

      tearDownAll(() => downloads.delete(recursive: true));

      DownloadRequest request(
        List<int> episodes, {
        Resolution resolution = Resolution.res1080p,
        Language language = Language.japanese,
        bool allowAudioFallback = true,
      }) => DownloadRequest(
        anime: frieren,
        source: AnimeSource.animeheaven,
        startEpisode: episodes.first,
        endEpisode: episodes.last,
        episodeNumbers: episodes,
        downloadFolder: downloads.path,
        fileTitle: 'Frieren',
        resolution: resolution,
        language: language,
        allowAudioFallback: allowAudioFallback,
      );

      test('matches the same anime as the built-in source', () async {
        final resolved = await ExtensionHost.instance.resolveSource(
          frieren,
          AnimeSource.animeheaven,
          const SourcePreferences(),
        );
        expect(resolved.isMatched, isTrue, reason: resolved.error);
        match =
            (resolved.result! as AnimeheavenSourceMatch).result
                as ExtensionAnime;

        final builtIn = await AnimeheavenDownloadSourceResolver().resolve(
          frieren,
        );
        final builtInMatch = builtIn.result!.result as animeheaven.AnimeResult;
        expect(builtInMatch.url, endsWith('anime.php?${match.id}'));
        expect(match.title, builtInMatch.title);
      });

      test('plans the same files as the built-in source', () async {
        final batch = await ExtensionHost.instance.plan(
          request: request(
            [8, 9, 999],
            resolution: Resolution.res720p,
            language: Language.english,
          ),
          animeheavenMatch: match,
        );
        final jobs = batch.jobs.cast<PreparedHttpDownloadJob>();
        expect(jobs.map((job) => job.episodeNumber), [8, 9]);
        expect(jobs.map((job) => job.fileName), [
          'Frieren E08.mp4',
          'Frieren E09.mp4',
        ]);
        expect(
          jobs.every((job) => job.source == AnimeSource.animeheaven),
          isTrue,
        );
        expect(jobs.map((job) => job.recovery?.linkLocator), ['sub', 'sub']);
        expect(jobs.map((job) => job.recovery?.animeLocator), [
          match.id,
          match.id,
        ]);
        expect(batch.unavailableEpisodeNumbers, [999]);
        expect(
          batch.notices.map((notice) => notice.title),
          containsAll(['Audio fallback', 'Quality fallback']),
        );

        final builtIn = await AnimeHeavenDownloadPlanner().plan(
          request: request(
            [8, 9, 999],
            resolution: Resolution.res720p,
            language: Language.english,
          ),
          animeMatch: animeheaven.AnimeResult(
            title: match.title,
            url: 'https://animeheaven.me/anime.php?${match.id}',
          ),
        );
        final builtInJobs = builtIn.jobs.cast<PreparedHttpDownloadJob>();
        expect(jobs.map(_fileKey), builtInJobs.map(_fileKey));
        expect(
          jobs.map((job) => job.totalBytes),
          builtInJobs.map((job) => job.totalBytes),
        );
        expect(
          jobs.map((job) => job.recovery?.sourceFileName),
          builtInJobs.map((job) => job.recovery?.sourceFileName),
        );
      });

      test('refuses English audio when audio fallback is off', () async {
        await expectLater(
          ExtensionHost.instance.plan(
            request: request(
              [1],
              language: Language.english,
              allowAudioFallback: false,
            ),
            animeheavenMatch: match,
          ),
          throwsA(isA<DownloadUserError>()),
        );
      });

      test(
        'downloads and refreshes a planned episode end to end',
        timeout: const Timeout(Duration(minutes: 15)),
        () async {
          final batch = await ExtensionHost.instance.plan(
            request: request([1]),
            animeheavenMatch: match,
          );
          final job = batch.jobs.single as PreparedHttpDownloadJob;

          final refreshed = await ExtensionHost.instance.refreshHttp(job);
          expect(_fileKey(refreshed), _fileKey(job));
          expect(refreshed.totalBytes, job.totalBytes);

          final download = Download(
            dio: createDownloadDio(userAgent: getRandomUserAgent()),
            params: DownloadParams(
              url: refreshed.resolvedUrl,
              targetFile: File(refreshed.targetFilePath),
              sizeBytes: refreshed.totalBytes,
              numberOfParts: 8,
              headers: refreshed.headers,
            ),
          );
          await download.startAndWait();

          expect(download.state.status, DownloadStatus.completed);
          final file = File(refreshed.targetFilePath);
          expect(await file.length(), refreshed.totalBytes);
          final header = await file.openRead(4, 8).expand((b) => b).toList();
          expect(String.fromCharCodes(header), 'ftyp', reason: 'MP4 signature');
        },
      );
    },
  );
}

/// The gate page picks a different mirror subdomain on every request, so
/// only the file key identifies a download.
String _fileKey(PreparedHttpDownloadJob job) =>
    Uri.parse(job.resolvedUrl).query;
