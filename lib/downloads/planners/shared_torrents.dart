import 'package:flutter/foundation.dart';
import 'package:senpwai/downloads/models.dart';

/// Merges jobs that download from the same torrent into one.
///
/// Episodes planned one by one can resolve to the same torrent, typically a
/// pack the broad search found. The runtime allows one job per torrent, so it
/// would reject the whole batch. The merged job selects each episode's file
/// and is shaped like a season pack, so torrent review can still split it.
/// Jobs whose episodes can't be told apart are left as they are.
List<PreparedDownloadJob> mergeSharedTorrentJobs(
  List<PreparedDownloadJob> jobs,
) {
  final groups = <List<PreparedTorrentDownloadJob>>[];
  final merged = <PreparedDownloadJob>[];
  for (final job in jobs) {
    if (job is! PreparedTorrentDownloadJob) {
      merged.add(job);
      continue;
    }
    final group = groups
        .where((group) => listEquals(group.first.torrentData, job.torrentData))
        .firstOrNull;
    if (group != null) {
      group.add(job);
      continue;
    }
    final created = [job];
    groups.add(created);
    // Placeholder at the group's first position, replaced below.
    merged.add(job);
  }
  for (final group in groups) {
    if (group.length < 2) continue;
    final replacement = _merge(group);
    final index = merged.indexOf(group.first);
    if (replacement == null) {
      merged.insertAll(index + 1, group.skip(1));
    } else {
      merged[index] = replacement;
    }
  }
  return merged;
}

typedef _EpisodeFile = ({int episode, int fileIndex, String path, int size});

PreparedTorrentDownloadJob? _merge(List<PreparedTorrentDownloadJob> group) {
  final files = <int, _EpisodeFile>{};
  for (final job in group) {
    final entries = _episodeFiles(job);
    if (entries == null) return null;
    for (final entry in entries) {
      files.putIfAbsent(entry.fileIndex, () => entry);
    }
  }
  final ordered = files.values.toList()
    ..sort((a, b) => a.episode.compareTo(b.episode));
  final first = group.first;
  final meta = first.reviewMetadata;
  return PreparedTorrentDownloadJob(
    source: first.source,
    animeTitle: first.animeTitle,
    displayTitle: first.torrentName,
    destinationDirectory: first.destinationDirectory,
    totalBytes: ordered.fold(0, (sum, file) => sum + file.size),
    torrentData: first.torrentData,
    torrentName: first.torrentName,
    selectedFileIndices: [for (final file in ordered) file.fileIndex],
    selectedFilePaths: [for (final file in ordered) file.path],
    renamedFilePaths: {for (final job in group) ...job.renamedFilePaths},
    reviewMetadata: TorrentReviewMetadata(
      resolution: meta?.resolution,
      seeders: meta?.seeders,
      languageLabel: meta?.languageLabel,
      isBatch: true,
      searchConfiguration: meta?.searchConfiguration,
      batchEpisodeNumbers: [for (final file in ordered) file.episode],
      batchEpisodeFileSizes: {
        for (final file in ordered) file.episode: file.size,
      },
    ),
  );
}

/// The episode behind each selected file, or null when that isn't known.
List<_EpisodeFile>? _episodeFiles(PreparedTorrentDownloadJob job) {
  final meta = job.reviewMetadata;
  final episodes = meta?.batchEpisodeNumbers ?? const <int>[];
  if (episodes.isNotEmpty) {
    if (episodes.length != job.selectedFileIndices.length ||
        episodes.length != job.selectedFilePaths.length) {
      return null;
    }
    return [
      for (var i = 0; i < episodes.length; i++)
        (
          episode: episodes[i],
          fileIndex: job.selectedFileIndices[i],
          path: job.selectedFilePaths[i],
          size: meta!.batchEpisodeFileSizes[episodes[i]] ?? 0,
        ),
    ];
  }
  final episode = meta?.episodeNumber;
  if (episode == null ||
      job.selectedFileIndices.length != 1 ||
      job.selectedFilePaths.length != 1) {
    return null;
  }
  return [
    (
      episode: episode,
      fileIndex: job.selectedFileIndices.single,
      path: job.selectedFilePaths.single,
      size: job.totalBytes,
    ),
  ];
}
