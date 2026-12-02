import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/js_prelude.dart';
import 'package:senpwai/shared/net/capped_bytes.dart';
import 'package:senpwai/shared/net/net_config.dart';

// Implements docs/extensions/repositories.md.

const repositoryIndexFormatVersion = 1;
const _maxIndexBytes = 1024 * 1024;
const _maxFileBytes = 5 * 1024 * 1024;
const _installRecordFile = '.install.json';

class ExtensionRepositoryException implements Exception {
  final String message;

  const ExtensionRepositoryException(this.message);

  @override
  String toString() => message;
}

sealed class ExtensionRepository {
  const ExtensionRepository();

  /// Identifies the repository in install records.
  String get key;

  /// What the user recognises the repository by.
  String get label;

  /// Where `index.json` is fetched from; files resolve against it.
  Uri get indexUri;

  Map<String, Object?> toJson();

  static ExtensionRepository fromJson(Map<String, Object?> json) =>
      switch (json['kind']) {
        'github' => GitHubRepository(
          owner: json['owner'] as String,
          repo: json['repo'] as String,
        ),
        'url' => UrlRepository.parse(json['url'] as String),
        final kind => throw FormatException('Unknown repository kind $kind'),
      };
}

/// Files are read from the default branch.
class GitHubRepository extends ExtensionRepository {
  final String owner;
  final String repo;

  static final _ownerPattern = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$');
  static final _repoPattern = RegExp(r'^[A-Za-z0-9._-]{1,100}$');

  GitHubRepository({required String owner, required String repo})
    : owner = owner.trim(),
      repo = repo.trim().replaceFirst(RegExp(r'\.git$'), '') {
    if (!_ownerPattern.hasMatch(this.owner)) {
      throw const ExtensionRepositoryException('Enter a valid GitHub owner.');
    }
    if (!_repoPattern.hasMatch(this.repo) || this.repo.contains('..')) {
      throw const ExtensionRepositoryException(
        'Enter a valid GitHub repository name.',
      );
    }
  }

  static final _sshPattern = RegExp(r'^git@github\.com:([^/]+)/([^/]+)$');
  static final _shorthandPattern = RegExp(r'^([^/\s.:]+)/([^/\s]+)$');

  /// Reads `owner/repo` or a pasted GitHub link: a repository page, a clone
  /// URL (https or ssh) or a raw file URL. Links into a folder or a named
  /// branch become a [UrlRepository] for that folder's raw files, since a
  /// [GitHubRepository] always reads the root of the default branch. Returns
  /// null for anything else, including links missing the repository name.
  static ExtensionRepository? tryParse(String input) {
    final text = input.trim();
    final match =
        _sshPattern.firstMatch(text) ?? _shorthandPattern.firstMatch(text);
    if (match != null) return _tryCreate(match[1]!, match[2]!);
    final withScheme = text.contains('://') ? text : 'https://$text';
    final uri = Uri.tryParse(withScheme);
    if (uri == null) return null;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length < 2) return null;
    final repository = _tryCreate(segments[0], segments[1]);
    if (repository == null) return null;
    final (ref, folder) = switch ((
      uri.host.toLowerCase(),
      segments.skip(2).toList(),
    )) {
      ('github.com' || 'www.github.com', ['tree', final ref, ...final rest]) =>
        (ref, rest),
      // A file page: its folder.
      ('github.com' || 'www.github.com', ['blob', final ref, ...final rest]) =>
        (ref, rest.isEmpty ? rest : rest.sublist(0, rest.length - 1)),
      ('github.com' || 'www.github.com', _) => ('HEAD', const <String>[]),
      ('raw.githubusercontent.com', [final ref, ...final rest]) => (
        ref,
        rest.isNotEmpty && rest.last.contains('.')
            ? rest.sublist(0, rest.length - 1)
            : rest,
      ),
      ('raw.githubusercontent.com', _) => ('HEAD', const <String>[]),
      _ => (null, const <String>[]),
    };
    if (ref == null) return null;
    if (ref == 'HEAD' && folder.isEmpty) return repository;
    return UrlRepository.parse(
      Uri.https(
        'raw.githubusercontent.com',
        [
          repository.owner,
          repository.repo,
          ref,
          ...folder,
          'index.json',
        ].join('/'),
      ).toString(),
    );
  }

  static GitHubRepository? _tryCreate(String owner, String repo) {
    try {
      return GitHubRepository(owner: owner, repo: repo);
    } on ExtensionRepositoryException {
      return null;
    }
  }

  @override
  String get key => 'github:${owner.toLowerCase()}/${repo.toLowerCase()}';

  @override
  String get label => '$owner/$repo';

  @override
  Uri get indexUri =>
      Uri.https('raw.githubusercontent.com', '/$owner/$repo/HEAD/index.json');

  @override
  Map<String, Object?> toJson() => {
    'kind': 'github',
    'owner': owner,
    'repo': repo,
  };
}

