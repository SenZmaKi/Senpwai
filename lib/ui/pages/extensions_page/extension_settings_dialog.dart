import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/settings/notifier.dart';
import 'package:senpwai/ui/pages/extensions_page/extension_tile.dart';
import 'package:senpwai/ui/pages/settings_page/settings_controls.dart';

/// Edits the settings [extension] declares in its manifest. Changes save
/// immediately and reach the extension as `ctx.settings` on its next call.
Future<void> showExtensionSettingsDialog(
  BuildContext context,
  InstalledExtension extension,
) => showDialog<void>(
  context: context,
  builder: (_) => _ExtensionSettingsDialog(extension: extension),
);

class _ExtensionSettingsDialog extends ConsumerWidget {
  final InstalledExtension extension;

  const _ExtensionSettingsDialog({required this.extension});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final stored = ref.watch(
      AppSettingsNotifier.provider.select(
        (settings) =>
            settings.sources.extensionSettings[extension.id] ?? const {},
      ),
    );
    final notifier = ref.read(AppSettingsNotifier.provider.notifier);
    final customised = stored.isNotEmpty;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 12, 12),
              child: Row(
                children: [
                  ExtensionIcon(
                    name: extension.name,
                    iconPath: extension.iconPath,
                    size: 40,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          extension.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'v${extension.version} · Settings',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: extension.settings.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, indent: 20, endIndent: 20),
                itemBuilder: (_, index) {
                  final setting = extension.settings[index];
                  final value = stored[setting.key];
                  final isSet = setting.accepts(value);
                  return _SettingRow(
                    setting: setting,
                    value: isSet ? value! : setting.defaultValue,
                    customised: isSet && value != setting.defaultValue,
                    onChanged: (value) => unawaited(
                      notifier.setExtensionSetting(
                        extension.id,
                        setting.key,
                        value == setting.defaultValue ? null : value,
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: customised
                        ? () => unawaited(
                            notifier.resetExtensionSettings(extension.id),
                          )
                        : null,
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Reset to defaults'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  final ExtensionSetting setting;
  final Object value;
  final bool customised;
  final ValueChanged<Object> onChanged;

  const _SettingRow({
    required this.setting,
    required this.value,
    required this.customised,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                setting.label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (customised) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: 'Changed from the default',
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ],
          ],
        ),
        if (setting.description case final description?) ...[
          const SizedBox(height: 2),
          Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
        ],
      ],
    );
    final padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 12);
    return switch (setting.type) {
      ExtensionSettingType.toggle => MergeSemantics(
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: () => onChanged(!(value as bool)),
          child: Padding(
            padding: padding,
            child: Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 12),
                AsyncSwitch(value: value as bool, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
      ExtensionSettingType.select => Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(child: label),
            const SizedBox(width: 12),
            SettingsDropdown<String>(
              value: value as String,
              items: [
                for (final MapEntry(:key, value: optionLabel)
                    in setting.options.entries)
                  DropdownMenuItem(value: key, child: Text(optionLabel)),
              ],
              onChanged: onChanged,
            ),
          ],
        ),
      ),
      ExtensionSettingType.text => Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label,
            const SizedBox(height: 8),
            TextSettingField(
              value: value as String,
              hintText: setting.defaultValue as String,
              width: double.infinity,
              onSubmitted: onChanged,
            ),
          ],
        ),
      ),
    };
  }
}
