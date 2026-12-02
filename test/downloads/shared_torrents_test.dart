import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/planners/shared_torrents.dart';

final _pack = Uint8List.fromList([1, 2, 3]);
final _other = Uint8List.fromList([4, 5, 6]);

PreparedTorrentDownloadJob _episode(
  int episode, {
  Uint8List? torrent,
  int? fileIndex,
  bool knownEpisode = true,
}) => PreparedTorrentDownloadJob(
  source: const SourceId('example/torrents'),
  animeTitle: 'Fool Night',
  displayTitle: 'Fool Night E${episode.toString().padLeft(2, '0')}.mkv',
  destinationDirectory: '/anime',
  totalBytes: episode * 100,
  torrentData: torrent ?? _pack,
  torrentName: '[Group] Fool Night (01-12)',
  selectedFileIndices: [fileIndex ?? episode - 1],
  selectedFilePaths: ['/anime/Fool Night E$episode.mkv'],
  renamedFilePaths: {(fileIndex ?? episode - 1): 'Fool Night E$episode.mkv'},
  reviewMetadata: TorrentReviewMetadata(
    episodeNumber: knownEpisode ? episode : null,
    seeders: 7,
  ),
);

void main() {
  test('episodes from the same torrent become one pack job', () {
    final jobs = mergeSharedTorrentJobs([
      _episode(3),
      _episode(2),
      _episode(4, torrent: _other),
    ]);

    expect(jobs, hasLength(2));
    final pack = jobs.first as PreparedTorrentDownloadJob;
    expect(pack.selectedFileIndices, [1, 2]);
    expect(pack.selectedFilePaths, [
      '/anime/Fool Night E2.mkv',
      '/anime/Fool Night E3.mkv',
    ]);
    expect(pack.renamedFilePaths.keys, unorderedEquals([1, 2]));
    expect(pack.totalBytes, 500);
    expect(pack.reviewMetadata?.isBatch, isTrue);
    expect(pack.reviewMetadata?.batchEpisodeNumbers, [2, 3]);
    expect(pack.reviewMetadata?.batchEpisodeFileSizes, {2: 200, 3: 300});
    expect(pack.reviewMetadata?.seeders, 7);
    expect((jobs.last as PreparedTorrentDownloadJob).torrentData, _other);
  });

  test('a season pack absorbs episodes planned from the same torrent', () {
    final season = PreparedTorrentDownloadJob(
      source: const SourceId('example/torrents'),
      animeTitle: 'Fool Night',
      displayTitle: '[Group] Fool Night (01-12)',
      destinationDirectory: '/anime',
      totalBytes: 300,
      torrentData: _pack,
      torrentName: '[Group] Fool Night (01-12)',
      selectedFileIndices: const [0, 1],
      selectedFilePaths: const [
        '/anime/Fool Night E1.mkv',
        '/anime/Fool Night E2.mkv',
      ],
      reviewMetadata: const TorrentReviewMetadata(
        isBatch: true,
        batchEpisodeNumbers: [1, 2],
        batchEpisodeFileSizes: {1: 100, 2: 200},
      ),
    );

    final jobs = mergeSharedTorrentJobs([season, _episode(3)]);

    final pack = jobs.single as PreparedTorrentDownloadJob;
    expect(pack.selectedFileIndices, [0, 1, 2]);
    expect(pack.reviewMetadata?.batchEpisodeNumbers, [1, 2, 3]);
    expect(pack.totalBytes, 600);
  });

  test('jobs whose episodes are unknown are left alone', () {
    final jobs = mergeSharedTorrentJobs([
      _episode(1, knownEpisode: false),
      _episode(2),
    ]);

    expect(jobs, hasLength(2));
  });
}
