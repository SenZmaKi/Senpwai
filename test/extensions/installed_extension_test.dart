@Tags(['network'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/anilist/anilist.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/nyaa_recovery.dart';
import 'package:senpwai/downloads/planners/animeheaven.dart';
import 'package:senpwai/downloads/planners/nyaa.dart';
import 'package:senpwai/downloads/source_resolver/animeheaven.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/settings/settings.dart';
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
    'installed extensions',
    skip: extensions == null ? 'Set SENPWAI_EXTENSIONS' : null,
    () {
      late AnilistAnime frieren;
      late Directory downloads;
      late ExtensionAnime match;

      setUpAll(() async {
        await setupTestApp();
        // The worker loads extensions once, on its first call.
        for (final id in ['animeheaven', 'nyaa']) {
          final installed = Directory(
            path.join(AppPersistence.paths.extensionsDirectory.path, id),
          );
          await installed.create(recursive: true);
          for (final file in ['manifest.json', 'index.js']) {
            await File(
              path.join(extensions!, id, file),
            ).copy(path.join(installed.path, file));
          }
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
        AnimeSource source = AnimeSource.animeheaven,
      }) => DownloadRequest(
        anime: frieren,
        source: source,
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

      // Planning probes the resolved file; downloading it is the download
      // layer's concern.
      test('refreshes a planned episode to the same file', () async {
        final batch = await ExtensionHost.instance.plan(
          request: request([1]),
          animeheavenMatch: match,
        );
        final job = batch.jobs.single as PreparedHttpDownloadJob;

        final refreshed = await ExtensionHost.instance.refreshHttp(job);
        expect(_fileKey(refreshed), _fileKey(job));
        expect(refreshed.totalBytes, job.totalBytes);
      });

      // Nyaa results move with seeders, so the extension and the built-in
      // index are queried close together.
      group('Nyaa', () {
        const nyaaOnly = SourcePreferences(enabledSources: {AnimeSource.nyaa});

        test('matches through the extension', () async {
          final resolved = await ExtensionHost.instance.resolveSource(
            frieren,
            AnimeSource.nyaa,
            nyaaOnly,
          );
          expect(resolved.isMatched, isTrue, reason: resolved.error);
        });

        test(
          'finds the same manual candidates as the built-in index',
          () async {
            final nyaaRequest = request([8], source: AnimeSource.nyaa);
            const query = 'Sousou no Frieren 08';
            final (fromExtension, builtIn) = await (
              ExtensionHost.instance.searchNyaaManualCandidates(
                request: nyaaRequest,
                episodeNumber: 8,
                query: query,
              ),
              NyaaDownloadPlanner().searchManualCandidates(
                request: nyaaRequest,
                episodeNumber: 8,
                query: query,
              ),
            ).wait;
            String describe(NyaaManualSearchCandidate candidate) =>
                '${candidate.result.title} ${candidate.result.torrentUrl} '
                '${candidate.result.sizeBytes} ${candidate.smartScore}';
            expect(fromExtension, isNotEmpty);
            expect(
              fromExtension.map(describe).toSet(),
              builtIn.map(describe).toSet(),
            );
          },
        );

        test('plans the same torrents as the built-in index', () async {
          final nyaaRequest = request([8, 9], source: AnimeSource.nyaa);
          // In turn: running both at once doubles the load and Nyaa answers
          // 429 to some searches.
          final fromExtension = await ExtensionHost.instance.plan(
            request: nyaaRequest,
          );
          final builtIn = await NyaaDownloadPlanner().plan(nyaaRequest);
          List<String> describe(PreparedDownloadBatch batch) => [
            for (final job in batch.jobs.cast<PreparedTorrentDownloadJob>())
              '${job.torrentName} ${job.totalBytes} '
                  '${job.selectedFilePaths.map(path.basename).join(',')}',
            for (final issue in batch.nyaaEpisodeIssues)
              'issue ${issue.episodeNumber}',
          ];
          expect(describe(fromExtension), isNotEmpty);
          expect(describe(fromExtension), describe(builtIn));
        });
      });
    },
  );
}

/// The gate page picks a different mirror subdomain on every request, so
/// only the file key identifies a download.
String _fileKey(PreparedHttpDownloadJob job) =>
    Uri.parse(job.resolvedUrl).query;
