import 'dart:typed_data';

import 'http_recovery_recipe.dart';
export 'http_recovery_recipe.dart';

import 'package:path/path.dart' as path;
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/sources/shared/shared.dart';

/// An installed extension source, as `<extension>/<source>`. Sources are not
/// built in: they come from whatever extensions the user installed.
extension type const SourceId(String value) {
  String get extensionId => value.split('/').first;
}

enum DownloadQueueStatus {
  preparing,
  recovering,
  waiting,
  // Its source refreshes links in the app's browser, which needs the app
  // open (an Android Activity). Resumes once the browser is back.
  waitingForApp,
  needsAction,
  // Enqueued and waiting its turn. Has never been the first batch in the
  // queue — has not started downloading yet. Distinct from [paused], which
  // implies the item was running and got stopped.
  queued,
  downloading,
  seeding,
  paused,
  completed,
  failed,
  cancelled,
}

extension DownloadQueueStatusExtension on DownloadQueueStatus {
  bool get isTerminal => switch (this) {
    DownloadQueueStatus.completed ||
    DownloadQueueStatus.failed ||
    DownloadQueueStatus.cancelled => true,
    _ => false,
  };

  String get label => switch (this) {
    DownloadQueueStatus.preparing => 'Preparing',
    DownloadQueueStatus.recovering => 'Restoring',
    DownloadQueueStatus.waiting => 'Waiting to retry',
    DownloadQueueStatus.waitingForApp => 'Waiting for app',
    DownloadQueueStatus.needsAction => 'Needs attention',
    DownloadQueueStatus.queued => 'Queued',
    DownloadQueueStatus.downloading => 'Downloading',
    DownloadQueueStatus.seeding => 'Seeding',
    DownloadQueueStatus.paused => 'Paused',
    DownloadQueueStatus.completed => 'Completed',
    DownloadQueueStatus.failed => 'Failed',
    DownloadQueueStatus.cancelled => 'Cancelled',
  };
}

enum DownloadNoticeLevel { info, warning }

enum DownloadPlanningPhase {
  discovering('Finding episodes'),
  loadingOptions('Loading download options'),
  checkingFiles('Checking files');

  final String label;

  const DownloadPlanningPhase(this.label);
}

class DownloadPlanningProgress {
  final DownloadPlanningPhase phase;
  final int? completedItems;
  final int? totalItems;
  final String activity;

  const DownloadPlanningProgress({
    required this.phase,
    this.completedItems,
    this.totalItems,
    required this.activity,
  });

  bool get isDeterminate => totalItems != null && totalItems! > 0;

  double? get fraction {
    if (!isDeterminate) return null;
    return ((completedItems ?? 0) / totalItems!).clamp(0.0, 1.0);
  }

  String get label => isDeterminate
      ? '${phase.label} · ${completedItems ?? 0}/$totalItems'
      : '${phase.label}…';
}

typedef DownloadPlanningProgressCallback =
    void Function(DownloadPlanningProgress progress);

class DownloadNotice {
  final DownloadNoticeLevel level;
  final String title;
  final String? description;

  const DownloadNotice({
    required this.level,
    required this.title,
    this.description,
  });
}

class DownloadUserError implements Exception {
  final String title;
  final String description;
  final Object? cause;
  final StackTrace? stackTrace;

  /// The connection or the source's servers failed, so the same request may
  /// succeed later.
  final bool retryable;

  const DownloadUserError({
    required this.title,
    required this.description,
    this.cause,
    this.stackTrace,
    this.retryable = false,
  });

  String? get copyPayload {
    if (cause == null) return null;
    final buffer = StringBuffer()
      ..writeln('Error: $cause')
      ..writeln('Type: ${cause.runtimeType}');
    if (stackTrace != null) {
      buffer
        ..writeln()
        ..writeln('Stack trace:')
        ..write(stackTrace);
    }
    return buffer.toString();
  }

