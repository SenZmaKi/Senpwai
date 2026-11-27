import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/extension_source.dart';
import 'package:senpwai/extensions/js/js_extension.dart';
import 'package:senpwai/shared/log.dart';

final _log = Logger('senpwai.extensions.registry');

/// The installed extensions, each in `<directory>/<id>/` as `manifest.json`
/// and `index.js`. Engines start on first use.
class JsExtensionRegistry {
  final List<JsExtension> extensions;

  JsExtensionRegistry(this.extensions);

  /// Skips, and logs, any extension that cannot be read.
  static Future<JsExtensionRegistry> load(Directory directory) async {
    if (!await directory.exists()) return JsExtensionRegistry(const []);
    final extensions = <String, JsExtension>{};
    await for (final entry in directory.list()) {
      if (entry is! Directory) continue;
      try {
        final extension = await _read(entry);
        if (extensions.containsKey(extension.manifest.id)) continue;
        extensions[extension.manifest.id] = extension;
      } on Object catch (error) {
        _log.warningWithMetadata(
          'Skipping unreadable extension',
          metadata: {'directory': entry.path, 'error': '$error'},
        );
      }
    }
    return JsExtensionRegistry(extensions.values.toList());
  }

  static Future<JsExtension> _read(Directory directory) async {
    final manifestJson = await File(
      path.join(directory.path, 'manifest.json'),
    ).readAsString();
    final manifest = ExtensionManifest.fromJson(
      (jsonDecode(manifestJson) as Map).cast<String, Object?>(),
    );
    if (path.basename(directory.path) != manifest.id) {
      throw FormatException(
        'Directory ${path.basename(directory.path)} holds ${manifest.id}',
      );
    }
    final bundle = await File(
      path.join(directory.path, 'index.js'),
    ).readAsString();
    return JsExtension(manifest: manifest, bundle: bundle);
  }

  Iterable<ExtensionSourceClient> get sources => [
    for (final extension in extensions)
      for (final source in extension.manifest.sources)
        ExtensionSourceClient(extension, source),
  ];

  ExtensionSourceClient? source(String extensionId, String sourceId) => sources
      .where(
        (client) =>
            client.extension.manifest.id == extensionId &&
            client.source.id == sourceId,
      )
      .firstOrNull;

  /// Per-host request limits every extension declares.
  Map<String, int> get hostConcurrency => {
    for (final extension in extensions) ...extension.manifest.hostConcurrency,
  };

  /// Hosts whose requests go through the WebView session.
  Map<String, Uri> get browserOrigins => {
    for (final extension in extensions)
      for (final host in extension.manifest.browserHosts)
        host: Uri.https(host, '/'),
  };

  void dispose() {
    for (final extension in extensions) {
      extension.dispose();
    }
  }
}
