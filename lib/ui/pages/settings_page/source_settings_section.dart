import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/ui/components/browser_transport_info_icon.dart';
import 'package:senpwai/ui/components/source_icon.dart';
import 'package:senpwai/ui/pages/extensions_page/extensions_page.dart';
import 'package:senpwai/ui/pages/settings_page/settings_controls.dart';
import 'package:senpwai/ui/pages/settings_page/source_parallelism_settings.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

class SourceSettingsSection extends ConsumerWidget {
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final String? searchQuery;

  const SourceSettingsSection({
    super.key,
    required this.settings,
    required this.notifier,
    this.searchQuery,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = settings.sources;
    final catalog = ref.watch(
      ExtensionsNotifier.provider.select((state) => state.catalog),
    );
    final sources = [
      for (final id in preferences.ordered(catalog.sources.map((s) => s.id)))
        catalog[id]!,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsGroupCard(
          title: 'Extensions',
          icon: Icons.extension_outlined,
          description:
              'Senpwai has no built-in sources. Add a repository to install '
              'the extensions that provide them.',
          searchQuery: searchQuery,
          searchTerms: const [
            'Extensions repositories install update uninstall sources github',
          ],
          children: [
            SettingsTile(
              icon: Icons.extension_outlined,
              title: 'Manage Extensions',
              subtitle: sources.isEmpty
                  ? 'No sources installed'
                  : '${sources.length} '
                        '${sources.length == 1 ? 'source' : 'sources'} installed',
              keywords: 'extensions repositories install github url',
              searchQuery: searchQuery,
              onTap: () => ExtensionsPage.open(context),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 20),
        SettingsGroupCard(
          title: 'Source Priority & Activation',
          icon: Icons.sort_by_alpha_rounded,
          description: 'Drag to reorder source priority or toggle sources',
          searchQuery: searchQuery,
          searchTerms: [
            for (final source in sources)
              '${source.name} source provider '
                  '${preferences.isEnabled(source.id) ? 'enabled' : 'disabled'}',
          ],
          children: [
            if (sources.isEmpty)
              SettingsTile(
                icon: Icons.extension_off_outlined,
                title: 'No sources installed',
                subtitle: 'Installed sources appear here',
                searchQuery: searchQuery,
              ),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: sources.length,
              onReorderItem: (oldIndex, newIndex) {
                final next = [for (final source in sources) source.id];
                final source = next.removeAt(oldIndex);
                next.insert(newIndex, source);
                unawaited(notifier.setSourcePriority(next));
              },
              itemBuilder: (context, index) {
                final source = sources[index];
                final enabled = preferences.isEnabled(source.id);
                return ReorderableDragStartListener(
                  key: ValueKey(source.id),
                  index: index,
                  child: SettingsTile(
                    leadingWidget: SourceIcon(source: source, size: 20),
                    title: source.name,
                    titleSuffix: source.usesBrowser
                        ? const BrowserTransportInfoIcon()
                        : null,
                    subtitle: [
                      enabled ? 'Enabled · Priority ${index + 1}' : 'Disabled',
                      if (source.isTorrent) 'Torrents',
                    ].join(' · '),
                    searchQuery: searchQuery,
                    trailing: AsyncSwitch(
                      value: enabled,
                      onChanged: (value) =>
                          notifier.setSourceEnabled(source.id, value),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 20),
        SourceParallelismSettings(
          settings: settings,
          notifier: notifier,
          sources: sources,
          searchQuery: searchQuery,
        ),
        const SizedBox(height: 20),
        SettingsGroupCard(
          title: 'Torrent Search & Filtering',
          icon: Icons.filter_alt_outlined,
          description:
              'Default filters and sorting for sources that search torrents',
          searchQuery: searchQuery,
          searchTerms: const [
            'Exact Episode Only prefer results parsed requested episode',
            'Same Season Only filter manual results inferred season',
            'Manual Sort Order',
            'Minimum Seeders required',
            'Skip review when no episode needs reconciliation',
            'Skip unavailable episodes during reconciliation',
          ],
          children: [
            _TorrentDefaultsList(
              settings: settings,
              notifier: notifier,
              searchQuery: searchQuery,
            ),
          ],
        ),
      ],
    );
  }
}

class _TorrentDefaultsList extends StatelessWidget {
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final String? searchQuery;

  const _TorrentDefaultsList({
    required this.settings,
    required this.notifier,
    this.searchQuery,
  });

  @override
  Widget build(BuildContext context) {
    final filters = settings.sources.torrentDefaultFilters;
    return Column(
      children: [
        SettingsTile(
          icon: Icons.playlist_remove_rounded,
          title: 'Skip Review When Ready',
          subtitle:
              'Start torrent downloads directly when no episode needs reconciliation',
          keywords: 'torrent review plan automatic skip reconciliation',
          searchQuery: searchQuery,
          trailing: AsyncSwitch(
            value: settings.sources.skipTorrentReviewWhenUnambiguous,
            onChanged: notifier.setSkipTorrentReviewWhenUnambiguous,
          ),
        ),
        SettingsTile(
          icon: Icons.next_plan_outlined,
          title: 'Skip Unavailable Episodes',
          subtitle:
              'Default unresolved torrent episodes to skipped during reconciliation',
          keywords:
              'torrent unavailable missing episode skip reconciliation default',
          searchQuery: searchQuery,
          trailing: AsyncSwitch(
            value: settings.sources.skipUnavailableTorrentEpisodes,
            onChanged: notifier.setSkipUnavailableTorrentEpisodes,
          ),
        ),
        SettingsTile(
          icon: Icons.filter_alt_outlined,
          title: 'Exact Episode Only',
          subtitle: 'Prefer results parsed as the requested episode',
          keywords: 'torrent episode search filter',
          searchQuery: searchQuery,
          trailing: AsyncSwitch(
            value: filters.exactEpisodeOnly,
            onChanged: (value) => notifier.setTorrentDefaultFilters(
              filters.copyWith(exactEpisodeOnly: value),
            ),
          ),
        ),
        SettingsTile(
          icon: Icons.calendar_view_month_rounded,
          title: 'Same Season Only',
          subtitle: 'Filter manual results to the inferred season',
          keywords: 'torrent season search filter',
          searchQuery: searchQuery,
          trailing: AsyncSwitch(
            value: filters.sameSeasonOnly,
            onChanged: (value) => notifier.setTorrentDefaultFilters(
              filters.copyWith(sameSeasonOnly: value),
            ),
          ),
        ),
        SettingsTile(
          icon: Icons.sort_rounded,
          title: 'Manual Sort Order',
          subtitle: filters.sort.label,
          keywords: 'torrent sort order manual search',
          searchQuery: searchQuery,
          trailing: SettingsDropdown<TorrentManualSearchSort>(
            value: filters.sort,
            items: [
              for (final value in TorrentManualSearchSort.values)
                DropdownMenuItem(value: value, child: Text(value.label)),
            ],
            onChanged: (value) => unawaited(
              notifier.setTorrentDefaultFilters(filters.copyWith(sort: value)),
            ),
          ),
        ),
        SettingsTile(
          icon: Icons.people_alt_outlined,
          title: 'Minimum Seeders',
          subtitle: filters.minSeeders == 0
              ? 'Any number of seeders'
              : '${filters.minSeeders} seeders required',
          keywords: 'torrent seeders minimum search filter',
          searchQuery: searchQuery,
          trailing: LimitSettingControl(
            mode: filters.minSeeders == 0
                ? LimitMode.unlimited
                : LimitMode.limited,
            allowsDisabled: false,
            unlimitedLabel: 'Any seeders',
            onModeChanged: (mode) => unawaited(
              notifier.setTorrentDefaultFilters(
                filters.copyWith(
                  minSeeders: mode == LimitMode.unlimited
                      ? 0
                      : _minimumSeedersForCustomValue(filters.minSeeders),
                ),
              ),
            ),
            valueField: NumberSettingField(
              value: _minimumSeedersForCustomValue(filters.minSeeders),
              min: 1,
              unit: 'seeders',
              zeroValueModeShortcut: true,
              onSubmitted: (value) => unawaited(
                notifier.setTorrentDefaultFilters(
                  filters.copyWith(minSeeders: value),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

int _minimumSeedersForCustomValue(int seeders) => seeders > 0 ? seeders : 1;
