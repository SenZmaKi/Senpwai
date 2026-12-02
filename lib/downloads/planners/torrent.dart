import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:libtorrent_dart/libtorrent_dart.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/anilist/enums.dart';
import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/anitomy/anitomy.dart' as anitomy_parser;
import 'package:senpwai/downloads/planners/shared_torrents.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/torrent_network_settings.dart';
import 'package:senpwai/downloads/torrent_search.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/downloads/target_path_planner.dart';
import 'package:senpwai/shared/net/capped_bytes.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/sources/shared/matcher/torrent.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';
import 'package:senpwai/sources/shared/shared.dart';

bool looksLikeVideoFile(String filePath) {
  const videoExtensions = {
    '3g2',
    '3gp',
    'asf',
    'avi',
    'dv',
    'flv',
    'gxf',
    'm2ts',
    'm4a',
    'm4b',
    'm4p',
    'm4r',
    'm4v',
    'mkv',
    'mov',
    'mp4',
    'mpd',
    'mpeg',
    'mpg',
    'mxf',
    'nut',
    'ogm',
    'ogv',
    'swf',
    'ts',
    'vob',
    'webm',
    'wmv',
    'wtv',
  };
  final extension = path.extension(filePath).toLowerCase();
  if (extension.isEmpty) return false;
  return videoExtensions.contains(
    extension.startsWith('.') ? extension.substring(1) : extension,
  );
}

const _maxCandidateInspections = 15;

/// Season packs stay well under this; anything bigger isn't a torrent file.
const _maxTorrentFileBytes = 16 << 20;

/// Plans torrent downloads from a torrent index: builds the searches, scores
/// the results and picks season packs or episode files from the torrents.
class TorrentDownloadPlanner {
  final TorrentMatcher _matcher;
  final Dio _dio;
  final TorrentSearch _source;
  final DownloadTargetPlanner _targetPlanner;

  /// The source jobs are recorded under.
  final SourceId jobSource;

  TorrentDownloadPlanner({
    required TorrentSearch source,
    required this.jobSource,
    TorrentMatcher? matcher,
    Dio? dio,
    DownloadTargetPlanner? targetPlanner,
  }) : _matcher = matcher ?? TorrentMatcher(source: source),
       _dio = dio ?? GlobalDio.getInstance(),
       _source = source,
       _targetPlanner = targetPlanner ?? const DownloadTargetPlanner();

