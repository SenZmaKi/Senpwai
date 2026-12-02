import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/notifications/app_notification_service.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/android_engine.dart';
import 'package:senpwai/ui/pages/settings_page/settings_formatters.dart';
import 'package:senpwai/updates/update_transfer.dart';

const actionPause = 'download.pause';
const actionResume = 'download.resume';
const actionCancel = 'download.cancel';

enum BatchNotificationStatus {
  preparing('Preparing', false),
  queued('Queued', false),
  downloading('Downloading', false),
  seeding('Seeding', false),
  pausedSeeding('Seeding paused', false),
  pausing('Pausing', false),
  paused('Paused', false),
  resuming('Resuming', false),
  cancelling('Cancelling', false),
  completed('Completed', true),
  failed('Finished with errors', true),
  cancelled('Cancelled', true),
  finished('Finished', true);

  final String label;
  final bool isTerminal;

  const BatchNotificationStatus(this.label, this.isTerminal);
}

/// The batch the ongoing notification follows: the active one, else one that
/// is seeding, else one with unfinished items. Pausing clears the active
/// batch, and the paused one still needs its Resume button.
DownloadBatchQueue? notifiedBatch(DownloadManagerState state) {
  final activeBatchId = state.activeBatchId;
  final active = activeBatchId == null ? null : batchById(state, activeBatchId);
  if (active != null) return active;
  for (final batch in state.batches) {
    if (itemsForBatch(state, batch).any((item) => item.isSeedingPhase)) {
      return batch;
    }
  }
  for (final batch in state.batches) {
    if (itemsForBatch(state, batch).any((item) => !item.status.isTerminal)) {
      return batch;
    }
  }
  return null;
}

BatchNotificationStatus batchNotificationStatus(
  List<DownloadQueueItem> batchItems,
) {
  final activeItems = batchItems
      .where((item) => !item.status.isTerminal)
      .toList();
  if (activeItems.isEmpty) return _terminalBatchStatus(batchItems);
  if (activeItems.every((item) => item.isSeedingPhase)) {
    return activeItems.every(
          (item) => item.status == DownloadQueueStatus.paused,
        )
        ? BatchNotificationStatus.pausedSeeding
        : BatchNotificationStatus.seeding;
  }
  if (activeItems.any(
    (item) => item.status == DownloadQueueStatus.downloading,
  )) {
    return BatchNotificationStatus.downloading;
  }
  if (activeItems.any((item) => item.status == DownloadQueueStatus.preparing)) {
    return BatchNotificationStatus.preparing;
  }
  if (activeItems.any((item) => item.status == DownloadQueueStatus.paused)) {
    return BatchNotificationStatus.paused;
  }
  return BatchNotificationStatus.queued;
}

BatchNotificationStatus _terminalBatchStatus(List<DownloadQueueItem> items) {
  if (items.any((item) => item.status == DownloadQueueStatus.failed)) {
    return BatchNotificationStatus.failed;
  }
  if (items.every((item) => item.status == DownloadQueueStatus.cancelled)) {
    return BatchNotificationStatus.cancelled;
  }
  if (items.every((item) => item.status == DownloadQueueStatus.completed)) {
    return BatchNotificationStatus.completed;
  }
  return BatchNotificationStatus.finished;
}

DownloadServiceNotification batchNotification(
  DownloadBatchQueue batch,
  List<DownloadQueueItem> items,
  BatchNotificationStatus status,
) {
  final totalBytes = items.fold<int>(0, (sum, item) => sum + item.totalBytes);
  final downloadedBytes = items.fold<int>(
    0,
    (sum, item) => sum + item.downloadedBytes,
  );
  final bytesPerSecond = items.fold<double>(
    0,
    (sum, item) => sum + item.bytesPerSecond,
  );
  final percent = totalBytes <= 0
      ? 0
      : (downloadedBytes / totalBytes * 100).round().clamp(0, 100);
  final total = totalBytes > 0 ? formatBytes(totalBytes) : 'Unknown';
  var text =
      '${status.label} · ${items.length} items · $percent% · '
      '${formatBytes(downloadedBytes)} / $total';
  if (status == BatchNotificationStatus.downloading) {
    text +=
        ' · ${bytesPerSecond <= 0 ? 'Starting...' : '${formatBytes(bytesPerSecond.round())}/s'}';
  }
  final indeterminate =
      status == BatchNotificationStatus.preparing ||
      status == BatchNotificationStatus.cancelling ||
      totalBytes <= 0;
  final paused =
      status == BatchNotificationStatus.paused ||
      status == BatchNotificationStatus.pausedSeeding;
  return DownloadServiceNotification(
    title: batch.title,
    text: text,
    showProgress: !status.isTerminal,
    progressPercent: indeterminate ? null : percent,
    buttons: status.isTerminal
        ? const []
        : [
            paused
                ? (id: actionResume, text: 'Resume')
                : (id: actionPause, text: 'Pause'),
            (id: actionCancel, text: 'Cancel'),
          ],
  );
}

