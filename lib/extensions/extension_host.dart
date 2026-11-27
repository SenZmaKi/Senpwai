import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/nyaa_recovery.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/sources/animeheaven.dart' as animeheaven;
import 'package:senpwai/sources/animepahe.dart' as animepahe;
import 'package:senpwai/sources/tokyoinsider.dart' as tokyoinsider;

/// Every operation that talks to a source site. The app only reaches sources
/// through this boundary so they can run outside the UI isolate.
abstract interface class ExtensionHost {
  static ExtensionHost? _instance;

  static ExtensionHost get instance =>
      _instance ??
      (throw StateError('ExtensionHost.instance must be set first.'));

  static set instance(ExtensionHost host) => _instance = host;

  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    AnimeSource source,
    SourcePreferences preferences,
  );

  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  );

  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    animeheaven.AnimeResult? animeheavenMatch,
    animepahe.AnimeResult? animepaheMatch,
    tokyoinsider.AnimeResult? tokyoinsiderMatch,
    DownloadPlanningProgressCallback? onProgress,
  });

  Future<List<NyaaManualSearchCandidate>> searchNyaaManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    NyaaManualSearchFilters filters,
  });

  Future<PreparedTorrentDownloadJob> planManualNyaaEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required NyaaManualSearchCandidate candidate,
  });

  /// Re-resolves an expired direct link using the job's recovery recipe.
  Future<PreparedHttpDownloadJob> refreshHttp(PreparedHttpDownloadJob job);

  Future<void> clearHttpCache();

  Future<void> clearNetworkSession();
}

class ExtensionHostException implements Exception {
  final String message;

  /// The runtime itself failed, so the same request may succeed later.
  final bool retryable;

  const ExtensionHostException(this.message, {this.retryable = false});

  @override
  String toString() => 'ExtensionHostException: $message';
}
