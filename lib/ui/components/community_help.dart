import 'dart:async';

import 'package:flutter/material.dart';
import 'package:senpwai/ui/shared/community_links.dart';

enum _Community {
  discord(
    label: 'Discord',
    url: discordInviteUrl,
    icon: 'assets/images/link_icons/discord.png',
    color: Color(0xFF5865F2),
  ),
  reddit(
    label: 'r/Senpwai',
    url: subredditUrl,
    icon: 'assets/images/link_icons/reddit.png',
    color: Color(0xFFFF4500),
  );

  const _Community({
    required this.label,
    required this.url,
    required this.icon,
    required this.color,
  });

  final String label;
  final String url;
  final String icon;
  final Color color;
}

/// Points people at the Discord server and subreddit for general help.
class CommunityHelpCallout extends StatelessWidget {
  const CommunityHelpCallout({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Have questions?',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Ask the community on the Senpwai Discord or subreddit.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: muted,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 10),
            const Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _CommunityButton(_Community.discord),
                _CommunityButton(_Community.reddit),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CommunityButton extends StatelessWidget {
  final _Community community;

  const _CommunityButton(this.community);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(10);
    return Tooltip(
      message: community.url,
      child: Material(
        color: community.color.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: community.color.withValues(alpha: 0.4)),
        ),
        child: InkWell(
          borderRadius: radius,
          mouseCursor: SystemMouseCursors.click,
          onTap: () => unawaited(openExternalUrl(community.url)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  community.icon,
                  width: 18,
                  height: 18,
                  excludeFromSemantics: true,
                ),
                const SizedBox(width: 8),
                Text(
                  community.label,
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.open_in_new_rounded,
                  size: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A full-width footer row linking to the community for help, for cards where
/// [CommunityHelpCallout] would be too heavy.
class CommunityHelpLink extends StatelessWidget {
  const CommunityHelpLink({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, right: 2),
            child: Text(
              'Stuck? Ask the community on',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const _InlineCommunityLink(_Community.discord),
          const _InlineCommunityLink(_Community.reddit),
        ],
      ),
    );
  }
}

class _InlineCommunityLink extends StatelessWidget {
  final _Community community;

  const _InlineCommunityLink(this.community);

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: community.url,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        mouseCursor: SystemMouseCursors.click,
        onTap: () => unawaited(openExternalUrl(community.url)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                community.icon,
                width: 16,
                height: 16,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 6),
              Text(
                community.label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Color.lerp(community.color, Colors.white, 0.25),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
