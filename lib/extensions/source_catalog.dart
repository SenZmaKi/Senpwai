import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/extension_registry.dart';
import 'package:senpwai/shared/log.dart';

final _log = Logger('senpwai.extensions.catalog');

enum SourceKind {
  /// Lists episodes and direct download links.
  episodes,

  /// Searches a torrent index; the app picks torrents and files.
  torrents,
}

/// One installed source as the app presents it.
class SourceInfo {
  final SourceId id;
  final String name;
  final SourceKind kind;
  final String extensionName;
  final String extensionVersion;

  /// Absolute path of the extension's icon, if it ships one.
  final String? iconPath;

  /// Accent colour as `0xRRGGBB`.
  final int? color;

  /// Whether some requests go through the embedded browser, which may ask
  /// the user to complete a verification.
  final bool usesBrowser;

  /// The manifest's `maxConcurrentEpisodes`.
  final int defaultConcurrency;

  /// The manifest's `priority`.
  final int priority;

  const SourceInfo({
    required this.id,
    required this.name,
    required this.kind,
    required this.extensionName,
    required this.extensionVersion,
    this.iconPath,
    this.color,
    this.usesBrowser = false,
    this.defaultConcurrency = 5,
    this.priority = 0,
  });

  bool get isTorrent => kind == SourceKind.torrents;
}

/// The installed sources, read from manifests without running any extension
/// code, so the UI isolate can list them while the worker runs them.
class SourceCatalog {
  /// In default order: manifest `priority`, highest first, then id.
  final List<SourceInfo> sources;

  /// Hosts whose requests go through the embedded browser.
  final Map<String, Uri> browserOrigins;

  /// The settings each extension declares, by extension id. Extensions
  /// without settings are left out.
  final Map<String, List<ExtensionSetting>> settings;

  const SourceCatalog(
    this.sources, {
    this.browserOrigins = const {},
    this.settings = const {},
  });

  static const empty = SourceCatalog([]);

  /// Skips, and logs, extensions that cannot be read.
  static Future<SourceCatalog> load(Directory directory) async {
    if (!await directory.exists()) return empty;
    final manifests = <ExtensionManifest>[];
    final directories = await directory
        .list()
        .where((entry) => entry is Directory)
        .cast<Directory>()
        .toList();
    directories.sort((a, b) => a.path.compareTo(b.path));
    for (final entry in directories) {
      if (path.basename(entry.path).startsWith('.')) continue;
      try {
        manifests.add(await JsExtensionRegistry.readManifest(entry));
      } on Object catch (error) {
        _log.warningWithMetadata(
          'Skipping unreadable extension',
          metadata: {'directory': entry.path, 'error': '$error'},
        );
      }
    }
    final nameCounts = <String, int>{};
    for (final manifest in manifests) {
      for (final source in manifest.sources) {
        nameCounts.update(source.name, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final extensionNameCounts = <String, int>{};
    for (final manifest in manifests) {
      extensionNameCounts.update(
        manifest.name,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    // Sources sharing a name are told apart by their extension's name, or by
    // its id when the extensions share a name too, or by their own id within
    // one extension.
    String nameOf(ExtensionManifest manifest, ExtensionSourceManifest source) {
      if (nameCounts[source.name]! == 1) return source.name;
      final siblings = manifest.sources.where((s) => s.name == source.name);
      if (siblings.length > 1) return '${source.name} · ${source.id}';
      final owner = extensionNameCounts[manifest.name]! == 1
          ? manifest.name
          : manifest.id;
      return '${source.name} · $owner';
    }

    return SourceCatalog(
      [
        for (final manifest in manifests)
          for (final source in manifest.sources)
            SourceInfo(
              id: SourceId('${manifest.id}/${source.id}'),
              name: nameOf(manifest, source),
              kind: source.searchesTorrents
                  ? SourceKind.torrents
                  : SourceKind.episodes,
              extensionName: manifest.name,
              extensionVersion: manifest.version,
              iconPath: manifest.icon == null
                  ? null
                  : path.join(directory.path, manifest.id, manifest.icon),
              color: manifest.color,
              usesBrowser: manifest.browserHosts.isNotEmpty,
              defaultConcurrency: source.maxConcurrentEpisodes,
              priority: source.priority,
            ),
      ]..sort(
        (a, b) => compareSourceDefaults(
          a.priority,
          a.id.value,
          b.priority,
          b.id.value,
        ),
      ),
      browserOrigins: {
        for (final manifest in manifests)
          for (final host in manifest.browserHosts) host: Uri.https(host, '/'),
      },
      settings: {
        for (final manifest in manifests)
          if (manifest.settings.isNotEmpty) manifest.id: manifest.settings,
      },
    );
  }

  SourceInfo? operator [](SourceId id) =>
      sources.where((source) => source.id == id).firstOrNull;

  /// [id]'s name, or its id once the extension is uninstalled.
  String nameOf(SourceId id) => this[id]?.name ?? id.value;

  bool isTorrent(SourceId id) => this[id]?.isTorrent ?? false;
}
