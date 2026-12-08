import 'dart:io';
import 'package:senpwai/shared/application_distribution.dart';

import 'package:flutter/foundation.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:senpwai/shared/application_identity.dart';

class LaunchAtStartupManager {
  static LaunchAtStartupManager? _instance;

  bool _configured = false;

  static LaunchAtStartupManager getInstance() {
    _instance ??= LaunchAtStartupManager();
    return _instance!;
  }

  Future<void> init(bool enabled) async {
    if (!supportsLaunchAtStartup) return;
    _configure();
    await setEnabled(enabled);
  }

  Future<void> setEnabled(bool enabled) async {
    if (!supportsLaunchAtStartup) return;
    _configure();
    if (enabled) {
      await launchAtStartup.enable();
    } else {
      await launchAtStartup.disable();
    }
  }

  void _configure() {
    if (_configured) return;
    launchAtStartup.setup(
      appName: ApplicationIdentity.name,
      appPath: Platform.resolvedExecutable,
      packageName: ApplicationIdentity.packageName,
    );
    _configured = true;
  }
}

bool get supportsLaunchAtStartup =>
    !kIsWeb &&
    !ApplicationDistribution.isContainer &&
    (Platform.isLinux || Platform.isMacOS || Platform.isWindows);
