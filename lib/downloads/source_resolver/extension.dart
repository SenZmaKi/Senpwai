import 'package:collection/collection.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/source_resolver/shared.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/sources/shared/fuzzy.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';
import 'package:senpwai/sources/shared/shared.dart' show Constants;

final _log = Logger('senpwai.downloads.source_resolver.extension');

/// Leading results per search whose details are fetched when no result title
/// equals an AniList title. Sites sometimes list a show under an unusual
/// English name, which otherwise lets a subset title such as a sequel win.
const _detailLookupsPerSearch = 3;

typedef ExtensionSourceMatch = SourceMatch<ExtensionAnime>;

typedef _SearchResults = ({String title, List<ExtensionAnime> results});

/// Matches an AniList anime against an extension source's search results.
/// Scoring stays in the app; the extension only fetches.
class ExtensionSourceResolver {
  final ExtensionSourceClient _source;

  ExtensionSourceResolver(this._source);

  Future<SourceMatchState<ExtensionAnime>> resolve(AnilistAnimeBase anime) =>
      resolveScoredSourceMatch(
        sourceName: _source.name,
        logger: _log,
        loadMatches: () => match(anime),
      );

  Future<List<ExtensionSourceMatch>> match(AnilistAnimeBase anime) async {
    final titleCandidates = anime.title.toTitleCandidates();
    if (titleCandidates.isEmpty) return [];
    Object? searchError;
    var searchResults = await Future.wait(
      titleCandidates.map((title) async {
        try {
          return (title: title, results: await _source.search(title));
        } catch (error) {
          searchError = error;
          _log.warningWithMetadata(
            'Extension search failed for title candidate',
            metadata: {
              'source': _source.name,
              'title': title,
              'error': '$error',
            },
          );
          return (title: title, results: <ExtensionAnime>[]);
        }
      }),
    );

    var matches = _score(searchResults, titleCandidates, anime);
    final top = matches.firstOrNull?.result;
    if (top != null &&
        !_hasExactTitle(top, titleCandidates) &&
        _source.hasDetails) {
      searchResults = await _withDetails(searchResults);
      matches = _score(searchResults, titleCandidates, anime);
    }
    if (searchError != null &&
        (matches.isEmpty || matches.first.score < Constants.minMatchScore)) {
      throw searchError!;
    }
    return matches;
  }

  List<ExtensionSourceMatch> _score(
    List<_SearchResults> searchResults,
    List<String> titleCandidates,
    AnilistAnimeBase anime,
  ) {
    final matches = <ExtensionSourceMatch>[];
    final seen = <String>{};
    for (final (:title, :results) in searchResults) {
      for (final result in results) {
        if (!seen.add(result.id)) continue;
        matches.add(
          SourceMatch(
            result: result,
            score: result.titles
                .map((title) => bestTitleScore(titleCandidates, title))
                .max,
            matchedTitle: title,
          ),
        );
      }
    }
    final referenceLength = titleCandidates.map((t) => t.length).min;
    int lengthGap(ExtensionSourceMatch match) =>
        (maxBy(
                  match.result.titles,
                  (title) => bestTitleScore(titleCandidates, title),
                )!.length -
                referenceLength)
            .abs();
    // Release metadata ranks plausible title matches, but never promotes one
    // below the title threshold.
    int eligible(ExtensionSourceMatch match) =>
        match.score >= Constants.minMatchScore ? 1 : 0;
    int sameYear(ExtensionSourceMatch match) =>
        match.result.year == null || anime.seasonYear == null
        ? 0
        : (match.result.year == anime.seasonYear ? 1 : -1);
    int sameSeason(ExtensionSourceMatch match) =>
        match.result.season == null || anime.season == null
        ? 0
        : (match.result.season == anime.season!.name ? 1 : -1);
    matches.sort(
      (a, b) => [
        eligible(b).compareTo(eligible(a)),
        sameYear(b).compareTo(sameYear(a)),
        sameSeason(b).compareTo(sameSeason(a)),
        b.score.compareTo(a.score),
        lengthGap(a).compareTo(lengthGap(b)),
      ].firstWhere((order) => order != 0, orElse: () => 0),
    );
    return matches;
  }

  bool _hasExactTitle(ExtensionAnime result, List<String> titleCandidates) {
    final candidates = titleCandidates.map(normalizeTitle).toSet();
    return result.titles.map(normalizeTitle).any(candidates.contains);
  }

  /// Looks up details in the source's own result order, since score order is
  /// exactly what an inflated subset title distorts.
  Future<List<_SearchResults>> _withDetails(
    List<_SearchResults> searchResults,
  ) async {
    final lookups = <String, Future<ExtensionAnime>>{};
    for (final (title: _, :results) in searchResults) {
      for (final result in results.take(_detailLookupsPerSearch)) {
        lookups.putIfAbsent(result.id, () => _details(result));
      }
    }
    final enriched = {
      for (final result in await Future.wait(lookups.values)) result.id: result,
    };
    return [
      for (final (:title, :results) in searchResults)
        (
          title: title,
          results: [
            for (final result in results) enriched[result.id] ?? result,
          ],
        ),
    ];
  }

  Future<ExtensionAnime> _details(ExtensionAnime result) async {
    try {
      return await _source.details(result);
    } catch (error) {
      _log.warningWithMetadata(
        'Extension detail lookup failed',
        metadata: {'source': _source.name, 'id': result.id, 'error': '$error'},
      );
      return result;
    }
  }
}
