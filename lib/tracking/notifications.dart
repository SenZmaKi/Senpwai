import 'package:senpwai/notifications/app_notification_service.dart';
import 'package:senpwai/tracking/models.dart';

/// Shows a tracker event as a toast in the app or a system notification
/// outside it.
Future<void> showTrackingNotification(TrackingEvent event) =>
    AppNotificationService.instance.showUserEvent(
      id: event.id.hashCode & 0x7fffffff,
      title: event.title,
      body: event.description,
      level: switch (event.level) {
        TrackingEventLevel.info => UserEventLevel.info,
        TrackingEventLevel.warning => UserEventLevel.warning,
        TrackingEventLevel.error => UserEventLevel.error,
      },
    );
