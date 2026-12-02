import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/anilist/enums.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/download_service_channel.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/tracker.dart';

void main() {
  final checkedAt = DateTime.utc(2026, 9, 24, 8, 30);

  group('availableEpisodesForTracking', () {
    test('uses the episodes which aired before the next episode', () {
      expect(availableEpisodesForTracking(_anime(episode: 4, episodes: 12)), 3);
    });

    test('clamps AniList next-episode data to the series total', () {
      expect(
        availableEpisodesForTracking(_anime(episode: 15, episodes: 12)),
        12,
      );
    });

    test('does not expose unreleased episodes', () {
      expect(
        availableEpisodesForTracking(
          _anime(status: AnilistAiringStatus.notYetReleased, episodes: 12),
        ),
        0,
      );
    });
  });

  test(
    'marks an airing title checked when there are no new episodes',
    () async {
      final tracker = AnimeTracker(
        now: () => checkedAt,
        loadAnime: (_) async => _anime(episode: 3, episodes: 12),
        resolveLastEpisode: (_, _) async => 2,
        prepareBatch: _unexpectedBatchPreparation,
      );

      final result = await _check(tracker, [_tracked()]);

      expect(result.checkedCount, 1);
      expect(result.queuedEpisodeCount, 0);
      expect(result.events, isEmpty);
      expect(result.trackedAnime.single.lastCheckedAt, checkedAt);
      expect(result.trackedAnime.single.updatedAt, checkedAt);
    },
  );

  test('removes a finished title after every episode is present', () async {
    final tracker = AnimeTracker(
      now: () => checkedAt,
      loadAnime: (_) async =>
          _anime(episodes: 12, status: AnilistAiringStatus.finished),
      resolveLastEpisode: (_, _) async => 12,
      prepareBatch: _unexpectedBatchPreparation,
    );

    final result = await _check(tracker, [_tracked()]);

    expect(result.trackedAnime, isEmpty);
    expect(result.events.single.kind, TrackingEventKind.finishedTracking);
  });

  test('filters fillers and records the queued completion batch', () async {
    List<int>? preparedEpisodes;
    int? preparedStart;
    int? preparedEnd;
    final tracker = AnimeTracker(
      now: () => checkedAt,
      loadAnime: (_) async =>
          _anime(episodes: 4, status: AnilistAiringStatus.finished),
      resolveLastEpisode: (_, _) async => 1,
      loadFillers: (_, _) async => {2, 4},
      prepareBatch: (tracked, anime, settings, start, end, episodes) async {
        preparedStart = start;
        preparedEnd = end;
        preparedEpisodes = episodes;
        return TrackingPreparedBatch(
          batch: PreparedDownloadBatch(jobs: [_job()]),
          source: const SourceId('example/other'),
          downloadFolder: 'D:/Anime/Test',
        );
      },
    );

    final result = await _check(
      tracker,
      [_tracked(lastError: 'old failure')],
      settings: const AppSettings(
        downloads: DownloadPreferences(skipFillers: true),
      ),
      enqueueBatch: (_) async => const EnqueuedDownloadsResult(
        queuedCount: 1,
        batchId: 'completion-batch',
      ),
    );

    expect(preparedEpisodes, [3]);
    expect(preparedStart, 2);
    expect(preparedEnd, 4);
    expect(result.queuedBatchCount, 1);
    expect(result.queuedEpisodeCount, 1);
    expect(result.events.single.kind, TrackingEventKind.queued);
    expect(result.events.single.description, contains('episode 3'));
    expect(result.trackedAnime.single.completionBatchId, 'completion-batch');
    expect(result.trackedAnime.single.lastError, isNull);
    expect(result.trackedAnime.single.downloadFolder, 'D:/Anime/Test');
  });

  test('keeps a title and emits review-needed without enqueueing', () async {
    var enqueueCalled = false;
    final tracker = AnimeTracker(
      now: () => checkedAt,
      loadAnime: (_) async => _anime(episode: 3, episodes: 12),
      resolveLastEpisode: (_, _) async => 0,
      prepareBatch: (tracked, anime, settings, start, end, episodes) async =>
          const TrackingPreparedBatch(
            batch: PreparedDownloadBatch(
              jobs: [],
              unavailableEpisodeNumbers: [1],
            ),
            source: SourceId('example/torrents'),
            downloadFolder: 'D:/Anime/Test',
          ),
    );

    final result = await _check(
      tracker,
      [_tracked()],
      enqueueBatch: (_) async {
        enqueueCalled = true;
        return const EnqueuedDownloadsResult(queuedCount: 1);
      },
    );

    expect(enqueueCalled, isFalse);
    expect(result.trackedAnime, hasLength(1));
    expect(result.trackedAnime.single.lastError, contains('manual'));
    expect(result.events.single.kind, TrackingEventKind.reviewNeeded);
  });

  test('does not enqueue a batch after its tracking choice changes', () async {
    var current = true;
    final tracker = AnimeTracker(
      loadAnime: (_) async => _anime(episode: 3, episodes: 12),
      resolveLastEpisode: (_, _) async => 1,
      prepareBatch: (tracked, anime, settings, start, end, episodes) async {
        current = false;
        return TrackingPreparedBatch(
          batch: PreparedDownloadBatch(jobs: [_job()]),
          source: const SourceId('example/other'),
          downloadFolder: tracked.downloadFolder,
        );
      },
    );
    final result = await tracker.check(
      trackedAnime: [_tracked()],
      settings: const AppSettings(),
      downloadState: const DownloadManagerState(),
      isCurrent: (_) => current,
      enqueueBatch: (_) async => fail('Stale batch must not be queued'),
    );
    expect(result.queuedEpisodeCount, 0);
    expect(result.events, isEmpty);
  });

  test('resolves and plans through the extension host', () async {
    final extensions = _RecordingExtensions();
    final tracker = AnimeTracker(
      now: () => checkedAt,
      loadAnime: (_) async => _anime(episode: 3, episodes: 12),
      resolveLastEpisode: (_, _) async => 1,
      loadFillers: (_, _) async => const {},
      extensionHost: extensions,
    );

    final result = await _check(tracker, [_tracked()]);

    expect(extensions.resolvedAnimeId, 1);
    expect(
      extensions.resolvedPreferences?.disabledSources,
      const AppSettings().sources.disabledSources,
    );
    final request = extensions.plannedRequest!;
    expect(request.source, const SourceId('example/torrents'));
    expect(request.episodeNumbers, [2]);
    expect(request.downloadFolder, 'D:/Anime/Test');
    expect(result.queuedEpisodeCount, 1);
  });

  group('a temporarily unreachable source', () {
    const browser = SourceId('example/browser');
    const torrents = SourceId('example/torrents');
    const matches = ResolvedSourceMatches({
      browser: SourceMatchState.failed('Needs a browser', retryable: true),
      torrents: SourceMatchState.matched(true),
    });

    Future<TrackingCheckResult> checkWith(
      List<SourceId> priority, {
      bool locked = false,
    }) {
      final tracker = AnimeTracker(
        now: () => checkedAt,
        loadAnime: (_) async => _anime(episode: 3, episodes: 12),
        resolveLastEpisode: (_, _) async => 1,
        loadFillers: (_, _) async => const {},
        extensionHost: _RecordingExtensions(matches: matches),
      );
      final tracked = locked
          ? _tracked().copyWith(
              preferredSource: torrents,
              sourceSelectedByUser: true,
            )
          : _tracked();
      return _check(tracker, [
        tracked,
      ], settings: AppSettings(sources: SourcePreferences(priority: priority)));
    }

    test('does not hold up a locked source that matched', () async {
      final result = await checkWith([browser, torrents], locked: true);
      expect(result.queuedEpisodeCount, 1);
    });

    test('does not hold up auto selection when it ranks lower', () async {
      final result = await checkWith([torrents, browser]);
      expect(result.queuedEpisodeCount, 1);
    });

    test('defers auto selection when it ranks higher', () async {
      final result = await checkWith([browser, torrents]);
      expect(result.queuedEpisodeCount, 0);
      expect(result.events, isEmpty);
    });
  });

  test('isolates one title failure and continues checking the rest', () async {
    final tracker = AnimeTracker(
      now: () => checkedAt,
      loadAnime: (id) async {
        if (id == 1) throw StateError('AniList unavailable');
        return _anime(id: id, episode: 2, episodes: 12);
      },
      resolveLastEpisode: (_, _) async => 1,
      prepareBatch: _unexpectedBatchPreparation,
    );

    final result = await _check(tracker, [_tracked(), _tracked(id: 2)]);

    expect(result.checkedCount, 2);
    expect(result.trackedAnime, hasLength(2));
    expect(
      result.trackedAnime.first.lastError,
      contains('AniList unavailable'),
    );
    expect(result.trackedAnime.last.lastError, isNull);
    expect(result.events.single.kind, TrackingEventKind.failed);
  });

  test(
    'announces episodes it cannot queue without recording an error',
    () async {
      final tracker = AnimeTracker(
        now: () => checkedAt,
        loadAnime: (_) async => _anime(episode: 4, episodes: 12),
        resolveLastEpisode: (_, _) async => 2,
        prepareBatch: (_, _, _, _, _, _) async => TrackingPreparedBatch(
          batch: PreparedDownloadBatch(jobs: [_job()]),
          source: const SourceId('example/other'),
          downloadFolder: 'D:/Anime/Test',
        ),
      );

      final result = await _check(
        tracker,
        [_tracked()],
        enqueueBatch: (_) async =>
            throw const DownloadServiceStartNotAllowed('background'),
      );

      final event = result.events.single;
      expect(event.kind, TrackingEventKind.deferred);
      expect(event.id, 'deferred-1');
      expect(event.description, contains('episode 3'));
      expect(result.queuedEpisodeCount, 0);
      expect(result.trackedAnime.single.lastError, isNull);
      expect(result.trackedAnime.single.lastCheckedAt, checkedAt);
    },
  );

  test('skips titles whose sources are temporarily unreachable', () async {
    final tracked = _tracked(lastError: 'old failure');
    final tracker = AnimeTracker(
      now: () => checkedAt,
      loadAnime: (_) async => _anime(episode: 4, episodes: 12),
      resolveLastEpisode: (_, _) async => 2,
      prepareBatch: (_, _, _, _, _, _) async =>
          throw const TrackingRetryLater('browser unavailable'),
    );

    final result = await _check(tracker, [tracked]);

    expect(result.events, isEmpty);
    expect(result.trackedAnime.single, same(tracked));
  });
}

