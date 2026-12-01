import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/torrent_review.dart';
import 'package:senpwai/settings/models.dart';
import 'package:senpwai/tracking/notifier.dart';
import 'package:senpwai/shared/net/download/download_config.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/persistence/app_image_cache.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';
import 'package:senpwai/shared/persistence/secure_token_store.dart';
import 'package:senpwai/sources/shared/shared.dart';
import 'package:senpwai/ui/shared/theme/theme.dart';
import 'package:senpwai/ui/shared/launch_at_startup_manager.dart';

class AppSettingsNotifier extends Notifier<AppSettings> {
  static final provider = NotifierProvider<AppSettingsNotifier, AppSettings>(
    AppSettingsNotifier.new,
  );

  @override
  AppSettings build() => AppPersistence.settings;

  AppSettings get currentState => state;

  Future<void> _proxyUpdates = Future<void>.value();

  /// Restores the device-aware settings baseline.
  ///
  /// AniList authentication, downloads, tracking, caches, and window bounds
  /// are deliberately outside the settings-reset scope.
  Future<void> resetToDefaults() async {
    final defaults = await AppPersistence.settingsRepository.createDefaults();
    await _commit(defaults);
  }

  Future<void> _commit(AppSettings next) async {
    state = next;
    await AppPersistence.settingsRepository.save(next);
    AppPersistence.settings = next;
    _applyRuntimeSettings(next);
  }

  void _applyRuntimeSettings(AppSettings settings) {
    DownloadConfig.getInstance().updateMaxBytesPerSecond(
      settings.downloads.maxDownloadBytesPerSecond.toDouble(),
    );
    final netConfig = NetConfig.getInstance();
    netConfig.updateCacheTtls(
      liveSearch: settings.storage.liveSearchCacheTtl,
      catalogue: settings.storage.catalogueCacheTtl,
      reference: settings.storage.referenceCacheTtl,
    );
    AppImageCache.applyMaxSizeBytes(settings.storage.imageCacheMaxBytes);
    BrowserTransportService.instance.updateIdleTimeout(
      settings.sources.browserTransportIdleTimeout,
    );
  }

  Future<void> setBrightnessMode(BrightnessMode mode) {
    return _commit(
      state.copyWith(
        appearance: state.appearance.copyWith(brightnessMode: mode),
      ),
    );
  }

  Future<void> setThemePreset(SenpwaiThemePreset preset) {
    return _commit(
      state.copyWith(
        appearance: state.appearance.copyWith(themePreset: preset),
      ),
    );
  }

  Future<void> setDisplayFontFamily(String family) {
    return _commit(
      state.copyWith(
        appearance: state.appearance.copyWith(displayFontFamily: family),
      ),
    );
  }

  Future<void> setBodyFontFamily(String family) {
    return _commit(
      state.copyWith(
        appearance: state.appearance.copyWith(bodyFontFamily: family),
      ),
    );
  }

  Future<void> setCardViewMode(CardViewMode mode) {
    return _commit(
      state.copyWith(appearance: state.appearance.copyWith(cardViewMode: mode)),
    );
  }

  Future<void> setHideSynopses(bool value) => _commit(
    state.copyWith(appearance: state.appearance.copyWith(hideSynopses: value)),
  );

  Future<void> setPauseBannerRotation(bool value) => _commit(
    state.copyWith(
      appearance: state.appearance.copyWith(pauseBannerRotation: value),
    ),
  );

  Future<void> setCompactCards(bool value) => _commit(
    state.copyWith(appearance: state.appearance.copyWith(compactCards: value)),
  );

  Future<void> setShowNativeTitle(bool value) => _commit(
    state.copyWith(
      appearance: state.appearance.copyWith(showNativeTitle: value),
    ),
  );

  Future<void> setShowGenres(bool value) => _commit(
    state.copyWith(appearance: state.appearance.copyWith(showGenres: value)),
  );

  Future<void> setReduceMotion(bool value) => _commit(
    state.copyWith(appearance: state.appearance.copyWith(reduceMotion: value)),
  );

