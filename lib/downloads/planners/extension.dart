import 'dart:io';

import 'package:dio/dio.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/anitomy/anitomy.dart' as anitomy_parser;
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/planners/fallback_notice_collector.dart';
import 'package:senpwai/downloads/target_path_planner.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/connectivity.dart';
import 'package:senpwai/shared/net/download/download.dart';
import 'package:senpwai/shared/net/download/shared.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/shared/parallel.dart';
import 'package:senpwai/sources/shared/shared.dart';

final _log = Logger('senpwai.downloads.planners.extension');

/// How often an episode's links are fetched before its servers are given up
/// on. Sources that hand out a random server per request usually recover on
/// the first retry.
const _maxLinkRequests = 5;

/// [candidates] are in preference order. Later ones are only tried when an
/// earlier one's undeclared quality is rejected after probing or its server
/// can't be reached.
typedef _EpisodeLinks = ({
  int number,
  ExtensionEpisode episode,
  List<ExtensionLink> candidates,
});

/// Plans direct downloads from an extension source. The extension only lists
/// episodes and links; choosing a variant, fallbacks, file names and probing
/// stay here.
class ExtensionDownloadPlanner {
  final ExtensionSourceClient _source;

  /// The source jobs are recorded under.
  final SourceId jobSource;
  final DownloadTargetPlanner _targetPlanner;

  /// Overrides the manifest's `maxConcurrentEpisodes`.
  final int? maxConcurrentEpisodes;

  ExtensionDownloadPlanner(
    this._source, {
    required this.jobSource,
    this.maxConcurrentEpisodes,
    DownloadTargetPlanner? targetPlanner,
  }) : _targetPlanner = targetPlanner ?? const DownloadTargetPlanner();

  int get _concurrency =>
      maxConcurrentEpisodes ?? _source.source.maxConcurrentEpisodes;

  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    required ExtensionAnime? anime,
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    final requestedEpisodes = request.episodeNumbers;
    if (requestedEpisodes.isEmpty) return const PreparedDownloadBatch(jobs: []);
    if (anime == null) {
      throw DownloadUserError(
        title: '${_source.name} unavailable',
        description:
            'This anime does not currently have a ${_source.name} '
            'match.',
      );
    }
    void report(
      DownloadPlanningPhase phase,
      String activity, {
      int? done,
      int? total,
    }) => onProgress?.call(
      DownloadPlanningProgress(
        phase: phase,
        completedItems: done,
        totalItems: total,
        activity: activity,
      ),
    );

    report(DownloadPlanningPhase.discovering, 'Finding episodes');
    final episodesByNumber = <int, ExtensionEpisode>{};
    for (final episode in await _source.episodes(
      anime,
      from: requestedEpisodes.first,
      to: requestedEpisodes.last,
    )) {
      // Fractional numbers are recaps outside AniList's numbering.
      if (episode.number case final int number) {
        episodesByNumber.putIfAbsent(number, () => episode);
      }
    }
    throwIfRequestScopeCancelled();
    final missingEpisodes = [
      for (final number in requestedEpisodes)
        if (!episodesByNumber.containsKey(number)) number,
    ];
    final episodes = [
      for (final number in requestedEpisodes)
        if (episodesByNumber[number] case final episode?)
          (number: number, episode: episode),
    ];
    if (episodes.isEmpty) {
      throw DownloadUserError(
        title: 'No episodes found',
        description:
            '${_source.name} could not find any episodes in the requested '
            'range.',
      );
    }

