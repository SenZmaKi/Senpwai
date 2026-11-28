import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/ui/components/source_icon.dart';
import 'package:senpwai/downloads/manager.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/shared/platform_file_opener.dart';
import 'package:senpwai/ui/components/confirm_dialog.dart';
import 'package:senpwai/ui/components/pulsing_progress_bar.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/ui/pages/downloads_page/download_formatters.dart';
import 'package:senpwai/ui/pages/downloads_page/download_item_widgets.dart';
import 'package:senpwai/ui/pages/downloads_page/download_status_style.dart';
import 'package:senpwai/ui/pages/downloads_page/torrent_file_rows.dart';
import 'package:senpwai/ui/shared/responsive.dart';
import 'package:senpwai/ui/shared/theme/theme.dart';

/// A single download row inside the active batch view.
///
/// Visually distinct from the batch wrapper card: thinner, denser,
/// uses surfaceContainerHighest as base, leading status dot, trailing
/// pause/resume + cancel controls. Theme-driven throughout.
part 'batch_item_controls.dart';

class BatchItemRow extends ConsumerWidget {
  final DownloadQueueItem item;
  final int position;

  const BatchItemRow({super.key, required this.item, required this.position});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final senpwai = theme.extension<SenpwaiThemeExtension>();
    final style = DownloadStatusStyle.of(theme, item.status);
    final radius = (senpwai?.cardRadius ?? 8) * 0.75;
    final mobile = isMobile(context);

    return Container(
      padding: mobile
          ? const EdgeInsets.fromLTRB(12, 10, 8, 10)
          : const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: item.status.isTerminal
              ? theme.colorScheme.outline.withValues(alpha: 0.12)
              : style.color.withValues(alpha: 0.22),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Heading(item: item, position: position, style: style),
          SizedBox(height: mobile ? 8 : 10),
          _ProgressLine(item: item, style: style),
          SizedBox(height: mobile ? 6 : 8),
          _MetricsAndControls(item: item),
          if (item.torrentFiles.length > 1) ...[
            SizedBox(height: mobile ? 10 : 12),
            TorrentFileRows(item: item),
          ],
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  final DownloadQueueItem item;
  final int position;
  final DownloadStatusStyle style;

  const _Heading({
    required this.item,
    required this.position,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mobile = isMobile(context);
    final fileCount = item.torrentFiles.length;
    final subtitle = fileCount > 1
        ? '${item.source.label}  ·  $fileCount files'
        : item.source.label;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        DownloadOrdinalBadge(position: position, color: style.color),
        SizedBox(width: mobile ? 8 : 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                formatDownloadTitle(item.displayTitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    (mobile
                            ? theme.textTheme.bodySmall
                            : theme.textTheme.bodyMedium)
                        ?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProgressLine extends StatelessWidget {
  final DownloadQueueItem item;
  final DownloadStatusStyle style;
  const _ProgressLine({required this.item, required this.style});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final senpwai = theme.extension<SenpwaiThemeExtension>()!;
    final palette = senpwai.downloadColors;
    final isIndeterminate =
        item.status == DownloadQueueStatus.queued ||
        item.status == DownloadQueueStatus.preparing ||
        item.status == DownloadQueueStatus.recovering;
    final barRadius = (senpwai.cardRadius * 0.5).clamp(0, 6).toDouble();

    return PulsingProgressBar(
      value: isIndeterminate ? null : item.progress.clamp(0.0, 1.0),
      height: 6,
      color: style.color,
      trackColor: palette.progressTrack,
      pulseColor: palette.pulseHighlight,
      pulsing:
          item.status == DownloadQueueStatus.downloading ||
          item.status == DownloadQueueStatus.seeding ||
          isIndeterminate,
      borderRadius: BorderRadius.circular(barRadius),
    );
  }
}