  Future<void> setHideAnimeRatings(bool hide) {
    return _commit(
      state.copyWith(
        appearance: state.appearance.copyWith(hideAnimeRatings: hide),
      ),
    );
  }

  Future<void> setWindowAlwaysOnTop(bool alwaysOnTop) {
    return _commit(
      state.copyWith(window: state.window.copyWith(alwaysOnTop: alwaysOnTop)),
    );
  }

  Future<void> setWindowCloseToTray(bool closeToTray) {
    return _commit(
      state.copyWith(window: state.window.copyWith(closeToTray: closeToTray)),
    );
  }

  Future<void> setWindowConfirmOnQuit(bool confirmOnQuit) {
    return _commit(
      state.copyWith(
        window: state.window.copyWith(confirmOnQuit: confirmOnQuit),
      ),
    );
  }

  Future<void> setWindowStartMaximized(bool startMaximized) {
    return _commit(
      state.copyWith(
        window: state.window.copyWith(
          startMaximized: startMaximized,
          startFullScreen: startMaximized ? false : null,
        ),
      ),
    );
  }

  Future<void> setWindowStartFullScreen(bool startFullScreen) {
    return _commit(
      state.copyWith(
        window: state.window.copyWith(
          startFullScreen: startFullScreen,
          startMaximized: startFullScreen ? false : null,
        ),
      ),
    );
  }

  Future<void> setLaunchAtStartup(bool launchAtStartup) async {
    await LaunchAtStartupManager.getInstance().setEnabled(launchAtStartup);
    await _commit(
      state.copyWith(
        window: state.window.copyWith(launchAtStartup: launchAtStartup),
      ),
    );
  }

  Future<void> setAutomaticallyDownloadUpdates(bool enabled) {
    return _commit(
      state.copyWith(
        updates: state.updates.copyWith(automaticallyDownload: enabled),
      ),
    );
  }

  Future<void> setTitleLanguage(TitleLanguagePreference language) {
    return _commit(
      state.copyWith(content: state.content.copyWith(titleLanguage: language)),
    );
  }

  Future<void> setShowAdultContent(bool show) {
    return _commit(
      state.copyWith(content: state.content.copyWith(showAdultContent: show)),
    );
  }

  Future<void> setDefaultResolution(Resolution resolution) {
    return _commit(
      state.copyWith(
        content: state.content.copyWith(defaultResolution: resolution),
      ),
    );
  }

  Future<void> setDefaultAudioLanguage(Language language) {
    return _commit(
      state.copyWith(
        content: state.content.copyWith(defaultAudioLanguage: language),
      ),
    );
  }

  Future<void> setDefaultDownloadRoot(String? root) {
    final roots = root == null ? const <String>[] : [root];
    return setDownloadRootDirectories(roots);
  }

  Future<void> setDownloadRootDirectories(List<String> roots) {
    final normalizedRoots = _uniqueNonEmptyStrings(roots);
    return _commit(
      state.copyWith(
        downloads: state.downloads.copyWith(
          defaultRootDirectory: normalizedRoots.firstOrNull,
          rootDirectories: normalizedRoots,
          clearDefaultRootDirectory: normalizedRoots.isEmpty,
        ),
      ),
    );
  }

  Future<void> addDownloadRootDirectory(String root) {
    final normalized = root.trim();
    if (normalized.isEmpty) return Future.value();
    return setDownloadRootDirectories([
      ...state.downloads.effectiveRootDirectories,
      normalized,
    ]);
  }

  Future<void> removeDownloadRootDirectory(String root) {
    return setDownloadRootDirectories([
      for (final existing in state.downloads.effectiveRootDirectories)
        if (existing != root) existing,
    ]);
  }

  Future<void> setAllowAudioFallback(bool enabled) => _commit(
    state.copyWith(
      content: state.content.copyWith(allowAudioFallback: enabled),
    ),
  );

