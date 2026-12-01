import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/ui/components/source_icon.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/downloads/background_downloads_permission.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/notifier.dart';
import 'package:senpwai/ui/pages/settings_page/about_settings_section.dart';
import 'package:senpwai/ui/pages/settings_page/appearance_settings.dart';
import 'package:senpwai/ui/pages/settings_page/content_download_settings.dart';
import 'package:senpwai/ui/pages/settings_page/cache_settings_section.dart';
import 'package:senpwai/ui/pages/settings_page/settings_search.dart';
import 'package:senpwai/ui/pages/settings_page/source_settings_section.dart';
import 'package:senpwai/ui/pages/settings_page/storage_settings_section.dart';
import 'package:senpwai/ui/pages/settings_page/torrent_settings_section.dart';
import 'package:senpwai/ui/pages/settings_page/background_downloads_tile.dart';
import 'package:senpwai/ui/pages/settings_page/tracking_settings_section.dart';
import 'package:senpwai/ui/shared/theme/theme.dart';
import 'package:senpwai/ui/shared/window_manager.dart';

class SettingsSearchResults extends ConsumerWidget {
  final String query;
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final VoidCallback onClear;

  const SettingsSearchResults({
    super.key,
    required this.query,
    required this.settings,
    required this.notifier,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tracking = ref.watch(TrackingNotifier.provider);
    final hasResults = _hasSearchResults(settings, tracking);

    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Search Results for "$query"',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: TextButton.icon(
                  onPressed: onClear,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Clear search'),
                ),
              ),
            ],
          ),
        ),
        if (hasResults) ...[
          AppearanceSettings(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          ContentDownloadSettings(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          TorrentSettingsSection(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          SourceSettingsSection(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          TrackingSettingsSection(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          CacheSettingsSection(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          StorageSettingsSection(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
          AboutSettingsSection(
            settings: settings,
            notifier: notifier,
            searchQuery: query,
          ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 56),
            child: Column(
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 40,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
                ),
                const SizedBox(height: 12),
                Text(
                  'No settings found',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Try a different name or keyword.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  bool _hasSearchResults(AppSettings settings, TrackingState tracking) {
    final torrent = settings.torrent;
    final notifications = settings.notifications;
    return settingsSearchMatches(query, [
      'Theme Style customize brightness mode active color theme',
      'Brightness light dark system Color Palette',
      for (final preset in SenpwaiThemePreset.values) preset.label,
      'Typography custom Google Fonts headers body text Display Font Body Font',
      settings.appearance.displayFontFamily,
      settings.appearance.bodyFontFamily,
      'Card Layout anime card style Home Search poster landscape table grid list',
      'Hide anime ratings scores stars cards banners details',
      'Browsing Content visibility card density motion Hide synopses by default plot summaries cards details until revealed Show genres genre tags banners Show native title secondary Pause banner rotation home still swipe arrows Compact cards Home Search Reduce motion animations system',
      if (supportsWindowCustomization)
        'Window Launch at startup Always on top Minimize to tray Open maximized Open in full screen',
      'Media Preferences default resolution audio language title display',
      'Title Language preferred title display automatic fallbacks',
      'Default Resolution initial resolution selected anime pages',
      'Default Audio initial audio language selected anime pages',
      'Allow Audio Fallback use another audio language skip episodes',
      'Allow Quality Fallback use another resolution skip episodes',
      'Skip Filler Episodes automatically exclude filler from downloads',
      'Adult Content show adult entries AniList results',
      'Storage Network Limit manage download destination folders speed limit',
      'Anime Library Folders add remove reorder',
      ...settings.downloads.effectiveRootDirectories,
      'HTTP Download Limit ${settings.downloads.maxDownloadBytesPerSecond}',
      'Active HTTP Downloads maximum parallel downloads ${settings.downloads.maxActiveDownloads}',
      'Connections per Download multipart HTTP splitting automatic manual ${settings.downloads.connectionsPerDownload}',
      'Bandwidth Queue Limits upload download speeds maximum parallel downloads',
      'Torrent Download Limit ${torrent.maxDownloadBytesPerSecond}',
      'Torrent Upload Limit ${torrent.maxUploadBytesPerSecond}',
      'Active Torrent Downloads episodes at once ${torrent.maxActiveDownloads}',
      'Active Seeds maximum active seeding torrents ${torrent.maxActiveSeeds}',
      'Seeding Rules ratio duration criteria before seeding stops',
      'Seed Ratio upload before stopping ${torrent.seedRatioLimit}',
      'Seed Time minimum seeding time ${torrent.seedTimeLimitMinutes}',
      'Network Discovery ports peer connection limits discovery protocols',
      'Torrent Port incoming peer listener ${torrent.torrentPort}',
      'Maximum Connections peer connection cap ${torrent.maxConnections}',
      'DHT Distributed Hash Table decentralized peer discovery',
      'Local Peer Discovery LSD local network',
      'UPnP Port Mapping routers automatically',
      'NAT-PMP Port Mapping',
      'Encryption Privacy peer encryption client identification',
      'Peer Encryption ${torrent.encryptionMode.label}',
      'Anonymous Mode hide client identifying extension data',
      'Advanced Protocol Proxy TCP uTP transport preferences configuration',
      'Incoming TCP Incoming uTP Outgoing TCP Outgoing uTP',
      'Proxy Host Port Username Password ${torrent.proxyMode.label}',
      'Bind torrents to VPN VPN Interface adapter kill switch ${torrent.vpnInterface}',
      'Extensions repositories install update uninstall github url',
      'Source Priority Activation drag reorder source toggle enabled disabled',
      for (final source in AppPersistence.sources.sources) source.name,
      'Browser Transport Timeout memory inactivity ${settings.sources.browserTransportIdleTimeoutMinutes} minutes',
      'Torrent Search Filtering default filters sorting torrent searches',
      'Exact Episode Only Same Season Only Manual Sort Order Minimum Seeders',
      'Skip Torrent Review When Ready no episode reconciliation needed',
      'Skip Unavailable Torrent Episodes missing reconciliation default',
      settings.sources.torrentDefaultFilters.sort.label,
      'AniList Account profile username log in log out connected',
      'Tracked Anime Auto-Downloader monitors releases downloads new episodes',
      'Check interval Check now No tracked anime',
      if (BackgroundDownloadsPermission.applies)
        ...BackgroundDownloadsTile.searchTerms,
      for (final tracked in tracking.trackedAnime) ...[
        tracked.animeSnapshot.title.display,
        tracked.downloadFolder,
        tracked.resolution.toString(),
        tracked.language.toString(),
        if (tracked.preferredSource != null) tracked.preferredSource!.label,
        if (tracked.lastError != null) tracked.lastError!,
      ],
      'Notifications app status updates download completion alerts Windows progress notification',
      'System Notifications ${notifications.enabled ? 'enabled' : 'disabled'}',
      'Download Notification Style ${notifications.downloadStyle.label}',
      'Cache freshness storage limits disk usage ttl duration maximum stale',
      'Image Cache Limit Live Search Results Catalogue Data Reference Data',
      'Clear Image Cache Clear HTTP Cache Clear All Caches',
      'Browser Sessions cookies protected site data Clear Browser Sessions',
      'About Senpwai Version 1.0.0 updates releases check for updates social links website official homepage downloads discord github reddit sponsors support open source licenses bug report feature request',
    ]);
  }
}
