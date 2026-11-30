import 'dart:async';

import 'package:flutter/material.dart';
import 'package:senpwai/ui/components/discord_community_callout.dart';
import 'package:senpwai/ui/pages/extensions_page/extensions_page.dart';

/// Shown when someone tries to download before installing any source:
/// explains where sources come from and walks through setting one up.
Future<void> showNoSourcesDialog(BuildContext context) async {
  final setUp = await showDialog<bool>(
    context: context,
    builder: (_) => const _NoSourcesDialog(),
  );
  if (setUp == true && context.mounted) {
    unawaited(ExtensionsPage.open(context));
  }
}

class _NoSourcesDialog extends StatelessWidget {
  const _NoSourcesDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: theme.colorScheme.primary.withValues(alpha: 0.12),
        ),
        child: Icon(
          Icons.extension_off_rounded,
          size: 30,
          color: theme.colorScheme.primary,
        ),
      ),
      title: const Text('You don\'t have any sources yet'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Senpwai doesn\'t come with any sources. They come from '
                'extensions you install, and it only takes a minute.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              const _Step(
                number: 1,
                title: 'Find extensions',
                body:
                    'Extensions are published in repositories, usually on '
                    'GitHub. The community shares theirs on Discord.',
              ),
              const _Step(
                number: 2,
                title: 'Paste the link',
                body:
                    'Open Extensions and paste the repository\'s GitHub '
                    'link. Every extension it lists gets installed.',
              ),
              const _Step(
                number: 3,
                title: 'Download',
                body: 'Their sources show up in the source menu right away.',
                last: true,
              ),
              const SizedBox(height: 16),
              const DiscordCommunityCallout(
                title: 'Ask the community',
                message: 'Join the Discord to find community-made extensions.',
              ),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.end,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.extension_rounded, size: 18),
          label: const Text('Set up extensions'),
        ),
      ],
    );
  }
}

/// A numbered step joined to the next one by a thin rail.
class _Step extends StatelessWidget {
  final int number;
  final String title;
  final String body;
  final bool last;

  const _Step({
    required this.number,
    required this.title,
    required this.body,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: primary,
                ),
                child: Text(
                  '$number',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: primary.withValues(alpha: 0.25),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    body,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
