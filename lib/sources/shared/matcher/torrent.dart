import 'dart:math' as math;

import 'package:logging/logging.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/anitomy/anitomy.dart' as anitomy_parser;
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/sources/shared/fuzzy.dart';
import 'package:senpwai/sources/shared/shared.dart';

final _log = Logger("senpwai.sources.torrent.matcher");

// ─── Data classes ────────────────────────────────────────────────────────────

/// Configuration shared across all TorrentMatcher public methods.
class TorrentMatchParams {
  final Resolution preferredResolution;
  final Language preferredLanguage;

  const TorrentMatchParams({
    required this.preferredResolution,
    required this.preferredLanguage,
  });
}

class ScoredTorrentResult {
  final double score;
  final Resolution resolution;
  final TorrentResult result;
  final bool isCompleteSeason;
  final String searchQuery;
  final bool isBroadSearch;

  const ScoredTorrentResult({
    required this.result,
    required this.score,
    required this.resolution,
    required this.isCompleteSeason,
    required this.searchQuery,
    this.isBroadSearch = false,
  });

  @override
  String toString() =>
      'ScoredTorrentResult(filename: ${result.title}, score: $score, '
      'resolution: $resolution, isCompleteSeason: $isCompleteSeason, '
      'searchQuery: $searchQuery)';
}

class TorrentEpisodeMatch {
  final int episodeNumber;

  /// Sorted by score descending.
  final List<ScoredTorrentResult> matches;

  const TorrentEpisodeMatch({
    required this.episodeNumber,
    required this.matches,
  });

  @override
  String toString() =>
      'TorrentEpisodeMatch(episodeNumber: $episodeNumber, matchCount: ${matches.length})';
}

// ─── Search term helpers ─────────────────────────────────────────────────────

/// Splits a title into its base name and optional season number by delegating
/// to anitomy, which already knows how to extract season info from strings
/// like "Jujutsu Kaisen Season 2" or "Attack on Titan S3".
({String baseTitle, int? seasonNumber}) _parseSeasonFromTitle(String title) {
  final parsed = anitomy_parser.parseFilename(title);
  return (baseTitle: parsed.title ?? title, seasonNumber: parsed.season);
}

String _pad(int n) => n.toString().padLeft(2, '0');

final _segmentSuffixPattern = RegExp(
  r'(?:\s*[-:]\s*|\s+)(?:(?:part|pt|cour)\s*(\d{1,3})|(\d{1,3})(?:st|nd|rd|th)\s*(?:part|cour))$',
  caseSensitive: false,
);

String stripTorrentSegmentMarker(String title) {
  final trimmed = title.trim();
  return trimmed.replaceFirst(_segmentSuffixPattern, '').trim();
}

List<String> expandTorrentTitleCandidates(Iterable<String> titleCandidates) {
  final variants = <String>[];

  void add(String candidate) {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty || variants.contains(trimmed)) return;
    variants.add(trimmed);
  }

  for (final candidate in titleCandidates) {
    add(candidate);
    final parsed = _parseSeasonFromTitle(candidate);
    add(parsed.baseTitle);
    final stripped = stripTorrentSegmentMarker(candidate);
    add(stripped);
    add(_parseSeasonFromTitle(stripped).baseTitle);
  }
  return variants;
}

bool matchesPreferredTorrentLanguage(
  anitomy_parser.AnitomyParseResult parsed,
  Language preferredLanguage,
) {
  final signal = classifyTorrentLanguageSignal(parsed);
  if (signal == TorrentLanguageSignal.dualAudio) {
    return true;
  }
  return switch (preferredLanguage) {
    Language.japanese => signal != TorrentLanguageSignal.dubbed,
    Language.english => signal != TorrentLanguageSignal.subbed,
  };
}

enum TorrentLanguageSignal { dubbed, subbed, dualAudio, unknown }

