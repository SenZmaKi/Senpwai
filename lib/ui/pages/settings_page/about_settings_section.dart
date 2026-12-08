import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/application_identity.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';
import 'package:senpwai/ui/shared/community_links.dart';
import 'package:senpwai/updates/updates.dart';
import 'package:senpwai/ui/pages/settings_page/app_update_settings.dart';

class AboutSettingsSection extends ConsumerWidget {
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final String? searchQuery;

  const AboutSettingsSection({
    super.key,
    required this.settings,
    required this.notifier,
    this.searchQuery,
  });

  static const _websiteUrl = 'https://senpwai.com';
  static const _githubUrl = 'https://github.com/SenZmaKi/Senpwai';
  static const _githubSponsorsUrl = 'https://github.com/sponsors/SenZmaKi';
  Future<void> _openUrl(String url) => openExternalUrl(url);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sq = searchQuery;
    final theme = Theme.of(context);
    final updateState = ref.watch(UpdateController.provider);
    final currentVersion = updateState.currentVersion.isEmpty
        ? '—'
        : updateState.currentVersion;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeroCard(theme, currentVersion),
        const SizedBox(height: 16),
        AppUpdateSettings(
          settings: settings,
          notifier: notifier,
          searchQuery: sq,
        ),
        SettingsGroupCard(
          title: 'Social Links & Community',
          icon: Icons.groups_rounded,
          description: 'Join the community, report bugs, or suggest features',
          searchQuery: sq,
          children: [
            SettingsTile(
              leadingWidget: Image.asset(
                ApplicationIdentity.iconAsset,
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
              title: 'Senpwai Website',
              subtitle: _websiteUrl,
              keywords: 'website official homepage senpwai downloads',
              searchQuery: sq,
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openUrl(_websiteUrl),
            ),
            SettingsTile(
              leadingWidget: Image.asset(
                'assets/images/link_icons/discord.png',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
              title: 'Discord',
              subtitle: discordInviteUrl,
              keywords: 'discord server chat community support bug report',
              searchQuery: sq,
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openUrl(discordInviteUrl),
            ),
            SettingsTile(
              leadingWidget: Image.asset(
                'assets/images/link_icons/github.png',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
              title: 'GitHub',
              subtitle: _githubUrl,
              keywords: 'github code repo issues source report bug feature',
              searchQuery: sq,
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openUrl(_githubUrl),
            ),
            SettingsTile(
              leadingWidget: Image.asset(
                'assets/images/link_icons/reddit.png',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
              title: 'Reddit',
              subtitle: 'r/Senpwai ($subredditUrl)',
              keywords: 'reddit subreddit community discussion forum',
              searchQuery: sq,
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openUrl(subredditUrl),
            ),
          ],
        ),
        SettingsGroupCard(
          title: 'Support & Sponsorship',
          icon: Icons.volunteer_activism_rounded,
          description: 'Help support ongoing development',
          searchQuery: sq,
          children: [
            SettingsTile(
              leadingWidget: SvgPicture.asset(
                'assets/images/link_icons/github-sponsors.svg',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
              title: 'GitHub Sponsors',
              subtitle: _githubSponsorsUrl,
              keywords: 'sponsor github donate support development',
              searchQuery: sq,
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openUrl(_githubSponsorsUrl),
            ),
            SettingsTile(
              icon: Icons.star_rounded,
              title: 'Star on GitHub',
              subtitle:
                  'Starring the repository helps other weebs discover Senpwai',
              keywords: 'star github repository support open source',
              searchQuery: sq,
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openUrl(_githubUrl),
            ),
          ],
        ),
        SettingsGroupCard(
          title: 'Licenses & Legal',
          icon: Icons.gavel_rounded,
          description: 'Open source disclosures and third-party libraries',
          searchQuery: sq,
          children: [
            SettingsTile(
              icon: Icons.description_outlined,
              title: 'Open Source Licenses',
              subtitle: 'View third-party package licenses and disclosures',
              keywords: 'licenses open source legal copyright packages',
              searchQuery: sq,
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: () {
                showLicensePage(
                  context: context,
                  applicationName: 'Senpwai',
                  applicationVersion: currentVersion,
                );
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildHeroCard(ThemeData theme, String currentVersion) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.12),
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.asset(
              ApplicationIdentity.iconAsset,
              width: 56,
              height: 56,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Senpwai',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'v$currentVersion · Free & Open-Source Anime Downloader',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'A less annoying way to download anime',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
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