  @override
  String toString() => '$title: $description';
}

sealed class PreparedDownloadJob {
  final SourceId source;
  final String animeTitle;
  final String displayTitle;
  final String destinationDirectory;
  final int totalBytes;

  const PreparedDownloadJob({
    required this.source,
    required this.animeTitle,
    required this.displayTitle,
    required this.destinationDirectory,
    required this.totalBytes,
  });
}

final class PreparedHttpDownloadJob extends PreparedDownloadJob {
  final HttpRecoveryRecipe? recovery;
  final String resolvedUrl;
  final String fileName;
  final int? episodeNumber;
  final Map<String, dynamic> headers;

  const PreparedHttpDownloadJob({
    required super.source,
    required super.animeTitle,
    required super.displayTitle,
    required super.destinationDirectory,
    required super.totalBytes,
    this.recovery,
    required this.resolvedUrl,
    required this.fileName,
    this.headers = const {},
    this.episodeNumber,
  });

  String get targetFilePath => path.join(destinationDirectory, fileName);

  PreparedHttpDownloadJob withAccess({
    required String url,
    required int size,
    required Map<String, dynamic> headers,
  }) => PreparedHttpDownloadJob(
    source: source,
    animeTitle: animeTitle,
    displayTitle: displayTitle,
    destinationDirectory: destinationDirectory,
    totalBytes: size,
    resolvedUrl: url,
    fileName: fileName,
    headers: headers,
    episodeNumber: episodeNumber,
    recovery: recovery,
  );
}

class TorrentReviewMetadata {
  final int? episodeNumber;
  final Resolution? resolution;
  final int? seeders;
  final String? languageLabel;
  final bool isBatch;
  final TorrentSearchConfiguration? searchConfiguration;
  final List<int> batchEpisodeNumbers;
  final Map<int, int> batchEpisodeFileSizes;

  const TorrentReviewMetadata({
    this.episodeNumber,
    this.resolution,
    this.seeders,
    this.languageLabel,
    this.isBatch = false,
    this.searchConfiguration,
    this.batchEpisodeNumbers = const [],
    this.batchEpisodeFileSizes = const {},
  });
}

final class PreparedTorrentDownloadJob extends PreparedDownloadJob {
  final Uint8List torrentData;
  final String torrentName;
  final List<int> selectedFileIndices;
  final List<String> selectedFilePaths;
  final Map<int, String> renamedFilePaths;
  final TorrentReviewMetadata? reviewMetadata;

  const PreparedTorrentDownloadJob({
    required super.source,
    required super.animeTitle,
    required super.displayTitle,
    required super.destinationDirectory,
    required super.totalBytes,
    required this.torrentData,
    required this.torrentName,
    required this.selectedFileIndices,
    required this.selectedFilePaths,
    this.renamedFilePaths = const {},
    this.reviewMetadata,
  });
}

class PreparedDownloadBatch {
  final List<PreparedDownloadJob> jobs;
  final List<DownloadNotice> notices;
  final List<TorrentEpisodeResolutionIssue> torrentEpisodeIssues;
  final List<int> unavailableEpisodeNumbers;

  const PreparedDownloadBatch({
    required this.jobs,
    this.notices = const [],
    this.torrentEpisodeIssues = const [],
    this.unavailableEpisodeNumbers = const [],
  });

  bool get requiresUserInteraction =>
      torrentEpisodeIssues.isNotEmpty || unavailableEpisodeNumbers.isNotEmpty;

  PreparedDownloadBatch copyWith({
    List<PreparedDownloadJob>? jobs,
    List<DownloadNotice>? notices,
    List<TorrentEpisodeResolutionIssue>? torrentEpisodeIssues,
    List<int>? unavailableEpisodeNumbers,
  }) {
    return PreparedDownloadBatch(
      jobs: jobs ?? this.jobs,
      notices: notices ?? this.notices,
      torrentEpisodeIssues: torrentEpisodeIssues ?? this.torrentEpisodeIssues,
      unavailableEpisodeNumbers:
          unavailableEpisodeNumbers ?? this.unavailableEpisodeNumbers,
    );
  }
}

