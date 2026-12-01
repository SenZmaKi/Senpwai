import 'dart:io';
import 'dart:math';

import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/http_link_refresh.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/downloads/request_coordinator.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/extension_worker.dart';
import 'package:senpwai/extensions/js/extension_registry.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/extensions/js/js_host_api.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/persistence/app_paths.dart';

/// Default [ExtensionWorkerBootstrap]: the installed extensions on a network
/// stack owned by the worker.
Future<ExtensionWorkerRuntime> bootstrapSourceExtensionWorker(
  ExtensionWorkerContext context,
) async {
  setupLogger(forwardDiagnosticLog: context.forwardDiagnosticLog);
  // path_provider can hang in background isolates; the UI isolate resolved
  // the root already.
  final paths = await AppPaths.fromRootDirectory(
    Directory(context.config.appDataRootPath),
  );
  await configureFileLogging(paths.logsDirectory, fileName: 'extensions.log');
  NetConfig.initialize(
    cacheDirectory: paths.extensionDioCacheDirectory,
    userAgent: context.config.userAgent,
  );
  await GlobalDio.initialize(
    cookiesDirectory: paths.extensionCookiesDirectory,
    browserTransport: context.browserTransport,
  );
  GlobalDio.connectivityInterceptor?.setOfflineNetworkErrorCallback(
    context.reportOffline,
  );
  JsHostApi.onUnreachable = context.reportUnreachable;
  final extensions = await JsExtensionRegistry.load(paths.extensionsDirectory);
  return _SourceExtensionRuntime(LocalExtensionHost(extensions: extensions));
}

class _SourceExtensionRuntime implements ExtensionWorkerRuntime {
  @override
  final LocalExtensionHost host;

  _SourceExtensionRuntime(this.host);

  @override
  void applySettings(ExtensionWorkerSettings settings) {
    host.preferences = settings.sources;
    for (final extension in host.extensions.extensions) {
      extension.settings = extension.manifest.settingValues(
        settings.sources.extensionSettings[extension.manifest.id] ?? const {},
      );
    }
    applySourceNetworkSettings(settings, extensions: host.extensions);
  }
}

/// Points this isolate's network stack at [settings].
void applySourceNetworkSettings(
  ExtensionWorkerSettings settings, {
  required JsExtensionRegistry extensions,
}) {
  final overrides = settings.sources.requestConcurrency;
  GlobalDio.updateHostConcurrencyLimits({
    for (final extension in extensions.extensions)
      ...switch ([
        for (final source in extension.manifest.sources)
          ?overrides[SourceId('${extension.manifest.id}/${source.id}')],
      ]) {
        // A user limit applies to every exact host the extension declares.
        final limits when limits.isNotEmpty => {
          for (final host in extension.manifest.hosts)
            if (!host.startsWith('*.')) host: limits.reduce(max),
        },
        _ => extension.manifest.hostConcurrency,
      },
  });
  GlobalDio.updateBrowserOrigins(extensions.browserOrigins);
  NetConfig.getInstance().updateCacheTtls(
    liveSearch: settings.liveSearchCacheTtl,
    catalogue: settings.catalogueCacheTtl,
    reference: settings.referenceCacheTtl,
  );
}

/// Runs the installed extensions in the current isolate.
class LocalExtensionHost implements ExtensionHost {
  final JsExtensionRegistry extensions;

  /// The latest settings snapshot from the UI isolate.
  SourcePreferences preferences = const SourcePreferences();

  LocalExtensionHost({JsExtensionRegistry? extensions})
    : extensions = extensions ?? JsExtensionRegistry(const []);

  List<ExtensionSourceClient> get _sources => extensions.sources.toList();

  AnimeDownloadCoordinator get _coordinator => AnimeDownloadCoordinator(
    sources: _sources,
    maxConcurrentEpisodes: preferences.requestConcurrency,
  );

  @override
  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    SourceId source,
    SourcePreferences preferences,
  ) => DownloadSourceResolver(
    settings: preferences,
    sources: _sources,
  ).resolveSource(anime, source);

  @override
  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  ) => DownloadSourceResolver(
    settings: preferences,
    sources: _sources,
  ).resolveAll(anime);

  @override
  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? match,
    DownloadPlanningProgressCallback? onProgress,
  }) =>
      _coordinator.plan(request: request, match: match, onProgress: onProgress);

  @override
  Future<List<TorrentManualSearchCandidate>> searchTorrentManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    TorrentManualSearchFilters filters = const TorrentManualSearchFilters(),
  }) => _coordinator.searchTorrentManualCandidates(
    request: request,
    episodeNumber: episodeNumber,
    query: query,
    filters: filters,
  );

  @override
  Future<PreparedTorrentDownloadJob> planManualTorrentEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required TorrentManualSearchCandidate candidate,
  }) => _coordinator.planManualTorrentEpisode(
    request: request,
    episodeNumber: episodeNumber,
    candidate: candidate,
  );

  @override
  Future<PreparedHttpDownloadJob> refreshHttp(PreparedHttpDownloadJob job) =>
      HttpLinkRefresh.refresh(job, extensions: extensions);

  @override
  Future<void> clearHttpCache() async =>
      NetConfig.getInstance().cacheStore?.clean();

  @override
  Future<void> clearNetworkSession() => GlobalDio.cookieJar.deleteAll();

  /// Extensions load with the worker; the isolate host restarts it.
  @override
  Future<void> reloadExtensions() async {}
}
