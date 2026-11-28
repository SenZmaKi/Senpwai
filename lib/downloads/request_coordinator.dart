import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/planners/extension.dart';
import 'package:senpwai/downloads/planners/torrent.dart';
import 'package:senpwai/downloads/target_path_planner.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/extensions/js/extension_source.dart';

/// Plans downloads with the installed source a request names. Runs in the
/// extension worker.
class AnimeDownloadCoordinator {
  final List<ExtensionSourceClient> sources;

  /// The user's per-source limits; unset sources use their manifest's.
  final Map<SourceId, int> maxConcurrentEpisodes;
  final DownloadTargetPlanner targetPlanner;

  const AnimeDownloadCoordinator({
    this.sources = const [],
    this.maxConcurrentEpisodes = const {},
    this.targetPlanner = const DownloadTargetPlanner(),
  });

  /// [match] is the `ExtensionAnime` an episode source matched; torrent
  /// indexes search again while planning and need none.
  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? match,
    DownloadPlanningProgressCallback? onProgress,
  }) {
    final client = _client(request.source);
    if (client.source.searchesTorrents) {
      return _torrentPlanner(client).plan(request, onProgress: onProgress);
    }
    if (match is! ExtensionAnime?) {
      throw ArgumentError.value(match, 'match', 'Expected an ExtensionAnime');
    }
    return ExtensionDownloadPlanner(
      client,
      jobSource: request.source,
      maxConcurrentEpisodes: maxConcurrentEpisodes[request.source],
      targetPlanner: targetPlanner,
    ).plan(request: request, anime: match, onProgress: onProgress);
  }

  Future<List<TorrentManualSearchCandidate>> searchTorrentManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    TorrentManualSearchFilters filters = const TorrentManualSearchFilters(),
  }) => _torrentPlanner(_client(request.source)).searchManualCandidates(
    request: request,
    episodeNumber: episodeNumber,
    query: query,
    filters: filters,
  );

  Future<PreparedTorrentDownloadJob> planManualTorrentEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required TorrentManualSearchCandidate candidate,
  }) => _torrentPlanner(_client(request.source)).planManualEpisode(
    request: request,
    episodeNumber: episodeNumber,
    candidate: candidate,
  );

  TorrentDownloadPlanner _torrentPlanner(ExtensionSourceClient client) {
    if (!client.source.searchesTorrents) {
      throw DownloadUserError(
        title: '${client.name} is not a torrent index',
        description: 'Choose a torrent source to search for torrents.',
      );
    }
    return TorrentDownloadPlanner(
      source: ExtensionTorrentSearch(client),
      jobSource: SourceId(client.key),
      targetPlanner: targetPlanner,
    );
  }

  ExtensionSourceClient _client(SourceId source) =>
      sources.where((client) => SourceId(client.key) == source).firstOrNull ??
      (throw DownloadUserError(
        title: 'Source not installed',
        description:
            'The extension providing ${source.value} is not installed. '
            'Install it from Settings → Extensions or choose another source.',
      ));
}
