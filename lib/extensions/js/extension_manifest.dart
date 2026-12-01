import 'dart:io';

import 'package:senpwai/extensions/js/js_prelude.dart';

/// Marks a source that searches a torrent index instead of listing episodes;
/// the app picks torrents and files from what `searchTorrents` returns.
const torrentSearchCapability = 'torrentSearch';

/// Operations every episode source implements. `details` (alternative
/// titles for matching) and `resolveLink` (a direct URL for a link without
/// one) are optional.
const requiredSourceOperations = {'search', 'episodes', 'links'};

/// Operations every torrent source implements.
const requiredTorrentOperations = {'searchTorrents'};

/// An extension's `manifest.json`. It is read without running any code, so
/// everything the host must enforce or show before loading lives here.
class ExtensionManifest {
  final String id;
  final String name;
  final String version;
  final int apiVersion;

  /// Hosts the extension may request. `*.example.com` matches subdomains of
  /// example.com, not example.com itself.
  final List<String> hosts;

  /// Exact hosts whose requests go through the WebView session.
  final List<String> browserHosts;

  /// Maximum concurrent requests per exact host.
  final Map<String, int> hostConcurrency;

  final List<ExtensionSourceManifest> sources;
  final List<ExtensionSetting> settings;

  /// File name of a square PNG in the extension's folder.
  final String? icon;

  /// Accent colour as `0xRRGGBB`, from a `#RRGGBB` manifest value.
  final int? color;

  const ExtensionManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.apiVersion,
    required this.hosts,
    this.browserHosts = const [],
    this.hostConcurrency = const {},
    required this.sources,
    this.settings = const [],
    this.icon,
    this.color,
  });

  static final _idPattern = RegExp(r'^[a-z0-9][a-z0-9_.-]{0,63}$');
  static final _colorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');

  /// A plain file name: no folders, no `..`.
  static final _fileNamePattern = RegExp(
    r'^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$',
  );

  static bool isPlainFileName(String name) =>
      _fileNamePattern.hasMatch(name) && !name.contains('..');
  static final _hostPattern = RegExp(
    r'^(\*\.)?[a-z0-9-]+(\.[a-z0-9-]+)+$',
    caseSensitive: false,
  );

  /// Throws a [FormatException] naming the first invalid field.
  factory ExtensionManifest.fromJson(Map<String, Object?> json) {
    final id = _string(json, 'id');
    if (!_idPattern.hasMatch(id)) {
      throw FormatException('Invalid extension id "$id"');
    }
    final apiVersion = _field<int>(json, 'apiVersion');
    if (apiVersion != jsExtensionApiVersion) {
      throw FormatException(
        'Extension $id targets API $apiVersion; this app supports '
        '$jsExtensionApiVersion',
      );
    }
    final hosts = _strings(json, 'hosts');
    for (final host in hosts) {
      if (!_hostPattern.hasMatch(host)) {
        throw FormatException('Invalid host "$host" in $id');
      }
    }
    final icon = json['icon'] == null ? null : _string(json, 'icon');
    if (icon != null && !isPlainFileName(icon)) {
      throw FormatException('Invalid icon "$icon" in $id');
    }
    final color = json['color'] == null ? null : _string(json, 'color');
    if (color != null && !_colorPattern.hasMatch(color)) {
      throw FormatException('Invalid color "$color" in $id');
    }
    final manifest = ExtensionManifest(
      id: id,
      icon: icon,
      color: color == null ? null : int.parse(color.substring(1), radix: 16),
      name: _string(json, 'name'),
      version: _string(json, 'version'),
      apiVersion: apiVersion,
      hosts: hosts.map((host) => host.toLowerCase()).toList(),
      browserHosts: [
        for (final host in _strings(json, 'browserHosts', optional: true))
          host.toLowerCase(),
      ],
      hostConcurrency: {
        for (final MapEntry(:key, :value) in _field<Map<String, Object?>>(
          json,
          'hostConcurrency',
          fallback: const {},
        ).entries)
          key.toLowerCase(): _positive(value, 'hostConcurrency.$key'),
      },
      sources: [
        for (final source in _field<List<Object?>>(json, 'sources'))
          ExtensionSourceManifest.fromJson(_map(source, 'sources[]')),
      ],
      settings: [
        for (final setting in _field<List<Object?>>(
          json,
          'settings',
          fallback: const [],
        ))
          ExtensionSetting.fromJson(_map(setting, 'settings[]')),
      ],
    );
    if (manifest.sources.isEmpty) {
      throw FormatException('Extension $id declares no sources');
    }
    final sourceIds = manifest.sources.map((source) => source.id).toSet();
    if (sourceIds.length != manifest.sources.length) {
      throw FormatException('Extension $id declares a source id twice');
    }
    for (final host in [
      ...manifest.browserHosts,
      ...manifest.hostConcurrency.keys,
    ]) {
      if (host.startsWith('*.') || !manifest.allowsHost(host)) {
        throw FormatException('$id configures undeclared host "$host"');
      }
    }
    return manifest;
  }

  bool allowsHost(String host) {
    final candidate = host.toLowerCase();
    return hosts.any(
      (allowed) => allowed.startsWith('*.')
          ? candidate.endsWith(allowed.substring(1))
          : candidate == allowed,
    );
  }

  /// Whether the app may download from [uri]. File hosts are often
  /// unpredictable CDNs, so any public host is allowed, but local and private
  /// network addresses only when the manifest declares them.
  bool allowsDownloadUri(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    if (allowsHost(uri.host)) return true;
    final host = uri.host.toLowerCase();
    if (host.isEmpty || host == 'localhost' || host.endsWith('.localhost')) {
      return false;
    }
    final address = InternetAddress.tryParse(host);
    return address == null || !_isLocal(address);
  }

  static bool _isLocal(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
      return true;
    }
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return bytes[0] == 0 ||
          bytes[0] == 10 ||
          (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] < 128) ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] < 32) ||
          (bytes[0] == 192 && bytes[1] == 168);
    }
    // Unspecified, unique local (fc00::/7) and IPv4-mapped addresses.
    final mapped =
        bytes.sublist(0, 10).every((byte) => byte == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff;
    if (mapped) {
      return _isLocal(InternetAddress.fromRawAddress(bytes.sublist(12)));
    }
    return bytes.every((byte) => byte == 0) || (bytes[0] & 0xfe) == 0xfc;
  }

  /// Default values merged with [stored] values that still match the schema.
  Map<String, Object?> settingValues([Map<String, Object?> stored = const {}]) {
    return {
      for (final setting in settings)
        setting.key: setting.accepts(stored[setting.key])
            ? stored[setting.key]
            : setting.defaultValue,
    };
  }
}

