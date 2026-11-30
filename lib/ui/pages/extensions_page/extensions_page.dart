import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/confirm_dialog.dart';
import 'package:senpwai/ui/components/discord_community_callout.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/ui/pages/extensions_page/add_repository_card.dart';
import 'package:senpwai/ui/pages/extensions_page/repository_card.dart';
import 'package:senpwai/ui/pages/extensions_page/extension_tile.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// Repositories and the extensions installed from them.
class ExtensionsPage extends ConsumerStatefulWidget {
  const ExtensionsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const ExtensionsPage()));

  @override
  ConsumerState<ExtensionsPage> createState() => _ExtensionsPageState();
}

class _ExtensionsPageState extends ConsumerState<ExtensionsPage> {
  @override
  void initState() {
    super.initState();
    unawaited(ref.read(ExtensionsNotifier.provider.notifier).refresh());
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ExtensionsNotifier.provider);
    final local = [
      for (final extension in state.installed)
        if (extension.record == null) extension,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Extensions'),
        actions: [
          if (state.repositories.isNotEmpty)
            IconButton(
              tooltip: 'Check for updates',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => unawaited(
                ref.read(ExtensionsNotifier.provider.notifier).refresh(),
              ),
            ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const _Intro(),
              const SizedBox(height: 16),
              const AddRepositoryCard(),
              const SizedBox(height: 16),
              const DiscordCommunityCallout(),
              for (final repository in state.repositories) ...[
                const SizedBox(height: 16),
                RepositoryCard(repository: repository),
              ],
              if (local.isNotEmpty) ...[
                const SizedBox(height: 16),
                SettingsGroupCard(
                  title: 'Installed Locally',
                  icon: Icons.folder_outlined,
                  description: 'Copied into the extensions folder by hand',
                  children: [
                    for (final extension in local)
                      ExtensionTile(
                        name: extension.name,
                        iconPath: extension.iconPath,
                        version: extension.version,
                        busy: state.busy.contains(extension.id),
                        action: ExtensionAction.uninstall,
                        onAction: () => _uninstall(context, extension),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _uninstall(
    BuildContext context,
    InstalledExtension extension,
  ) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Uninstall ${extension.name}?',
      message: 'Its sources stop working until it is installed again.',
      confirmLabel: 'Uninstall',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    try {
      await ref
          .read(ExtensionsNotifier.provider.notifier)
          .uninstall(extension.id);
    } catch (error) {
      if (context.mounted) {
        AppToast.showError(
          context,
          title: 'Uninstall failed',
          description: '$error',
        );
      }
    }
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.extension_rounded, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Bring your own sources',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Senpwai does not provide, host or link to any content. '
                  'Sources come from extension repositories you choose to '
                  'add, maintained independently of Senpwai. Extensions run '
                  'code from their publisher, so only add repositories you '
                  'trust.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