    final fallbackNotices = FallbackNoticeCollector(sourceName: _source.name);
    var loaded = 0;
    report(
      DownloadPlanningPhase.loadingOptions,
      'Loading episode links',
      done: loaded,
      total: episodes.length,
    );
    final episodeLinks = await parallelMapOrdered(
      episodes,
      maxConcurrent: _concurrency,
      operation: (entry) async {
        throwIfRequestScopeCancelled();
        final links = await _source.links(anime, entry.episode);
        report(
          DownloadPlanningPhase.loadingOptions,
          'Loaded episode ${entry.number} links',
          done: ++loaded,
          total: episodes.length,
        );
        return (number: entry.number, episode: entry.episode, links: links);
      },
    );
    final selected = <_EpisodeLinks>[];
    for (final (:number, :episode, :links) in episodeLinks) {
      final candidates = _candidates(links, request);
      if (candidates.isEmpty) {
        missingEpisodes.add(number);
        if (links.isNotEmpty) fallbackNotices.recordSkipped(number, request);
      } else {
        selected.add((
          number: number,
          episode: episode,
          candidates: candidates,
        ));
      }
    }
    if (selected.isEmpty) {
      throw const DownloadUserError(
        title: 'No matching downloads',
        description:
            'No episodes offer the requested audio and quality with your '
            'fallback settings.',
      );
    }