String _normalizeTorrentMarker(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

TorrentLanguageSignal classifyTorrentLanguageSignal(
  anitomy_parser.AnitomyParseResult parsed,
) {
  final normalizedAudioTerms = parsed.audioTerms.map(_normalizeTorrentMarker);
  if (normalizedAudioTerms.any((value) => value.contains('dualaudio'))) {
    return TorrentLanguageSignal.dualAudio;
  }

  final normalizedSubtitles = parsed.subtitles.map(_normalizeTorrentMarker);
  if (normalizedSubtitles.any((value) => value.contains('dub'))) {
    return TorrentLanguageSignal.dubbed;
  }
  if (normalizedSubtitles.any((value) => value.contains('sub'))) {
    return TorrentLanguageSignal.subbed;
  }

  return TorrentLanguageSignal.unknown;
}

/// Returns the torrent search terms to use when looking for a complete season/batch pack.
///
/// For each title candidate generates both `S02 complete` and `Season 2 complete`
/// variants so searches run concurrently against each.
List<String> _seasonSearchTerms(String title) {
  final (:baseTitle, :seasonNumber) = _parseSeasonFromTitle(title);
  if (seasonNumber == null) return ['$title complete'];
  return [
    '$baseTitle S${_pad(seasonNumber)} complete',
    '$baseTitle Season $seasonNumber complete',
  ];
}

/// Returns the torrent search terms to use when looking for a movie.
///
/// Movies are uploaded as the film itself with no "complete" suffix, so the
/// bare title is used.
List<String> _movieSearchTerms(String title) => [title];

/// Returns the torrent search terms to use when looking for a specific episode.
///
/// Uses bare `$title $paddedEp` (e.g. "Boku no Hero Academia 01") because
/// most Torrent uploads follow the `[Group] Title - 01 [resolution].ext` pattern
/// where the episode number is a standalone token. Explicit labels like
/// "E01" or "Episode 1" are not commonly used in torrent filenames and return
/// empty results.
List<String> _episodeSearchTerms(String title, int episodeNumber) {
  final (:baseTitle, :seasonNumber) = _parseSeasonFromTitle(title);
  final paddedEp = _pad(episodeNumber);
  if (seasonNumber == null) {
    return ['$title $paddedEp'];
  }
  return [
    '$baseTitle S${_pad(seasonNumber)}E$paddedEp',
    '$baseTitle S${_pad(seasonNumber)} $paddedEp',
  ];
}

String preferredTorrentEpisodeSearchTerm(
  Iterable<String> titleCandidates,
  int episodeNumber,
) {
  final expanded = expandTorrentTitleCandidates(titleCandidates);
  if (expanded.isEmpty) {
    return episodeNumber.toString();
  }
  return _episodeSearchTerms(expanded.first, episodeNumber).first;
}

List<String> buildTorrentBroadEpisodeSearchTerms(String title) {
  final (:baseTitle, :seasonNumber) = _parseSeasonFromTitle(title);
  final queries = <String>[];

  void add(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty || queries.contains(trimmed)) return;
    queries.add(trimmed);
  }

  add(title);
  add(baseTitle);
  add('$title complete');
  add('$baseTitle complete');

  if (seasonNumber != null) {
    final paddedSeason = _pad(seasonNumber);
    add('$baseTitle S$paddedSeason');
    add('$baseTitle Season $seasonNumber');
    add('$baseTitle S$paddedSeason complete');
    add('$baseTitle Season $seasonNumber complete');
  }

  return queries;
}

// ─── Validation ──────────────────────────────────────────────────────────────

typedef _Candidate = ({
  TorrentResult result,
  Resolution resolution,
  bool isCompleteSeason,
  String searchQuery,
  bool isBroadSearch,
});

int _bestTitleScore(List<String> titleCandidates, String parsedTitle) =>
    expandTorrentTitleCandidates(titleCandidates)
        .map((candidate) => titleSimilarity(candidate, parsedTitle))
        .reduce((a, b) => a > b ? a : b);