  Future<PreparedDownloadBatch> plan(
    DownloadRequest request, {
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    final params = TorrentMatchParams(
      preferredResolution: request.resolution,
      preferredLanguage: request.language,
    );
    final requestedEpisodes = request.episodeNumbers;
    final notices = <DownloadNotice>[];
    final anime = request.anime;

    void report({
      required DownloadPlanningPhase phase,
      required String activity,
      int? completedItems,
      int? totalItems,
    }) {
      onProgress?.call(
        DownloadPlanningProgress(
          phase: phase,
          completedItems: completedItems,
          totalItems: totalItems,
          activity: activity,
        ),
      );
    }

    if (anime.format == AnilistFormat.movie) {
      report(
        phase: DownloadPlanningPhase.discovering,
        activity: 'Searching for a movie torrent',
      );
      final movieCandidates = await _matcher.matchMovie(anime, params);
      report(
        phase: DownloadPlanningPhase.checkingFiles,
        activity: 'Inspecting movie torrents',
      );
      final moviePlan = await _planMovieCandidate(
        anime: anime,
        request: request,
        candidates: movieCandidates,
      );
      if (moviePlan == null) {
        throw const DownloadUserError(
          title: 'No usable torrent found',
          description:
              'Could not find a movie torrent whose files matched this title.',
        );
      }
      report(
        phase: DownloadPlanningPhase.checkingFiles,
        completedItems: 1,
        totalItems: 1,
        activity: 'Prepared movie',
      );
      return PreparedDownloadBatch(jobs: [moviePlan], notices: notices);
    }

    report(
      phase: DownloadPlanningPhase.discovering,
      activity: 'Searching for torrents',
    );

    final shouldPreferEpisodes =
        anime.status == AnilistAiringStatus.releasing ||
        anime.status == AnilistAiringStatus.notYetReleased;

    if (!shouldPreferEpisodes) {
      final seasonCandidates = await _matcher.matchSeason(anime, params);
      report(
        phase: DownloadPlanningPhase.checkingFiles,
        activity: 'Inspecting season packs',
      );
      final seasonPlan = await _planBatchCandidate(
        request: request,
        requestedEpisodes: requestedEpisodes,
        candidates: seasonCandidates,
      );
      if (seasonPlan != null && seasonPlan.coversAllEpisodes) {
        report(
          phase: DownloadPlanningPhase.checkingFiles,
          completedItems: requestedEpisodes.length,
          totalItems: requestedEpisodes.length,
          activity: 'Prepared season pack',
        );
        return PreparedDownloadBatch(jobs: [seasonPlan.job], notices: notices);
      }
      if (seasonPlan != null) {
        notices.add(
          DownloadNotice(
            level: DownloadNoticeLevel.warning,
            title: 'Partial season pack',
            description:
                'A season torrent covered ${seasonPlan.episodeNumbers.length} of ${requestedEpisodes.length} requested episodes; using individual torrents for the rest.',
          ),
        );
      } else if (seasonCandidates.isNotEmpty) {
        notices.add(
          const DownloadNotice(
            level: DownloadNoticeLevel.warning,
            title: 'No matching season pack',
            description:
                'No season torrent cleanly covered the requested episodes; using individual episode torrents instead.',
          ),
        );
      }
      if (seasonPlan != null) {
        final plannedEpisodes = seasonPlan.episodeNumbers.toSet();
        final completedByPack = requestedEpisodes
            .where(plannedEpisodes.contains)
            .length;
        report(
          phase: DownloadPlanningPhase.checkingFiles,
          completedItems: completedByPack,
          totalItems: requestedEpisodes.length,
          activity: 'Prepared $completedByPack episodes from a season pack',
        );
        final remainingEpisodes = requestedEpisodes
            .where((episode) => !plannedEpisodes.contains(episode))
            .toList();
        final remaining = await _planIndividualEpisodes(
          anime: anime,
          request: request,
          requestedEpisodes: remainingEpisodes,
          params: params,
          initialCompletedEpisodes: completedByPack,
          totalEpisodes: requestedEpisodes.length,
          onProgress: onProgress,
        );
        return PreparedDownloadBatch(
          jobs: mergeSharedTorrentJobs([seasonPlan.job, ...remaining.jobs]),
          notices: notices,
          torrentEpisodeIssues: remaining.torrentEpisodeIssues,
        );
      }
    }

    final individualPlan = await _planIndividualEpisodes(
      anime: anime,
      request: request,
      requestedEpisodes: requestedEpisodes,
      params: params,
      totalEpisodes: requestedEpisodes.length,
      onProgress: onProgress,
    );
    if (individualPlan.jobs.isEmpty &&
        individualPlan.torrentEpisodeIssues.isEmpty) {
      throw const DownloadUserError(
        title: 'No usable torrent found',
        description:
            'Could not build a torrent plan from the available search results.',
      );
    }

    return PreparedDownloadBatch(
      jobs: mergeSharedTorrentJobs(individualPlan.jobs),
      notices: notices,
      torrentEpisodeIssues: individualPlan.torrentEpisodeIssues,
    );
  }

  Future<PreparedDownloadBatch> _planIndividualEpisodes({
    required AnilistAnimeBase<dynamic> anime,
    required DownloadRequest request,
    required List<int> requestedEpisodes,
    required TorrentMatchParams params,
    int initialCompletedEpisodes = 0,
    required int totalEpisodes,
    DownloadPlanningProgressCallback? onProgress,
  }) async {
    if (requestedEpisodes.isEmpty) {
      return const PreparedDownloadBatch(jobs: []);
    }

    onProgress?.call(
      DownloadPlanningProgress(
        phase: DownloadPlanningPhase.discovering,
        activity: 'Searching for episode torrents',
      ),
    );
    final (episodeMatches, broadCandidates) = await (
      _matcher.matchEpisodes(anime, params, episodeNumbers: requestedEpisodes),
      _matcher.matchBroadCandidates(anime, params),
    ).wait;

    final matchesByEpisode = {
      for (final match in episodeMatches) match.episodeNumber: match,
    };
    final jobs = <PreparedDownloadJob>[];
    final unresolvedIssues = <TorrentEpisodeResolutionIssue>[];
    var completedEpisodes = initialCompletedEpisodes;
    onProgress?.call(
      DownloadPlanningProgress(
        phase: DownloadPlanningPhase.checkingFiles,
        completedItems: completedEpisodes,
        totalItems: totalEpisodes,
        activity: 'Checking episode torrents',
      ),
    );
    for (final episodeNumber in requestedEpisodes) {
      onProgress?.call(
        DownloadPlanningProgress(
          phase: DownloadPlanningPhase.checkingFiles,
          completedItems: completedEpisodes,
          totalItems: totalEpisodes,
          activity: 'Inspecting episode $episodeNumber',
        ),
      );
      final episodeSpecificMatches =
          matchesByEpisode[episodeNumber]?.matches ?? const [];
      final job = await _planEpisodeFromCandidates(
        anime: anime,
        request: request,
        episodeNumber: episodeNumber,
        candidates: _mergeCandidates(episodeSpecificMatches, broadCandidates),
      );
      if (job != null) {
        jobs.add(job);
      } else {
        unresolvedIssues.add(
          _buildEpisodeResolutionIssue(
            anime: anime,
            episodeNumber: episodeNumber,
            hadEpisodeSpecificMatches: episodeSpecificMatches.isNotEmpty,
            hadBroadCandidates: broadCandidates.isNotEmpty,
          ),
        );
      }
      completedEpisodes++;
      onProgress?.call(
        DownloadPlanningProgress(
          phase: DownloadPlanningPhase.checkingFiles,
          completedItems: completedEpisodes,
          totalItems: totalEpisodes,
          activity: job == null
              ? 'Episode $episodeNumber needs review'
              : 'Prepared episode $episodeNumber',
        ),
      );
    }

    if (jobs.isEmpty && unresolvedIssues.isEmpty) {
      return const PreparedDownloadBatch(jobs: []);
    }

    return PreparedDownloadBatch(
      jobs: jobs,
      torrentEpisodeIssues: unresolvedIssues,
    );
  }

  Future<List<TorrentManualSearchCandidate>> searchManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    TorrentManualSearchFilters filters = const TorrentManualSearchFilters(),
  }) async {
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) return const [];

    final results = await _source.search(normalizedQuery);
    final desiredSeason = anitomy_parser
        .parseFilename(request.anime.title.display)
        .season;
    final titleCandidates = expandTorrentTitleCandidates(
      request.anime.title.toTitleCandidates(),
    );
    final manualCandidates = results
        .where((candidate) => candidate.seeders > 0)
        .map(
          (candidate) => _buildManualSearchCandidate(
            request: request,
            episodeNumber: episodeNumber,
            candidate: candidate,
            desiredSeason: desiredSeason,
            titleCandidates: titleCandidates,
            searchQuery: normalizedQuery,
          ),
        )
        .where(
          (candidate) =>
              (!filters.exactEpisodeOnly ||
                  candidate.matchesRequestedEpisode) &&
              (!filters.sameSeasonOnly || candidate.matchesRequestedSeason) &&
              (!filters.preferredLanguageOnly ||
                  candidate.matchesPreferredLanguage),
        )
        .toList();

    final comparator = switch (filters.sort) {
      TorrentManualSearchSort.smart =>
        (TorrentManualSearchCandidate a, TorrentManualSearchCandidate b) =>
            b.smartScore.compareTo(a.smartScore),
      TorrentManualSearchSort.seeders =>
        (TorrentManualSearchCandidate a, TorrentManualSearchCandidate b) =>
            b.result.seeders.compareTo(a.result.seeders),
      TorrentManualSearchSort.newest =>
        (TorrentManualSearchCandidate a, TorrentManualSearchCandidate b) =>
            b.result.publishedAt.compareTo(a.result.publishedAt),
      TorrentManualSearchSort.size =>
        (TorrentManualSearchCandidate a, TorrentManualSearchCandidate b) =>
            b.result.sizeBytes.compareTo(a.result.sizeBytes),
    };
    manualCandidates.sort(comparator);
    return manualCandidates;
  }

  Future<PreparedTorrentDownloadJob> planManualEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required TorrentManualSearchCandidate candidate,
  }) async {
    final job = await _buildEpisodeJobFromCandidate(
      anime: request.anime,
      request: request,
      episodeNumber: episodeNumber,
      candidate: ScoredTorrentResult(
        result: candidate.result,
        score: candidate.smartScore,
        resolution: candidate.resolution ?? request.resolution,
        isCompleteSeason: candidate.isBatch,
        searchQuery: candidate.searchQuery,
        isBroadSearch: candidate.isBatch,
      ),
    );
    if (job == null) {
      throw DownloadUserError(
        title: 'Episode file missing',
        description:
            'The selected torrent did not expose a usable file for episode $episodeNumber.',
      );
    }
    return job;
  }

  Future<PreparedTorrentDownloadJob?> _planMovieCandidate({
    required AnilistAnimeBase<dynamic> anime,
    required DownloadRequest request,
    required List<ScoredTorrentResult> candidates,
  }) async {
    for (final candidate in candidates.take(_maxCandidateInspections)) {
      final torrentData = await _fetchTorrentData(candidate.result.torrentUrl);
      final matchedFile = await _inspectMovieTorrentData(
        anime: anime,
        torrentData: torrentData,
        candidate: candidate,
        preferredLanguage: request.language,
        preferredResolution: request.resolution,
        allowAudioFallback: request.allowAudioFallback,
        allowQualityFallback: request.allowQualityFallback,
      );
      if (matchedFile == null) continue;

      final plannedTarget = _targetPlanner.planMovieFile(
        directory: request.downloadFolder,
        jobTitle: request.fileTitle,
        sourceFileName: matchedFile.entry.path,
        resolvedUrl: matchedFile.entry.path,
      );
      final targetFilePath = plannedTarget.filePath;
      return PreparedTorrentDownloadJob(
        source: jobSource,
        animeTitle: anime.title.display,
        displayTitle: plannedTarget.fileName,
        destinationDirectory: request.downloadFolder,
        totalBytes: matchedFile.entry.size,
        torrentData: torrentData,
        torrentName: candidate.result.title,
        selectedFileIndices: [matchedFile.entry.index],
        selectedFilePaths: [targetFilePath],
        renamedFilePaths: {matchedFile.entry.index: plannedTarget.fileName},
        reviewMetadata: _buildReviewMetadata(
          candidate: candidate,
          episodeNumber: null,
        ),
      );
    }
    return null;
  }

  Future<_BatchTorrentPlan?> _planBatchCandidate({
    required DownloadRequest request,
    required List<int> requestedEpisodes,
    required List<ScoredTorrentResult> candidates,
  }) async {
    _BatchTorrentPlan? bestPartialPlan;
    for (final candidate in candidates.take(_maxCandidateInspections)) {
      final torrentData = await _fetchTorrentData(candidate.result.torrentUrl);
      final inspected = await _inspectTorrentData(
        anime: request.anime,
        torrentData: torrentData,
        candidate: candidate,
        requestedEpisodes: requestedEpisodes.toSet(),
        preferredLanguage: request.language,
        preferredResolution: request.resolution,
        allowAudioFallback: request.allowAudioFallback,
        allowQualityFallback: request.allowQualityFallback,
      );
      if (inspected.selectedFiles.isEmpty) continue;
      final orderedEpisodes = inspected.selectedFiles.keys.toList()..sort();
      final selectedFileIndices = <int>[];
      final selectedFilePaths = <String>[];
      final renamedFilePaths = <int, String>{};
      final episodeFileSizes = <int, int>{};
      for (final episodeNumber in orderedEpisodes) {
        final match = inspected.selectedFiles[episodeNumber]!;
        final plannedTarget = _targetPlanner.planEpisodeFile(
          directory: request.downloadFolder,
          jobTitle: request.fileTitle,
          episodeNumber: episodeNumber,
          seasonNumber: request.fileSeasonNumber,
          sourceFileName: match.entry.path,
          resolvedUrl: match.entry.path,
        );
        final targetFilePath = plannedTarget.filePath;
        selectedFileIndices.add(match.entry.index);
        selectedFilePaths.add(targetFilePath);
        renamedFilePaths[match.entry.index] = plannedTarget.fileName;
        episodeFileSizes[episodeNumber] = match.entry.size;
      }
      final plan = _BatchTorrentPlan(
        job: PreparedTorrentDownloadJob(
          source: jobSource,
          animeTitle: request.anime.title.display,
          displayTitle: candidate.result.title,
          destinationDirectory: request.downloadFolder,
          totalBytes: inspected.totalSelectedBytes,
          torrentData: torrentData,
          torrentName: candidate.result.title,
          selectedFileIndices: selectedFileIndices,
          selectedFilePaths: selectedFilePaths,
          renamedFilePaths: renamedFilePaths,
          reviewMetadata: _buildReviewMetadata(
            candidate: candidate,
            episodeNumber: null,
            batchEpisodeNumbers: orderedEpisodes,
            batchEpisodeFileSizes: episodeFileSizes,
          ),
        ),
        episodeNumbers: orderedEpisodes,
        requestedEpisodes: requestedEpisodes,
      );
      if (plan.coversAllEpisodes) {
        return plan;
      }
      if (bestPartialPlan == null ||
          plan.episodeNumbers.length > bestPartialPlan.episodeNumbers.length) {
        bestPartialPlan = plan;
      }
    }
    return bestPartialPlan;
  }

  Future<PreparedTorrentDownloadJob?> _planEpisodeFromCandidates({
    required AnilistAnimeBase<dynamic> anime,
    required DownloadRequest request,
    required int episodeNumber,
    required List<ScoredTorrentResult> candidates,
  }) async {
    DownloadUserError? lastRecoverableError;
    var candidateWithoutEpisodeFile = false;
    for (final candidate in candidates.take(_maxCandidateInspections)) {
      try {
        final job = await _buildEpisodeJobFromCandidate(
          anime: anime,
          request: request,
          episodeNumber: episodeNumber,
          candidate: candidate,
        );
        if (job != null) {
          return job;
        }
        candidateWithoutEpisodeFile = true;
      } on DownloadUserError catch (error) {
        lastRecoverableError = error;
      }
    }
    if (candidateWithoutEpisodeFile || candidates.isEmpty) {
      return null;
    }
    if (lastRecoverableError != null) {
      throw lastRecoverableError;
    }
    return null;
  }

  Future<PreparedTorrentDownloadJob?> _buildEpisodeJobFromCandidate({
    required AnilistAnimeBase<dynamic> anime,
    required DownloadRequest request,
    required int episodeNumber,
    required ScoredTorrentResult candidate,
  }) async {
    final torrentData = await _fetchTorrentData(candidate.result.torrentUrl);
    final inspected = await _inspectTorrentData(
      anime: anime,
      torrentData: torrentData,
      candidate: candidate,
      requestedEpisodes: {episodeNumber},
      preferredLanguage: request.language,
      preferredResolution: request.resolution,
      allowAudioFallback: request.allowAudioFallback,
      allowQualityFallback: request.allowQualityFallback,
    );
    final mappedFile = inspected.selectedFiles[episodeNumber];
    if (mappedFile == null) {
      return null;
    }
    final plannedTarget = _targetPlanner.planEpisodeFile(
      directory: request.downloadFolder,
      jobTitle: request.fileTitle,
      episodeNumber: episodeNumber,
      seasonNumber: request.fileSeasonNumber,
      sourceFileName: mappedFile.entry.path,
      resolvedUrl: mappedFile.entry.path,
    );
    final targetFilePath = plannedTarget.filePath;
    return PreparedTorrentDownloadJob(
      source: jobSource,
      animeTitle: anime.title.display,
      displayTitle: plannedTarget.fileName,
      destinationDirectory: request.downloadFolder,
      totalBytes: mappedFile.entry.size,
      torrentData: torrentData,
      torrentName: candidate.result.title,
      selectedFileIndices: [mappedFile.entry.index],
      selectedFilePaths: [targetFilePath],
      renamedFilePaths: {mappedFile.entry.index: plannedTarget.fileName},
      reviewMetadata: _buildReviewMetadata(
        candidate: candidate,
        episodeNumber: episodeNumber,
      ),
    );
  }

  Future<Uint8List> _fetchTorrentData(String url) async {
    final Response<List<int>> response;
    try {
      response = await getCappedBytes(
        _dio,
        Uri.parse(url),
        maxBytes: _maxTorrentFileBytes,
        options: Options(
          extra: NetConfig.getInstance()
              .buildCacheOptions(
                policy: CachePolicy.forceCache,
                maxStale: NetConfig.getInstance().referenceCacheTtl,
              )
              .toExtra(),
        ),
      );
    } on ResponseTooLargeException {
      throw const DownloadUserError(
        title: 'Torrent metadata unavailable',
        description: 'The torrent file is too large to be a torrent file.',
      );
    }
    final data = response.data;
    if (data == null || data.isEmpty) {
      throw const DownloadUserError(
        title: 'Torrent metadata unavailable',
        description: 'The torrent file could not be downloaded.',
      );
    }
    return Uint8List.fromList(data);
  }

  Future<_InspectedTorrent> _inspectTorrentData({
    required AnilistAnimeBase<dynamic> anime,
    required Uint8List torrentData,
    required ScoredTorrentResult candidate,
    required Set<int> requestedEpisodes,
    required Language preferredLanguage,
    required Resolution preferredResolution,
    required bool allowAudioFallback,
    required bool allowQualityFallback,
  }) async {
    final tempRoot = await Directory.systemTemp.createTemp('senpwai-torrent-');
    final session = createOfflineTorrentSession();
    session.pause();
    try {
      final handle = session.addTorrentData(
        torrentData: torrentData,
        savePath: tempRoot.path,
      );
      final files = handle.getFiles();
      final desiredSeason = anitomy_parser
          .parseFilename(anime.title.display)
          .season;
      final titleCandidates = expandTorrentTitleCandidates(
        anime.title.toTitleCandidates(),
      );
      final torrentParsed = anitomy_parser.parseFilename(
        candidate.result.title,
      );
      final candidateFilesByEpisode = <int, List<_MatchedTorrentFile>>{};

      for (final file in files.where(
        (entry) => looksLikeVideoFile(entry.path),
      )) {
        final parsed = anitomy_parser.parseFilename(path.basename(file.path));
        final episodeNumber = parsed.episode;
        if (episodeNumber == null ||
            !requestedEpisodes.contains(episodeNumber)) {
          continue;
        }
        if (desiredSeason != null &&
            parsed.season != null &&
            parsed.season != desiredSeason) {
          continue;
        }
        if ((!allowQualityFallback &&
                (parsed.resolution ?? torrentParsed.resolution) !=
                    preferredResolution) ||
            !_matchesPreferredEffectiveLanguage(
              fileParsed: parsed,
              torrentParsed: torrentParsed,
              preferredLanguage: preferredLanguage,
              allowUnknown: allowAudioFallback,
            )) {
          continue;
        }
        final parsedTitle = parsed.title;
        final nextMatch = _MatchedTorrentFile(
          entry: file,
          resolution: _effectiveResolution(parsed, candidate),
          titleScore: parsedTitle == null
              ? null
              : bestTitleScore(titleCandidates, parsedTitle),
        );
        candidateFilesByEpisode
            .putIfAbsent(episodeNumber, () => [])
            .add(nextMatch);
      }

      final selectedFiles = <int, _MatchedTorrentFile>{};
      for (final entry in candidateFilesByEpisode.entries) {
        final candidates = entry.value;
        final titleMatchedCandidates = candidates
            .where(
              (candidate) =>
                  candidate.titleScore != null &&
                  candidate.titleScore! >= Constants.minMatchScore,
            )
            .toList();
        final pool = candidates.length > 1 && titleMatchedCandidates.isNotEmpty
            ? titleMatchedCandidates
            : candidates;
        selectedFiles[entry.key] = pool.reduce(
          (current, next) =>
              _isBetterFileCandidate(current, next, candidate.resolution)
              ? next
              : current,
        );
      }

      final totalSelectedBytes = selectedFiles.values.fold<int>(
        0,
        (sum, match) => sum + match.entry.size,
      );
      return _InspectedTorrent(
        selectedFiles: selectedFiles,
        requestedEpisodes: requestedEpisodes,
        totalSelectedBytes: totalSelectedBytes,
      );
    } on LibtorrentException catch (error) {
      throw DownloadUserError(
        title: 'Torrent metadata could not be inspected',
        description: error.message,
        cause: error,
      );
    } finally {
      session.close();
      await tempRoot.delete(recursive: true);
    }
  }

  Future<_MatchedTorrentFile?> _inspectMovieTorrentData({
    required AnilistAnimeBase<dynamic> anime,
    required Uint8List torrentData,
    required ScoredTorrentResult candidate,
    required Language preferredLanguage,
    required Resolution preferredResolution,
    required bool allowAudioFallback,
    required bool allowQualityFallback,
  }) async {
    final tempRoot = await Directory.systemTemp.createTemp('senpwai-torrent-');
    final session = createOfflineTorrentSession();
    session.pause();
    try {
      final handle = session.addTorrentData(
        torrentData: torrentData,
        savePath: tempRoot.path,
      );
      final files = handle.getFiles();
      final titleCandidates = expandTorrentTitleCandidates(
        anime.title.toTitleCandidates(),
      );
      final torrentParsed = anitomy_parser.parseFilename(
        candidate.result.title,
      );
      _MatchedTorrentFile? bestTitleMatch;
      _MatchedTorrentFile? bestVideoFallback;
      var videoCount = 0;

      for (final file in files.where(
        (entry) => looksLikeVideoFile(entry.path),
      )) {
        videoCount++;
        final parsed = anitomy_parser.parseFilename(path.basename(file.path));
        if ((!allowQualityFallback &&
                (parsed.resolution ?? torrentParsed.resolution) !=
                    preferredResolution) ||
            !_matchesPreferredEffectiveLanguage(
              fileParsed: parsed,
              torrentParsed: torrentParsed,
              preferredLanguage: preferredLanguage,
              allowUnknown: allowAudioFallback,
            )) {
          continue;
        }

        final match = _MatchedTorrentFile(
          entry: file,
          resolution: _effectiveResolution(parsed, candidate),
          titleScore: parsed.title == null
              ? null
              : bestTitleScore(titleCandidates, parsed.title!),
        );
        if (bestVideoFallback == null ||
            _isBetterFileCandidate(
              bestVideoFallback,
              match,
              candidate.resolution,
            )) {
          bestVideoFallback = match;
        }

        if (match.titleScore == null ||
            match.titleScore! < Constants.minMatchScore) {
          continue;
        }
        if (bestTitleMatch == null ||
            _isBetterFileCandidate(
              bestTitleMatch,
              match,
              candidate.resolution,
            )) {
          bestTitleMatch = match;
        }
      }

      if (bestTitleMatch != null) return bestTitleMatch;
      if (videoCount == 1) return bestVideoFallback;
      return null;
    } on LibtorrentException catch (error) {
      throw DownloadUserError(
        title: 'Torrent metadata could not be inspected',
        description: error.message,
        cause: error,
      );
    } finally {
      session.close();
      await tempRoot.delete(recursive: true);
    }
  }

  Resolution _effectiveResolution(
    anitomy_parser.AnitomyParseResult fileParsed,
    ScoredTorrentResult torrentCandidate,
  ) {
    return fileParsed.resolution ?? torrentCandidate.resolution;
  }

  TorrentLanguageSignal _effectiveLanguageSignal({
    required anitomy_parser.AnitomyParseResult fileParsed,
    required anitomy_parser.AnitomyParseResult torrentParsed,
  }) {
    final fileSignal = classifyTorrentLanguageSignal(fileParsed);
    if (fileSignal != TorrentLanguageSignal.unknown) {
      return fileSignal;
    }
    return classifyTorrentLanguageSignal(torrentParsed);
  }

  bool _matchesPreferredEffectiveLanguage({
    required anitomy_parser.AnitomyParseResult fileParsed,
    required anitomy_parser.AnitomyParseResult torrentParsed,
    required Language preferredLanguage,
    required bool allowUnknown,
  }) {
    final signal = _effectiveLanguageSignal(
      fileParsed: fileParsed,
      torrentParsed: torrentParsed,
    );
    if (signal == TorrentLanguageSignal.dualAudio) return true;
    if (signal == TorrentLanguageSignal.unknown) return allowUnknown;
    return switch (preferredLanguage) {
      Language.japanese => signal != TorrentLanguageSignal.dubbed,
      Language.english => signal != TorrentLanguageSignal.subbed,
    };
  }

  static bool _isBetterFileCandidate(
    _MatchedTorrentFile current,
    _MatchedTorrentFile next,
    Resolution preferredResolution,
  ) {
    final currentDiff = (current.resolution.value - preferredResolution.value)
        .abs();
    final nextDiff = (next.resolution.value - preferredResolution.value).abs();
    if (nextDiff != currentDiff) {
      return nextDiff < currentDiff;
    }
    return next.entry.size > current.entry.size;
  }

  List<ScoredTorrentResult> _mergeCandidates(
    List<ScoredTorrentResult> primary,
    List<ScoredTorrentResult> secondary,
  ) {
    final merged = <ScoredTorrentResult>[];
    final seenTorrentUrls = <String>{};
    for (final candidate in [...primary, ...secondary]) {
      if (!seenTorrentUrls.add(candidate.result.torrentUrl)) continue;
      merged.add(candidate);
    }
    return merged;
  }

  TorrentReviewMetadata _buildReviewMetadata({
    required ScoredTorrentResult candidate,
    required int? episodeNumber,
    List<int> batchEpisodeNumbers = const [],
    Map<int, int> batchEpisodeFileSizes = const {},
  }) {
    final parsed = anitomy_parser.parseFilename(candidate.result.title);
    return TorrentReviewMetadata(
      episodeNumber: episodeNumber,
      resolution: candidate.resolution,
      seeders: candidate.result.seeders,
      languageLabel: classifyTorrentLanguageSignal(parsed).label,
      isBatch: candidate.isCompleteSeason,
      searchConfiguration: TorrentSearchConfiguration(
        query: candidate.searchQuery,
        filters: TorrentManualSearchFilters(
          exactEpisodeOnly: !candidate.isBroadSearch,
          sameSeasonOnly: true,
          preferredLanguageOnly: true,
        ),
      ),
      batchEpisodeNumbers: batchEpisodeNumbers,
      batchEpisodeFileSizes: batchEpisodeFileSizes,
    );
  }

  TorrentEpisodeResolutionIssue _buildEpisodeResolutionIssue({
    required AnilistAnimeBase<dynamic> anime,
    required int episodeNumber,
    required bool hadEpisodeSpecificMatches,
    required bool hadBroadCandidates,
  }) {
    final description = switch ((
      hadEpisodeSpecificMatches,
      hadBroadCandidates,
    )) {
      (false, false) =>
        'Automatic matching could not find a confident torrent for this episode, so your help is needed.',
      (true, false) =>
        'Episode-specific torrents were found, but none exposed a clean file mapping for this episode.',
      (false, true) =>
        'Broad series candidates were found, but none contained a usable file for this episode.',
      (true, true) =>
        'Both episode-specific and broad series candidates were tried, but this episode still needs manual selection.',
    };
    return TorrentEpisodeResolutionIssue(
      episodeNumber: episodeNumber,
      title: 'Episode $episodeNumber needs guidance',
      description: description,
      searchConfiguration: TorrentSearchConfiguration(
        query: preferredTorrentEpisodeSearchTerm(
          anime.title.toTitleCandidates(),
          episodeNumber,
        ),
      ),
    );
  }

  TorrentManualSearchCandidate _buildManualSearchCandidate({
    required DownloadRequest request,
    required int episodeNumber,
    required TorrentResult candidate,
    required int? desiredSeason,
    required List<String> titleCandidates,
    required String searchQuery,
  }) {
    final parsed = anitomy_parser.parseFilename(candidate.title);
    final languageSignal = classifyTorrentLanguageSignal(parsed);
    final parsedEpisodeNumber = parsed.episode;
    final parsedSeasonNumber = parsed.season;
    final parsedTitle = parsed.title;
    final titleScore = parsedTitle == null
        ? 0.0
        : bestTitleScore(titleCandidates, parsedTitle).toDouble();
    final matchesRequestedEpisode = parsedEpisodeNumber == episodeNumber;
    final matchesRequestedSeason =
        desiredSeason == null ||
        parsedSeasonNumber == null ||
        parsedSeasonNumber == desiredSeason;
    final matchesLanguage = matchesPreferredTorrentLanguage(
      parsed,
      request.language,
    );
    final resolution = parsed.resolution;
    final resolutionScore = resolution == null
        ? 0.15
        : 1 -
              (((resolution.value - request.resolution.value).abs() /
                      Resolution.res4320p.value)
                  .clamp(0.0, 1.0));
    final smartScore =
        (matchesRequestedEpisode ? 2.2 : 0) +
        (matchesRequestedSeason ? 0.5 : 0) +
        (matchesLanguage ? 0.6 : 0) +
        (titleScore / 100) +
        resolutionScore +
        (candidate.seeders / 100).clamp(0, 0.8) +
        (parsedEpisodeNumber == null ? 0.15 : 0);
    return TorrentManualSearchCandidate(
      result: candidate,
      parsedEpisodeNumber: parsedEpisodeNumber,
      parsedSeasonNumber: parsedSeasonNumber,
      resolution: resolution,
      languageSignal: languageSignal,
      titleScore: titleScore,
      matchesRequestedEpisode: matchesRequestedEpisode,
      matchesRequestedSeason: matchesRequestedSeason,
      matchesPreferredLanguage: matchesLanguage,
      isBatch: parsedEpisodeNumber == null,
      smartScore: smartScore,
      searchQuery: searchQuery,
    );
  }
}

class _InspectedTorrent {
  final Map<int, _MatchedTorrentFile> selectedFiles;
  final Set<int> requestedEpisodes;
  final int totalSelectedBytes;

  const _InspectedTorrent({
    required this.selectedFiles,
    required this.requestedEpisodes,
    required this.totalSelectedBytes,
  });

  bool get coversAllEpisodes =>
      selectedFiles.length == requestedEpisodes.length;
}

class _BatchTorrentPlan {
  final PreparedTorrentDownloadJob job;
  final List<int> episodeNumbers;
  final List<int> requestedEpisodes;

  const _BatchTorrentPlan({
    required this.job,
    required this.episodeNumbers,
    required this.requestedEpisodes,
  });

  bool get coversAllEpisodes =>
      episodeNumbers.length == requestedEpisodes.length;
}

class _MatchedTorrentFile {
  final TorrentFileEntry entry;
  final Resolution resolution;
  final int? titleScore;

  const _MatchedTorrentFile({
    required this.entry,
    required this.resolution,
    this.titleScore,
  });
}
