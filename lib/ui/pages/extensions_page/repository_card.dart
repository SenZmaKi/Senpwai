import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/confirm_dialog.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/ui/pages/extensions_page/extension_settings_dialog.dart';
import 'package:senpwai/ui/pages/extensions_page/extension_tile.dart';
import 'package:senpwai/ui/pages/extensions_page/install_all_toast.dart';
import 'package:senpwai/ui/pages/extensions_page/repository_kind.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// A repository and the extensions its index lists.
class RepositoryCard extends ConsumerWidget {
  final ExtensionRepository repository;

  const RepositoryCard({super.key, required this.repository});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ExtensionsNotifier.provider);
    final index = state.indexes[repository.key];
    final notifier = ref.read(ExtensionsNotifier.provider.notifier);
    final installable = notifier.installable(repository).length;
    final busy = state.busy.contains(repository.key);
    final theme = Theme.of(context);
    return SettingsGroupCard(
      title: index?.value?.name ?? repository.label,
      description: repository.label,
      headerTrailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (installable > 1)
            TextButton.icon(
              onPressed: busy
                  ? null
                  : () => unawaited(_installAll(context, ref)),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text('Install all ($installable)'),
            ),
          RepositoryKindIcon(repository: repository),
          IconButton(
            tooltip: 'Remove repository',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: busy ? null : () => _remove(context, ref),
          ),
        ],
      ),
      children: [
        switch (index) {
          null => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          AsyncError(:final error) => ListTile(
            leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
            title: const Text('Could not load this repository'),
            subtitle: Text('$error'),
            trailing: TextButton(
              onPressed: () => unawaited(
                ref.read(ExtensionsNotifier.provider.notifier).refresh(),
              ),
              child: const Text('Retry'),
            ),
          ),
          AsyncValue(:final value?) when value.extensions.isEmpty =>
            const ListTile(title: Text('This repository lists no extensions')),
          AsyncValue(:final value?) => Column(
            children: [
              for (final entry in value.extensions)
                _entryTile(context, ref, state, entry, busy),
            ],
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }

  Widget _entryTile(
    BuildContext context,
    WidgetRef ref,
    ExtensionsState state,
    RepositoryExtension entry,
    bool repositoryBusy,
  ) {
    final installed = state.installedById(entry.id);
    final fromHere = installed?.record?.repositoryKey == repository.key;
    final (action, status, reason) = switch (installed) {
      _ when !entry.isCompatible => (
        ExtensionAction.unavailable,
        null,
        'Needs a newer Senpwai',
      ),
      null => (ExtensionAction.install, null, null),
      _ when !fromHere => (
        ExtensionAction.unavailable,
        null,
        'Installed from elsewhere',
      ),
      _ when installed.version != entry.version => (
        ExtensionAction.update,
        'v${installed.version} installed',
        null,
      ),
      _ => (ExtensionAction.uninstall, 'Installed', null),
    };
    return ExtensionTile(
      name: entry.name,
      version: entry.version,
      iconPath: fromHere ? installed?.iconPath : null,
      status: status,
      // Install all only reloads the installed list once it's done, so
      // entries it has already installed would otherwise offer Install again.
      busy:
          state.busy.contains(entry.id) ||
          (repositoryBusy && action == ExtensionAction.install),
      action: action,
      unavailableReason: reason,
      onAction: () => unawaited(
        action == ExtensionAction.uninstall
            ? _uninstall(context, ref, entry)
            : _run(
                context,
                action == ExtensionAction.update ? 'Update' : 'Install',
                () => ref
                    .read(ExtensionsNotifier.provider.notifier)
                    .install(repository, entry),
              ),
      ),
      onUninstall: () => unawaited(_uninstall(context, ref, entry)),
      onSettings: fromHere && installed!.settings.isNotEmpty
          ? () => unawaited(showExtensionSettingsDialog(context, installed))
          : null,
    );
  }

  Future<void> _uninstall(
    BuildContext context,
    WidgetRef ref,
    RepositoryExtension entry,
  ) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Uninstall ${entry.name}?',
      message: 'Its sources stop working until it is installed again.',
      confirmLabel: 'Uninstall',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await _run(
      context,
      'Uninstall',
      () => ref.read(ExtensionsNotifier.provider.notifier).uninstall(entry.id),
    );
  }

  Future<void> _installAll(BuildContext context, WidgetRef ref) async {
    final result = await ref
        .read(ExtensionsNotifier.provider.notifier)
        .installAll(repository);
    if (context.mounted) showInstallAllToast(context, repository, result);
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove ${repository.label}?',
      message: 'Extensions installed from it are uninstalled too.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await _run(
      context,
      'Removing the repository',
      () => ref
          .read(ExtensionsNotifier.provider.notifier)
          .removeRepository(repository),
    );
  }

  Future<void> _run(
    BuildContext context,
    String what,
    Future<void> Function() operation,
  ) async {
    try {
      await operation();
    } catch (error) {
      if (context.mounted) {
        AppToast.showError(
          context,
          title: '$what failed',
          description: '$error',
        );
      }
    }
  }
}
