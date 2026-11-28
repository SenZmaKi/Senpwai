import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/anilist/enums.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/torrent.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/downloads/anime_download_session.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/sources/shared/matcher/torrent.dart';
import 'package:senpwai/sources/shared/shared.dart';

import '../support/support.dart';

const _torrents = SourceId('example/torrents');

void main() {
  setUpAll(() async {
    await setupTestApp();
  });

  group('TorrentDownloadSourceResolver', () {
    test(
      'TV search rejects unrelated results and accepts matching releases',
      () async {
        final source = _FakeSource();
        final resolver = TorrentDownloadSourceResolver(source: source);
        const anime = AnilistAnime(
          id: 1,
          title: AnilistTitle(romaji: 'Death Note'),
          genres: [],
        );
        source.title = '[Group] Naruto - 01 [1080p].mkv';
        final unrelated = await resolver.resolve(anime);
        expect(unrelated.noMatch, isTrue);
        expect(
          AnimeDownloadSessionState(
            anime: anime,
            matches: ResolvedSourceMatches({_torrents: unrelated}),
          ).isSourceAvailable(_torrents),
          isFalse,
        );
        source.title = '[Group] Death Note - 01 [1080p].mkv';
        final matching = await resolver.resolve(anime);
        expect(matching.isMatched, isTrue);
        expect(
          AnimeDownloadSessionState(
            anime: anime,
            matches: ResolvedSourceMatches({_torrents: matching}),
          ).isSourceAvailable(_torrents),
          isTrue,
        );
      },
    );

    test('resolves movies through parsed torrent movie matches', () async {
      final resolver = TorrentDownloadSourceResolver(
        source: _FakeSource(),
        matcher: _FakeTorrentMatcher(matches: [_scoredMovieResult()]),
      );

      final result = await resolver.resolve(_movie());

      expect(result.isMatched, isTrue);
      expect(result.result, isTrue);
    });

    test('rejects movies when no parsed Torrent movie match exists', () async {
      final resolver = TorrentDownloadSourceResolver(
        source: _FakeSource(),
        matcher: _FakeTorrentMatcher(matches: const []),
      );

      final result = await resolver.resolve(_movie());

      expect(result.isFailed, isTrue);
      expect(result.error, 'No movie match found');
    });
  });
}

AnilistAnime _movie() => const AnilistAnime(
  id: 21519,
  title: AnilistTitle(
    romaji: 'Kimi no Na wa.',
    english: 'Your Name.',
    native: '君の名は。',
  ),
  format: AnilistFormat.movie,
  genres: [],
);

ScoredTorrentResult _scoredMovieResult() => ScoredTorrentResult(
  result: TorrentResult(
    title: '[Judas] Kimi no Na wa (Your Name) [BD 1080p] (Movie)',
    torrentUrl: 'https://index.example/download/1.torrent',
    magnetUrl: 'magnet:?xt=urn:btih:1',
    sizeBytes: 1024,
    publishedAt: DateTime(2026),
    seeders: 1,
    leechers: 0,
    downloads: 1,
  ),
  score: 1,
  resolution: Resolution.res1080p,
  isCompleteSeason: true,
  searchQuery: 'Kimi no Na wa.',
);

class _FakeTorrentMatcher extends TorrentMatcher {
  final List<ScoredTorrentResult> matches;

  _FakeTorrentMatcher({required this.matches}) : super(source: _FakeSource());

  @override
  Future<List<ScoredTorrentResult>> matchMovie(
    AnilistAnimeBase<dynamic> anime,
    TorrentMatchParams params,
  ) async {
    return matches;
  }
}

class _FakeSource implements TorrentSearch {
  String title = '';
  @override
  Future<List<TorrentResult>> search(String query) async => [
    TorrentResult(
      title: title,
      torrentUrl: 'https://index.example/download/1.torrent',
      magnetUrl: 'magnet:?xt=urn:btih:1',
      sizeBytes: 1024,
      publishedAt: DateTime(2026),
      seeders: 1,
      leechers: 0,
      downloads: 1,
    ),
  ];
}
