import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/settings/settings.dart';

/// Every operation that runs extension code. The app only reaches sources
/// through this boundary so they run outside the UI isolate.
abstract interface class ExtensionHost {
  static ExtensionHost? _instance;

  static ExtensionHost get instance =>
      _instance ??
      (throw StateError('ExtensionHost.instance must be set first.'));

  static set instance(ExtensionHost host) => _instance = host;

  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    SourceId source,
    SourcePreferences preferences,
  );

  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  );

  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? match,
    DownloadPlanningProgressCallback? onProgress,
  });

  Future<List<TorrentManualSearchCandidate>> searchTorrentManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    TorrentManualSearchFilters filters,
  });

  Future<PreparedTorrentDownloadJob> planManualTorrentEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required TorrentManualSearchCandidate candidate,
  });

  /// Re-resolves an expired direct link using the job's recovery recipe.
  Future<PreparedHttpDownloadJob> refreshHttp(PreparedHttpDownloadJob job);

  Future<void> clearHttpCache();

  Future<void> clearNetworkSession();

  /// Picks up installed, updated or removed extensions.
  Future<void> reloadExtensions();
}

class ExtensionHostException implements Exception {
  final String message;

  /// The runtime itself failed, so the same request may succeed later.
  final bool retryable;

  const ExtensionHostException(this.message, {this.retryable = false});

  @override
  String toString() => 'ExtensionHostException: $message';
}