/// Returns [resolution] + [isCompleteSeason] when the parsed filename is a
/// valid match, or `null` when it should be discarded.
({Resolution resolution, bool isCompleteSeason})? _validateParsed({
  required anitomy_parser.AnitomyParseResult parsed,
  required List<String> titleCandidates,
  required Language preferredLanguage,
  required bool wantComplete,
}) {
  if (parsed.resolution == null || parsed.title == null) return null;

  if (!matchesPreferredTorrentLanguage(parsed, preferredLanguage)) {
    return null;
  }

  final bestScore = _bestTitleScore(titleCandidates, parsed.title!);
  if (bestScore < Constants.minMatchScore) return null;

  final isCompleteSeason = parsed.episode == null;
  if (wantComplete != isCompleteSeason) return null;

  return (resolution: parsed.resolution!, isCompleteSeason: isCompleteSeason);
}

// ─── Scoring ─────────────────────────────────────────────────────────────────

/// Scores and sorts [candidates] using a weighted metric:
/// - Seeders  (weight 0.375): rewards popularity.
/// - Resolution closeness (weight 0.3): rewards proximity to [preferredResolution].
/// - Size penalty (weight 0.325): penalises large files, partially pardoned for
///   high-resolution content (higher-res files are legitimately larger).
List<ScoredTorrentResult> _scoreAndSort({
  required List<_Candidate> candidates,
  required Resolution preferredResolution,
  double seedersWeight = 0.375,
  double resolutionWeight = 0.3,
  double sizeWeight = 0.325,
  double resolutionPardonFactor = 0.6,
}) {
  if (candidates.isEmpty) return [];

  final allResValues = Resolution.values
      .map((r) => r.value.toDouble())
      .toList();
  final minRes = allResValues.reduce(math.min);
  final maxRes = allResValues.reduce(math.max);
  final maxResolutionDifference = maxRes - minRes;

  final maxSeedersRaw = candidates
      .map((c) => c.result.seeders)
      .reduce(math.max);
  final maxSeedersThreshold = math.min(100, maxSeedersRaw).toDouble();

  final maxSizeThreshold = candidates
      .map((c) => c.result.sizeBytes)
      .reduce(math.max)
      .toDouble();

  return candidates.map((c) {
    final resDiff =
        (c.resolution.value.toDouble() - preferredResolution.value.toDouble())
            .abs();
    final resolutionScore = maxResolutionDifference > 0
        ? 1.0 - resDiff / maxResolutionDifference
        : 1.0;

    final seedersScore = maxSeedersThreshold > 0
        ? math.min(c.result.seeders / maxSeedersThreshold, 1.0)
        : 0.0;

    final sizePenalty = maxSizeThreshold > 0
        ? math.min(c.result.sizeBytes / maxSizeThreshold, 1.0)
        : 0.0;
    final resolutionPardon = maxResolutionDifference > 0
        ? (c.resolution.value.toDouble() - minRes) / maxResolutionDifference
        : 0.0;
    final pardonedSizePenalty =
        sizePenalty - resolutionPardon * resolutionPardonFactor;

    final score =
        -pardonedSizePenalty * sizeWeight +
        resolutionScore * resolutionWeight +
        seedersScore * seedersWeight;

    return ScoredTorrentResult(
      result: c.result,
      score: score,
      resolution: c.resolution,
      isCompleteSeason: c.isCompleteSeason,
      searchQuery: c.searchQuery,
      isBroadSearch: c.isBroadSearch,
    );
  }).toList()..sort((a, b) => b.score.compareTo(a.score));
}

// ─── Matcher ─────────────────────────────────────────────────────────────────

class TorrentMatcher {
  final TorrentSearch source;
  final bool strictSearchErrors;

  TorrentMatcher({required this.source, this.strictSearchErrors = false});

  Future<List<TorrentResult>> _search(String term, int anilistId) async {
    try {
      return await source.search(term);
    } catch (e) {
      _log.warningWithMetadata(
        "Torrent search failed",
        metadata: {"term": term, "anilistId": anilistId, "error": e.toString()},
      );
      if (strictSearchErrors) rethrow;
      return [];
    }
  }

