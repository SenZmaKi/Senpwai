import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/sources/shared/matcher/torrent.dart';
import 'package:senpwai/sources/shared/shared.dart';

enum TorrentManualSearchSort { smart, seeders, newest, size }

extension TorrentManualSearchSortExtension on TorrentManualSearchSort {
  String get label => switch (this) {
    TorrentManualSearchSort.smart => 'Best match',
    TorrentManualSearchSort.seeders => 'Seeders',
    TorrentManualSearchSort.newest => 'Newest',
    TorrentManualSearchSort.size => 'Size',
  };
}

extension TorrentLanguageSignalExtension on TorrentLanguageSignal {
  String get label => switch (this) {
    TorrentLanguageSignal.dualAudio => 'Dual audio',
    TorrentLanguageSignal.dubbed => 'Dubbed',
    TorrentLanguageSignal.subbed => 'Subbed',
    TorrentLanguageSignal.unknown => 'Unknown audio',
  };
}

enum TorrentBatchMode { any, batchOnly, singleOnly }

extension TorrentBatchModeExtension on TorrentBatchMode {
  String get label => switch (this) {
    TorrentBatchMode.any => 'Any',
    TorrentBatchMode.batchOnly => 'Batches only',
    TorrentBatchMode.singleOnly => 'Single episodes only',
  };
}

class TorrentManualSearchFilters {
  // Server-side filters (passed into search API).
  final bool exactEpisodeOnly;
  final bool sameSeasonOnly;
  final bool preferredLanguageOnly;
  final TorrentManualSearchSort sort;

  // Frontend-only filters (applied after results return).
  final Set<Resolution> resolutions;
  final Set<TorrentLanguageSignal> languageSignals;
  final TorrentBatchMode batchMode;
  final int minSeeders;
  final int? minSizeBytes;
  final int? maxSizeBytes;

  const TorrentManualSearchFilters({
    this.exactEpisodeOnly = true,
    this.sameSeasonOnly = true,
    this.preferredLanguageOnly = true,
    this.sort = TorrentManualSearchSort.smart,
    this.resolutions = const {},
    this.languageSignals = const {},
    this.batchMode = TorrentBatchMode.any,
    this.minSeeders = 0,
    this.minSizeBytes,
    this.maxSizeBytes,
  });

  TorrentManualSearchFilters copyWith({
    bool? exactEpisodeOnly,
    bool? sameSeasonOnly,
    bool? preferredLanguageOnly,
    TorrentManualSearchSort? sort,
    Set<Resolution>? resolutions,
    Set<TorrentLanguageSignal>? languageSignals,
    TorrentBatchMode? batchMode,
    int? minSeeders,
    int? minSizeBytes,
    int? maxSizeBytes,
    bool clearMinSize = false,
    bool clearMaxSize = false,
  }) {
    return TorrentManualSearchFilters(
      exactEpisodeOnly: exactEpisodeOnly ?? this.exactEpisodeOnly,
      sameSeasonOnly: sameSeasonOnly ?? this.sameSeasonOnly,
      preferredLanguageOnly:
          preferredLanguageOnly ?? this.preferredLanguageOnly,
      sort: sort ?? this.sort,
      resolutions: resolutions ?? this.resolutions,
      languageSignals: languageSignals ?? this.languageSignals,
      batchMode: batchMode ?? this.batchMode,
      minSeeders: minSeeders ?? this.minSeeders,
      minSizeBytes: clearMinSize ? null : (minSizeBytes ?? this.minSizeBytes),
      maxSizeBytes: clearMaxSize ? null : (maxSizeBytes ?? this.maxSizeBytes),
    );
  }

  /// Number of filters that diverge from the inert default state.
  /// Sort is excluded — it's not a filter, it's an ordering.
  int get activeCount {
    var n = 0;
    if (!exactEpisodeOnly) n++;
    if (!sameSeasonOnly) n++;
    if (!preferredLanguageOnly) n++;
    if (resolutions.isNotEmpty) n++;
    if (languageSignals.isNotEmpty) n++;
    if (batchMode != TorrentBatchMode.any) n++;
    if (minSeeders > 0) n++;
    if (minSizeBytes != null || maxSizeBytes != null) n++;
    return n;
  }

  /// Apply client-side filters to a candidate list. Server-side filters
  /// (exactEpisode, sameSeason, preferredLanguage) are assumed to have
  /// already been applied during the search call.
  List<TorrentManualSearchCandidate> applyClientSide(
    Iterable<TorrentManualSearchCandidate> input,
  ) {
    return input.where((c) {
      if (resolutions.isNotEmpty) {
        if (c.resolution == null || !resolutions.contains(c.resolution)) {
          return false;
        }
      }
      if (languageSignals.isNotEmpty &&
          !languageSignals.contains(c.languageSignal)) {
        return false;
      }
      switch (batchMode) {
        case TorrentBatchMode.batchOnly:
          if (!c.isBatch) return false;
          break;
        case TorrentBatchMode.singleOnly:
          if (c.isBatch) return false;
          break;
        case TorrentBatchMode.any:
          break;
      }
      if (c.result.seeders < minSeeders) return false;
      final size = c.result.sizeBytes;
      if (minSizeBytes != null && size < minSizeBytes!) return false;
      if (maxSizeBytes != null && size > maxSizeBytes!) return false;
      return true;
    }).toList();
  }
}

class TorrentSearchConfiguration {
  final String query;
  final TorrentManualSearchFilters filters;

  const TorrentSearchConfiguration({
    required this.query,
    this.filters = const TorrentManualSearchFilters(),
  });
}

class TorrentEpisodeResolutionIssue {
  final int episodeNumber;
  final String title;
  final String description;
  final TorrentSearchConfiguration searchConfiguration;

  const TorrentEpisodeResolutionIssue({
    required this.episodeNumber,
    required this.title,
    required this.description,
    required this.searchConfiguration,
  });

  String get initialQuery => searchConfiguration.query;
}

class TorrentManualSearchCandidate {
  final TorrentResult result;
  final int? parsedEpisodeNumber;
  final int? parsedSeasonNumber;
  final Resolution? resolution;
  final TorrentLanguageSignal languageSignal;
  final double titleScore;
  final bool matchesRequestedEpisode;
  final bool matchesRequestedSeason;
  final bool matchesPreferredLanguage;
  final bool isBatch;
  final double smartScore;
  final String searchQuery;

  const TorrentManualSearchCandidate({
    required this.result,
    required this.parsedEpisodeNumber,
    required this.parsedSeasonNumber,
    required this.resolution,
    required this.languageSignal,
    required this.titleScore,
    required this.matchesRequestedEpisode,
    required this.matchesRequestedSeason,
    required this.matchesPreferredLanguage,
    required this.isBatch,
    required this.smartScore,
    required this.searchQuery,
  });
}