DownloadServiceNotification updateNotification(UpdateTransferState state) {
  if (state.isActive) {
    return DownloadServiceNotification(
      title: 'Downloading ${state.release?.displayVersion ?? 'update'}',
      text: state.phase == UpdateTransferPhase.verifying
          ? 'Verifying update...'
          : '${formatBytes(state.bytesReceived)} of ${formatBytes(state.totalBytes)}',
      showProgress: true,
      progressPercent: state.totalBytes <= 0
          ? null
          : (state.bytesReceived / state.totalBytes * 100).round().clamp(
              0,
              100,
            ),
      buttons: const [(id: actionCancel, text: 'Cancel')],
    );
  }
  return DownloadServiceNotification(
    title: 'Senpwai update',
    text: switch (state.phase) {
      UpdateTransferPhase.completed => 'Update ready to install',
      UpdateTransferPhase.failed => 'Update download failed',
      UpdateTransferPhase.cancelled => 'Update download cancelled',
      _ => 'Update download finished',
    },
  );
}

const idleNotification = DownloadServiceNotification(
  title: 'Senpwai downloads',
  text: 'Download service is ready',
);

DownloadBatchQueue? batchById(DownloadManagerState state, String id) {
  for (final batch in state.batches) {
    if (batch.id == id) return batch;
  }
  return null;
}

List<DownloadQueueItem> itemsForBatch(
  DownloadManagerState state,
  DownloadBatchQueue batch,
) {
  final byId = {for (final item in state.items) item.id: item};
  return [
    for (final id in batch.itemIds)
      if (byId[id] != null) byId[id]!,
  ];
}

/// Announces finished episodes and batches once each, as system
/// notifications.
class TerminalDownloadNotifications {
  final Set<String> _batchesNotified = {};
  final Map<String, DownloadQueueStatus> _lastItemStatuses = {};
  final Set<String> _batchesEnteringSeedingNotified = {};
  Map<String, DownloadBatchQueue> _knownBatches = {};
  final Set<String> _batchesWaitingForAppNotified = {};

  Future<void> show(
    DownloadManagerState state,
    NotificationPreferences settings,
  ) async {
    if (!settings.enabled || settings.permissionDenied) {
      baseline(state);
      return;
    }
    await _showBatchesEnteringSeeding(state);
    await _showBatchesWaitingForApp(state);
    if (settings.downloadStyle == DownloadNotificationStyle.episodeCompletion) {
      await _showEpisodes(state);
    } else {
      await _showBatches(state);
    }
  }

  /// Marks everything already finished in [state] as announced.
  void baseline(DownloadManagerState state) {
    _knownBatches = {for (final batch in state.batches) batch.id: batch};
    _lastItemStatuses
      ..clear()
      ..addEntries(state.items.map((item) => MapEntry(item.id, item.status)));
    _batchesNotified
      ..clear()
      ..addAll(
        state.batches
            .where((batch) {
              final items = itemsForBatch(state, batch);
              return items.isNotEmpty &&
                  items.every((item) => item.status.isTerminal);
            })
            .map((batch) => batch.id),
      );
    for (final batch in state.batches) {
      final items = itemsForBatch(state, batch);
      if (items.isNotEmpty &&
          items.every(
            (item) =>
                item.status == DownloadQueueStatus.completed ||
                item.isSeedingPhase,
          ) &&
          items.any((item) => item.isSeedingPhase)) {
        _batchesEnteringSeedingNotified.add(batch.id);
      }
    }
  }

  Future<void> _showBatches(DownloadManagerState state) async {
    // The runtime drops a batch as soon as it finishes, so batches seen
    // before count too; their items stay in the history.
    final candidates = {
      ..._knownBatches,
      for (final batch in state.batches) batch.id: batch,
    };
    _knownBatches = {for (final batch in state.batches) batch.id: batch};
    _batchesNotified.removeWhere((batchId) => !candidates.containsKey(batchId));
    for (final batch in candidates.values) {
      if (_batchesNotified.contains(batch.id)) continue;
      final items = itemsForBatch(state, batch);
      if (items.isEmpty || items.any((item) => !item.status.isTerminal)) {
        continue;
      }
      _batchesNotified.add(batch.id);
      final hadStartedSeeding = _batchesEnteringSeedingNotified.remove(
        batch.id,
      );
      final failed = _count(items, DownloadQueueStatus.failed);
      final cancelled = _count(items, DownloadQueueStatus.cancelled);
      final completed = _count(items, DownloadQueueStatus.completed);
      if (failed == 0 && cancelled > 0) continue;
      final seedingTargetReached = items.any(
        (item) => item.seedingTargetReached,
      );
      if (hadStartedSeeding && !seedingTargetReached && failed == 0) continue;
      final status = failed > 0
          ? 'Batch finished with errors'
          : seedingTargetReached
          ? 'Seeding target reached'
          : 'Batch completed';
      await _show(
        key: 'batch-event:${batch.id}',
        title: batch.title,
        body: failed > 0
            ? '$status · $completed completed · $failed failed · $cancelled cancelled'
            : status,
        targetType: NotificationActionTargetType.batch,
        targetId: batch.id,
      );
    }
  }