  /// Collects and validates all [searchTerms] results into scored candidates.
  ///
  /// Shared by [matchSeason] and [matchMovie]; both look for torrents with no
  /// episode number (`wantComplete: true`) and differ only in their search terms.
  Future<List<ScoredTorrentResult>> _fetchAndScore({
    required List<String> searchTerms,
    required int anilistId,
    required List<String> titleCandidates,
    required TorrentMatchParams params,
  }) async {
    final seenUrls = <String>{};
    final candidates = <_Candidate>[];

    final searchedResults = await Future.wait(
      searchTerms.map(
        (term) async => (term: term, results: await _search(term, anilistId)),
      ),
    );
    for (final searched in searchedResults) {
      for (final result in searched.results) {
        if (!seenUrls.add(result.torrentUrl)) continue;
        if (result.seeders == 0) continue;
        final parsed = anitomy_parser.parseFilename(result.title);
        final validated = _validateParsed(
          parsed: parsed,
          titleCandidates: titleCandidates,
          preferredLanguage: params.preferredLanguage,
          wantComplete: true,
        );
        if (validated == null) continue;
        candidates.add((
          result: result,
          resolution: validated.resolution,
          isCompleteSeason: validated.isCompleteSeason,
          searchQuery: searched.term,
          isBroadSearch: false,
        ));
      }
    }

    return _scoreAndSort(
      candidates: candidates,
      preferredResolution: params.preferredResolution,
    );
  }

  /// Searches Torrent for a complete season/batch pack of [anime].
  ///
  /// For each title candidate generates both `S02 complete` and
  /// `Season 2 complete` queries and runs all of them concurrently.
  Future<List<ScoredTorrentResult>> matchSeason(
    AnilistAnimeBase<dynamic> anime,
    TorrentMatchParams params,
  ) async {
    final titleCandidates = anime.title.toTitleCandidates();
    if (titleCandidates.isEmpty) return [];
    final expandedTitleCandidates = expandTorrentTitleCandidates(
      titleCandidates,
    );

    final scored = await _fetchAndScore(
      searchTerms: expandedTitleCandidates.expand(_seasonSearchTerms).toList(),
      anilistId: anime.id,
      titleCandidates: titleCandidates,
      params: params,
    );
    _log.fineWithMetadata(
      "Torrent season matching done",
      metadata: {
        "anilistId": anime.id,
        "matchCount": scored.length,
        "topScore": scored.isNotEmpty ? scored.first.score : null,
      },
    );
    return scored;
  }

  /// Searches Torrent for a movie torrent of [anime].
  ///
  /// Uses the bare title without a "complete" suffix since movie uploads are
  /// the film itself and don't include that keyword.
  Future<List<ScoredTorrentResult>> matchMovie(
    AnilistAnimeBase<dynamic> anime,
    TorrentMatchParams params,
  ) async {
    final titleCandidates = anime.title.toTitleCandidates();
    if (titleCandidates.isEmpty) return [];
    final expandedTitleCandidates = expandTorrentTitleCandidates(
      titleCandidates,
    );

    final scored = await _fetchAndScore(
      searchTerms: expandedTitleCandidates.expand(_movieSearchTerms).toList(),
      anilistId: anime.id,
      titleCandidates: titleCandidates,
      params: params,
    );
    _log.fineWithMetadata(
      "Torrent movie matching done",
      metadata: {
        "anilistId": anime.id,
        "matchCount": scored.length,
        "topScore": scored.isNotEmpty ? scored.first.score : null,
      },
    );
    return scored;
  }