class ExtensionSourceManifest {
  final String id;
  final String name;

  /// Feature flags, e.g. `torrentSearch`. Unknown flags are kept so newer
  /// extensions still load.
  final Set<String> capabilities;

  /// How many episodes are resolved at once while planning.
  final int maxConcurrentEpisodes;

  /// Where the source goes among those the user hasn't ordered, highest
  /// first.
  final int priority;

  bool get searchesTorrents => capabilities.contains(torrentSearchCapability);

  Set<String> get requiredOperations =>
      searchesTorrents ? requiredTorrentOperations : requiredSourceOperations;

  const ExtensionSourceManifest({
    required this.id,
    required this.name,
    this.capabilities = const {},
    this.maxConcurrentEpisodes = 5,
    this.priority = 0,
  });

  factory ExtensionSourceManifest.fromJson(Map<String, Object?> json) {
    final id = _string(json, 'id');
    if (!ExtensionManifest._idPattern.hasMatch(id)) {
      throw FormatException('Invalid source id "$id"');
    }
    return ExtensionSourceManifest(
      id: id,
      name: _string(json, 'name'),
      capabilities: _strings(json, 'capabilities', optional: true).toSet(),
      maxConcurrentEpisodes: json['maxConcurrentEpisodes'] == null
          ? 5
          : _positive(json['maxConcurrentEpisodes'], 'maxConcurrentEpisodes'),
      priority: switch (json['priority']) {
        null => 0,
        final int priority => priority,
        _ => throw const FormatException('"priority" must be an integer'),
      },
    );
  }
}

enum ExtensionSettingType { toggle, select, text }

/// One user-facing option an extension reads from `ctx.settings`.
class ExtensionSetting {
  final String key;
  final ExtensionSettingType type;
  final String label;
  final String? description;
  final Object defaultValue;

  /// Allowed values of a [ExtensionSettingType.select], value to label.
  final Map<String, String> options;

  const ExtensionSetting({
    required this.key,
    required this.type,
    required this.label,
    this.description,
    required this.defaultValue,
    this.options = const {},
  });

  factory ExtensionSetting.fromJson(Map<String, Object?> json) {
    final key = _string(json, 'key');
    final typeName = _string(json, 'type');
    final type = ExtensionSettingType.values
        .where((value) => value.name == typeName)
        .firstOrNull;
    if (type == null) {
      throw FormatException('Setting $key has unknown type "$typeName"');
    }
    final setting = ExtensionSetting(
      key: key,
      type: type,
      label: _string(json, 'label'),
      description: json['description'] as String?,
      defaultValue: json['default'] ?? (throw FormatException('$key: default')),
      options: {
        for (final MapEntry(:key, :value) in _field<Map<String, Object?>>(
          json,
          'options',
          fallback: const {},
        ).entries)
          key: value is String
              ? value
              : throw FormatException('Option labels must be strings'),
      },
    );
    if (!setting.accepts(setting.defaultValue)) {
      throw FormatException('Setting $key has an invalid default');
    }
    return setting;
  }

  bool accepts(Object? value) => switch (type) {
    ExtensionSettingType.toggle => value is bool,
    ExtensionSettingType.text => value is String,
    ExtensionSettingType.select =>
      value is String && options.containsKey(value),
  };
}

T _field<T>(Map<String, Object?> json, String key, {T? fallback}) {
  final value = json[key] ?? fallback;
  if (value is T) return value;
  throw FormatException('Manifest field "$key" must be a $T');
}

String _string(Map<String, Object?> json, String key) {
  final value = _field<String>(json, key);
  if (value.trim().isEmpty) throw FormatException('"$key" is empty');
  return value;
}

List<String> _strings(
  Map<String, Object?> json,
  String key, {
  bool optional = false,
}) => [
  for (final value in _field<List<Object?>>(
    json,
    key,
    fallback: optional ? const [] : null,
  ))
    value is String
        ? value
        : throw FormatException('"$key" must only contain strings'),
];

Map<String, Object?> _map(Object? value, String key) => value is Map
    ? value.cast<String, Object?>()
    : throw FormatException('"$key" must be an object');

/// Default source order for sources the user hasn't ranked: [priority],
/// highest first, then [key] so the order is stable.
int compareSourceDefaults(
  int priorityA,
  String keyA,
  int priorityB,
  String keyB,
) => priorityB != priorityA ? priorityB - priorityA : keyA.compareTo(keyB);

int _positive(Object? value, String key) => value is int && value > 0
    ? value
    : throw FormatException('"$key" must be a positive integer');
