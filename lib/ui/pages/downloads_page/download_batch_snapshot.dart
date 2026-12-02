import 'package:senpwai/downloads/models.dart';

/// A read-only roll-up of a batch and its items.
/// Built fresh per render — cheap, no state of its own.
class DownloadBatchSnapshot {
  final DownloadBatchQueue batch;
  final List<DownloadQueueItem> items;

  const DownloadBatchSnapshot({required this.batch, required this.items});

  int get itemCount => items.fold(
    0,
    (count, item) =>
        count + (item.torrentFiles.isEmpty ? 1 : item.torrentFiles.length),
  );

  int get activeCount => items.where((i) => !i.status.isTerminal).length;
  int get doneCount => items.length - activeCount;
  int get completedCount => items.fold(0, (count, item) {
    if (item.torrentFiles.isNotEmpty) {
      return count + item.torrentFiles.where((file) => file.isComplete).length;
    }
    return count + (item.status == DownloadQueueStatus.completed ? 1 : 0);
  });
  int get failedCount =>
      items.where((i) => i.status == DownloadQueueStatus.failed).length;
  int get queuedCount =>
      items.where((i) => i.status == DownloadQueueStatus.queued).length;
  int get downloadingCount =>
      items.where((i) => i.status == DownloadQueueStatus.downloading).length;
  int get seedingCount =>
      items.where((i) => i.status == DownloadQueueStatus.seeding).length;
  int get pausedCount =>
      items.where((i) => i.status == DownloadQueueStatus.paused).length;
  int get seedingPhaseCount => items.where((i) => i.isSeedingPhase).length;
  bool get isSeedingPhase =>
      activeCount > 0 && seedingPhaseCount == activeCount;

  int get totalBytes => items.fold(0, (s, i) => s + i.totalBytes);
  int get downloadedBytes => items.fold(0, (s, i) => s + i.downloadedBytes);
  double get bytesPerSecond => items.fold(0.0, (s, i) => s + i.bytesPerSecond);

  bool get hasTorrentStats => items.any((i) => i.torrentStats != null);

  String? get destinationDirectory {
    for (final item in items) {
      if (item.destinationDirectory.trim().isNotEmpty) {
        return item.destinationDirectory;
      }
    }
    return null;
  }

  double get uploadBytesPerSecond => items.fold(
    0.0,
    (s, i) => s + (i.torrentStats?.uploadBytesPerSecond ?? 0),
  );

  int get numSeeds =>
      items.fold(0, (s, i) => s + (i.torrentStats?.numSeeds ?? 0));

  int get numPeers =>
      items.fold(0, (s, i) => s + (i.torrentStats?.numPeers ?? 0));

  double get progress {
    if (totalBytes <= 0) return 0;
    return downloadedBytes.clamp(0, totalBytes) / totalBytes;
  }

  /// Aggregate ETA in seconds across all active items.
  int? get etaSeconds {
    if (bytesPerSecond <= 0) return null;
    final remaining = totalBytes - downloadedBytes;
    if (remaining <= 0) return null;
    return (remaining / bytesPerSecond).round();
  }

  DownloadQueueItem? get nextItem {
    for (final i in items) {
      if (i.status == DownloadQueueStatus.downloading) return i;
    }
    for (final i in items) {
      if (i.status == DownloadQueueStatus.queued ||
          i.status == DownloadQueueStatus.preparing) {
        return i;
      }
    }
    return null;
  }

  DownloadQueueStatus get status {
    if (items.isEmpty) return DownloadQueueStatus.cancelled;
    if (downloadingCount > 0) return DownloadQueueStatus.downloading;
    if (seedingCount > 0) return DownloadQueueStatus.seeding;
    if (pausedCount > 0) return DownloadQueueStatus.paused;
    if (items.any((i) => i.status == DownloadQueueStatus.recovering)) {
      return DownloadQueueStatus.recovering;
    }
    if (items.any((i) => i.status == DownloadQueueStatus.waiting)) {
      return DownloadQueueStatus.waiting;
    }
    if (items.any((i) => i.status == DownloadQueueStatus.waitingForApp)) {
      return DownloadQueueStatus.waitingForApp;
    }
    if (queuedCount > 0) return DownloadQueueStatus.queued;
    if (items.any((i) => i.status == DownloadQueueStatus.needsAction)) {
      return DownloadQueueStatus.needsAction;
    }
    if (failedCount > 0) return DownloadQueueStatus.failed;
    if (items.every((i) => i.status == DownloadQueueStatus.completed)) {
      return DownloadQueueStatus.completed;
    }
    if (items.every((i) => i.status == DownloadQueueStatus.cancelled)) {
      return DownloadQueueStatus.cancelled;
    }
    return DownloadQueueStatus.completed;
  }

  bool get isTerminal =>
      items.isNotEmpty && items.every((i) => i.status.isTerminal);

  bool get canPause =>
      downloadingCount > 0 ||
      seedingCount > 0 ||
      items.any(
        (i) => [
          DownloadQueueStatus.recovering,
          DownloadQueueStatus.waiting,
          DownloadQueueStatus.waitingForApp,
          DownloadQueueStatus.queued,
        ].contains(i.status),
      );
  bool get canResume => pausedCount > 0;
}

List<DownloadBatchSnapshot> buildBatchSnapshots(DownloadManagerState state) {
  final byId = {for (final item in state.items) item.id: item};
  final out = <DownloadBatchSnapshot>[];
  for (final batch in state.batches) {
    final items = <DownloadQueueItem>[
      for (final id in batch.itemIds)
        if (byId[id] != null) byId[id]!,
    ];
    if (items.isEmpty) continue;
    out.add(DownloadBatchSnapshot(batch: batch, items: items));
  }
  return out;
}
