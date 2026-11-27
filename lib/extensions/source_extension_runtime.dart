import 'dart:io';

import 'package:senpwai/anilist/models.dart';
import 'package:senpwai/downloads/http_link_refresh.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/nyaa_recovery.dart';
import 'package:senpwai/downloads/planners/extension.dart';
import 'package:senpwai/downloads/request_coordinator.dart';
import 'package:senpwai/downloads/source_resolver.dart';
import 'package:senpwai/downloads/source_resolver/animeheaven.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/extension_worker.dart';
import 'package:senpwai/extensions/js/extension_registry.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/parallel.dart';
import 'package:senpwai/shared/persistence/app_paths.dart';
import 'package:senpwai/shared/source_directory/source_directory.dart';
import 'package:senpwai/sources/animepahe.dart' as animepahe;
import 'package:senpwai/sources/tokyoinsider.dart' as tokyoinsider;

/// Default [ExtensionWorkerBootstrap]: the built-in Dart sources on a network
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
  final extensions = await JsExtensionRegistry.load(paths.extensionsDirectory);
  return _SourceExtensionRuntime(
    LocalExtensionHost(extensions: extensions),
    extensions,
  );
}

class _SourceExtensionRuntime implements ExtensionWorkerRuntime {
  @override
  final ExtensionHost host;
  final JsExtensionRegistry _extensions;

  _SourceExtensionRuntime(this.host, this._extensions);

  @override
  void applySettings(ExtensionWorkerSettings settings) =>
      applySourceNetworkSettings(settings, extensions: _extensions);
}

/// Points this isolate's sources and network stack at [settings].
void applySourceNetworkSettings(
  ExtensionWorkerSettings settings, {
  JsExtensionRegistry? extensions,
}) {
  final directory = settings.sourceDirectory;
  final preferences = settings.sources;
  SourceDirectory.adopt(directory);
  final animeHeaven = preferences.animeHeavenRequestConcurrency;
  final animePahe = preferences.animePaheRequestConcurrency;
  final kwik = preferences.kwikRequestConcurrency;
  final nyaa = preferences.nyaaRequestConcurrency;
  final tokyoInsider = preferences.tokyoInsiderRequestConcurrency;
  SourceConcurrencyLimits.instance.update(
    animeHeaven: animeHeaven,
    animePahe: animePahe,
    kwik: kwik,
    nyaa: nyaa,
    tokyoInsider: tokyoInsider,
  );
  GlobalDio.updateHostConcurrencyLimits({
    ...?extensions?.hostConcurrency,
    for (final host in directory.animeHeaven.allowedHosts) host: animeHeaven,
    for (final host in directory.nyaa.allowedHosts) host: nyaa,
    for (final host in directory.animePahe.allowedHosts) host: animePahe,
    for (final host in directory.kwik.allowedHosts) host: kwik,
    for (final host in directory.tokyoInsider.allowedHosts) host: tokyoInsider,
  });
  GlobalDio.updateBrowserOrigins({
    ...?extensions?.browserOrigins,
    ...directory.browserOrigins,
  });
  NetConfig.getInstance().updateCacheTtls(
    liveSearch: settings.liveSearchCacheTtl,
    catalogue: settings.catalogueCacheTtl,
    reference: settings.referenceCacheTtl,
  );
}

/// Runs the built-in sources in the current isolate. An installed extension
/// replaces the built-in source whose enum slot it borrows.
class LocalExtensionHost implements ExtensionHost {
  final AnimeDownloadCoordinator _coordinator;

  /// Installed JS extensions. Only the ones mapped to an [AnimeSource] slot
  /// are reachable until sources stop being an enum.
  final JsExtensionRegistry extensions;

  final ExtensionSourceClient? _animeheaven;

  LocalExtensionHost._(this.extensions, this._animeheaven, this._coordinator);

  factory LocalExtensionHost({
    AnimeDownloadCoordinator? coordinator,
    JsExtensionRegistry? extensions,
  }) {
    final registry = extensions ?? JsExtensionRegistry(const []);
    final animeheaven = registry.source('animeheaven', 'animeheaven');
    return LocalExtensionHost._(
      registry,
      animeheaven,
      coordinator ??
          AnimeDownloadCoordinator(animeheavenExtension: animeheaven),
    );
  }

  DownloadSourceResolver _resolver(SourcePreferences preferences) =>
      DownloadSourceResolver(
        settings: preferences,
        animeheavenResolver: AnimeheavenDownloadSourceResolver(
          extension: _animeheaven,
        ),
      );

  @override
  Future<SourceMatchState<Object>> resolveSource(
    AnilistAnimeBase anime,
    AnimeSource source,
    SourcePreferences preferences,
  ) => _resolver(preferences).resolveSource(anime, source);

  @override
  Future<ResolvedSourceMatches> resolveAll(
    AnilistAnimeBase anime,
    SourcePreferences preferences,
  ) => _resolver(preferences).resolveAll(anime);

  @override
  Future<PreparedDownloadBatch> plan({
    required DownloadRequest request,
    Object? animeheavenMatch,
    animepahe.AnimeResult? animepaheMatch,
    tokyoinsider.AnimeResult? tokyoinsiderMatch,
    DownloadPlanningProgressCallback? onProgress,
  }) => _coordinator.plan(
    request: request,
    animeheavenMatch: animeheavenMatch,
    animepaheMatch: animepaheMatch,
    tokyoinsiderMatch: tokyoinsiderMatch,
    onProgress: onProgress,
  );

  @override
  Future<List<NyaaManualSearchCandidate>> searchNyaaManualCandidates({
    required DownloadRequest request,
    required int episodeNumber,
    required String query,
    NyaaManualSearchFilters filters = const NyaaManualSearchFilters(),
  }) => _coordinator.searchNyaaManualCandidates(
    request: request,
    episodeNumber: episodeNumber,
    query: query,
    filters: filters,
  );

  @override
  Future<PreparedTorrentDownloadJob> planManualNyaaEpisode({
    required DownloadRequest request,
    required int episodeNumber,
    required NyaaManualSearchCandidate candidate,
  }) => _coordinator.planManualNyaaEpisode(
    request: request,
    episodeNumber: episodeNumber,
    candidate: candidate,
  );

  @override
  Future<PreparedHttpDownloadJob> refreshHttp(PreparedHttpDownloadJob job) =>
      HttpLinkRefresh.refresh(
        job,
        animeheavenExtension: _animeheaven == null
            ? null
            : ExtensionDownloadPlanner(
                _animeheaven,
                jobSource: AnimeSource.animeheaven,
              ),
      );

  @override
  Future<void> clearHttpCache() async =>
      NetConfig.getInstance().cacheStore?.clean();

  @override
  Future<void> clearNetworkSession() => GlobalDio.cookieJar.deleteAll();
}
