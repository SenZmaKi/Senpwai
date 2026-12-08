import 'package:flutter/material.dart';
import 'package:senpwai/shared/application_distribution.dart';

enum DesktopExitChoice { quit, minimizeToTray }

class DesktopExitDialog extends StatelessWidget {
  final int downloadCount;
  final int seedCount;

  const DesktopExitDialog({
    super.key,
    required this.downloadCount,
    required this.seedCount,
  });

  @override
  Widget build(BuildContext context) {
    final activities = [
      if (downloadCount > 0)
        '$downloadCount ${downloadCount == 1 ? 'download' : 'downloads'} in progress',
      if (seedCount > 0)
        '$seedCount ${seedCount == 1 ? 'torrent' : 'torrents'} seeding',
    ];
    return AlertDialog(
      title: const Text('Transfers still running'),
      content: Text(
        '${activities.join(' and ')}. Quitting will save their progress. Downloads will resume when you reopen Senpwai.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(DesktopExitChoice.minimizeToTray),
          child: Text(
            ApplicationDistribution.isContainer
                ? 'Minimize'
                : 'Minimize to tray',
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(DesktopExitChoice.quit),
          child: const Text('Quit'),
        ),
      ],
    );
  }
}
