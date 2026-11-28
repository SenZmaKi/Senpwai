import 'package:flutter/material.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/downloads/anime_download_session.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/settings/notifier.dart';
import 'package:senpwai/ui/components/source_icon.dart';

const downloadResolutionOptions = [
  Resolution.res1080p,
  Resolution.res720p,
  Resolution.res480p,
  Resolution.res360p,
];

// ── Source dropdown ───────────────────────────────────────────────────────────

class SourceDropdown extends ConsumerWidget {
  final AnimeDownloadSessionState state;
  final AnimeDownloadSessionNotifier notifier;

  const SourceDropdown({
    super.key,
    required this.state,
    required this.notifier,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final catalog = ref.watch(
      ExtensionsNotifier.provider.select((state) => state.catalog),
    );
    final sources = ref
        .watch(AppSettingsNotifier.provider.select((s) => s.sources))
        .ordered(catalog.sources.map((source) => source.id))
        .map((id) => catalog[id]!)
        .toList();
    final selected = state.selectedSource == null
        ? null
        : catalog[state.selectedSource!];
    final accentColor = selected == null
        ? theme.colorScheme.outline
        : selected.accent(theme);
    final isLoadingSources = !state.allSourcesResolved;
    final hint = sources.isEmpty
        ? 'No sources installed · Settings → Extensions'
        : isLoadingSources
        ? 'Loading sources...'
        : 'No source available';

    return DropdownButtonHideUnderline(
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected != null
              ? accentColor.withValues(alpha: 0.08)
              : theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.4,
                ),
          border: Border.all(
            color: selected != null
                ? accentColor.withValues(alpha: 0.4)
                : theme.colorScheme.outline.withValues(alpha: 0.25),
            width: selected != null ? 1.5 : 1.0,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: DropdownButton<SourceId>(
          value: selected?.id,
          isExpanded: true,
          isDense: true,
          hint: Row(
            children: [
              if (isLoadingSources && sources.isNotEmpty) ...[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  hint,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ),
            ],
          ),
          // Custom selected-state rendering (icon + colored label)
          selectedItemBuilder: (_) => sources.map((source) {
            return Row(
              children: [
                SourceIcon(source: source),
                const SizedBox(width: 8),
                Text(
                  source.name,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: source.accent(theme),
                  ),
                ),
              ],
            );
          }).toList(),
          items: sources.map((source) {
            final status = state.sourceStatus(source.id);
            final isAvailable = state.isSourceAvailable(source.id);
            final isLoading = status == SourceMatchStatus.loading;
            return DropdownMenuItem<SourceId>(
              value: source.id,
              enabled: isAvailable,
              child: Row(
                children: [
                  Opacity(
                    opacity: isAvailable ? 1.0 : 0.35,
                    child: SourceIcon(source: source),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      source.name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isAvailable
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurface.withValues(
                                alpha: 0.35,
                              ),
                      ),
                    ),
                  ),
                  if (isLoading) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: source.accent(theme),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }).toList(),
          onChanged: (source) {
            if (source != null) notifier.selectSource(source);
          },
        ),
      ),
    );
  }
}

// ── Section label ─────────────────────────────────────────────────────────────

class DownloadSectionLabel extends StatelessWidget {
  final String label;
  final IconData? icon;

  const DownloadSectionLabel({super.key, required this.label, this.icon});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelColor = theme.colorScheme.onSurface.withValues(alpha: 0.5);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0.5,
      color: labelColor,
    );

    if (icon == null) return Text(label, style: labelStyle);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: labelColor),
        const SizedBox(width: 4),
        Text(label, style: labelStyle),
      ],
    );
  }
}

// ── Dropdown field ────────────────────────────────────────────────────────────

class DownloadDropdown<T> extends StatelessWidget {
  final String label;
  final bool showLabel;
  final IconData? icon;
  final List<T> options;
  final T selected;
  final String Function(T) labelBuilder;
  final ValueChanged<T> onSelected;

  const DownloadDropdown({
    super.key,
    required this.label,
    this.showLabel = true,
    this.icon,
    required this.options,
    required this.selected,
    required this.labelBuilder,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showLabel) ...[
          DownloadSectionLabel(label: label, icon: icon),
          const SizedBox(height: 6),
        ],
        DropdownButtonHideUnderline(
          child: Container(
            height: showLabel ? null : 40,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            decoration: BoxDecoration(
              border: Border.all(
                color: theme.colorScheme.outline.withValues(alpha: 0.25),
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButton<T>(
              value: options.contains(selected) ? selected : null,
              hint: Text(
                labelBuilder(selected),
                style: theme.textTheme.bodySmall,
              ),
              isExpanded: true,
              isDense: true,
              borderRadius: BorderRadius.circular(10),
              dropdownColor: theme.colorScheme.surfaceContainerHigh,
              items: options
                  .map(
                    (opt) => DropdownMenuItem<T>(
                      value: opt,
                      child: Text(
                        labelBuilder(opt),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) onSelected(val);
              },
            ),
          ),
        ),
      ],
    );
  }
}
