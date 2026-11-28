import 'dart:async';

import 'package:flutter/material.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/ui/components/source_icon.dart';
import 'package:senpwai/ui/components/toast.dart';

class TrackedSourceControl extends StatefulWidget {
  final TrackedAnime tracked;
  final double sourceWidth;

  /// Installed sources in preference order.
  final List<SourceInfo> sources;
  final Set<SourceId> disabledSources;
  final List<Widget> trailing;
  final Future<void> Function(SourceId?) onChanged;
  final Future<SourceMatchState<Object>> Function(SourceId) checkSource;

  const TrackedSourceControl({
    super.key,
    required this.tracked,
    this.sourceWidth = 180,
    this.sources = const [],
    this.disabledSources = const {},
    this.trailing = const [],
    required this.onChanged,
    required this.checkSource,
  });

  @override
  State<TrackedSourceControl> createState() => _TrackedSourceControlState();
}

class _TrackedSourceControlState extends State<TrackedSourceControl> {
  int _generation = 0;
  SourceId? _pending;
  SourceId? _retry;
  String? _message;
  bool _saving = false;
  bool _failed = false;

  @override
  void didUpdateWidget(TrackedSourceControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_saving &&
        (oldWidget.tracked.anilistId != widget.tracked.anilistId ||
            oldWidget.tracked.preferredSource !=
                widget.tracked.preferredSource ||
            oldWidget.tracked.sourceSelectedByUser !=
                widget.tracked.sourceSelectedByUser)) {
      _generation++;
      _pending = null;
      _retry = null;
      _message = null;
      _failed = false;
    }
  }

  Future<void> _select(SourceId? source) async {
    final generation = ++_generation;
    setState(() {
      _pending = source;
      _retry = null;
      _message = source == null ? null : 'Checking ${_name(source)}…';
      _failed = false;
    });
    try {
      if (source != null) {
        final result = await widget
            .checkSource(source)
            .timeout(const Duration(seconds: 30));
        if (!mounted || generation != _generation) return;
        if (widget.disabledSources.contains(source)) {
          setState(() {
            _pending = null;
            _failed = true;
            _message = '${_name(source)} is disabled';
          });
          return;
        }
        if (!result.isMatched) {
          setState(() {
            _pending = null;
            _retry = result.error == 'Source disabled' ? null : source;
            _failed = true;
            _message = result.noMatch
                ? 'Not found on ${_name(source)}'
                : result.error == 'Source disabled'
                ? '${_name(source)} is disabled'
                : 'Couldn’t check ${_name(source)}';
          });
          return;
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() => _saving = true);
      await widget.onChanged(source);
      if (!mounted || generation != _generation) return;
      setState(() {
        _pending = null;
        _saving = false;
        _message = source == null ? null : 'Found · locked to ${_name(source)}';
      });
    } on DownloadUserError catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _pending = null;
        _saving = false;
        _message = null;
      });
      _showAudioError(error);
    } catch (_) {
      final wasSaving = _saving;
      if (!mounted || generation != _generation) return;
      setState(() {
        _pending = null;
        _saving = false;
        _failed = true;
        _retry = source;
        _message = wasSaving
            ? 'Couldn’t save source'
            : 'Couldn’t check ${source == null ? 'source' : _name(source)}';
      });
    }
  }

  SourceInfo? _info(SourceId id) =>
      widget.sources.where((source) => source.id == id).firstOrNull;

  bool _selectable(SourceId id) =>
      _info(id) != null && !widget.disabledSources.contains(id);

  String _name(SourceId id) => _info(id)?.name ?? id.value;

  void _showAudioError(DownloadUserError error) {
    AppToast.showError(
      context,
      title: error.title,
      description: error.description,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = widget.tracked.sourceSelectedByUser
        ? widget.tracked.preferredSource
        : null;
    final accent = source == null
        ? theme.colorScheme.outline
        : _info(source).accent(theme);
    final options = <SourceId?>[
      null,
      ...widget.sources.map((source) => source.id),
      // A locked source that was uninstalled still shows as selected.
      if (source != null && !widget.sources.any((s) => s.id == source)) source,
    ];
    final control = Semantics(
      label: 'Tracking source',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: widget.sourceWidth,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: source != null
                ? accent.withValues(alpha: 0.08)
                : theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.4,
                  ),
            border: Border.all(
              color: accent.withValues(alpha: source != null ? 0.4 : 0.25),
              width: source != null ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: source?.value ?? 'automatic',
              isExpanded: true,
              isDense: true,
              borderRadius: BorderRadius.circular(10),
              dropdownColor: theme.colorScheme.surfaceContainerHigh,
              selectedItemBuilder: (_) => [
                for (final option in options)
                  _SourceLabel(
                    id: option,
                    source: option == null ? null : _info(option),
                    selected: true,
                  ),
              ],
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option?.value ?? 'automatic',
                    enabled: option == null || _selectable(option),
                    child: Opacity(
                      opacity: option == null || _selectable(option) ? 1 : 0.35,
                      child: _SourceLabel(
                        id: option,
                        source: option == null ? null : _info(option),
                      ),
                    ),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value == null) return;
                      unawaited(
                        _select(value == 'automatic' ? null : SourceId(value)),
                      );
                    },
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [control, ...widget.trailing],
          ),
          if (_message != null) ...[
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  if (_pending != null || _saving) ...[
                    const SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      _message!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _failed ? theme.colorScheme.error : null,
                      ),
                    ),
                  ),
                  if (_retry != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => unawaited(_select(_retry)),
                      child: const Text('Retry'),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceLabel extends StatelessWidget {
  /// Null for automatic selection.
  final SourceId? id;

  /// Null when [id] is no longer installed.
  final SourceInfo? source;
  final bool selected;

  const _SourceLabel({required this.id, this.source, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected && id != null ? source.accent(theme) : null;
    return Row(
      children: [
        if (id != null)
          SourceIcon(source: source)
        else
          Icon(Icons.swap_horiz, size: 16, color: theme.colorScheme.onSurface),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            id == null ? 'Auto' : (source?.name ?? id!.value),
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: selected ? FontWeight.w700 : null,
              color: color,
            ),
          ),
        ),
        if (selected && id != null) ...[
          const SizedBox(width: 4),
          Icon(Icons.lock_outline, size: 12, color: color),
        ],
      ],
    );
  }
}
