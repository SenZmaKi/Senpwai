import 'dart:async';

import 'package:flutter/material.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/ui/components/source_icon.dart';
import 'package:senpwai/ui/pages/settings_page/settings_controls.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// Per-source limits. Each source starts at the limit its extension declares.
class SourceParallelismSettings extends StatelessWidget {
  final AppSettings settings;
  final AppSettingsNotifier notifier;
  final List<SourceInfo> sources;
  final String? searchQuery;

  const SourceParallelismSettings({
    super.key,
    required this.settings,
    required this.notifier,
    required this.sources,
    this.searchQuery,
  });

  @override
  Widget build(BuildContext context) {
    final overrides = settings.sources.requestConcurrency;
    return SettingsGroupCard(
      title: 'Request Parallelism',
      icon: Icons.multiple_stop_rounded,
      description:
          'How many requests and episodes each source handles at once. '
          'Extensions set safe defaults.',
      searchQuery: searchQuery,
      searchTerms: [
        for (final source in sources)
          '${source.name} concurrent parallel requests',
      ],
      children: [
        if (sources.isEmpty)
          SettingsTile(
            icon: Icons.extension_off_outlined,
            title: 'No sources installed',
            subtitle: 'Install extensions to configure their limits',
            searchQuery: searchQuery,
          ),
        for (final source in sources)
          _ConcurrencyTile(
            source: source,
            value: overrides[source.id] ?? source.defaultConcurrency,
            customized: overrides.containsKey(source.id),
            searchQuery: searchQuery,
            onSubmitted: (value) => notifier.setSourceRequestConcurrency(
              source.id,
              value == source.defaultConcurrency ? null : value,
            ),
          ),
      ],
    );
  }
}

class _ConcurrencyTile extends StatelessWidget {
  final SourceInfo source;
  final int value;
  final bool customized;
  final String? searchQuery;
  final Future<void> Function(int value) onSubmitted;

  const _ConcurrencyTile({
    required this.source,
    required this.value,
    required this.customized,
    required this.searchQuery,
    required this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    final aboveDefault = value > source.defaultConcurrency;
    return SettingsTile(
      leadingWidget: SourceIcon(source: source, size: 20),
      title: source.name,
      titleSuffix: aboveDefault
          ? Tooltip(
              message: source.usesBrowser
                  ? 'This may trigger rate limits or blocking and use '
                        'significantly more memory.'
                  : 'This may trigger rate limits or temporary blocking.',
              child: Icon(
                Icons.warning_amber_rounded,
                size: 17,
                color: Theme.of(context).colorScheme.error,
              ),
            )
          : null,
      subtitle: customized
          ? 'Custom · extension default ${source.defaultConcurrency}'
          : 'Extension default',
      keywords:
          '${source.name} concurrency parallel simultaneous requests workers',
      searchQuery: searchQuery,
      trailing: NumberSettingField(
        value: value,
        min: SourcePreferences.minRequestConcurrency,
        unit: 'at once',
        onSubmitted: (next) => unawaited(onSubmitted(next)),
      ),
    );
  }
}
