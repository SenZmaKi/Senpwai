import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/app_core.dart';
import 'package:senpwai/shared/android_engine.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/ui/components/app.dart';
import 'package:senpwai/ui/components/app_bootstrap.dart';
import 'package:senpwai/ui/shared/window_manager.dart';

Future<void> main() => runWithLogCapture(_runApp);

Future<void> _runApp() async {
  await initApp();
  final container = ProviderContainer();
  await startAppCore(container);
  // On Android the engine also starts for background work with no Activity;
  // the UI is built once one shows it.
  final activityAttached = AndroidEngine.instance.activityAttached;
  if (!Platform.isAndroid || activityAttached.value) {
    return _showUi(container);
  }
  void onAttached() {
    if (!activityAttached.value) return;
    activityAttached.removeListener(onAttached);
    _showUi(container);
  }

  activityAttached.addListener(onAttached);
}

void _showUi(ProviderContainer container) {
  runApp(UncontrolledProviderScope(container: container, child: const App()));
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(WindowManager.getInstance().reveal());
  });
}
