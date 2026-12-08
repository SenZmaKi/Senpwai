import 'dart:io';

/// Container images are replaced by Docker, rather than the AppImage updater.
abstract final class ApplicationDistribution {
  static bool get isContainer =>
      Platform.isLinux && Platform.environment['SENPWAI_CONTAINER'] == '1';
}
