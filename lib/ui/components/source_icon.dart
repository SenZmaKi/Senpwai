import 'dart:io';

import 'package:flutter/material.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';

extension SourceIdLabel on SourceId {
  /// The installed source's name, or its id once uninstalled.
  String get label => AppPersistence.sources.nameOf(this);
}

extension SourceInfoColor on SourceInfo? {
  /// The extension's accent colour, or the theme's primary colour.
  Color accent(ThemeData theme) => switch (this?.color) {
    final value? => Color(0xFF000000 | value),
    null => theme.colorScheme.primary,
  };
}

/// An installed source's icon, or its initial on its accent colour when the
/// extension ships none or it is no longer installed.
class SourceIcon extends StatelessWidget {
  final SourceInfo? source;
  final double size;

  const SourceIcon({super.key, required this.source, this.size = 16});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fallback = _Initial(source: source, size: size, theme: theme);
    final iconPath = source?.iconPath;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.2),
      child: iconPath == null
          ? fallback
          : Image.file(
              File(iconPath),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class _Initial extends StatelessWidget {
  final SourceInfo? source;
  final double size;
  final ThemeData theme;

  const _Initial({
    required this.source,
    required this.size,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final accent = source.accent(theme);
    final name = source?.name ?? '?';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: accent.withValues(alpha: 0.18),
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(
          fontSize: size * 0.6,
          height: 1,
          fontWeight: FontWeight.w800,
          color: accent,
        ),
      ),
    );
  }
}