Future<TrackingCheckResult> _check(
  AnimeTracker tracker,
  List<TrackedAnime> trackedAnime, {
  AppSettings settings = const AppSettings(),
  TrackingEnqueueBatch? enqueueBatch,
}) => tracker.check(
  trackedAnime: trackedAnime,
  settings: settings,
  downloadState: const DownloadManagerState(),
  enqueueBatch:
      enqueueBatch ??
      (_) async => const EnqueuedDownloadsResult(queuedCount: 1),
);

Future<TrackingPreparedBatch> _unexpectedBatchPreparation(
  TrackedAnime tracked,
  AnilistAnime anime,
  AppSettings settings,
  int startEpisode,
  int endEpisode,
  List<int> episodes,
) => throw StateError('Batch preparation should not be reached.');

TrackedAnime _tracked({int id = 1, String? lastError}) => TrackedAnime(
  anilistId: id,
  animeSnapshot: _anime(id: id, episode: 2, episodes: 12),
  downloadFolder: 'D:/Anime/Test',
  resolution: Resolution.res1080p,
  language: Language.japanese,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  lastError: lastError,
);

AnilistAnime _anime({
  int id = 1,
  int? episode,
  int? episodes,
  AnilistAiringStatus? status = AnilistAiringStatus.releasing,
}) => AnilistAnime(
  id: id,
  title: AnilistTitle(romaji: 'Test $id'),
  episodes: episodes,
  episode: episode,
  status: status,
  genres: const [],
);

PreparedHttpDownloadJob _job() => const PreparedHttpDownloadJob(
  source: SourceId('example/other'),
  animeTitle: 'Test 1',
  displayTitle: 'Test 1 - 02.mkv',
  destinationDirectory: 'D:/Anime/Test',
  totalBytes: 10,
  resolvedUrl: 'https://example.com/2',
  fileName: 'Test 1 - 02.mkv',
  episodeNumber: 2,
);

class _RecordingExtensions extends Fake implements ExtensionHost {
  final ResolvedSourceMatches matches;
  int? resolvedAnimeId;
  SourcePreferences? resolvedPreferences;
  DownloadRequest? plannedRequest;

  _RecordingExtensions({
    this.matches = const ResolvedSourceMatches({
      SourceId('example/episodes'): SourceMatchState.failed('No match'),
      SourceId('example/torrents'): SourceMatchState.matched(true),
    }),
  });

  @override
  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  ) async {
    resolvedAnimeId = anime.id;
    resolvedPreferences = preferences;
    return matches;
  }

  @override
  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? match,
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    plannedRequest = request;
    return PreparedDownloadBatch(jobs: [_job()]);
  }
}
