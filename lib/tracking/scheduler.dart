import 'dart:async';

/// Runs tracker checks on an interval. Each platform picks how: an in-process
/// timer where the app keeps running, the OS job scheduler where it doesn't.
abstract interface class TrackingScheduler {
  /// Schedules checks every [intervalHours]; 0 turns them off.
  Future<void> configure(int intervalHours);

  Future<void> dispose();
}

/// Checks while the process is alive. Enough on desktop, where the tray keeps
/// the app running.
class TimerTrackingScheduler implements TrackingScheduler {
  final Future<void> Function() onTick;
  Timer? _timer;

  TimerTrackingScheduler(this.onTick);

  @override
  Future<void> configure(int intervalHours) async {
    _timer?.cancel();
    if (intervalHours <= 0) return;
    _timer = Timer.periodic(
      Duration(hours: intervalHours),
      (_) => unawaited(onTick()),
    );
  }

  @override
  Future<void> dispose() async => _timer?.cancel();
}
