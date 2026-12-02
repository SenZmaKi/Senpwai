import 'dart:async';
import 'dart:io';

import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/isolate_extension_host.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/net/download/download_config.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/persistence/app_image_cache.dart';
import 'package:senpwai/shared/persistence/app_paths.dart';
import 'package:senpwai/shared/persistence/secure_token_store.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/shared/persistence/window_state_repository.dart';
import 'package:senpwai/tracking/models.dart';
import 'package:senpwai/tracking/repository.dart';

class AppPersistence {
  static AppPaths? _paths;
  static AppSettingsRepository? _settingsRepository;
  static AppSettings? _settings;
  static TrackingRepository? _trackingRepository;
  static List<TrackedAnime>? _trackedAnime;
  static SecureTokenStore? _secureTokenStore;
  static WindowStateRepository? _windowStateRepository;

  /// The installed sources. Replaced after every install, update or
  /// uninstall.
  static SourceCatalog sources = SourceCatalog.empty;

  static final _unreachableExtensions = StreamController<String>.broadcast();

  /// Ids of extensions whose site looks moved or down.
  static Stream<String> get unreachableExtensions =>
      _unreachableExtensions.stream;

  static void reportUnreachableExtension(String extensionId) =>
      _unreachableExtensions.add(extensionId);

  AppPersistence._();

  static bool get isInitialized => _paths != null;

  static AppPaths get paths {
    final resolved = _paths;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static SecureTokenStore get secureTokenStore {
    final resolved = _secureTokenStore;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static WindowStateRepository get windowStateRepository {
    final resolved = _windowStateRepository;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static AppSettingsRepository get settingsRepository {
    final resolved = _settingsRepository;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static TrackingRepository get trackingRepository {
    final resolved = _trackingRepository;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static List<TrackedAnime> get trackedAnime {
    final resolved = _trackedAnime;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static set trackedAnime(List<TrackedAnime> value) {
    if (_trackedAnime == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    _trackedAnime = value;
  }

  static AppSettings get settings {
    final resolved = _settings;
    if (resolved == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    return resolved;
  }

  static set settings(AppSettings value) {
    if (_settings == null) {
      throw StateError('AppPersistence.initialize must be called first.');
    }
    _settings = value;
  }

  /// Everything the app needs to run, including in a background engine
  /// with no UI. Without a [browserTransport], sources that need the
  /// embedded browser fail with a retryable error.
  static Future<void> initializeCore({
    Directory? rootDirectory,
    BrowserTransport? browserTransport,
    bool recoverExtensions = false,
  }) async {
    if (_paths != null) return;

    final initializedPaths = rootDirectory == null
        ? await AppPaths.initialize()
        : await AppPaths.fromRootDirectory(rootDirectory);
    final settingsRepository = AppSettingsRepository(
      file: initializedPaths.settingsFile,
    );
    final loadedSettings = await settingsRepository.load();
    final trackingRepository = TrackingRepository(
      file: initializedPaths.trackedAnimeFile,
    );
    final loadedTrackedAnime = await trackingRepository.load();
    final tokenStore = SecureTokenStore(
      settingsRepository: settingsRepository,
      readSettings: () => _settings ?? loadedSettings,
      writeSettings: (settings) => _settings = settings,
    );
    final proxyConfiguration = await tokenStore.readTorrentProxyConfiguration();
    final settings = proxyConfiguration == null
        ? loadedSettings
        : loadedSettings.copyWith(
            torrent: loadedSettings.torrent.copyWith(
              proxyMode: TorrentProxyMode.values.byName(
                proxyConfiguration.mode,
              ),
              proxyHost: proxyConfiguration.host,
              proxyPort: proxyConfiguration.port,
              proxyUsername: proxyConfiguration.username,
              proxyPassword: proxyConfiguration.password,
            ),
          );

    _paths = initializedPaths;
    _settingsRepository = settingsRepository;
    _settings = settings;
    _trackingRepository = trackingRepository;
    _trackedAnime = loadedTrackedAnime;
    _secureTokenStore = tokenStore;

    DownloadConfig.getInstance().updateMaxBytesPerSecond(
      settings.downloads.maxDownloadBytesPerSecond.toDouble(),
    );
    NetConfig.initialize(
      cacheDirectory: initializedPaths.networkDioCacheDirectory,
    );
    final netConfig = NetConfig.getInstance();
    netConfig.updateCacheTtls(
      liveSearch: settings.storage.liveSearchCacheTtl,
      catalogue: settings.storage.catalogueCacheTtl,
      reference: settings.storage.referenceCacheTtl,
    );
    await GlobalDio.initialize(
      cookiesDirectory: initializedPaths.networkCookiesDirectory,
    );
    if (recoverExtensions) {
      await ExtensionInstaller.recoverInterrupted(
        initializedPaths.extensionsDirectory,
      );
    }
    sources = await SourceCatalog.load(initializedPaths.extensionsDirectory);
    ExtensionHost.instance = IsolateExtensionHost(
      config: ExtensionWorkerConfig(
        appDataRootPath: initializedPaths.rootDirectory.path,
        userAgent: netConfig.userAgent,
      ),
      browserTransport: browserTransport,
      onOffline: (error) =>
          GlobalDio.connectivityInterceptor?.reportOfflineNetworkError(error),
      onSourceUnreachable: reportUnreachableExtension,
      readSettings: () async =>
          ExtensionWorkerSettings.from(AppPersistence.settings),
    );
  }

  /// [initializeCore] plus what only the UI engine uses.
  static Future<void> initialize({Directory? rootDirectory}) async {
    if (_windowStateRepository != null) return;
    final browserTransport = BrowserTransportService.instance;
    await initializeCore(
      rootDirectory: rootDirectory,
      browserTransport: browserTransport,
      // Extensions are only installed from the UI engine.
      recoverExtensions: true,
    );
    _windowStateRepository = WindowStateRepository(file: paths.windowStateFile);
    AppImageCache.initialize(
      paths,
      maxSizeBytes: settings.storage.imageCacheMaxBytes,
    );
    browserTransport.updateIdleTimeout(
      settings.sources.browserTransportIdleTimeout,
    );
    browserTransport.reconcileOrigins(sources.browserOrigins);
  }

  /// Rereads the installed extensions and restarts the worker that runs
  /// them.
  static Future<SourceCatalog> reloadSources() async {
    sources = await SourceCatalog.load(paths.extensionsDirectory);
    BrowserTransportService.instance.reconcileOrigins(sources.browserOrigins);
    await ExtensionHost.instance.reloadExtensions();
    return sources;
  }

  static Future<void> clearNetworkSession() async {
    await Future.wait([
      GlobalDio.cookieJar.deleteAll(),
      BrowserTransportService.instance.clearSessions(),
      ExtensionHost.instance.clearNetworkSession(),
    ]);
  }

  static Future<void> clearHttpCache() async {
    await Future.wait([
      NetConfig.getInstance().cacheStore?.clean() ?? Future<void>.value(),
      ExtensionHost.instance.clearHttpCache(),
    ]);
  }

  static Future<void> clearImageCache() async {
    await AppImageCache.manager.emptyCache();
  }

  static Future<void> clearCaches() async {
    await Future.wait([clearImageCache(), clearHttpCache()]);
  }

  static Future<void> clearAppCacheAndSessions() async {
    await Future.wait([clearCaches(), clearNetworkSession()]);
  }
}