  /// The download service stops once only these are left, so say why the
  /// batch stalled; opening the app resumes it.
  Future<void> _showBatchesWaitingForApp(DownloadManagerState state) async {
    final waiting = {
      for (final item in state.items)
        if (item.status == DownloadQueueStatus.waitingForApp) item.batchId,
    };
    for (final batchId in _batchesWaitingForAppNotified.difference(waiting)) {
      _batchesWaitingForAppNotified.remove(batchId);
      await AppNotificationService.instance.cancel(
        stableNotificationId('batch-waiting-for-app:$batchId'),
      );
    }
    for (final batchId in waiting) {
      if (!_batchesWaitingForAppNotified.add(batchId)) continue;
      final batch = batchById(state, batchId);
      if (batch == null) continue;
      await _show(
        key: 'batch-waiting-for-app:$batchId',
        title: batch.title,
        body: 'Open Senpwai to continue downloading',
        targetType: NotificationActionTargetType.batch,
        targetId: batchId,
      );
    }
  }

  Future<void> _showBatchesEnteringSeeding(DownloadManagerState state) async {
    for (final batch in state.batches) {
      if (_batchesEnteringSeedingNotified.contains(batch.id)) continue;
      final items = itemsForBatch(state, batch);
      if (!items.any((item) => item.isSeedingPhase) ||
          items.length != batch.itemIds.length ||
          !items.every(
            (item) =>
                item.status == DownloadQueueStatus.completed ||
                item.isSeedingPhase,
          )) {
        continue;
      }
      _batchesEnteringSeedingNotified.add(batch.id);
      await _show(
        key: 'batch-download-completed:${batch.id}',
        title: batch.title,
        body: 'Download completed · Seeding in progress',
        targetType: NotificationActionTargetType.batch,
        targetId: batch.id,
      );
    }
  }

  Future<void> _showEpisodes(DownloadManagerState state) async {
    final visibleIds = {for (final item in state.items) item.id};
    _lastItemStatuses.removeWhere((id, _) => !visibleIds.contains(id));
    for (final item in state.items) {
      final previousStatus = _lastItemStatuses[item.id];
      _lastItemStatuses[item.id] = item.status;
      if (!item.status.isTerminal || previousStatus == item.status) continue;
      if (item.status == DownloadQueueStatus.cancelled) continue;
      await _show(
        key: 'episode-event:${item.id}',
        title: item.displayTitle,
        body: _episodeBody(item, batchById(state, item.batchId)),
        targetType: NotificationActionTargetType.download,
        targetId: item.id,
      );
    }
  }

  Future<void> _show({
    required String key,
    required String title,
    required String body,
    required NotificationActionTargetType targetType,
    required String targetId,
  }) => AppNotificationService.instance.showEvent(
    id: stableNotificationId(key),
    title: title,
    body: body,
    targetType: targetType,
    targetId: targetId,
  );
}

int _count(List<DownloadQueueItem> items, DownloadQueueStatus status) =>
    items.where((item) => item.status == status).length;

String _episodeBody(DownloadQueueItem item, DownloadBatchQueue? batch) {
  final status = switch (item.status) {
    DownloadQueueStatus.completed =>
      item.seedingTargetReached
          ? 'Seeding target reached'
          : 'Download completed',
    DownloadQueueStatus.failed || DownloadQueueStatus.needsAction =>
      item.errorTitle ?? 'Download needs attention',
    DownloadQueueStatus.cancelled => 'Download cancelled',
    DownloadQueueStatus.seeding => 'Seeding',
    _ => 'Download updated',
  };
  return [
    status,
    if (batch != null) batch.title,
    if (item.status == DownloadQueueStatus.failed &&
        item.errorDescription != null)
      item.errorDescription!,
  ].join(' · ');
}

int stableNotificationId(String value) {
  var hash = 0x811c9dc5;
  for (final codeUnit in value.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash;
}
