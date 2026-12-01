import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// Whether Android lets the app start downloads while it is in the background.
/// Exempting the app from battery optimization is what allows it; without
/// that, background tracker checks only notify. Always allowed elsewhere.
abstract final class BackgroundDownloadsPermission {
  static bool get applies => Platform.isAndroid;

  static Future<bool> isAllowed() async =>
      !applies || await FlutterForegroundTask.isIgnoringBatteryOptimizations;

  /// Shows the system prompt. Returns whether downloads are now allowed.
  static Future<bool> request() async {
    if (await isAllowed()) return true;
    return FlutterForegroundTask.requestIgnoreBatteryOptimization();
  }
}
