import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/torrent_review_batch.dart';

void main() {
  PreparedTorrentDownloadJob job(
    String name, {
    int? episode,
    List<int> pack = const [],
  }) => PreparedTorrentDownloadJob(
    source: const SourceId('example/torrents'),
    animeTitle: 'Frieren',
    displayTitle: name,
    destinationDirectory: '/anime/frieren',
    totalBytes: 10,
    torrentData: Uint8List(0),
    torrentName: name,
    selectedFileIndices: [for (var i = 0; i < pack.length; i++) i],
    selectedFilePaths: [for (final number in pack) 'E$number.mkv'],
    reviewMetadata: TorrentReviewMetadata(
      episodeNumber: episode ?? pack.firstOrNull,
      isBatch: pack.isNotEmpty,
      batchEpisodeNumbers: pack,
      batchEpisodeFileSizes: {for (final number in pack) number: 5},
    ),
  );

  List<String> names(PreparedDownloadBatch batch) => [
    for (final job in batch.jobs)
      (job as PreparedTorrentDownloadJob).torrentName,
  ];

  List<int> packEpisodes(PreparedDownloadBatch batch) =>
      (batch.jobs.first as PreparedTorrentDownloadJob)
          .reviewMetadata!
          .batchEpisodeNumbers;

  final packBatch = PreparedDownloadBatch(
    jobs: [
      job('pack', pack: [1, 2, 3]),
    ],
  );

  test('replaces one episode of a pack', () {
    final resolved = resolveReviewedBatch(packBatch, {
      2: job('two', episode: 2),
    });
    expect(names(resolved), ['pack', 'two']);
    expect(packEpisodes(resolved), [1, 3]);
  });

  test('replaces the episode a pack is labelled with', () {
    final resolved = resolveReviewedBatch(packBatch, {
      1: job('one', episode: 1),
    });
    expect(names(resolved), ['pack', 'one']);
    expect(packEpisodes(resolved), [2, 3]);
  });

  test('replaces every episode of a pack', () {
    final resolved = resolveReviewedBatch(packBatch, {
      1: job('one', episode: 1),
      2: job('two', episode: 2),
      3: job('three', episode: 3),
    });
    expect(names(resolved), ['one', 'two', 'three']);
  });

  test('replaces single episodes and resolves issues once', () {
    final resolved = resolveReviewedBatch(
      // Episode 2 started as an unresolved issue.
      PreparedDownloadBatch(jobs: [job('auto-1', episode: 1)]),
      {1: job('manual-1', episode: 1), 2: job('manual-2', episode: 2)},
    );
    expect(names(resolved), ['manual-1', 'manual-2']);
    expect(resolved.torrentEpisodeIssues, isEmpty);
  });
}