class EnqueuedDownloadsResult {
  final int queuedCount;
  final List<DownloadNotice> notices;
  final String? batchId;

  const EnqueuedDownloadsResult({
    required this.queuedCount,
    this.notices = const [],
    this.batchId,
  });
}

/// Live torrent-only swarm stats sourced from libtorrent. Present only for
/// torrent downloads; HTTP downloads leave [DownloadQueueItem.torrentStats]
/// null.
class TorrentLiveStats {
  final double uploadBytesPerSecond;
  final int numSeeds;
  final int numPeers;
  final int listSeeds;
  final int listPeers;
  final int totalUploaded;

  const TorrentLiveStats({
    required this.uploadBytesPerSecond,
    required this.numSeeds,
    required this.numPeers,
    required this.listSeeds,
    required this.listPeers,
    required this.totalUploaded,
  });

  static const zero = TorrentLiveStats(
    uploadBytesPerSecond: 0,
    numSeeds: 0,
    numPeers: 0,
    listSeeds: 0,
    listPeers: 0,
    totalUploaded: 0,
  );
}

class TorrentFileProgress {
  final String path;
  final int totalBytes;
  final int downloadedBytes;
  final bool isActive;

  const TorrentFileProgress({
    required this.path,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.isActive,
  });

  bool get isComplete => totalBytes > 0 && downloadedBytes >= totalBytes;
  double get progress =>
      totalBytes <= 0 ? 0 : downloadedBytes.clamp(0, totalBytes) / totalBytes;
}

class DownloadQueueItem {
  final String id;
  final String batchId;
  final SourceId source;
  final String animeTitle;
  final String displayTitle;
  final String destinationDirectory;
  final DownloadQueueStatus status;
  final int totalBytes;
  final int downloadedBytes;
  final double bytesPerSecond;
  final String? errorTitle;
  final String? errorDescription;
  final String? errorCopyPayload;
  final DateTime createdAt;
  final List<String> filePaths;
  final TorrentLiveStats? torrentStats;
  final List<TorrentFileProgress> torrentFiles;
  final bool seedingTargetReached;

  /// Downloaded with the torrent engine rather than over HTTP.
  final bool isTorrent;

  const DownloadQueueItem({
    required this.id,
    required this.batchId,
    required this.source,
    required this.animeTitle,
    required this.displayTitle,
    required this.destinationDirectory,
    required this.status,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.bytesPerSecond,
    required this.createdAt,
    this.filePaths = const [],
    this.errorTitle,
    this.errorDescription,
    this.errorCopyPayload,
    this.torrentStats,
    this.torrentFiles = const [],
    this.seedingTargetReached = false,
    this.isTorrent = false,
  });

  bool get isSeedingPhase =>
      status == DownloadQueueStatus.seeding ||
      (status == DownloadQueueStatus.paused &&
          isTorrent &&
          totalBytes > 0 &&
          downloadedBytes >= totalBytes);

  double get progress =>
      totalBytes <= 0 ? 0 : downloadedBytes.clamp(0, totalBytes) / totalBytes;