/// An `index.json` URL, or the folder that holds one.
class UrlRepository extends ExtensionRepository {
  @override
  final Uri indexUri;

  const UrlRepository._(this.indexUri);

  factory UrlRepository.parse(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.host.isEmpty) {
      throw const ExtensionRepositoryException(
        'Enter an http or https address.',
      );
    }
    if (uri.path.endsWith('.json')) return UrlRepository._(uri);
    final folder = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return UrlRepository._(uri.replace(path: '${folder}index.json'));
  }

  @override
  String get key => 'url:$indexUri';

  @override
  String get label => indexUri.toString();

  @override
  Map<String, Object?> toJson() => {'kind': 'url', 'url': '$indexUri'};
}

class RepositoryExtension {
  final String id;
  final String name;
  final String version;
  final int apiVersion;
  final String path;

  /// File name to lowercase SHA-256 hex.
  final Map<String, String> files;

  const RepositoryExtension({
    required this.id,
    required this.name,
    required this.version,
    required this.apiVersion,
    required this.path,
    required this.files,
  });

  bool get isCompatible => apiVersion == jsExtensionApiVersion;
}

class RepositoryIndex {
  final String name;
  final List<RepositoryExtension> extensions;

  const RepositoryIndex({required this.name, required this.extensions});

  static final _hashPattern = RegExp(r'^[0-9a-f]{64}$');
  static final _idPattern = RegExp(r'^[a-z0-9][a-z0-9_.-]{0,63}$');

  factory RepositoryIndex.fromJson(Object? value) {
    T field<T>(Map json, String key) => json[key] is T
        ? json[key] as T
        : throw FormatException('index.json: "$key" is missing or invalid');
    if (value is! Map) throw const FormatException('index.json: not an object');
    if (value['formatVersion'] != repositoryIndexFormatVersion) {
      throw FormatException(
        'index.json: format ${value['formatVersion']} is not supported',
      );
    }
    final ids = <String>{};
    return RepositoryIndex(
      name: field<String>(value, 'name'),
      extensions: [
        for (final entry in field<List>(value, 'extensions'))
          if (entry is Map)
            () {
              final id = field<String>(entry, 'id');
              final folder = field<String>(entry, 'path');
              final files = field<Map>(
                entry,
                'files',
              ).map((name, hash) => MapEntry('$name', '$hash'.toLowerCase()));
              if (!_idPattern.hasMatch(id) || !ids.add(id)) {
                throw FormatException('index.json: invalid id "$id"');
              }
              if (folder.isEmpty ||
                  folder.startsWith('/') ||
                  folder
                      .split('/')
                      .any((part) => part.isEmpty || part == '..')) {
                throw FormatException('index.json: invalid path for $id');
              }
              if (!files.containsKey('manifest.json') ||
                  !files.containsKey('index.js')) {
                throw FormatException('index.json: $id lacks required files');
              }
              for (final MapEntry(key: name, value: hash) in files.entries) {
                if (!ExtensionManifest.isPlainFileName(name) ||
                    !_hashPattern.hasMatch(hash)) {
                  throw FormatException(
                    'index.json: invalid file $name of $id',
                  );
                }
              }
              return RepositoryExtension(
                id: id,
                name: field<String>(entry, 'name'),
                version: field<String>(entry, 'version'),
                apiVersion: field<int>(entry, 'apiVersion'),
                path: folder,
                files: files,
              );
            }(),
      ],
    );
  }
}

