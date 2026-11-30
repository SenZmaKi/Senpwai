import 'package:flutter/widgets.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/toast.dart';

/// Reports what installing every extension of [repository] did.
void showInstallAllToast(
  BuildContext context,
  ExtensionRepository repository,
  InstallAllResult result,
) {
  final (:installed, :failed) = result;
  if (failed.isNotEmpty) {
    AppToast.showError(
      context,
      title: installed.isEmpty
          ? 'Could not install extensions from ${repository.label}'
          : 'Installed ${installed.length}, ${failed.length} failed',
      description: [
        for (final MapEntry(key: name, value: error) in failed.entries)
          '$name: $error',
      ].join('\n'),
    );
  } else if (installed.isEmpty) {
    AppToast.showInfo(
      context,
      title: 'Added ${repository.label}',
      description:
          'Its extensions are already installed or need a newer '
          'Senpwai.',
    );
  } else {
    AppToast.showInfo(
      context,
      title: installed.length == 1
          ? 'Installed ${installed.single}'
          : 'Installed ${installed.length} extensions',
      description: installed.length == 1
          ? 'From ${repository.label}.'
          : installed.join(', '),
    );
  }
}
