import 'dart:async';

import 'package:flutter/material.dart';
import 'package:senpwai/downloads/background_downloads_permission.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/ui/pages/settings_page/settings_controls.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// Lets tracked episodes download while Senpwai is closed. The setting is the
/// user's choice; Android also needs the battery optimization exemption, which
/// turning it on asks for when missing.
class BackgroundDownloadsTile extends StatefulWidget {
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final bool enabled;
  final String? searchQuery;

  const BackgroundDownloadsTile({
    super.key,
    required this.settings,
    required this.notifier,
    required this.enabled,
    this.searchQuery,
  });

  static const searchTerms = ['Download in background', 'Battery optimization'];

  @override
  State<BackgroundDownloadsTile> createState() =>
      _BackgroundDownloadsTileState();
}

class _BackgroundDownloadsTileState extends State<BackgroundDownloadsTile> {
  bool _permitted = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The user may revoke the exemption in system settings and come back.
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
      BackgroundDownloadsPermission.isAllowed().then((permitted) {
        if (mounted && permitted != _permitted) {
          setState(() => _permitted = permitted);
        }
      }),
    );
  }

  Future<void> _setOn(bool on) async {
    if (on) {
      final permitted = await BackgroundDownloadsPermission.request();
      if (mounted) setState(() => _permitted = permitted);
      if (!permitted) return;
    }
    await widget.notifier.setBackgroundDownloads(on);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.settings.anilist.backgroundDownloads && _permitted;
    return SettingsTile(
      icon: Icons.battery_saver_rounded,
      title: 'Download in background',
      subtitle: on
          ? 'New episodes download even when Senpwai is closed'
          : 'Closed app only notifies; episodes download when you open it',
      keywords: BackgroundDownloadsTile.searchTerms.join(' '),
      enabled: widget.enabled,
      searchQuery: widget.searchQuery,
      trailing: AsyncSwitch(
        value: on,
        onChanged: widget.enabled ? _setOn : null,
      ),
    );
  }
}
