import 'package:senpwai/tracking/scheduler.dart';
import 'package:senpwai/tracking/worker.dart';
import 'package:workmanager/workmanager.dart';

/// Schedules checks with Android's WorkManager so they run after the UI is
/// gone. The job hands the check to the UI when it is alive (see
/// [trackingWorkerMain]).
class WorkManagerTrackingScheduler implements TrackingScheduler {
  static const _uniqueName = 'senpwai.tracking';

  /// Debug builds only. WorkManager ignores forced runs of periodic work that
  /// isn't due, so launching with this route schedules a one-off job instead:
  /// `adb shell am start -n com.senpwai.app/.MainActivity --es route
  /// /debug/tracker-job`. Kill the app before it fires to run it headless.
  static const debugJobRoute = '/debug/tracker-job';
  static const _debugJobDelay = Duration(seconds: 20);

  /// Registers the background entry point. Call once at startup.
  static Future<void> initialize() =>
      Workmanager().initialize(trackingWorkerMain);

  static Future<void> scheduleDebugJob() => Workmanager().registerOneOffTask(
    '$_uniqueName.debug',
    '$_uniqueName.debug',
    initialDelay: _debugJobDelay,
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );

  @override
  Future<void> configure(int intervalHours) async {
    if (intervalHours <= 0) {
      await Workmanager().cancelByUniqueName(_uniqueName);
      return;
    }
    await Workmanager().registerPeriodicTask(
      _uniqueName,
      _uniqueName,
      frequency: Duration(hours: intervalHours),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  }

  /// The job is meant to outlive the UI, so there is nothing to release.
  @override
  Future<void> dispose() async {}
}
