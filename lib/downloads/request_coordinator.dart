import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/nyaa_recovery.dart';
import 'package:senpwai/downloads/planners/extension.dart';
import 'package:senpwai/downloads/planners/planners.dart';
import 'package:senpwai/downloads/target_path_planner.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/sources/animeheaven.dart' as animeheaven;
import 'package:senpwai/sources/animepahe.dart' as animepahe;
import 'package:senpwai/sources/tokyoinsider.dart' as tokyoinsider;

class AnimeDownloadCoordinator {
  final AnimeHeavenDownloadPlanner _animeheavenPlanner;

  /// Plan matches resolved by the extension sources replacing built-in slots.
  final Map<AnimeSource, ExtensionDownloadPlanner> _extensionPlanners;
  final AnimePaheDownloadPlanner _animepahePlanner;
  final TokyoInsiderDownloadPlanner _tokyoinsiderPlanner;
  final NyaaDownloadPlanner _nyaaPlanner;

  AnimeDownloadCoordinator({
    AnimeHeavenDownloadPlanner? animeheavenPlanner,
    AnimePaheDownloadPlanner? animepahePlanner,
    TokyoInsiderDownloadPlanner? tokyoinsiderPlanner,
    NyaaDownloadPlanner? nyaaPlanner,
    DownloadTargetPlanner? targetPlanner,
    Map<AnimeSource, ExtensionSourceClient> extensionSources = const {},
  }) : _extensionPlanners = {
         for (final MapEntry(key: slot, value: source)
             in extensionSources.entries)
           // Torrent indexes feed the torrent planner instead.
           if (!source.source.searchesTorrents)
             slot: ExtensionDownloadPlanner(
               source,
               jobSource: slot,
               targetPlanner: targetPlanner,
             ),
       },
       _animeheavenPlanner =
           animeheavenPlanner ??
           AnimeHeavenDownloadPlanner(targetPlanner: targetPlanner),
       _animepahePlanner =
           animepahePlanner ??
           AnimePaheDownloadPlanner(targetPlanner: targetPlanner),
       _tokyoinsiderPlanner =
           tokyoinsiderPlanner ??
           TokyoInsiderDownloadPlanner(targetPlanner: targetPlanner),
       _nyaaPlanner =
           nyaaPlanner ??
           NyaaDownloadPlanner(
             targetPlanner: targetPlanner,
             source: switch (extensionSources[AnimeSource.nyaa]) {
               final source? => ExtensionTorrentSearch(source),
               null => null,
             },
           ),
       assert(
         animeheavenPlanner == null || targetPlanner == null,
         'Provide targetPlanner through animeheavenPlanner when overriding it.',
       ),
       assert(
         animepahePlanner == null || targetPlanner == null,
         'Provide targetPlanner through animepahePlanner when overriding it.',
       ),
       assert(
         tokyoinsiderPlanner == null || targetPlanner == null,
         'Provide targetPlanner through tokyoinsiderPlanner when overriding it.',
       ),
       assert(
         nyaaPlanner == null || targetPlanner == null,
         'Provide targetPlanner through nyaaPlanner when overriding it.',
       );

  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? animeheavenMatch,
    Object? animepaheMatch,
    Object? tokyoinsiderMatch,
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    final match = switch (request.source) {
      AnimeSource.animeheaven => animeheavenMatch,
      AnimeSource.animepahe => animepaheMatch,
      AnimeSource.tokyoinsider => tokyoinsiderMatch,
      AnimeSource.nyaa => null,
    };
    // The match's type says which implementation resolved it.
    if (_extensionPlanners[request.source] case final planner?
        when match is ExtensionAnime?) {
      return planner.plan(
        request: request,
        anime: match,
        onProgress: onProgress,
      );
    }
    if (match is ExtensionAnime) {
      throw DownloadUserError(
        title: '${request.source.label} unavailable',
        description:
            'The extension that found this anime is no longer installed. '
            'Reopen the anime page.',
      );
    }
    return switch (request.source) {
      AnimeSource.animeheaven => _animeheavenPlanner.plan(
        request: request,
        animeMatch: match as animeheaven.AnimeResult?,
        onProgress: onProgress,
      ),
      AnimeSource.animepahe => _animepahePlanner.plan(
        request: request,
        animeMatch: match as animepahe.AnimeResult?,
        onProgress: onProgress,
      ),
      AnimeSource.tokyoinsider => _tokyoinsiderPlanner.plan(
        request: request,
        animeMatch: match as tokyoinsider.AnimeResult?,
        onProgress: onProgress,
      ),
      AnimeSource.nyaa => _nyaaPlanner.plan(request, onProgress: onProgress),
    };
  }

  Future<List<NyaaManualSearchCandidate>> searchNyaaManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    NyaaManualSearchFilters filters = const NyaaManualSearchFilters(),
  }) {
    return _nyaaPlanner.searchManualCandidates(
      request: request,
      episodeNumber: episodeNumber,
      query: query,
      filters: filters,
    );
  }

  Future<PreparedTorrentDownloadJob> planManualNyaaEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required NyaaManualSearchCandidate candidate,
  }) {
    return _nyaaPlanner.planManualEpisode(
      request: request,
      episodeNumber: episodeNumber,
      candidate: candidate,
    );
  }
}
