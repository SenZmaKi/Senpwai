import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/application_distribution.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/ui/components/docker_update_dialog.dart';
import 'package:senpwai/ui/pages/settings_page/settings_controls.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';
import 'package:senpwai/updates/updates.dart';
import 'package:senpwai/ui/shared/community_links.dart';

class AppUpdateSettings extends ConsumerWidget {
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final String? searchQuery;

  const AppUpdateSettings({
    super.key,
    required this.settings,
    required this.notifier,
    this.searchQuery,
  });

  Future<void> _checkForUpdates(BuildContext context, WidgetRef ref) async {
    await ref
        .read(UpdateController.provider.notifier)
        .check(userInitiated: true);
    if (!context.mounted) return;
    final result = ref.read(UpdateController.provider);
    if (result.phase == UpdatePhase.idle) {
      AppToast.showInfo(
        context,
        title: 'Senpwai is up to date',
        description: 'Version ${result.currentVersion} is the latest release.',
      );
    } else if (result.phase == UpdatePhase.failed) {
      AppToast.showError(
        context,
        title: 'Could not check for updates',
        description: result.error ?? 'Try again later.',
      );
    } else if (ApplicationDistribution.isContainer &&
        result.phase == UpdatePhase.available) {
      await showDockerUpdateDialog(context, release: result.release);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(UpdateController.provider);
    final currentVersion = updateState.currentVersion.isEmpty
        ? '—'
        : updateState.currentVersion;
    return SettingsGroupCard(
      title: 'Updates & Releases',
      icon: Icons.system_update_rounded,
      description: 'Version details and update checks',
      searchQuery: searchQuery,
      children: [
        SettingsTile(
          icon: Icons.code_rounded,
          title: 'Current Version',
          subtitle: 'v$currentVersion',
          keywords: 'version build latest release update',
          searchQuery: searchQuery,
        ),
        if (ApplicationDistribution.isContainer)
          SettingsTile(
            icon: Icons.inventory_2_outlined,
            title: 'Update with Docker',
            subtitle: 'Pull the latest image and recreate the container',
            keywords: 'docker container update image upgrade',
            searchQuery: searchQuery,
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => unawaited(
              showDockerUpdateDialog(context, release: updateState.release),
            ),
          ),
        SettingsTile(
          icon: Icons.published_with_changes_rounded,
          title: 'Check for Updates',
          subtitle: updateState.phase == UpdatePhase.checking
              ? 'Checking for updates...'
              : _updateStatusDescription(updateState),
          keywords: 'check updates new version download upgrade github',
          searchQuery: searchQuery,
          trailing: updateState.phase == UpdatePhase.checking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.chevron_right, size: 20),
          onTap: () => unawaited(_checkForUpdates(context, ref)),
        ),
        if (!ApplicationDistribution.isContainer)
          SettingsTile(
            icon: Icons.downloading_rounded,
            title: 'Download updates automatically',
            subtitle:
                'Checks in the background; anime download limits do not apply',
            keywords: 'automatic updates background download app speed limit',
            searchQuery: searchQuery,
            trailing: AsyncSwitch(
              value: settings.updates.automaticallyDownload,
              onChanged: notifier.setAutomaticallyDownloadUpdates,
            ),
          ),
        SettingsTile(
          icon: Icons.notes_rounded,
          title: 'Release Notes',
          subtitle: 'View full release notes & changelog on GitHub',
          keywords: 'release notes changelog github updates',
          searchQuery: searchQuery,
          trailing: const Icon(Icons.open_in_new_rounded, size: 18),
          onTap: () =>
              openExternalUrl('https://github.com/SenZmaKi/Senpwai/releases'),
        ),
      ],
    );
  }

  String _updateStatusDescription(UpdateState state) => switch (state.phase) {
    UpdatePhase.available => '${state.release?.displayVersion} is available',
    UpdatePhase.downloading => 'Downloading ${state.release?.displayVersion}',
    UpdatePhase.verifying => 'Verifying the downloaded update',
    UpdatePhase.preparing => 'Preparing the update for the next launch',
    UpdatePhase.ready => '${state.release?.displayVersion} is ready to install',
    UpdatePhase.installing => 'Installing ${state.release?.displayVersion}',
    UpdatePhase.failed => state.error ?? 'Update check failed',
    _ => 'Check for the latest Senpwai release',
  };
}