  Future<void> setAllowQualityFallback(bool enabled) => _commit(
    state.copyWith(
      content: state.content.copyWith(allowQualityFallback: enabled),
    ),
  );

  Future<void> upsertCustomAnimeFolder({
    required String animeTitle,
    required String folder,
  }) async {
    final normalizedTitle = animeTitle.trim();
    final normalizedFolder = folder.trim();
    if (normalizedTitle.isEmpty || normalizedFolder.isEmpty) {
      return;
    }
    final nextFolders = [
      for (final existing in state.downloads.customAnimeFolders)
        if (_folderTitleKey(existing.animeTitle) !=
            _folderTitleKey(normalizedTitle))
          existing,
      CustomAnimeFolder(animeTitle: normalizedTitle, folder: normalizedFolder),
    ];
    await _commit(
      state.copyWith(
        downloads: state.downloads.copyWith(customAnimeFolders: nextFolders),
      ),
    );
    await ref
        .read(TrackingNotifier.provider.notifier)
        .updateDownloadFolder(
          animeTitle: normalizedTitle,
          folder: normalizedFolder,
        );
  }

  Future<void> setHttpMaxDownloadBytesPerSecond(int bytes) {
    return _commit(
      state.copyWith(
        downloads: state.downloads.copyWith(
          maxDownloadBytesPerSecond: bytes < 0 ? 0 : bytes,
        ),
      ),
    );
  }

  Future<void> setHttpMaxActiveDownloads(int limit) {
    return _commit(
      state.copyWith(
        downloads: state.downloads.copyWith(
          maxActiveDownloads: limit < -1 ? -1 : limit,
        ),
      ),
    );
  }

  Future<void> setHttpConnectionsPerDownload(int connections) {
    if (connections != DownloadPreferences.automaticConnectionsPerDownload &&
        (connections < DownloadPreferences.minConnectionsPerDownload ||
            connections > DownloadPreferences.maxConnectionsPerDownload)) {
      return Future.value();
    }
    return _commit(
      state.copyWith(
        downloads: state.downloads.copyWith(
          connectionsPerDownload: connections,
        ),
      ),
    );
  }

  Future<void> setSkipFillers(bool skip) {
    return _commit(
      state.copyWith(downloads: state.downloads.copyWith(skipFillers: skip)),
    );
  }

