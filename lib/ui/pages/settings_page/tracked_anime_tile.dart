import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/source_icon.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/ui/pages/anime_page/download_widgets.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/notifier.dart';
import 'package:senpwai/tracking/tracker.dart';
import 'package:senpwai/ui/components/skip_fillers_control.dart';
import 'package:senpwai/ui/components/anime_cover_image.dart';
import 'package:senpwai/ui/components/overlay_chip.dart';
import 'package:senpwai/ui/components/confirm_dialog.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/ui/pages/settings_page/tracked_source_control.dart';
import 'package:senpwai/ui/pages/settings_page/tracked_folder_control.dart';

class TrackedAnimeTile extends ConsumerWidget {
  final TrackedAnime tracked;
  final int index;
  final TrackingNotifier notifier;
  final bool showDragHandle;

  const TrackedAnimeTile({
    super.key,
    required this.tracked,
    required this.index,
    required this.notifier,
    this.showDragHandle = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final title = tracked.animeSnapshot.title.display;
    final preferences = ref.watch(
      AppSettingsNotifier.provider.select((settings) => settings.sources),
    );
    final catalog = ref.watch(
      ExtensionsNotifier.provider.select((state) => state.catalog),
    );
    final sources = [
      for (final id in preferences.ordered(catalog.sources.map((s) => s.id)))
        catalog[id]!,
    ];
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 52,
        height: 74,
        child: AnimeCoverImage(
          imageUrl: tracked.animeSnapshot.coverImage?.best,
          placeholderColor: theme.colorScheme.surfaceContainerHighest,
        ),
      ),
    );
    final drag = showDragHandle
        ? ReorderableDragStartListener(
            index: index,
            child: const MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.drag_indicator_rounded, size: 20),
              ),
            ),
          )
        : const SizedBox.shrink();
    final remove = IconButton(
      icon: const Icon(
        Icons.delete_outline_rounded,
        size: 20,
        semanticLabel: 'Remove tracking',
      ),
      onPressed: () => unawaited(_confirmAndUntrack(context, title)),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(
            color: theme.colorScheme.outline.withValues(alpha: 0.12),
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 600;
              final episode = availableEpisodesForTracking(
                tracked.animeSnapshot,
              );
              final episodeKnown =
                  tracked.animeSnapshot.episode != null ||
                  tracked.animeSnapshot.episodes != null;
              final episodeDescription = !episodeKnown
                  ? 'Latest aired episode unknown'
                  : episode == 0
                  ? 'No aired episodes yet'
                  : 'Latest aired episode: $episode';
              Widget titleText() => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: compact ? 3 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: episodeDescription,
                    child: Semantics(
                      label: episodeDescription,
                      excludeSemantics: true,
                      child: OverlayChip(
                        child: Text(
                          episodeKnown ? 'EP $episode' : 'EP —',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
              Widget controls(double width) {
                if (width <= 0) return const SizedBox.shrink();
                final preferenceWidth = compact
                    ? width < 240
                          ? width
                          : (width - 8) / 2
                    : 112.0;
                final fillerControl = SkipFillersControl(
                  value:
                      tracked.skipFillers ??
                      ref.watch(
                        AppSettingsNotifier.provider.select(
                          (s) => s.downloads.skipFillers,
                        ),
                      ),
                  onChanged: (value) => notifier.updatePreferences(
                    tracked.anilistId,
                    skipFillers: value,
                  ),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TrackedSourceControl(
                      tracked: tracked,
                      sources: sources,
                      disabledSources: preferences.disabledSources,
                      sourceWidth: compact ? (width - 8) / 2 : 180,
                      trailing: [
                        if (compact)
                          SizedBox(
                            width: preferenceWidth,
                            child: fillerControl,
                          ),
                        SizedBox(
                          width: preferenceWidth,
                          child: Semantics(
                            label: 'Tracking resolution',
                            child: DownloadDropdown<Resolution>(
                              label: 'Resolution',
                              showLabel: false,
                              options: downloadResolutionOptions,
                              selected: tracked.resolution,
                              labelBuilder: (value) => value.toString(),
                              onSelected: (value) => unawaited(
                                _savePreferences(context, resolution: value),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: compact ? preferenceWidth : 140,
                          child: Semantics(
                            label: 'Tracking language',
                            child: DownloadDropdown<Language>(
                              label: 'Language',
                              showLabel: false,
                              options: Language.values,
                              selected: tracked.language,
                              labelBuilder: (value) => value.toString(),
                              onSelected: (value) => unawaited(
                                _savePreferences(context, language: value),
                              ),
                            ),
                          ),
                        ),
                        if (!compact) fillerControl,
                      ],
                      checkSource: (source) =>
                          notifier.checkSource(tracked.anilistId, source),
                      onChanged: (source) =>
                          notifier.updateSource(tracked.anilistId, source),
                    ),
                    const SizedBox(height: 8),
                    TrackedFolderControl(
                      folder: tracked.downloadFolder,
                      onChanged: (folder) => ref
                          .read(AppSettingsNotifier.provider.notifier)
                          .upsertCustomAnimeFolder(
                            animeTitle: title,
                            folder: folder,
                          ),
                    ),
                    if (tracked.lastError != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        tracked.lastError!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                );
              }

              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        cover,
                        const SizedBox(width: 12),
                        Expanded(child: titleText()),
                        drag,
                        remove,
                      ],
                    ),
                    const SizedBox(height: 12),
                    controls(constraints.maxWidth),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 24), child: drag),
                  cover,
                  const SizedBox(width: 12),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, body) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          titleText(),
                          const SizedBox(height: 6),
                          controls(body.maxWidth),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  remove,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _savePreferences(
    BuildContext context, {
    Resolution? resolution,
    Language? language,
  }) async {
    try {
      await notifier.updatePreferences(
        tracked.anilistId,
        resolution: resolution,
        language: language,
      );
    } on DownloadUserError catch (error) {
      if (!context.mounted) return;
      AppToast.showError(
        context,
        title: error.title,
        description: error.description,
      );
    } catch (_) {
      if (context.mounted) {
        AppToast.showError(
          context,
          title: 'Couldn’t save preferences',
          description: 'Your previous settings are still active. Try again.',
        );
      }
    }
  }

  Future<void> _confirmAndUntrack(BuildContext context, String title) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove tracked anime?',
      message:
          'Stop tracking "$title" for new episodes. This will not delete downloaded files.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed) return;
    await notifier.untrackAnime(tracked.anilistId);
  }
}

String trackedSourceLabel(TrackedAnime tracked) {
  final source = tracked.preferredSource;
  if (source == null) return 'Auto';
  if (tracked.sourceSelectedByUser) return 'Locked: ${source.label}';
  return 'Auto: ${source.label}';
}
