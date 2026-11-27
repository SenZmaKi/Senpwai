import 'dart:isolate';

import 'package:dio/dio.dart';

import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/nyaa_recovery.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/source_directory/source_directory.dart';
import 'package:senpwai/sources/animeheaven.dart' as animeheaven;
import 'package:senpwai/sources/animepahe.dart' as animepahe;
import 'package:senpwai/sources/tokyoinsider.dart' as tokyoinsider;

// The worker is spawned in the UI isolate's group, so messages carry these
// objects directly instead of encoding them.

/// Fixed for the lifetime of a worker.
class ExtensionWorkerConfig {
  final String appDataRootPath;

  /// Download links can be bound to the agent that resolved them, so the
  /// worker must use the agent the download engine uses.
  final String userAgent;

  const ExtensionWorkerConfig({
    required this.appDataRootPath,
    required this.userAgent,
  });
}

/// The UI isolate owns settings and the source directory. Each call carries
/// the current snapshot so the worker never acts on stale configuration.
class ExtensionWorkerSettings {
  final SourceDirectory sourceDirectory;
  final SourcePreferences sources;
  final Duration liveSearchCacheTtl;
  final Duration catalogueCacheTtl;
  final Duration referenceCacheTtl;

  const ExtensionWorkerSettings({
    required this.sourceDirectory,
    required this.sources,
    required this.liveSearchCacheTtl,
    required this.catalogueCacheTtl,
    required this.referenceCacheTtl,
  });

  factory ExtensionWorkerSettings.from(
    SourceDirectory sourceDirectory,
    AppSettings settings,
  ) => ExtensionWorkerSettings(
    sourceDirectory: sourceDirectory,
    sources: settings.sources,
    liveSearchCacheTtl: settings.storage.liveSearchCacheTtl,
    catalogueCacheTtl: settings.storage.catalogueCacheTtl,
    referenceCacheTtl: settings.storage.referenceCacheTtl,
  );
}

sealed class ExtensionCall<T> {
  const ExtensionCall();

  /// Local maintenance must not wait for the network-bound settings snapshot.
  bool get needsSettings => true;

  Future<T> run(
    ExtensionHost host,
    DownloadPlanningProgressCallback onProgress,
  );
}

final class ResolveSourceCall extends ExtensionCall<SourceMatchState<Object>> {
  final AnilistAnimeBase anime;
  final AnimeSource source;
  final SourcePreferences preferences;

  const ResolveSourceCall(this.anime, this.source, this.preferences);

  @override
  Future<SourceMatchState<Object>> run(ExtensionHost host, _) =>
      host.resolveSource(anime, source, preferences);
}

final class ResolveAllCall extends ExtensionCall<ResolvedSourceMatches> {
  final AnilistAnimeBase anime;
  final SourcePreferences preferences;

  const ResolveAllCall(this.anime, this.preferences);

  @override
  Future<ResolvedSourceMatches> run(ExtensionHost host, _) =>
      host.resolveAll(anime, preferences);
}

final class PlanCall extends ExtensionCall<PreparedDownloadBatch> {
  final DownloadRequest request;
  final animeheaven.AnimeResult? animeheavenMatch;
  final animepahe.AnimeResult? animepaheMatch;
  final tokyoinsider.AnimeResult? tokyoinsiderMatch;

  const PlanCall({
    required this.request,
    this.animeheavenMatch,
    this.animepaheMatch,
    this.tokyoinsiderMatch,
  });

  @override
  Future<PreparedDownloadBatch> run(
    ExtensionHost host,
    DownloadPlanningProgressCallback onProgress,
  ) => host.plan(
    request: request,
    animeheavenMatch: animeheavenMatch,
    animepaheMatch: animepaheMatch,
    tokyoinsiderMatch: tokyoinsiderMatch,
    onProgress: onProgress,
  );
}

final class SearchNyaaCall
    extends ExtensionCall<List<NyaaManualSearchCandidate>> {
  final DownloadRequest request;
  final int episodeNumber;
  final String query;
  final NyaaManualSearchFilters filters;

  const SearchNyaaCall({
    required this.request,
    required this.episodeNumber,
    required this.query,
    required this.filters,
  });

  @override
  Future<List<NyaaManualSearchCandidate>> run(ExtensionHost host, _) =>
      host.searchNyaaManualCandidates(
        request: request,
        episodeNumber: episodeNumber,
        query: query,
        filters: filters,
      );
}

