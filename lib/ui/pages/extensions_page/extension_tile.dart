import 'dart:io';

import 'package:flutter/material.dart';

enum ExtensionAction { install, update, uninstall, unavailable }

/// One extension in a repository or the installed list.
class ExtensionTile extends StatelessWidget {
  final String name;
  final String version;
  final String? iconPath;
  final String? status;
  final bool busy;
  final ExtensionAction action;

  /// Why [ExtensionAction.unavailable] applies, shown in place of a button.
  final String? unavailableReason;
  final VoidCallback? onAction;
  final VoidCallback? onUninstall;

  /// Opens the extension's settings; null hides the button.
  final VoidCallback? onSettings;

  const ExtensionTile({
    super.key,
    required this.name,
    required this.version,
    this.iconPath,
    this.status,
    this.busy = false,
    required this.action,
    this.unavailableReason,
    this.onAction,
    this.onUninstall,
    this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          ExtensionIcon(name: name, iconPath: iconPath),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    'v$version',
                    if (status case final status?) status,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (busy)
            const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else ...[
            if (onSettings != null)
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.tune_rounded),
                onPressed: onSettings,
              ),
            if (onUninstall != null && action == ExtensionAction.update)
              IconButton(
                tooltip: 'Uninstall',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: onUninstall,
              ),
            switch (action) {
              ExtensionAction.install => FilledButton.tonal(
                onPressed: onAction,
                child: const Text('Install'),
              ),
              ExtensionAction.update => FilledButton(
                onPressed: onAction,
                child: const Text('Update'),
              ),
              ExtensionAction.uninstall => OutlinedButton(
                onPressed: onAction,
                child: const Text('Uninstall'),
              ),
              ExtensionAction.unavailable => Text(
                unavailableReason ?? 'Unavailable',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            },
          ],
        ],
      ),
    );
  }
}

/// The extension's icon, or its initial when it ships none.
class ExtensionIcon extends StatelessWidget {
  final String name;
  final String? iconPath;
  final double size;

  const ExtensionIcon({
    super.key,
    required this.name,
    this.iconPath,
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final initial = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: theme.colorScheme.primary.withValues(alpha: 0.12),
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w800,
          color: theme.colorScheme.primary,
        ),
      ),
    );
    final path = iconPath;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size / 4),
      child: path == null
          ? initial
          : Image.file(
              File(path),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => initial,
            ),
    );
  }
}
