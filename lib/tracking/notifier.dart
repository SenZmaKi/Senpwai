import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/manager.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/repository.dart';
import 'package:senpwai/tracking/tracker.dart';

final _log = Logger('senpwai.tracking.notifier');

class TrackingNotifier extends Notifier<TrackingState> {
  static final provider = NotifierProvider<TrackingNotifier, TrackingState>(
    TrackingNotifier.new,
  );

  final AnimeTracker _tracker;

  final TrackingRepository? repository;

  TrackingNotifier({AnimeTracker? tracker, this.repository})
    : _tracker = tracker ?? AnimeTracker();
  Future<void> _commitTail = Future.value();
  int _commitRevision = 0;

  @override
  TrackingState build() => TrackingState(
    trackedAnime: List.unmodifiable(AppPersistence.trackedAnime),
  );

  bool isTracked(int anilistId) => state.isTracked(anilistId);

  Future<void> trackAnime({
    required AnilistAnimeBase anime,
    required AnimeSource? preferredSource,
    required bool sourceSelectedByUser,
    required Resolution resolution,
    required Language language,
    bool? skipFillers,
    required String downloadFolder,
  }) async {
    await _commit(() {
      final now = DateTime.now();
      final existing = state.trackedById(anime.id);
      final tracked = TrackedAnime(
        anilistId: anime.id,
        animeSnapshot: animeSnapshotFromBase(anime),
        preferredSource: preferredSource,
        sourceSelectedByUser: sourceSelectedByUser && preferredSource != null,
        resolution: resolution,
        language: language,
        skipFillers:
            skipFillers ??
            existing?.skipFillers ??
            ref.read(AppSettingsNotifier.provider).downloads.skipFillers,
        downloadFolder: downloadFolder,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        lastCheckedAt: existing?.lastCheckedAt,
        lastError: existing?.lastError,
      );
      final next = [
        for (final item in state.trackedAnime)
          if (item.anilistId == anime.id) tracked else item,
        if (existing == null) tracked,
      ];
      return next;
    });
  }

  Future<void> updatePreferences(
    int anilistId, {
    Resolution? resolution,
    Language? language,
    bool? skipFillers,
  }) async {
    await _commit(() {
      final tracked = state.trackedById(anilistId);
      if (language != null && tracked?.sourceSelectedByUser == true) {
        final error = sourceAudioSelectionError(
          tracked?.preferredSource,
          language,
        );
        if (error != null) throw error;
      }
      return [
        for (final item in state.trackedAnime)
          if (item.anilistId == anilistId)
            item.copyWith(
              resolution: resolution,
              language: language,
              skipFillers: skipFillers,
              updatedAt: DateTime.now(),
              clearLastError: true,
              clearCompletionBatchId: true,
            )
          else
            item,
      ];
    });
  }

  Future<SourceMatchState<Object>> checkSource(
    int anilistId,
    AnimeSource source,
  ) async {
    final tracked = state.trackedById(anilistId);
    if (tracked == null) return const SourceMatchState.failed('Item removed');
    return ExtensionHost.instance.resolveSource(
      tracked.animeSnapshot,
      source,
      ref.read(AppSettingsNotifier.provider).sources,
    );
  }

  Future<void> updateSource(int anilistId, AnimeSource? source) async {
    await _commit(() {
      final tracked = state.trackedById(anilistId);
      if (tracked != null) {
        final error = sourceAudioSelectionError(source, tracked.language);
        if (error != null) throw error;
      }
      return [
        for (final item in state.trackedAnime)
          if (item.anilistId == anilistId)
            item.copyWith(
              preferredSource: source,
              clearPreferredSource: source == null,
              sourceSelectedByUser: source != null,
              updatedAt: DateTime.now(),
              clearLastError: true,
              clearCompletionBatchId: true,
            )
          else
            item,
      ];
    });
  }

