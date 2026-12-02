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
    if (await TrackingCoordinator.runInUi(timeout: _uiRunTimeout)) return true;
    final claim = await TrackingCoordinator.claimHeadless();
    if (claim == null) return true;
    // A UI that started before the claim existed did not wait for it; it
    // registers before looking, so checking again after claiming closes the
    // gap.
    if (await TrackingCoordinator.isUiAlive()) {
      claim.release();
      await TrackingCoordinator.runInUi(timeout: _uiRunTimeout);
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
  // WorkManager tears the engine down once the task returns, so every
  // notification must be shown before then.
  final notifications = <Future<void>>[];
  final events = service.stateStream
      .map((state) => state.latestEvent)
      .distinct()
      .listen((event) {
        if (event == null) return;
        notifications.add(
          showTrackingNotification(event).catchError(
            (Object error) => _log.warningWithMetadata(
              'Failed to show tracking notification',
              metadata: {'event': event.kind.name, 'error': '$error'},
            ),
          ),
        );
      });
  try {
    await service.checkNow();
  } finally {
    await events.cancel();
    await service.dispose();
    await Future.wait(notifications);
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
