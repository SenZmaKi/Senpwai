import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/anilist/enums.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/nyaa.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/downloads/anime_download_session.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/sources/shared/matcher/nyaa.dart';
import 'package:senpwai/sources/shared/shared.dart';

import '../support/support.dart';

void main() {
  setUpAll(() async {
    await setupTestApp();
  });

  group('NyaaDownloadSourceResolver', () {
    test(
      'TV search rejects unrelated results and accepts matching releases',
      () async {
        final source = _FakeSource();
        final resolver = NyaaDownloadSourceResolver(source: source);
        final allSources = DownloadSourceResolver(
          settings: const SourcePreferences(enabledSources: {AnimeSource.nyaa}),
          nyaaResolver: resolver,
        );
        const anime = AnilistAnime(
          id: 1,
          title: AnilistTitle(romaji: 'Death Note'),
          genres: [],
        );
        source.title = '[Group] Naruto - 01 [1080p].mkv';
        final unrelated = await resolver.resolve(anime);
        expect(unrelated.noMatch, isTrue);
        final unrelatedMatches = await allSources.resolveAll(anime);
        expect(unrelatedMatches.nyaaMatch.noMatch, isTrue);
        expect(
          AnimeDownloadSessionState(
            anime: anime,
            nyaaMatch: unrelatedMatches.nyaaMatch,
          ).isSourceAvailable(AnimeSource.nyaa),
          isFalse,
        );
        source.title = '[Group] Death Note - 01 [1080p].mkv';
        expect((await resolver.resolve(anime)).isMatched, isTrue);
        final matchingSources = await allSources.resolveAll(anime);
        expect(
          AnimeDownloadSessionState(
            anime: anime,
            nyaaMatch: matchingSources.nyaaMatch,
          ).isSourceAvailable(AnimeSource.nyaa),
          isTrue,
        );
      },
    );

    test('resolves movies through parsed Nyaa movie matches', () async {
      final resolver = NyaaDownloadSourceResolver(
        matcher: _FakeNyaaMatcher(matches: [_scoredMovieResult()]),
      );

      final result = await resolver.resolve(_movie());

      expect(result.isMatched, isTrue);
      expect(result.result, isTrue);
    });

    test('rejects movies when no parsed Nyaa movie match exists', () async {
      final resolver = NyaaDownloadSourceResolver(
        matcher: _FakeNyaaMatcher(matches: const []),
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

ScoredNyaaResult _scoredMovieResult() => ScoredNyaaResult(
  result: TorrentResult(
    title: '[Judas] Kimi no Na wa (Your Name) [BD 1080p] (Movie)',
    torrentUrl: 'https://nyaa.si/download/1.torrent',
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

class _FakeNyaaMatcher extends NyaaMatcher {
  final List<ScoredNyaaResult> matches;

  _FakeNyaaMatcher({required this.matches});

  @override
  Future<List<ScoredNyaaResult>> matchMovie(
    AnilistAnimeBase<dynamic> anime,
    NyaaMatchParams params,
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
      torrentUrl: 'https://nyaa.si/download/1.torrent',
      magnetUrl: 'magnet:?xt=urn:btih:1',
      sizeBytes: 1024,
      publishedAt: DateTime(2026),
      seeders: 1,
      leechers: 0,
      downloads: 1,
    ),
  ];
}