  DownloadQueueItem copyWith({
    DownloadQueueStatus? status,
    int? totalBytes,
    int? downloadedBytes,
    double? bytesPerSecond,
    String? errorTitle,
    String? errorDescription,
    String? errorCopyPayload,
    bool clearError = false,
    List<String>? filePaths,
    TorrentLiveStats? torrentStats,
    List<TorrentFileProgress>? torrentFiles,
    bool? seedingTargetReached,
  }) {
    return DownloadQueueItem(
      id: id,
      batchId: batchId,
      source: source,
      animeTitle: animeTitle,
      displayTitle: displayTitle,
      destinationDirectory: destinationDirectory,
      status: status ?? this.status,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      createdAt: createdAt,
      filePaths: filePaths ?? this.filePaths,
      errorTitle: clearError ? null : (errorTitle ?? this.errorTitle),
      errorDescription: clearError
          ? null
          : (errorDescription ?? this.errorDescription),
      errorCopyPayload: clearError
          ? null
          : (errorCopyPayload ?? this.errorCopyPayload),
      torrentStats: torrentStats ?? this.torrentStats,
      torrentFiles: torrentFiles ?? this.torrentFiles,
      seedingTargetReached: seedingTargetReached ?? this.seedingTargetReached,
      isTorrent: isTorrent,
    );
  }
}

class DownloadBatchQueue {
  final String id;
  final String title;
  final SourceId source;
  final DateTime createdAt;
  final List<String> itemIds;

  const DownloadBatchQueue({
    required this.id,
    required this.title,
    required this.source,
    required this.createdAt,
    required this.itemIds,
  });

  DownloadBatchQueue copyWith({
    String? title,
    SourceId? source,
    List<String>? itemIds,
  }) {
    return DownloadBatchQueue(
      id: id,
      title: title ?? this.title,
      source: source ?? this.source,
      createdAt: createdAt,
      itemIds: itemIds ?? this.itemIds,
    );
  }
}

class DownloadManagerState {
  final List<DownloadQueueItem> items;
  final List<DownloadBatchQueue> batches;
  final String? activeBatchId;

  const DownloadManagerState({
    this.items = const [],
    this.batches = const [],
    this.activeBatchId,
  });

  DownloadManagerState copyWith({
    List<DownloadQueueItem>? items,
    List<DownloadBatchQueue>? batches,
    String? activeBatchId,
    bool clearActiveBatchId = false,
  }) {
    return DownloadManagerState(
      items: items ?? this.items,
      batches: batches ?? this.batches,
      activeBatchId: clearActiveBatchId
          ? null
          : (activeBatchId ?? this.activeBatchId),
    );
  }
}

class DownloadRequest {
  final AnilistAnimeBase anime;
  final SourceId source;
  final int startEpisode;
  final int endEpisode;
  final List<int> episodeNumbers;
  final String downloadFolder;
  final String fileTitle;
  final int? fileSeasonNumber;
  final Resolution resolution;
  final Language language;
  final bool allowAudioFallback;
  final bool allowQualityFallback;

  DownloadRequest({
    required this.anime,
    required this.source,
    required this.startEpisode,
    required this.endEpisode,
    List<int>? episodeNumbers,
    required this.downloadFolder,
    required this.fileTitle,
    this.fileSeasonNumber,
    required this.resolution,
    required this.language,
    this.allowAudioFallback = true,
    this.allowQualityFallback = true,
  }) : episodeNumbers = _normalizedEpisodeNumbers(
         episodeNumbers,
         startEpisode,
         endEpisode,
       );
}

List<int> _normalizedEpisodeNumbers(
  List<int>? episodeNumbers,
  int startEpisode,
  int endEpisode,
) {
  final episodes =
      episodeNumbers ??
      [
        for (var episode = startEpisode; episode <= endEpisode; episode++)
          episode,
      ];
  return episodes.where((episode) => episode > 0).toSet().toList()..sort();
}

/// Refreshing a link needs the app's browser, which needs the app open.
class SourceNeedsAppException implements Exception {
  const SourceNeedsAppException();

  @override
  String toString() => 'SourceNeedsAppException';
}

/// Android refused to start the download service because the app is in the
/// background and holds no exemption (or the `dataSync` budget is spent), or
/// background downloads are turned off.
class DownloadServiceStartNotAllowed implements Exception {
  final String message;

  const DownloadServiceStartNotAllowed(this.message);

  @override
  String toString() => 'DownloadServiceStartNotAllowed: $message';
}
