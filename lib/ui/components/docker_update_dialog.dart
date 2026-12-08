import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/updates/models.dart';

Future<void> showDockerUpdateDialog(
  BuildContext context, {
  AppRelease? release,
}) => showDialog<void>(
  context: context,
  builder: (_) => DockerUpdateDialog(release: release),
);

class DockerUpdateDialog extends StatelessWidget {
  final AppRelease? release;

  const DockerUpdateDialog({super.key, this.release});

  static const _commands =
      'docker compose pull senpwai\n'
      'docker compose up -d senpwai';

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: _commands));
    if (!context.mounted) return;
    AppToast.showInfo(context, title: 'Commands copied');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final version = release?.version;
    final variant = Platform.environment['SENPWAI_DOCKER_VARIANT'];
    return AlertDialog(
      icon: const Icon(Icons.inventory_2_outlined),
      title: Text(
        version == null ? 'Update with Docker' : 'Update to v$version',
      ),
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'On the Docker host, run these from the folder with your '
              'Compose file.',
            ),
            const SizedBox(height: 12),
            _CommandBlock(onCopy: () => _copy(context)),
            const SizedBox(height: 12),
            Text(
              'Senpwai restarts briefly, so pause active transfers first. '
              'Settings and downloads stay in your mounted volumes.',
              style: muted,
            ),
            if (version != null && variant != null) ...[
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  text: 'Pinned a version? Change the image to ',
                  children: [
                    TextSpan(
                      text: 'ghcr.io/senzmaki/senpwai:$version-$variant',
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    const TextSpan(text: ' first.'),
                  ],
                ),
                style: muted,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _CommandBlock extends StatelessWidget {
  final VoidCallback onCopy;

  const _CommandBlock({required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(
          children: [
            const Expanded(
              child: SelectableText(
                DockerUpdateDialog._commands,
                style: TextStyle(fontFamily: 'monospace', height: 1.6),
              ),
            ),
            IconButton(
              tooltip: 'Copy commands',
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: onCopy,
            ),
          ],
        ),
      ),
    );
  }
}
