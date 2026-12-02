import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:senpwai/downloads/models.dart';

/// The Android half of the app's single Flutter engine (`SenpwaiEngine.kt`).
///
/// The engine outlives the Activity: it is created by whichever of the
/// Activity, the download service or a tracker job needs it first, and runs
/// until the process dies. This channel reports whether an Activity is
/// showing it and drives the native download service and tracker schedule.
class AndroidEngine {
  AndroidEngine._();

  static final instance = AndroidEngine._();

  static const _channel = MethodChannel('senpwai/engine');

  /// Whether an Activity currently shows the engine.
  final activityAttached = ValueNotifier<bool>(false);

  final _events = StreamController<AndroidEngineEvent>.broadcast(sync: true);

  /// Download service and notification events from the native side.
  Stream<AndroidEngineEvent> get events => _events.stream;

  /// Runs a scheduled tracker check; the native job waits for it.
  Future<void> Function()? onRunTrackerCheck;

  /// Called when the download service's notification is tapped.
  VoidCallback? onOpenDownloads;

  /// Starts listening to the native side. Call once the app can serve
  /// [onRunTrackerCheck]; scheduled jobs wait for this. Returns whether the
  /// download service was already running (a sticky restart after process
  /// death).
  Future<bool> connect() async {
    _channel.setMethodCallHandler(_handle);
    final ready = await _channel.invokeMapMethod<String, Object?>('ready');
    activityAttached.value = ready?['activityAttached'] == true;
    if (ready?['openDownloads'] == true) onOpenDownloads?.call();
    return ready?['downloadServiceRunning'] == true;
  }

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'activityAttached':
        activityAttached.value = call.arguments == true;
      case 'openDownloads':
        onOpenDownloads?.call();
      case 'notificationAction':
        _events.add(AndroidEngineEvent.button(call.arguments as String));
      case 'downloadServiceStopped':
        _events.add(const AndroidEngineEvent.serviceStopped());
      case 'downloadServiceTimeout':
        _events.add(const AndroidEngineEvent.serviceTimedOut());
      case 'runTrackerCheck':
        await onRunTrackerCheck?.call();
    }
    return null;
  }

  /// Throws [DownloadServiceStartNotAllowed] when Android refuses a start
  /// from the background.
  Future<void> startDownloadService() async {
    try {
      await _channel.invokeMethod<void>('startDownloadService');
    } on PlatformException catch (error) {
      if (error.code == 'notAllowed') {
        throw DownloadServiceStartNotAllowed(error.message ?? 'Not allowed.');
      }
      rethrow;
    }
  }

  Future<void> updateDownloadNotification(
    DownloadServiceNotification notification,
  ) => _channel.invokeMethod<void>(
    'updateDownloadNotification',
    notification.toMap(),
  );

  Future<void> stopDownloadService() =>
      _channel.invokeMethod<void>('stopDownloadService');

  Future<void> configureTrackerChecks(int intervalHours) =>
      _channel.invokeMethod<void>('configureTrackerChecks', {
        'intervalHours': intervalHours,
      });

  Future<bool> isIgnoringBatteryOptimizations() async =>
      await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ??
      false;

  /// Shows the system prompt. Returns whether the app is now exempt.
  Future<bool> requestIgnoreBatteryOptimizations() async =>
      await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations') ??
      false;
}

enum AndroidEngineEventKind { button, serviceStopped, serviceTimedOut }

class AndroidEngineEvent {
  final AndroidEngineEventKind kind;

  /// The pressed notification button, for [AndroidEngineEventKind.button].
  final String? buttonId;

  const AndroidEngineEvent.button(String this.buttonId)
    : kind = AndroidEngineEventKind.button;

  const AndroidEngineEvent.serviceStopped()
    : kind = AndroidEngineEventKind.serviceStopped,
      buttonId = null;

  const AndroidEngineEvent.serviceTimedOut()
    : kind = AndroidEngineEventKind.serviceTimedOut,
      buttonId = null;
}

/// What the download service's ongoing notification shows.
class DownloadServiceNotification {
  final String title;
  final String text;

  /// Whether to show a progress bar; indeterminate when [progressPercent] is
  /// null.
  final bool showProgress;
  final int? progressPercent;
  final List<({String id, String text})> buttons;

  const DownloadServiceNotification({
    required this.title,
    required this.text,
    this.showProgress = false,
    this.progressPercent,
    this.buttons = const [],
  });

  Map<String, Object?> toMap() => {
    'title': title,
    'text': text,
    if (showProgress)
      'progress': progressPercent == null
          ? {'indeterminate': true}
          : {'max': 100, 'value': progressPercent},
    'buttons': [
      for (final button in buttons) {'id': button.id, 'text': button.text},
    ],
  };
}