  Future<void> updateDownloadFolder({
    required String animeTitle,
    required String folder,
  }) async {
    String titleKey(String title) =>
        title.toLowerCase().replaceAll(RegExp(r'[\s._-]+'), '');
    final selectedTitleKey = titleKey(animeTitle);
    bool matchesTitle(TrackedAnime item) => item.animeSnapshot.title
        .toTitleCandidates()
        .any((title) => titleKey(title) == selectedTitleKey);
    final matches = state.trackedAnime.where(matchesTitle);
    if (matches.every((item) => item.downloadFolder == folder)) return;
    await _commit(
      () => [
        for (final item in state.trackedAnime)
          if (matchesTitle(item))
            item.copyWith(
              downloadFolder: folder,
              updatedAt: DateTime.now(),
              clearCompletionBatchId: true,
            )
          else
            item,
      ],
    );
  }

  Future<void> untrackAnime(int anilistId) async {
    await _commit(
      () => [
        for (final item in state.trackedAnime)
          if (item.anilistId != anilistId) item,
      ],
    );
  }

  Future<void> reorder(int oldIndex, int newIndex) => _commit(() {
    final next = [...state.trackedAnime];
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    return next;
  });

  Future<void> handleDownloadState(DownloadManagerState downloadState) async {
    final completionBatchIds = {
      for (final tracked in state.trackedAnime)
        if (tracked.completionBatchId != null) tracked.completionBatchId!,
    };
    if (completionBatchIds.isEmpty) return;

    final completedBatchIds = <String>{};
    for (final batchId in completionBatchIds) {
      final items = downloadState.items
          .where((item) => item.batchId == batchId)
          .toList();
      if (items.isNotEmpty &&
          items.every((item) => item.status == DownloadQueueStatus.completed)) {
        completedBatchIds.add(batchId);
      }
    }
    if (completedBatchIds.isEmpty) return;

    final removed = [
      for (final tracked in state.trackedAnime)
        if (completedBatchIds.contains(tracked.completionBatchId)) tracked,
    ];
    await _commit(
      () => [
        for (final tracked in state.trackedAnime)
          if (!completedBatchIds.contains(tracked.completionBatchId)) tracked,
      ],
    );
    for (final tracked in removed) {
      _emitEvent(
        TrackingEvent.create(
          kind: TrackingEventKind.finishedTracking,
          level: TrackingEventLevel.info,
          title: 'Finished tracking',
          description:
              '${tracked.animeSnapshot.title.display} completed and was removed from tracked anime.',
        ),
      );
    }
  }