  /// Searches Torrent for individual episodes of [anime].
  ///
  /// For each requested episode number generates `S02 E01` and
  /// `Season 2 Episode 1` queries across all title candidates and fetches all
  /// of them concurrently. Episode groups themselves are also fetched in
  /// parallel.
  Future<List<TorrentEpisodeMatch>> matchEpisodes(
    AnilistAnimeBase<dynamic> anime,
    TorrentMatchParams params, {
    required List<int> episodeNumbers,
  }) async {
    if (episodeNumbers.isEmpty) return [];
    final titleCandidates = anime.title.toTitleCandidates();
    if (titleCandidates.isEmpty) return [];
    final expandedTitleCandidates = expandTorrentTitleCandidates(
      titleCandidates,
    );

    Future<TorrentEpisodeMatch> fetchEpisode(int epNum) async {
      final searchTerms = expandedTitleCandidates
          .expand((t) => _episodeSearchTerms(t, epNum))
          .toList();

      final seenUrls = <String>{};
      final candidates = <_Candidate>[];

      final searchedResults = await Future.wait(
        searchTerms.map(
          (term) async => (term: term, results: await _search(term, anime.id)),
        ),
      );
      for (final searched in searchedResults) {
        for (final result in searched.results) {
          if (!seenUrls.add(result.torrentUrl)) continue;
          if (result.seeders == 0) continue;
          final parsed = anitomy_parser.parseFilename(result.title);
          final validated = _validateParsed(
            parsed: parsed,
            titleCandidates: titleCandidates,
            preferredLanguage: params.preferredLanguage,
            wantComplete: false,
          );
          if (validated == null) continue;
          if (parsed.episode != epNum) continue;
          candidates.add((
            result: result,
            resolution: validated.resolution,
            isCompleteSeason: validated.isCompleteSeason,
            searchQuery: searched.term,
            isBroadSearch: false,
          ));
        }
      }

      return TorrentEpisodeMatch(
        episodeNumber: epNum,
        matches: _scoreAndSort(
          candidates: candidates,
          preferredResolution: params.preferredResolution,
        ),
      );
    }

    final matches = await Future.wait(episodeNumbers.map(fetchEpisode));

    _log.fineWithMetadata(
      "Torrent episode matching done",
      metadata: {
        "anilistId": anime.id,
        "episodesRequested": episodeNumbers.length,
        "episodesMatched": matches.where((m) => m.matches.isNotEmpty).length,
      },
    );
    return matches;
  }

  /// Searches Torrent for broad series-level candidates — batch packs, complete
  /// seasons, and any related individual episodes — without targeting a specific
  /// episode number. The caller is responsible for inspecting torrent contents
  /// to determine which files map to which episodes.
  Future<List<ScoredTorrentResult>> matchBroadCandidates(
    AnilistAnimeBase<dynamic> anime,
    TorrentMatchParams params,
  ) async {
    final titleCandidates = anime.title.toTitleCandidates();
    if (titleCandidates.isEmpty) return [];
    final expandedTitleCandidates = expandTorrentTitleCandidates(
      titleCandidates,
    );
    final searchTerms = expandedTitleCandidates
        .expand(buildTorrentBroadEpisodeSearchTerms)
        .toList();
    final seenUrls = <String>{};
    final candidates = <_Candidate>[];

    final searchedResults = await Future.wait(
      searchTerms.map(
        (term) async => (term: term, results: await _search(term, anime.id)),
      ),
    );
    for (final searched in searchedResults) {
      for (final result in searched.results) {
        if (!seenUrls.add(result.torrentUrl)) continue;
        if (result.seeders == 0) continue;
        final parsed = anitomy_parser.parseFilename(result.title);
        final parsedTitle = parsed.title;
        final resolution = parsed.resolution;
        if (parsedTitle == null || resolution == null) continue;
        if (!matchesPreferredTorrentLanguage(
          parsed,
          params.preferredLanguage,
        )) {
          continue;
        }
        final titleScore = _bestTitleScore(titleCandidates, parsedTitle);
        if (titleScore < Constants.minMatchScore) continue;
        final parsedEpisode = parsed.episode;
        candidates.add((
          result: result,
          resolution: resolution,
          isCompleteSeason: parsedEpisode == null,
          searchQuery: searched.term,
          isBroadSearch: true,
        ));
      }
    }

    final scored = _scoreAndSort(
      candidates: candidates,
      preferredResolution: params.preferredResolution,
    );
    _log.fineWithMetadata(
      'Torrent broad candidate search done',
      metadata: {'anilistId': anime.id, 'matchCount': scored.length},
    );
    return scored;
  }
}