/// Who installed an extension, read from its `.install.json`. Extensions
/// copied in by hand have none.
class InstallRecord {
  final String repositoryKey;
  final String version;

  const InstallRecord({required this.repositoryKey, required this.version});
}

/// The user's repositories, saved as JSON.
class ExtensionRepositoryStore {
  final File file;

  const ExtensionRepositoryStore(this.file);

  Future<List<ExtensionRepository>> load() async {
    if (!await file.exists()) return const [];
    final json = jsonDecode(await file.readAsString());
    return [
      for (final entry in (json as Map)['repositories'] as List)
        ExtensionRepository.fromJson((entry as Map).cast<String, Object?>()),
    ];
  }

  Future<void> save(List<ExtensionRepository> repositories) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'repositories': [for (final repo in repositories) repo.toJson()],
      }),
    );
    await temporary.rename(file.path);
  }
}

/// Fetches repository indexes and installs, updates and removes extensions
/// in [extensionsDirectory].
class ExtensionInstaller {
  final Directory extensionsDirectory;
  final Dio dio;

  const ExtensionInstaller({
    required this.extensionsDirectory,
    required this.dio,
  });

  Future<RepositoryIndex> fetchIndex(ExtensionRepository repository) async {
    final bytes = await _download(repository.indexUri, _maxIndexBytes);
    try {
      return RepositoryIndex.fromJson(jsonDecode(utf8.decode(bytes)));
    } on FormatException catch (error) {
      throw ExtensionRepositoryException(
        '${repository.label} is not a valid extension repository: '
        '${error.message}',
      );
    }
  }

