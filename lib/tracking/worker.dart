import 'dart:async';
import 'dart:ui';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/downloads/android_foreground_runtime.dart';
import 'package:senpwai/downloads/download_service_channel.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/runtime_codec.dart';
import 'package:senpwai/notifications/app_notification_service.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/tracking/coordinator.dart';
import 'package:senpwai/tracking/notifications.dart';
import 'package:senpwai/tracking/service.dart';
import 'package:workmanager/workmanager.dart';

final _log = Logger('senpwai.tracking.worker');

/// WorkManager stops a job after 10 minutes; leave room to report back.
const _uiRunTimeout = Duration(minutes: 9);

/// Background entry point for scheduled tracker checks on Android.
@pragma('vm:entry-point')
void trackingWorkerMain() {
  Workmanager().executeTask((_, _) => runWithLogCapture(_runTrackingWork));
}

Future<bool> _runTrackingWork() async {
  DartPluginRegistrant.ensureInitialized();
  setupLogger();
  try {
    // WorkManager may run the job inside the UI engine; keep its log there.
    if (!AppPersistence.isInitialized) {
      await AppPersistence.initializeCore();
      await configureFileLogging(
        AppPersistence.paths.logsDirectory,
        fileName: 'tracking-worker.log',
      );
    }
    _log.info('Tracker job started');
    if (await TrackingCoordinator.runInUi(timeout: _uiRunTimeout)) {
      _log.info('Tracker job handed its check to the UI');
      return true;
    }
    final claim = await TrackingCoordinator.claimHeadless();
    if (claim == null) {
      _log.info('Tracker job skipped: another background check is running');
      return true;
    }
    try {
      await _checkHeadless();
    } finally {
      claim.release();
    }
    await TrackingCoordinator.notifyUiChanged();
    return true;
  } on Object catch (error, stackTrace) {
    _log.warningWithMetadata(
      'Background tracking check failed',
      metadata: {'error': '$error', 'stackTrace': '$stackTrace'},
    );
    return false;
  } finally {
    await flushAppLogs();
  }
}

Future<void> _checkHeadless() async {
  _log.info('Running tracker check without the UI');
  await AppNotificationService.instance.initialize();
  final service = TrackingService(
    readSettings: () => AppPersistence.settings,
    downloads: const _ServiceTrackingDownloads(),
    repository: AppPersistence.trackingRepository,
    trackedAnime: AppPersistence.trackedAnime,
  );
  final events = service.stateStream
      .map((state) => state.latestEvent)
      .distinct()
      .listen((event) {
        if (event != null) unawaited(showTrackingNotification(event));
      });
  try {
    await service.checkNow();
  } finally {
    await events.cancel();
    await service.dispose();
  }
}

/// Talks to the Android download service directly; the UI's download manager
/// does not exist in this engine.
class _ServiceTrackingDownloads implements TrackingDownloads {
  const _ServiceTrackingDownloads();

  @override
  Future<DownloadManagerState> snapshot() async {
    if (!await FlutterForegroundTask.isRunningService) {
      return await loadSavedDownloadState() ?? const DownloadManagerState();
    }
    final result = await DownloadServiceChannel.request(
      'snapshot',
      const {},
      timeout: const Duration(seconds: 20),
    );
    return DownloadRuntimeCodec.decodeState(result is Map ? result : const {});
  }

  @override
  Future<EnqueuedDownloadsResult> enqueueBatch(
    PreparedDownloadBatch batch,
  ) async {
    if (!AppPersistence.settings.anilist.backgroundDownloads) {
      throw const DownloadServiceStartNotAllowed(
        'Background downloads are turned off',
      );
    }
    await ensureDownloadService();
    final result = await DownloadServiceChannel.request('enqueueBatch', {
      'batch': DownloadRuntimeCodec.encodePreparedBatch(batch),
    });
    return DownloadRuntimeCodec.decodeEnqueuedResult(
      result is Map ? result : const {},
    );
  }
}
