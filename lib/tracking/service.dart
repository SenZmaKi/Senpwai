import 'dart:async';

import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/repository.dart';
import 'package:senpwai/tracking/tracker.dart';

final _log = Logger('senpwai.tracking.service');

/// The slice of the download runtime the tracker needs, so it can run against
/// the UI's download manager or straight against the Android download service.
abstract interface class TrackingDownloads {
  Future<DownloadManagerState> snapshot();

  Future<EnqueuedDownloadsResult> enqueueBatch(PreparedDownloadBatch batch);
}

/// Owns tracked anime and runs tracker checks. Free of Riverpod so the UI and
/// a background worker run the same logic.
///
/// The tracked anime file is the source of truth: every change re-reads it, so
/// writes from another engine are never clobbered by a stale copy.
class TrackingService {
  final AppSettings Function() readSettings;
  final TrackingDownloads downloads;
  final TrackingRepository repository;
  final AnimeTracker _tracker;

  final _stateController = StreamController<TrackingState>.broadcast(
    sync: true,
  );
  TrackingState _state;
  Future<void> _commitTail = Future.value();
  int _commitRevision = 0;

  TrackingService({
    required this.readSettings,
    required this.downloads,
    required this.repository,
    required List<TrackedAnime> trackedAnime,
    AnimeTracker? tracker,
  }) : _tracker = tracker ?? AnimeTracker(),
       _state = TrackingState(trackedAnime: List.unmodifiable(trackedAnime));

  TrackingState get current => _state;

  Stream<TrackingState> get stateStream => _stateController.stream;

  set _current(TrackingState next) {
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  bool get _trackingEnabled =>
      readSettings().anilist.trackerCheckIntervalHours > 0;

  Future<void> trackAnime({
    required AnilistAnimeBase anime,
    required SourceId? preferredSource,
    required bool sourceSelectedByUser,
    required Resolution resolution,
    required Language language,
    bool? skipFillers,
    required String downloadFolder,
  }) => _commit((current) {
    final now = DateTime.now();
    final existing = current.where((item) => item.anilistId == anime.id);
    final previous = existing.firstOrNull;
    final tracked = TrackedAnime(
      anilistId: anime.id,
      animeSnapshot: animeSnapshotFromBase(anime),
      preferredSource: preferredSource,
      sourceSelectedByUser: sourceSelectedByUser && preferredSource != null,
      resolution: resolution,
      language: language,
      skipFillers:
          skipFillers ??
          previous?.skipFillers ??
          readSettings().downloads.skipFillers,
      downloadFolder: downloadFolder,
      createdAt: previous?.createdAt ?? now,
      updatedAt: now,
      lastCheckedAt: previous?.lastCheckedAt,
      lastError: previous?.lastError,
    );
    return [
      for (final item in current)
        if (item.anilistId == anime.id) tracked else item,
      if (previous == null) tracked,
    ];
  });

  Future<void> updatePreferences(
    int anilistId, {
    Resolution? resolution,
    Language? language,
    bool? skipFillers,
  }) => _commit(
    (current) => [
      for (final item in current)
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
    ],
  );

  Future<void> updateSource(int anilistId, SourceId? source) => _commit(
    (current) => [
      for (final item in current)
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
    ],
  );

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
    final matches = _state.trackedAnime.where(matchesTitle);
    if (matches.every((item) => item.downloadFolder == folder)) return;
    await _commit(
      (current) => [
        for (final item in current)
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

  Future<void> untrackAnime(int anilistId) => _commit(
    (current) => [
      for (final item in current)
        if (item.anilistId != anilistId) item,
    ],
  );

  Future<void> reorder(int oldIndex, int newIndex) => _commit((current) {
    final next = [...current];
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    return next;
  });

  /// Picks up changes another engine wrote to the tracked anime file.
  Future<void> reload() => _commit((current) => current, save: false);

  Future<void> handleDownloadState(DownloadManagerState downloadState) async {
    final completionBatchIds = {
      for (final tracked in _state.trackedAnime)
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
      for (final tracked in _state.trackedAnime)
        if (completedBatchIds.contains(tracked.completionBatchId)) tracked,
    ];
    await _commit(
      (current) => [
        for (final tracked in current)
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
    if (!_trackingEnabled ||
        _state.checkInProgress ||
        _state.trackedAnime.isEmpty) {
      return;
    }
    final startedAt = DateTime.now();
    _current = _state.copyWith(
      checkInProgress: true,
      lastCheckStartedAt: startedAt,
    );
    try {
      await _commitTail;
      final checkedAnime = _state.trackedAnime;
      final checkRevision = _commitRevision;
      final result = await _tracker.check(
        trackedAnime: checkedAnime,
        isCurrent: (checked) {
          final current = _state.trackedById(checked.anilistId);
          return checkRevision == _commitRevision &&
              _trackingEnabled &&
              current != null &&
              current.preferredSource == checked.preferredSource &&
              current.sourceSelectedByUser == checked.sourceSelectedByUser &&
              current.downloadFolder == checked.downloadFolder &&
              current.resolution == checked.resolution &&
              current.language == checked.language &&
              current.skipFillers == checked.skipFillers;
        },
        settings: readSettings(),
        downloadState: await downloads.snapshot(),
        enqueueBatch: downloads.enqueueBatch,
      );
      final discardResult =
          checkRevision != _commitRevision || !_trackingEnabled;
      await _commit(
        (current) => [
          for (final item in current)
            if (discardResult ||
                !checkedAnime.any(
                  (checked) => checked.anilistId == item.anilistId,
                ) ||
                checkedAnime.any(
                  (checked) =>
                      checked.anilistId == item.anilistId &&
                      (checked.resolution != item.resolution ||
                          checked.language != item.language ||
                          checked.downloadFolder != item.downloadFolder ||
                          checked.skipFillers != item.skipFillers ||
                          checked.preferredSource != item.preferredSource ||
                          checked.sourceSelectedByUser !=
                              item.sourceSelectedByUser),
                ))
              item
            else if (result.trackedAnime
                    .where((checked) => checked.anilistId == item.anilistId)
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
      _current = _state.copyWith(
        checkInProgress: false,
        lastCheckCompletedAt: DateTime.now(),
      );
    }
  }

  Future<void> dispose() async {
    await _commitTail;
    await _stateController.close();
  }

  Future<void> _commit(
    List<TrackedAnime> Function(List<TrackedAnime> current) change, {
    bool save = true,
    bool? checkInProgress,
    DateTime? lastCheckStartedAt,
    DateTime? lastCheckCompletedAt,
  }) {
    // Reloads carry no user change, so they don't invalidate a running check.
    if (save) _commitRevision++;
    final operation = _commitTail.then((_) async {
      final latest = await repository.load();
      final next = List<TrackedAnime>.unmodifiable(change(latest));
      if (save) await repository.save(next);
      AppPersistence.trackedAnime = next;
      _current = _state.copyWith(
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
    _current = _state.copyWith(latestEvent: event);
  }
}
