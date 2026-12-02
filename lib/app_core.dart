import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/downloads/android_download_service.dart';
import 'package:senpwai/downloads/manager.dart';
import 'package:senpwai/notifications/app_notification_service.dart';
import 'package:senpwai/shared/android_engine.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/tracking/notifications.dart';
import 'package:senpwai/tracking/notifier.dart';

final _log = Logger('senpwai.app_core');

/// Everything that runs without a UI: downloads, tracking and their
/// notifications. `main()` starts it before any UI, because on Android the
/// engine also starts with no Activity, for a scheduled tracker check or a
/// download service restart.
class AppCore extends Notifier<void> {
  static final provider = NotifierProvider<AppCore, void>(AppCore.new);

  Future<void> _notifications = Future.value();

  @override
  void build() {
    ref.listen(DownloadManagerNotifier.provider, (_, downloadState) {
      unawaited(
        ref
            .read(TrackingNotifier.provider.notifier)
            .handleDownloadState(downloadState),
      );
    });
    ref.listen(
      TrackingNotifier.provider.select((tracking) => tracking.latestEvent),
      (_, event) {
        if (event == null) return;
        _notifications = _notifications
            .then((_) => showTrackingNotification(event))
            .catchError((Object error) {
              _log.warningWithMetadata(
                'Failed to show tracking notification',
                metadata: {'event': event.kind.name, 'error': '$error'},
              );
            });
      },
    );
    ref.listen(TrackingSchedulerNotifier.provider, (_, _) {});
    if (Platform.isAndroid) {
      ref.listen(AndroidDownloadService.provider, (_, _) {});
    }
  }

  /// A check WorkManager scheduled. Returns once its notifications are
  /// shown, since Android may freeze the process when the job ends.
  Future<void> runScheduledCheck() async {
    await ref.read(TrackingNotifier.provider.notifier).checkNow();
    await _notifications;
  }
}

/// Starts [AppCore] in [container] and, on Android, connects it to the
/// native side, which lets scheduled tracker checks run.
Future<void> startAppCore(ProviderContainer container) async {
  container.read(AppCore.provider);
  if (!Platform.isAndroid) return;
  final engine = AndroidEngine.instance;
  engine.onRunTrackerCheck = container
      .read(AppCore.provider.notifier)
      .runScheduledCheck;
  engine.onOpenDownloads = () =>
      AppNotificationService.instance.emitActionEvent(
        const NotificationActionEvent(
          kind: NotificationActionKind.open,
          targetType: NotificationActionTargetType.batch,
          targetId: null,
        ),
      );
  final serviceRunning = await engine.connect();
  container
      .read(AndroidDownloadService.provider.notifier)
      .connected(serviceRunning: serviceRunning);
}
