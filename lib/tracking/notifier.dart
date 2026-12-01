import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/background_downloads_permission.dart';
import 'package:senpwai/downloads/manager.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/app_lifecycle.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/tracking/android_work_scheduler.dart';
import 'package:senpwai/tracking/coordinator.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/repository.dart';
import 'package:senpwai/tracking/scheduler.dart';
import 'package:senpwai/tracking/service.dart';
import 'package:senpwai/tracking/tracker.dart';

final _log = Logger('senpwai.tracking.notifier');

/// How long the UI waits for a background check to finish before running its
/// own.
const _headlessWait = Duration(minutes: 10);

/// Exposes [TrackingService] to the UI and serves background runs that hand
/// their check to it.
class TrackingNotifier extends Notifier<TrackingState> {
  static final provider = NotifierProvider<TrackingNotifier, TrackingState>(
    TrackingNotifier.new,
  );

  final AnimeTracker? _tracker;

  final TrackingRepository? repository;

  late TrackingService _service;

  /// A check found episodes it could not queue from the background.
  bool _hasDeferred = false;

  TrackingNotifier({this._tracker, this.repository});

  @override
  TrackingState build() {
    final service = TrackingService(
      readSettings: () => ref.read(AppSettingsNotifier.provider),
      downloads: _ManagerTrackingDownloads(ref),
      repository: repository ?? AppPersistence.trackingRepository,
      trackedAnime: AppPersistence.trackedAnime,
      tracker: _tracker,
    );
    _service = service;
    final subscription = service.stateStream.listen((next) {
      final event = next.latestEvent;
      if (event != state.latestEvent &&
          event?.kind == TrackingEventKind.deferred) {
        _hasDeferred = true;
      }
      state = next;
    });
    final port = TrackingCoordinator.serveUi(
      run: () {
        _log.info('Running tracker check for a background job');
        return checkNow();
      },
      changed: service.reload,
    );
    ref.onDispose(() {
      unawaited(subscription.cancel());
      TrackingCoordinator.close(TrackingCoordinator.uiPortName, port);
      unawaited(service.dispose());
    });
    return service.current;
  }

  bool isTracked(int anilistId) => state.isTracked(anilistId);

  Future<void> trackAnime({
    required AnilistAnimeBase anime,
    required SourceId? preferredSource,
    required bool sourceSelectedByUser,
    required Resolution resolution,
    required Language language,
    bool? skipFillers,
    required String downloadFolder,
  }) async {
    final firstTracked = state.trackedAnime.isEmpty;
    await _service.trackAnime(
      anime: anime,
      preferredSource: preferredSource,
      sourceSelectedByUser: sourceSelectedByUser,
      resolution: resolution,
      language: language,
      skipFillers: skipFillers,
      downloadFolder: downloadFolder,
    );
    // Ask once, when tracking starts, so background checks can download.
    if (firstTracked &&
        ref.read(AppSettingsNotifier.provider).anilist.backgroundDownloads) {
      await BackgroundDownloadsPermission.request();
    }
  }

  Future<void> updatePreferences(
    int anilistId, {
    Resolution? resolution,
    Language? language,
    bool? skipFillers,
  }) => _service.updatePreferences(
    anilistId,
    resolution: resolution,
    language: language,
    skipFillers: skipFillers,
  );

  Future<SourceMatchState<Object>> checkSource(
    int anilistId,
    SourceId source,
  ) async {
    final tracked = state.trackedById(anilistId);
    if (tracked == null) return const SourceMatchState.failed('Item removed');
    return ExtensionHost.instance.resolveSource(
      tracked.animeSnapshot,
      source,
      ref.read(AppSettingsNotifier.provider).sources,
    );
  }

  Future<void> updateSource(int anilistId, SourceId? source) =>
      _service.updateSource(anilistId, source);

  Future<void> updateDownloadFolder({
    required String animeTitle,
    required String folder,
  }) => _service.updateDownloadFolder(animeTitle: animeTitle, folder: folder);

  Future<void> untrackAnime(int anilistId) => _service.untrackAnime(anilistId);

  Future<void> reorder(int oldIndex, int newIndex) =>
      _service.reorder(oldIndex, newIndex);

  Future<void> handleDownloadState(DownloadManagerState downloadState) =>
      _service.handleDownloadState(downloadState);

  /// Runs a check here, after any background check finishes so the two
  /// never overlap.
  Future<void> checkNow() async {
    _hasDeferred = false;
    if (await TrackingCoordinator.awaitHeadless(timeout: _headlessWait)) {
      await _service.reload();
    }
    await _service.checkNow();
  }

  /// Queues what a background check could only announce, now that the app is
  /// in the foreground and may start the download service.
  Future<void> checkDeferred() async {
    if (_hasDeferred) await checkNow();
  }
}

class _ManagerTrackingDownloads implements TrackingDownloads {
  final Ref _ref;

  const _ManagerTrackingDownloads(this._ref);

  @override
  Future<DownloadManagerState> snapshot() async =>
      _ref.read(DownloadManagerNotifier.provider);

  @override
  Future<EnqueuedDownloadsResult> enqueueBatch(PreparedDownloadBatch batch) =>
      _ref.read(DownloadManagerNotifier.provider.notifier).enqueueBatch(batch);
}

/// Picks the platform's [TrackingScheduler] and keeps it in step with the
/// interval setting. Also checks once at startup, which is when episodes a
/// background check could only announce get queued.
class TrackingSchedulerNotifier extends Notifier<void> {
  static final provider = NotifierProvider<TrackingSchedulerNotifier, void>(
    TrackingSchedulerNotifier.new,
  );

  @override
  void build() {
    final TrackingScheduler scheduler = Platform.isAndroid
        ? WorkManagerTrackingScheduler()
        : TimerTrackingScheduler(
            () => ref.read(TrackingNotifier.provider.notifier).checkNow(),
          );
    final intervalProvider = AppSettingsNotifier.provider.select(
      (settings) => settings.anilist.trackerCheckIntervalHours,
    );
    final intervalHours = ref.read(intervalProvider);
    _configure(scheduler, intervalHours);
    ref.listen(intervalProvider, (_, hours) => _configure(scheduler, hours));
    if (intervalHours > 0) {
      Future.microtask(() {
        unawaited(ref.read(TrackingNotifier.provider.notifier).checkNow());
      });
    }
    ref.listen(AppLifecycleNotifier.provider, (_, lifecycle) {
      if (lifecycle != AppLifecycleState.resumed) return;
      unawaited(ref.read(TrackingNotifier.provider.notifier).checkDeferred());
    });
    ref.onDispose(() => unawaited(scheduler.dispose()));
  }

  void _configure(TrackingScheduler scheduler, int intervalHours) {
    unawaited(
      scheduler
          .configure(intervalHours)
          .catchError(
            (Object error, StackTrace stackTrace) => _log.warningWithMetadata(
              'Failed to schedule tracker checks',
              metadata: {
                'intervalHours': intervalHours,
                'error': '$error',
                'stackTrace': '$stackTrace',
              },
            ),
          ),
    );
  }
}
