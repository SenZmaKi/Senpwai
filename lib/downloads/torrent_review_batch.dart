import 'package:senpwai/downloads/models.dart';

/// The batch a torrent review confirms: the auto-planned jobs with every
/// episode in [overrides] replaced, whether it was a single-episode job, part
/// of a season pack or an unresolved issue.
PreparedDownloadBatch resolveReviewedBatch(
  PreparedDownloadBatch batch,
  Map<int, PreparedTorrentDownloadJob> overrides,
) {
  final jobs = <PreparedDownloadJob>[];
  final replaced = <int>{};
  for (final job in batch.jobs) {
    if (job is PreparedTorrentDownloadJob) {
      final trimmed = _withoutOverridden(job, overrides);
      if (trimmed == null) continue;
      if (!identical(trimmed, job)) {
        jobs.add(trimmed);
        continue;
      }
      final episode = job.reviewMetadata?.episodeNumber;
      if (episode != null && overrides.containsKey(episode)) {
        jobs.add(overrides[episode]!);
        replaced.add(episode);
        continue;
      }
    }
    jobs.add(job);
  }
  // Overrides for unresolved issues and for episodes cut out of a pack.
  for (final MapEntry(key: episode, value: override) in overrides.entries) {
    if (!replaced.contains(episode)) jobs.add(override);
  }
  return batch.copyWith(jobs: jobs, torrentEpisodeIssues: const []);
}

PreparedTorrentDownloadJob? _withoutOverridden(
  PreparedTorrentDownloadJob job,
  Map<int, PreparedTorrentDownloadJob> overrides,
) {
  final meta = job.reviewMetadata;
  if (meta == null || !meta.isBatch || meta.batchEpisodeNumbers.isEmpty) {
    return job;
  }
  final overriddenEpisodes = meta.batchEpisodeNumbers
      .where(overrides.containsKey)
      .toSet();
  if (overriddenEpisodes.isEmpty) return job;

  final selectedFileIndices = <int>[];
  final selectedFilePaths = <String>[];
  final renamedFilePaths = <int, String>{};
  final remainingEpisodes = <int>[];
  final remainingFileSizes = <int, int>{};
  var totalBytes = 0;

  for (var i = 0; i < meta.batchEpisodeNumbers.length; i++) {
    final episodeNumber = meta.batchEpisodeNumbers[i];
    if (overriddenEpisodes.contains(episodeNumber)) continue;
    if (i >= job.selectedFileIndices.length ||
        i >= job.selectedFilePaths.length) {
      continue;
    }
    final fileIndex = job.selectedFileIndices[i];
    selectedFileIndices.add(fileIndex);
    selectedFilePaths.add(job.selectedFilePaths[i]);
    final renamedPath = job.renamedFilePaths[fileIndex];
    if (renamedPath != null) {
      renamedFilePaths[fileIndex] = renamedPath;
    }
    remainingEpisodes.add(episodeNumber);
    final fileSize = meta.batchEpisodeFileSizes[episodeNumber] ?? 0;
    remainingFileSizes[episodeNumber] = fileSize;
    totalBytes += fileSize;
  }

  if (remainingEpisodes.isEmpty) return null;
  return PreparedTorrentDownloadJob(
    source: job.source,
    animeTitle: job.animeTitle,
    displayTitle: job.displayTitle,
    destinationDirectory: job.destinationDirectory,
    totalBytes: totalBytes > 0 ? totalBytes : job.totalBytes,
    torrentData: job.torrentData,
    torrentName: job.torrentName,
    selectedFileIndices: selectedFileIndices,
    selectedFilePaths: selectedFilePaths,
    renamedFilePaths: renamedFilePaths,
    reviewMetadata: TorrentReviewMetadata(
      episodeNumber: meta.episodeNumber,
      resolution: meta.resolution,
      seeders: meta.seeders,
      languageLabel: meta.languageLabel,
      isBatch: meta.isBatch,
      searchConfiguration: meta.searchConfiguration,
      batchEpisodeNumbers: remainingEpisodes,
      batchEpisodeFileSizes: remainingFileSizes,
    ),
  );
}