    final deadHosts = <String>{};
    var checked = 0;
    report(
      DownloadPlanningPhase.checkingFiles,
      'Checking download files',
      done: checked,
      total: selected.length,
    );
    final jobs = await parallelMapOrdered<_EpisodeLinks, PreparedDownloadJob?>(
      selected,
      maxConcurrent: _concurrency,
      operation: (selection) async {
        throwIfRequestScopeCancelled();
        final job = await _prepare(
          request,
          anime,
          selection,
          fallbackNotices,
          deadHosts,
        );
        final number = selection.number;
        if (job == null) missingEpisodes.add(number);
        report(
          DownloadPlanningPhase.checkingFiles,
          job == null
              ? 'Skipped episode $number: requested quality unavailable'
              : 'Checked episode $number',
          done: ++checked,
          total: selected.length,
        );
        return job;
      },
    );
    final matchingJobs = jobs.nonNulls.toList();
    if (matchingJobs.isEmpty) {
      throw const DownloadUserError(
        title: 'Requested quality unavailable',
        description:
            'No episodes offer the requested quality. Quality fallback is '
            'disabled.',
      );
    }
    missingEpisodes.sort();
    return PreparedDownloadBatch(
      jobs: matchingJobs,
      notices: fallbackNotices.build(),
      unavailableEpisodeNumbers: missingEpisodes,
    );
  }

  /// Gives [job] fresh access to the exact file it was planned with. Never
  /// substitutes another quality, audio track or file.
  Future<PreparedHttpDownloadJob> refresh(PreparedHttpDownloadJob job) async {
    final recipe = job.recovery;
    if (recipe == null || recipe.linkLocator == null) {
      throw const DownloadUserError(
        title: 'Download link expired',
        description:
            'This download has no saved source selection. Choose it again '
            'from the anime page.',
      );
    }
    final anime = ExtensionAnime(
      id: recipe.animeLocator,
      title: job.animeTitle,
    );
    final episodes = await _source.episodes(
      anime,
      from: recipe.episode,
      to: recipe.episode,
    );
    final episode = _exact(episodes.where((e) => e.number == recipe.episode));
    final deadHosts = <String>{};
    final failedHosts = <String>{};
    for (var requests = 1; ; requests++) {
      final links = await _source.links(anime, episode);
      final link = _exact(links.where((l) => l.id == recipe.linkLocator));
      // Same identity, but the extension may now describe another file.
      if (link.audio?.name != recipe.language ||
          (link.resolution != null &&
              link.resolution!.name != recipe.resolution)) {
        throw const DownloadUserError(
          title: 'Source file changed',
          description:
              'The source now offers a different file. Choose a replacement '
              'from the anime page.',
        );
      }
      final direct = await _source.resolve(link);
      try {
        final target = await _probe(direct, deadHosts);
        return _refreshed(job, recipe, link, direct, target);
      } on _ServerUnreachable catch (error) {
        if (!failedHosts.add(error.host) || requests >= _maxLinkRequests) {
          throw _unreachableError();
        }
        _logRetry(recipe.episode, error.host, requests);
      }
    }
  }

  PreparedHttpDownloadJob _refreshed(
    PreparedHttpDownloadJob job,
    HttpRecoveryRecipe recipe,
    ExtensionLink link,
    DirectLink direct,
    ResolvedDownloadTarget target,
  ) {
    final fileName = link.fileName ?? target.suggestedFileName;
    if (recipe.sourceFileName.isNotEmpty && fileName != recipe.sourceFileName) {
      throw const DownloadUserError(
        title: 'Source file changed',
        description:
            'The source now offers a different file. Choose a replacement '
            'from the anime page.',
      );
    }
    return job.withAccess(
      url: target.resolvedUrl,
      size: target.sizeBytes,
      headers: direct.headers,
    );
  }

  /// The first candidate of [selection] whose probed file the request
  /// allows, or null after recording the skip. When only unreachable servers
  /// are left, the links are fetched again for as long as the source hands
  /// out servers not yet seen failing.
  Future<PreparedHttpDownloadJob?> _prepare(
    DownloadRequest request,
    ExtensionAnime anime,
    _EpisodeLinks selection,
    FallbackNoticeCollector fallbackNotices,
    Set<String> deadHosts,
  ) async {
    var candidates = selection.candidates;
    // Other episodes may have found a host dead first, so repeats are judged
    // per episode.
    final failedHosts = <String>{};
    for (var requests = 1; ; requests++) {
      _ServerUnreachable? unreachable;
      var newlyFailed = false;
      for (final link in candidates) {
        try {
          final job = await _prepareLink(
            request,
            anime,
            selection.number,
            link,
            fallbackNotices,
            deadHosts,
          );
          if (job != null) return job;
        } on _ServerUnreachable catch (error) {
          unreachable = error;
          newlyFailed |= failedHosts.add(error.host);
        }
      }
      if (unreachable == null) {
        fallbackNotices.recordSkipped(selection.number, request);
        return null;
      }
      if (!newlyFailed || requests >= _maxLinkRequests) {
        throw _unreachableError();
      }
      _logRetry(selection.number, unreachable.host, requests);
      throwIfRequestScopeCancelled();
      candidates = _candidates(
        await _source.links(anime, selection.episode),
        request,
      );
      if (candidates.isEmpty) throw _unreachableError();
    }
  }

  /// Resolves and probes [link]. Null when its undeclared quality turns out
  /// to be one the request does not allow.
  Future<PreparedHttpDownloadJob?> _prepareLink(
    DownloadRequest request,
    ExtensionAnime anime,
    int number,
    ExtensionLink link,
    FallbackNoticeCollector fallbackNotices,
    Set<String> deadHosts,
  ) async {
    final direct = await _source.resolve(link);
    throwIfRequestScopeCancelled();
    final target = await _probe(direct, deadHosts);
    throwIfRequestScopeCancelled();
    final sourceFileName = link.fileName ?? target.suggestedFileName ?? '';
    // Without a declared quality only the file reveals it, so fallback is
    // checked here.
    final resolution =
        link.resolution ??
        anitomy_parser.parseFilename(sourceFileName).resolution ??
        parseResolution(sourceFileName);
    if (link.resolution == null &&
        !request.allowQualityFallback &&
        resolution != request.resolution) {
      return null;
    }
    if (resolution != null && resolution != request.resolution) {
      fallbackNotices.recordQuality(
        episodeNumber: number,
        requested: '${request.resolution}',
        selected: '$resolution',
      );
    }
    if (link.audio != request.language) {
      fallbackNotices.recordAudio(
        episodeNumber: number,
        requested: '${request.language}',
        selected: link.audio?.toString() ?? 'unknown',
      );
    }
    final planned = _targetPlanner.planEpisodeFile(
      directory: request.downloadFolder,
      jobTitle: request.fileTitle,
      episodeNumber: number,
      seasonNumber: request.fileSeasonNumber,
      sourceFileName: sourceFileName,
      resolvedUrl: target.resolvedUrl,
      suggestedFileName: target.suggestedFileName,
      contentType: target.contentType,
    );
    return PreparedHttpDownloadJob(
      recovery: HttpRecoveryRecipe(
        animeLocator: anime.id,
        episode: number,
        sourceFileName: sourceFileName,
        resolution: resolution?.name,
        language: link.audio?.name,
        linkLocator: link.id,
      ),
      source: jobSource,
      animeTitle: request.anime.title.display,
      displayTitle: planned.fileName,
      destinationDirectory: planned.directory,
      totalBytes: target.sizeBytes,
      resolvedUrl: target.resolvedUrl,
      fileName: planned.fileName,
      headers: direct.headers,
      episodeNumber: number,
    );
  }

  /// Eligible links, preferring the requested audio and then the closest
  /// declared quality. Links with an undeclared quality are checked after
  /// probing.
  static List<ExtensionLink> _candidates(
    List<ExtensionLink> links,
    DownloadRequest request,
  ) {
    final eligible = links
        .where(
          (link) =>
              (request.allowAudioFallback || link.audio == request.language) &&
              (request.allowQualityFallback ||
                  link.resolution == null ||
                  link.resolution == request.resolution),
        )
        .toList();
    if (eligible.isEmpty) return const [];
    final exactAudio = [
      for (final link in eligible)
        if (link.audio == request.language) link,
    ];
    final unknownAudio = [
      for (final link in eligible)
        if (link.audio == null) link,
    ];
    final pool = exactAudio.isNotEmpty
        ? exactAudio
        : (unknownAudio.isNotEmpty ? unknownAudio : eligible);
    int distance(ExtensionLink link) => link.resolution == null
        ? 1 << 30
        : (link.resolution!.value - request.resolution.value).abs();
    return [...pool]..sort((a, b) => distance(a).compareTo(distance(b)));
  }

  /// Probes [direct]'s file, skipping hosts in [deadHosts]. A server that
  /// can't be reached while the device is online joins [deadHosts]; offline
  /// fails right away.
  static Future<ResolvedDownloadTarget> _probe(
    DirectLink direct,
    Set<String> deadHosts,
  ) async {
    final host = Uri.parse(direct.url).host;
    if (deadHosts.contains(host)) throw _ServerUnreachable(host);
    try {
      return await Download.probeSingleFile(
        url: direct.url,
        headers: direct.headers,
      );
    } on DioException catch (error) {
      if (!_isConnectionFailure(error)) rethrow;
      if (!await hasValidInternetConnection()) {
        throw DownloadUserError(
          title: 'No internet connection',
          description:
              'Could not check the download files because the device is '
              'offline. Try again once you are back online.',
          cause: error,
          stackTrace: error.stackTrace,
          retryable: true,
        );
      }
      deadHosts.add(host);
      throw _ServerUnreachable(host);
    }
  }

  static bool _isConnectionFailure(DioException error) =>
      error.response == null &&
      (error.error is SocketException ||
          switch (error.type) {
            DioExceptionType.connectionError ||
            DioExceptionType.connectionTimeout ||
            DioExceptionType.receiveTimeout => true,
            _ => false,
          });

  DownloadUserError _unreachableError() => DownloadUserError(
    title: '${_source.name} servers unreachable',
    description:
        '${_source.name} only offered download servers that could not be '
        'reached. Try again later.',
    retryable: true,
  );

  void _logRetry(int episode, String host, int requests) =>
      _log.warningWithMetadata(
        'Download server unreachable, fetching links again',
        metadata: {
          'source': _source.name,
          'episode': episode,
          'host': host,
          'request': requests,
        },
      );

  static T _exact<T>(Iterable<T> matches) {
    final values = matches.toList();
    if (values.length != 1) {
      throw const DownloadUserError(
        title: 'Selected file unavailable',
        description:
            'The exact saved file could not be identified. Retry later or '
            'choose a replacement from the anime page.',
      );
    }
    return values.single;
  }
}

/// [host] couldn't be reached while the device was online.
class _ServerUnreachable implements Exception {
  final String host;

  const _ServerUnreachable(this.host);
}