final class PlanManualNyaaCall
    extends ExtensionCall<PreparedTorrentDownloadJob> {
  final DownloadRequest request;
  final int episodeNumber;
  final NyaaManualSearchCandidate candidate;

  const PlanManualNyaaCall({
    required this.request,
    required this.episodeNumber,
    required this.candidate,
  });

  @override
  Future<PreparedTorrentDownloadJob> run(ExtensionHost host, _) =>
      host.planManualNyaaEpisode(
        request: request,
        episodeNumber: episodeNumber,
        candidate: candidate,
      );
}

final class RefreshHttpCall extends ExtensionCall<PreparedHttpDownloadJob> {
  final PreparedHttpDownloadJob job;

  const RefreshHttpCall(this.job);

  @override
  Future<PreparedHttpDownloadJob> run(ExtensionHost host, _) =>
      host.refreshHttp(job);
}

final class ClearHttpCacheCall extends ExtensionCall<void> {
  const ClearHttpCacheCall();

  @override
  bool get needsSettings => false;

  @override
  Future<void> run(ExtensionHost host, _) => host.clearHttpCache();
}

final class ClearNetworkSessionCall extends ExtensionCall<void> {
  const ClearNetworkSessionCall();

  @override
  bool get needsSettings => false;

  @override
  Future<void> run(ExtensionHost host, _) => host.clearNetworkSession();
}

/// Messages the UI isolate sends to the worker.
sealed class ToWorkerMessage {
  const ToWorkerMessage();
}

final class CallMessage extends ToWorkerMessage {
  final int id;
  final ExtensionCall<Object?> call;

  /// Null for calls that do not need settings.
  final ExtensionWorkerSettings? settings;

  const CallMessage(this.id, this.call, this.settings);
}

final class CancelCallMessage extends ToWorkerMessage {
  final int id;

  const CancelCallMessage(this.id);
}

final class BrowserResultMessage extends ToWorkerMessage {
  final int id;
  final BrowserTransportResponse? response;
  final Object? error;
  final String stackTrace;

  const BrowserResultMessage.success(
    this.id,
    BrowserTransportResponse this.response,
  ) : error = null,
      stackTrace = '';

  const BrowserResultMessage.failure(
    this.id,
    Object this.error,
    this.stackTrace,
  ) : response = null;
}

final class BrowserUserCancelledMessage extends ToWorkerMessage {
  final int id;

  const BrowserUserCancelledMessage(this.id);
}

/// Messages the worker sends to the UI isolate.
sealed class FromWorkerMessage {
  const FromWorkerMessage();
}

final class WorkerReadyMessage extends FromWorkerMessage {
  final SendPort commandPort;

  const WorkerReadyMessage(this.commandPort);
}

final class WorkerStartupFailedMessage extends FromWorkerMessage {
  final Object error;
  final String stackTrace;

  const WorkerStartupFailedMessage(this.error, this.stackTrace);
}

final class CallResultMessage extends FromWorkerMessage {
  final int id;
  final Object? value;

  const CallResultMessage(this.id, this.value);
}

final class CallFailureMessage extends FromWorkerMessage {
  final int id;
  final Object error;
  final String stackTrace;

  const CallFailureMessage(this.id, this.error, this.stackTrace);
}

/// The call was cancelled inside the worker, e.g. by the user closing a
/// browser verification, so the caller's own scope must be cancelled too.
final class CallCancelledMessage extends FromWorkerMessage {
  final int id;

  const CallCancelledMessage(this.id);
}

final class CallProgressMessage extends FromWorkerMessage {
  final int id;
  final DownloadPlanningProgress progress;

  const CallProgressMessage(this.id, this.progress);
}

final class WorkerOfflineMessage extends FromWorkerMessage {
  final DioException error;

  const WorkerOfflineMessage(this.error);
}

final class WorkerLogMessage extends FromWorkerMessage {
  final String text;

  const WorkerLogMessage(this.text);
}

final class BrowserSendMessage extends FromWorkerMessage {
  final int id;

  /// Stripped of its user-cancel callback; see [cancellableByUser].
  final BrowserTransportRequest request;
  final bool cancellableByUser;

  const BrowserSendMessage(
    this.id,
    this.request, {
    required this.cancellableByUser,
  });
}

final class BrowserCancelMessage extends FromWorkerMessage {
  final int id;

  const BrowserCancelMessage(this.id);
}

final class BrowserOpenBatchMessage extends FromWorkerMessage {
  final int id;
  final String host;

  const BrowserOpenBatchMessage(this.id, this.host);
}

final class BrowserCloseBatchMessage extends FromWorkerMessage {
  final int id;

  const BrowserCloseBatchMessage(this.id);
}
