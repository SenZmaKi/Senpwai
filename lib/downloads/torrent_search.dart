/// One torrent a search returned.
class TorrentResult {
  /// The release name, which the planner parses for title, episode, quality
  /// and audio.
  final String title;

  /// Where the `.torrent` file is fetched from; it also identifies the
  /// result.
  final String torrentUrl;
  final String? magnetUrl;
  final int sizeBytes;
  final DateTime publishedAt;
  final int seeders;
  final int leechers;
  final int? downloads;

  const TorrentResult({
    required this.title,
    required this.torrentUrl,
    this.magnetUrl,
    required this.sizeBytes,
    required this.publishedAt,
    required this.seeders,
    required this.leechers,
    this.downloads,
  });

  @override
  String toString() =>
      'TorrentResult(title: $title, torrentUrl: $torrentUrl, '
      'sizeBytes: $sizeBytes, seeders: $seeders)';
}

/// Searches one torrent index. Matching, scoring and file selection stay in
/// the planner; a search only returns the index's first page.
abstract interface class TorrentSearch {
  Future<List<TorrentResult>> search(String query);
}