  Future<InstallRecord?> installRecord(String id) async {
    final file = File(
      path.join(extensionsDirectory.path, id, _installRecordFile),
    );
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(await file.readAsString()) as Map;
      return InstallRecord(
        repositoryKey: json['repository'] as String,
        version: json['version'] as String,
      );
    } on Object {
      return null;
    }
  }

  /// Finishes installs the app was closed in the middle of: a previous
  /// version moved aside comes back unless its replacement made it in, and
  /// unfinished downloads are dropped. Only the engine that installs may
  /// call this, before it installs anything.
  static Future<void> recoverInterrupted(Directory extensionsDirectory) async {
    if (!await extensionsDirectory.exists()) return;
    await for (final entry in extensionsDirectory.list()) {
      if (entry is! Directory) continue;
      final name = path.basename(entry.path);
      if (name.startsWith('.staging-')) {
        await entry.delete(recursive: true);
      } else if (name.startsWith('.backup-')) {
        // `.backup-<id>-<suffix>`; ids may contain dashes, suffixes don't.
        final rest = name.substring('.backup-'.length);
        final dash = rest.lastIndexOf('-');
        final target = Directory(
          path.join(extensionsDirectory.path, rest.substring(0, max(dash, 0))),
        );
        if (dash > 0 && !await target.exists()) {
          await entry.rename(target.path);
        } else {
          await entry.delete(recursive: true);
        }
      }
    }
  }

  /// Installs or updates [entry]. The previous version stays in place unless
  /// every file arrives intact.
  Future<void> install(
    ExtensionRepository repository,
    RepositoryExtension entry,
  ) async {
    if (!entry.isCompatible) {
      throw ExtensionRepositoryException(
        '${entry.name} needs extension API ${entry.apiVersion}; this version '
        'of Senpwai supports $jsExtensionApiVersion.',
      );
    }
    final target = Directory(path.join(extensionsDirectory.path, entry.id));
    final existing = await installRecord(entry.id);
    if (existing != null && existing.repositoryKey != repository.key) {
      throw ExtensionRepositoryException(
        '${entry.name} is installed from another repository. Uninstall it '
        'first.',
      );
    }
    if (existing == null && await target.exists()) {
      throw ExtensionRepositoryException(
        '${entry.name} was added to the extensions folder by hand. Uninstall '
        'it first.',
      );
    }
    await extensionsDirectory.create(recursive: true);
    final suffix = Random().nextInt(1 << 32).toRadixString(16);
    final staging = Directory(
      path.join(extensionsDirectory.path, '.staging-${entry.id}-$suffix'),
    );
    await staging.create();
    try {
      for (final MapEntry(key: name, value: hash) in entry.files.entries) {
        final uri = repository.indexUri.resolve('${entry.path}/$name');
        final bytes = await _download(uri, _maxFileBytes);
        if (sha256.convert(bytes).toString() != hash) {
          throw ExtensionRepositoryException(
            '$name of ${entry.name} does not match the repository index.',
          );
        }
        await File(path.join(staging.path, name)).writeAsBytes(bytes);
      }
      final manifest = await _readManifest(staging);
      if (manifest.id != entry.id ||
          manifest.version != entry.version ||
          manifest.apiVersion != entry.apiVersion) {
        throw ExtensionRepositoryException(
          'The manifest of ${entry.name} does not match the repository index.',
        );
      }
      if (manifest.icon case final icon? when !entry.files.containsKey(icon)) {
        throw ExtensionRepositoryException(
          'The icon of ${entry.name} is not listed in the repository index.',
        );
      }
      await File(path.join(staging.path, _installRecordFile)).writeAsString(
        jsonEncode({'repository': repository.key, 'version': entry.version}),
      );
      final backup = Directory(
        path.join(extensionsDirectory.path, '.backup-${entry.id}-$suffix'),
      );
      final hadPrevious = await target.exists();
      if (hadPrevious) await target.rename(backup.path);
      try {
        await staging.rename(target.path);
      } on Object {
        if (hadPrevious) await backup.rename(target.path);
        rethrow;
      }
      if (hadPrevious) await backup.delete(recursive: true);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<void> uninstall(String id) async {
    if (!RegExp(r'^[a-z0-9][a-z0-9_.-]{0,63}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Not an extension id');
    }
    final directory = Directory(path.join(extensionsDirectory.path, id));
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<ExtensionManifest> _readManifest(Directory directory) async {
    try {
      final json = jsonDecode(
        await File(path.join(directory.path, 'manifest.json')).readAsString(),
      );
      return ExtensionManifest.fromJson((json as Map).cast<String, Object?>());
    } on FormatException catch (error) {
      throw ExtensionRepositoryException(
        'The extension manifest is invalid: ${error.message}',
      );
    }
  }

  Future<Uint8List> _download(Uri uri, int maxBytes) async {
    try {
      final response = await getCappedBytes(
        dio,
        uri,
        maxBytes: maxBytes,
        options: Options(
          extra: NetConfig.getInstance()
              .buildCacheOptions(policy: CachePolicy.noCache)
              .toExtra(),
        ),
      );
      final data = response.data ?? const [];
      // A cached or progress-less response is only checked once complete.
      if (data.length > maxBytes) {
        throw ResponseTooLargeException(uri, maxBytes);
      }
      return Uint8List.fromList(data);
    } on ResponseTooLargeException {
      throw ExtensionRepositoryException('$uri is larger than allowed.');
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      throw ExtensionRepositoryException(
        status == 404
            ? 'Nothing was found at $uri.'
            : 'Could not download $uri${status == null ? '' : ' ($status)'}.',
      );
    }
  }
}
