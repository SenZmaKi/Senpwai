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

  /// Plans AnimeHeaven matches resolved by its installed extension.
  final ExtensionDownloadPlanner? _animeheavenExtensionPlanner;
  final AnimePaheDownloadPlanner _animepahePlanner;
  final TokyoInsiderDownloadPlanner _tokyoinsiderPlanner;
  final NyaaDownloadPlanner _nyaaPlanner;

  AnimeDownloadCoordinator({
    AnimeHeavenDownloadPlanner? animeheavenPlanner,
    AnimePaheDownloadPlanner? animepahePlanner,
    TokyoInsiderDownloadPlanner? tokyoinsiderPlanner,
    NyaaDownloadPlanner? nyaaPlanner,
    DownloadTargetPlanner? targetPlanner,
    ExtensionSourceClient? animeheavenExtension,
  }) : _animeheavenExtensionPlanner = animeheavenExtension == null
           ? null
           : ExtensionDownloadPlanner(
               animeheavenExtension,
               jobSource: AnimeSource.animeheaven,
               targetPlanner: targetPlanner,
             ),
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
           nyaaPlanner ?? NyaaDownloadPlanner(targetPlanner: targetPlanner),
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
    animepahe.AnimeResult? animepaheMatch,
    tokyoinsider.AnimeResult? tokyoinsiderMatch,
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    return switch (request.source) {
      AnimeSource.animeheaven => _planAnimeheaven(
        request,
        animeheavenMatch,
        onProgress,
      ),
      AnimeSource.animepahe => _animepahePlanner.plan(
        request: request,
        animeMatch: animepaheMatch,
        onProgress: onProgress,
      ),
      AnimeSource.tokyoinsider => _tokyoinsiderPlanner.plan(
        request: request,
        animeMatch: tokyoinsiderMatch,
        onProgress: onProgress,
      ),
      AnimeSource.nyaa => _nyaaPlanner.plan(request, onProgress: onProgress),
    };
  }

  /// The match's type says which implementation resolved it.
  Future<PreparedDownloadBatch> _planAnimeheaven(
    DownloadRequest request,
    Object? match,
    DownloadPlanningProgressCallback? onProgress,
  ) => switch ((match, _animeheavenExtensionPlanner)) {
    (animeheaven.AnimeResult match, _) => _animeheavenPlanner.plan(
      request: request,
      animeMatch: match,
      onProgress: onProgress,
    ),
    (ExtensionAnime? match, final planner?) => planner.plan(
      request: request,
      anime: match,
      onProgress: onProgress,
    ),
    (null, null) => _animeheavenPlanner.plan(
      request: request,
      animeMatch: null,
      onProgress: onProgress,
    ),
    _ => throw const DownloadUserError(
      title: 'AnimeHeaven unavailable',
      description:
          'The AnimeHeaven extension that found this anime is no longer '
          'installed. Reopen the anime page.',
    ),
  };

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
