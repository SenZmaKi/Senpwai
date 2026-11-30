import 'dart:async';

import 'package:flutter/material.dart';
import 'package:senpwai/ui/shared/community_links.dart';

const _discordBlurple = Color(0xFF5865F2);

/// Points people at the Discord server to find community extension
/// repositories, since Senpwai itself doesn't list any.
class DiscordCommunityCallout extends StatelessWidget {
  final String title;
  final String message;

  const DiscordCommunityCallout({
    super.key,
    this.title = 'Looking for extensions?',
    this.message =
        'Ask on the Senpwai Discord which community repositories people use.',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(14);
    return Material(
      color: _discordBlurple.withValues(alpha: 0.09),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: _discordBlurple.withValues(alpha: 0.35)),
      ),
      child: InkWell(
        borderRadius: radius,
        mouseCursor: SystemMouseCursors.click,
        onTap: () => unawaited(openExternalUrl(discordInviteUrl)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _discordBlurple.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Image.asset(
                  'assets/images/link_icons/discord.png',
                  width: 22,
                  height: 22,
                  semanticLabel: 'Discord',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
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
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A full-width footer row linking to the Discord server for finding
/// community extensions, for cards where [DiscordCommunityCallout] would be
/// too heavy.
class DiscordCommunityLink extends StatelessWidget {
  const DiscordCommunityLink({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      onTap: () => unawaited(openExternalUrl(discordInviteUrl)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Image.asset(
              'assets/images/link_icons/discord.png',
              width: 18,
              height: 18,
              semanticLabel: 'Discord',
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Need extensions? '),
                    TextSpan(
                      text: 'Ask the community on Discord',
                      style: TextStyle(
                        color: Color.lerp(_discordBlurple, Colors.white, 0.25),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
            Icon(Icons.open_in_new_rounded, size: 16, color: muted),
          ],
        ),
      ),
    );
  }
}