  Future<void> checkNow() async {
    final intervalHours = ref
        .read(AppSettingsNotifier.provider)
        .anilist
        .trackerCheckIntervalHours;
    if (intervalHours == 0 ||
        state.checkInProgress ||
        state.trackedAnime.isEmpty) {
      return;
    }
    final startedAt = DateTime.now();
    state = state.copyWith(
      checkInProgress: true,
      lastCheckStartedAt: startedAt,
    );
    try {
      await _commitTail;
      final checkedAnime = state.trackedAnime;
      final checkRevision = _commitRevision;
      final result = await _tracker.check(
        trackedAnime: checkedAnime,
        isCurrent: (checked) {
          final current = state.trackedById(checked.anilistId);
          return checkRevision == _commitRevision &&
              ref
                      .read(AppSettingsNotifier.provider)
                      .anilist
                      .trackerCheckIntervalHours >
                  0 &&
              current != null &&
              current.preferredSource == checked.preferredSource &&
              current.sourceSelectedByUser == checked.sourceSelectedByUser &&
              current.downloadFolder == checked.downloadFolder &&
              current.resolution == checked.resolution &&
              current.language == checked.language &&
              current.skipFillers == checked.skipFillers;
        },
        settings: ref.read(AppSettingsNotifier.provider),
        downloadState: ref.read(DownloadManagerNotifier.provider),
        enqueueBatch: (batch) => ref
            .read(DownloadManagerNotifier.provider.notifier)
            .enqueueBatch(batch),
      );
      final discardResult =
          checkRevision != _commitRevision ||
          ref
                  .read(AppSettingsNotifier.provider)
                  .anilist
                  .trackerCheckIntervalHours ==
              0;
      await _commit(
        () => [
          for (final current in state.trackedAnime)
            if (discardResult ||
                !checkedAnime.any(
                  (item) => item.anilistId == current.anilistId,
                ) ||
                checkedAnime.any(
                  (item) =>
                      item.anilistId == current.anilistId &&
                      (item.resolution != current.resolution ||
                          item.language != current.language ||
                          item.downloadFolder != current.downloadFolder ||
                          item.preferredSource != current.preferredSource ||
                          item.sourceSelectedByUser !=
                              current.sourceSelectedByUser),
                ))
              current
            else if (result.trackedAnime
                    .where((item) => item.anilistId == current.anilistId)
                    .firstOrNull
                case final checked?)
              checked,
        ],
        checkInProgress: false,
        lastCheckStartedAt: startedAt,
        lastCheckCompletedAt: DateTime.now(),
      );
      if (result.queuedEpisodeCount > 0) {
        _log.infoWithMetadata(
          'Tracker queued new episodes',
          metadata: {
            'checkedCount': result.checkedCount,
            'queuedBatchCount': result.queuedBatchCount,
            'queuedEpisodeCount': result.queuedEpisodeCount,
          },
        );
      }
      if (!discardResult) {
        for (final event in result.events) {
          _emitEvent(event);
        }
      }
    } on Object catch (error, stackTrace) {
      _log.warningWithMetadata(
        'Tracker check failed',
        metadata: {'error': '$error', 'stackTrace': '$stackTrace'},
      );
      state = state.copyWith(
        checkInProgress: false,
        lastCheckCompletedAt: DateTime.now(),
      );
    }
  }

  Future<void> _commit(
    List<TrackedAnime> Function() change, {
    bool? checkInProgress,
    DateTime? lastCheckStartedAt,
    DateTime? lastCheckCompletedAt,
  }) {
    _commitRevision++;
    final operation = _commitTail.then((_) async {
      final next = List<TrackedAnime>.unmodifiable(change());
      await (repository ?? AppPersistence.trackingRepository).save(next);
      AppPersistence.trackedAnime = next;
      state = state.copyWith(
        trackedAnime: next,
        checkInProgress: checkInProgress,
        lastCheckStartedAt: lastCheckStartedAt,
        lastCheckCompletedAt: lastCheckCompletedAt,
      );
    });
    _commitTail = operation.catchError((Object _) {});
    return operation;
  }

  void _emitEvent(TrackingEvent event) {
    state = state.copyWith(latestEvent: event);
  }
}

class TrackingScheduler extends Notifier<int> {
  static final provider = NotifierProvider<TrackingScheduler, int>(
    TrackingScheduler.new,
  );

  Timer? _timer;

  @override
  int build() {
    final intervalHours = ref.read(
      AppSettingsNotifier.provider.select(
        (settings) => settings.anilist.trackerCheckIntervalHours,
      ),
    );
    _schedule(intervalHours);
    ref.listen(
      AppSettingsNotifier.provider.select(
        (settings) => settings.anilist.trackerCheckIntervalHours,
      ),
      (_, hours) => _schedule(hours),
    );
    if (intervalHours > 0) {
      Future.microtask(() {
        unawaited(ref.read(TrackingNotifier.provider.notifier).checkNow());
      });
    }
    ref.onDispose(() {
      _timer?.cancel();
    });
    return 0;
  }

  void _schedule(int intervalHours) {
    _timer?.cancel();
    if (intervalHours <= 0) return;
    _timer = Timer.periodic(Duration(hours: intervalHours), (_) {
      unawaited(ref.read(TrackingNotifier.provider.notifier).checkNow());
      state += 1;
    });
  }
}
