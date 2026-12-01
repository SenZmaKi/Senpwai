import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:senpwai/downloads/background_downloads_permission.dart';
import 'package:senpwai/ui/pages/settings_page/settings_controls.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// Lets tracked episodes download while Senpwai is closed. Android only grants
/// it through the battery optimization exemption, so turning it off goes to
/// the system settings.
class BackgroundDownloadsTile extends StatefulWidget {
  final bool enabled;
  final String? searchQuery;

  const BackgroundDownloadsTile({
    super.key,
    required this.enabled,
    this.searchQuery,
  });

  static const searchTerms = ['Download in background', 'Battery optimization'];

  @override
  State<BackgroundDownloadsTile> createState() =>
      _BackgroundDownloadsTileState();
}

class _BackgroundDownloadsTileState extends State<BackgroundDownloadsTile> {
  bool _allowed = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The user may change it in system settings and come back.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    unawaited(
      BackgroundDownloadsPermission.isAllowed().then((allowed) {
        if (mounted && allowed != _allowed) setState(() => _allowed = allowed);
      }),
    );
  }

  Future<void> _setAllowed(bool allowed) async {
    if (allowed) {
      final granted = await BackgroundDownloadsPermission.request();
      if (mounted) setState(() => _allowed = granted);
      return;
    }
    await FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();
  }

  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      icon: Icons.battery_saver_rounded,
      title: 'Download in background',
      subtitle: _allowed
          ? 'New episodes download even when Senpwai is closed'
          : 'Closed app only notifies; episodes download when you open it',
      keywords: BackgroundDownloadsTile.searchTerms.join(' '),
      enabled: widget.enabled,
      searchQuery: widget.searchQuery,
      trailing: AsyncSwitch(
        value: _allowed,
        onChanged: widget.enabled ? _setAllowed : null,
      ),
    );
  }
}
