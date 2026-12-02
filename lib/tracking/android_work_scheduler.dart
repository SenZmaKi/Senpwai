import 'package:senpwai/shared/android_engine.dart';
import 'package:senpwai/tracking/scheduler.dart';

/// Schedules checks with Android's WorkManager (`TrackerWorker.kt`) so they
/// run when the app is closed. A job starts the engine if the process is dead
/// and runs the check there, through [AndroidEngine.onRunTrackerCheck].
class WorkManagerTrackingScheduler implements TrackingScheduler {
  @override
  Future<void> configure(int intervalHours) =>
      AndroidEngine.instance.configureTrackerChecks(intervalHours);

  /// The job is meant to outlive the UI, so there is nothing to release.
  @override
  Future<void> dispose() async {}
}