  Future<void> setSourceEnabled(SourceId source, bool enabled) {
    final disabled = {...state.sources.disabledSources};
    enabled ? disabled.remove(source) : disabled.add(source);
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(disabledSources: disabled),
      ),
    );
  }

  Future<void> setSourcePriority(List<SourceId> priority) {
    return _commit(
      state.copyWith(sources: state.sources.copyWith(priority: priority)),
    );
  }

  /// [value] null restores the limits [source]'s extension declares.
  Future<void> setSourceRequestConcurrency(SourceId source, int? value) {
    final limits = {...state.sources.requestConcurrency};
    value == null ? limits.remove(source) : limits[source] = value;
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(requestConcurrency: limits),
      ),
    );
  }

  /// [value] null restores the default [extensionId]'s manifest declares.
  Future<void> setExtensionSetting(
    String extensionId,
    String key,
    Object? value,
  ) {
    final values = {...?state.sources.extensionSettings[extensionId]};
    value == null ? values.remove(key) : values[key] = value;
    final all = {...state.sources.extensionSettings};
    values.isEmpty ? all.remove(extensionId) : all[extensionId] = values;
    return _commit(
      state.copyWith(sources: state.sources.copyWith(extensionSettings: all)),
    );
  }

  Future<void> resetExtensionSettings(String extensionId) {
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(
          extensionSettings: {...state.sources.extensionSettings}
            ..remove(extensionId),
        ),
      ),
    );
  }

  Future<void> setBrowserTransportIdleTimeoutMinutes(int minutes) {
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(
          browserTransportIdleTimeoutMinutes: minutes,
        ),
      ),
    );
  }

  Future<void> setTorrentDefaultFilters(TorrentManualSearchFilters filters) {
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(torrentDefaultFilters: filters),
      ),
    );
  }

  Future<void> setSkipTorrentReviewWhenUnambiguous(bool value) {
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(
          skipTorrentReviewWhenUnambiguous: value,
        ),
      ),
    );
  }

  Future<void> setSkipUnavailableTorrentEpisodes(bool value) {
    return _commit(
      state.copyWith(
        sources: state.sources.copyWith(skipUnavailableTorrentEpisodes: value),
      ),
    );
  }

  Future<void> setTorrentMaxDownloadBytesPerSecond(int bytes) {
    return _commit(
      state.copyWith(
        torrent: state.torrent.copyWith(
          maxDownloadBytesPerSecond: bytes < 0 ? 0 : bytes,
        ),
      ),
    );
  }

  Future<void> setTorrentMaxUploadBytesPerSecond(int bytes) {
    return _commit(
      state.copyWith(
        torrent: state.torrent.copyWith(
          maxUploadBytesPerSecond: bytes < 0 ? 0 : bytes,
        ),
      ),
    );
  }

  Future<void> setTorrentLimits({
    int? maxActiveDownloads,
    int? maxActiveSeeds,
    int? maxConnections,
    int? seedRatioLimit,
    int? seedTimeLimitMinutes,
    int? torrentPort,
  }) {
    return _commit(
      state.copyWith(
        torrent: state.torrent.copyWith(
          maxActiveDownloads: maxActiveDownloads == null
              ? null
              : maxActiveDownloads < -1
              ? -1
              : maxActiveDownloads,
          maxActiveSeeds: maxActiveSeeds == null
              ? null
              : maxActiveSeeds < -1
              ? -1
              : maxActiveSeeds,
          maxConnections: maxConnections == null
              ? null
              : maxConnections < 1
              ? 1
              : maxConnections,
          seedRatioLimit: seedRatioLimit == null
              ? null
              : seedRatioLimit < 0
              ? 0
              : seedRatioLimit,
          seedTimeLimitMinutes: seedTimeLimitMinutes == null
              ? null
              : seedTimeLimitMinutes < 0
              ? 0
              : seedTimeLimitMinutes,
          torrentPort: torrentPort?.clamp(0, 65535).toInt(),
        ),
      ),
    );
  }

  Future<void> setTorrentSeedingMode(TorrentSeedingMode mode) {
    return _commit(
      state.copyWith(torrent: state.torrent.copyWith(seedingMode: mode)),
    );
  }

  Future<void> setTorrentAdvanced({
    bool? vpnBindingEnabled,
    String? vpnInterface,
    TorrentEncryptionMode? encryptionMode,
    bool? anonymousMode,
    bool? enableIncomingTcp,
    bool? enableIncomingUtp,
    bool? enableOutgoingTcp,
    bool? enableOutgoingUtp,
  }) {
    return _commit(
      state.copyWith(
        torrent: state.torrent.copyWith(
          vpnBindingEnabled: vpnBindingEnabled,
          vpnInterface: vpnInterface?.trim(),
          encryptionMode: encryptionMode,
          anonymousMode: anonymousMode,
          enableIncomingTcp: enableIncomingTcp,
          enableIncomingUtp: enableIncomingUtp,
          enableOutgoingTcp: enableOutgoingTcp,
          enableOutgoingUtp: enableOutgoingUtp,
        ),
      ),
    );
  }

  Future<void> setTorrentProxy({
    TorrentProxyMode? proxyMode,
    String? proxyHost,
    int? proxyPort,
    String? proxyUsername,
    String? proxyPassword,
  }) {
    final update = _proxyUpdates.then((_) async {
      final nextProxy = state.torrent.copyWith(
        proxyMode: proxyMode,
        proxyHost: proxyHost?.trim(),
        proxyPort: proxyPort?.clamp(0, 65535).toInt(),
        proxyUsername: proxyUsername,
        proxyPassword: proxyPassword,
      );
      await AppPersistence.secureTokenStore.writeTorrentProxyConfiguration(
        SecureTorrentProxyConfiguration(
          mode: nextProxy.proxyMode.name,
          host: nextProxy.proxyHost,
          port: nextProxy.proxyPort,
          username: nextProxy.proxyUsername,
          password: nextProxy.proxyPassword,
        ),
      );
      // Other settings may have changed while the secure write was pending.
      await _commit(
        state.copyWith(
          torrent: state.torrent.copyWith(
            proxyMode: nextProxy.proxyMode,
            proxyHost: nextProxy.proxyHost,
            proxyPort: nextProxy.proxyPort,
            proxyUsername: nextProxy.proxyUsername,
            proxyPassword: nextProxy.proxyPassword,
          ),
        ),
      );
    });
    _proxyUpdates = update.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return update;
  }

  Future<void> setTorrentDiscovery({
    bool? enableDht,
    bool? enableLsd,
    bool? enableUpnp,
    bool? enableNatPmp,
  }) {
    return _commit(
      state.copyWith(
        torrent: state.torrent.copyWith(
          enableDht: enableDht,
          enableLsd: enableLsd,
          enableUpnp: enableUpnp,
          enableNatPmp: enableNatPmp,
        ),
      ),
    );
  }

  Future<void> setTrackerCheckIntervalHours(int hours) {
    return _commit(
      state.copyWith(
        anilist: state.anilist.copyWith(
          trackerCheckIntervalHours: hours < 0 ? 0 : hours,
        ),
      ),
    );
  }

  Future<void> setBackgroundDownloads(bool enabled) {
    return _commit(
      state.copyWith(
        anilist: state.anilist.copyWith(backgroundDownloads: enabled),
      ),
    );
  }

  Future<void> setImageCacheMaxBytes(int bytes) {
    return _commit(
      state.copyWith(
        storage: state.storage.copyWith(
          imageCacheMaxBytes: bytes < 0 ? 0 : bytes,
        ),
      ),
    );
  }

  Future<void> setLiveSearchCacheTtl(Duration duration) => _commit(
    state.copyWith(
      storage: state.storage.copyWith(
        liveSearchCacheTtlSeconds: duration.inSeconds,
      ),
    ),
  );

  Future<void> setCatalogueCacheTtl(Duration duration) => _commit(
    state.copyWith(
      storage: state.storage.copyWith(
        catalogueCacheTtlSeconds: duration.inSeconds,
      ),
    ),
  );

  Future<void> setReferenceCacheTtl(Duration duration) => _commit(
    state.copyWith(
      storage: state.storage.copyWith(
        referenceCacheTtlSeconds: duration.inSeconds,
      ),
    ),
  );

  Future<void> setNotificationsEnabled(bool enabled) {
    return _commit(
      state.copyWith(
        notifications: state.notifications.copyWith(
          enabled: enabled,
          permissionDenied: enabled
              ? state.notifications.permissionDenied
              : false,
        ),
      ),
    );
  }

  Future<void> setNotificationPermissionDenied(bool denied) {
    return _commit(
      state.copyWith(
        notifications: state.notifications.copyWith(
          enabled: denied ? false : state.notifications.enabled,
          permissionDenied: denied,
        ),
      ),
    );
  }

  Future<void> setDownloadNotificationStyle(DownloadNotificationStyle style) {
    return _commit(
      state.copyWith(
        notifications: state.notifications.copyWith(downloadStyle: style),
      ),
    );
  }

  Future<void> setShowWindowsProgressNotification(bool show) {
    return _commit(
      state.copyWith(
        notifications: state.notifications.copyWith(
          showWindowsProgressNotification: show,
        ),
      ),
    );
  }
}

List<String> _uniqueNonEmptyStrings(List<String> values) {
  final normalized = <String>[];
  for (final value in values) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty && !normalized.contains(trimmed)) {
      normalized.add(trimmed);
    }
  }
  return normalized;
}

String _folderTitleKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[\s._-]+'), '');
