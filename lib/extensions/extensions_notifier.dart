import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/source_catalog.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';

final _log = Logger('senpwai.extensions.notifier');

/// An installed extension, as the extensions screen lists it.
@immutable
class InstalledExtension {
  final String id;
  final String name;
  final String version;
  final String? iconPath;

  /// Null when the extension was copied in by hand.
  final InstallRecord? record;

  /// What the manifest lets the user configure.
  final List<ExtensionSetting> settings;

  const InstalledExtension({
    required this.id,
    required this.name,
    required this.version,
    this.iconPath,
    this.record,
    this.settings = const [],
  });
}

/// Extensions updated without the user asking. Every update is a new
/// instance, so listeners see repeated updates of the same versions.
class ExtensionAutoUpdate {
  final List<({String name, String version})> updated;

  const ExtensionAutoUpdate(this.updated);
}

typedef InstallAllResult = ({
  List<String> installed,
  Map<String, Object> failed,
});

@immutable
class ExtensionsState {
  final SourceCatalog catalog;
  final List<ExtensionRepository> repositories;

  /// Keyed by [ExtensionRepository.key]; missing while being fetched.
  final Map<String, AsyncValue<RepositoryIndex>> indexes;
  final List<InstalledExtension> installed;

  /// Extension ids and repository keys with an operation in flight.
  final Set<String> busy;

  final ExtensionAutoUpdate? lastAutoUpdate;

  const ExtensionsState({
    required this.catalog,
    this.repositories = const [],
    this.indexes = const {},
    this.installed = const [],
    this.busy = const {},
    this.lastAutoUpdate,
  });

  InstalledExtension? installedById(String id) =>
      installed.where((extension) => extension.id == id).firstOrNull;

  ExtensionsState copyWith({
    SourceCatalog? catalog,
    List<ExtensionRepository>? repositories,
    Map<String, AsyncValue<RepositoryIndex>>? indexes,
    List<InstalledExtension>? installed,
    Set<String>? busy,
    ExtensionAutoUpdate? lastAutoUpdate,
  }) => ExtensionsState(
    catalog: catalog ?? this.catalog,
    repositories: repositories ?? this.repositories,
    indexes: indexes ?? this.indexes,
    installed: installed ?? this.installed,
    busy: busy ?? this.busy,
    lastAutoUpdate: lastAutoUpdate ?? this.lastAutoUpdate,
  );
}

/// Installed sources plus the repositories they come from. Every install,
/// update or removal reloads the catalog and restarts the extension worker.
///
/// Updates install on their own: every repository is checked at launch, and
/// a repository again when one of its extensions' sites looks moved or down,
/// at most once per [_recheckInterval].
class ExtensionsNotifier extends Notifier<ExtensionsState> {
  static final provider = NotifierProvider<ExtensionsNotifier, ExtensionsState>(
    ExtensionsNotifier.new,
  );

  late final _store = ExtensionRepositoryStore(
    AppPersistence.paths.extensionRepositoriesFile,
  );
  late final _installer = ExtensionInstaller(
    extensionsDirectory: AppPersistence.paths.extensionsDirectory,
    dio: GlobalDio.getInstance(),
  );

  static const _recheckInterval = Duration(hours: 1);

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;
  final _lastChecked = <String, DateTime>{};

  @override
  ExtensionsState build() {
    final unreachable = AppPersistence.unreachableExtensions.listen(
      _onUnreachable,
    );
    ref.onDispose(unreachable.cancel);
    unawaited(_load().then((_) => _autoUpdate(state.repositories)));
    return ExtensionsState(catalog: AppPersistence.sources);
  }

  Future<void> _load() async {
    try {
      final repositories = await _store.load();
      state = state.copyWith(
        repositories: repositories,
        installed: await _readInstalled(state.catalog),
      );
    } on Object catch (error) {
      _log.warningWithMetadata(
        'Could not read extension repositories',
        metadata: {'error': '$error'},
      );
    }
  }

  /// Fetches every repository's index.
  Future<void> refresh() => Future.wait([
    for (final repository in state.repositories) _fetch(repository),
  ]);

  /// Adds [repository] once its index has been fetched and validated. Its
  /// extensions are left for the user to pick.
  Future<void> addRepository(ExtensionRepository repository) async {
    if (state.repositories.any((existing) => existing.key == repository.key)) {
      throw const ExtensionRepositoryException('That repository is added.');
    }
    final index = await _busy(
      repository.key,
      () => _installer.fetchIndex(repository),
    );
    await _exclusive(() async {
      if (_has(repository)) {
        throw const ExtensionRepositoryException('That repository is added.');
      }
      final repositories = [...state.repositories, repository];
      await _store.save(repositories);
      state = state.copyWith(
        repositories: repositories,
        indexes: {...state.indexes, repository.key: AsyncData(index)},
      );
    });
  }

  /// Compatible extensions [repository] lists that aren't installed from
  /// anywhere yet.
  List<RepositoryExtension> installable(ExtensionRepository repository) => [
    for (final entry
        in state.indexes[repository.key]?.value?.extensions ??
            const <RepositoryExtension>[])
      if (entry.isCompatible && state.installedById(entry.id) == null) entry,
  ];

  /// Installs [installable] extensions, carrying on past failures, and
  /// restarts the worker once at the end.
  Future<InstallAllResult> installAll(ExtensionRepository repository) => _busy(
    repository.key,
    () => _exclusive(() async {
      _checkAdded(repository);
      final installed = <String>[];
      final failed = <String, Object>{};
      for (final entry in installable(repository)) {
        try {
          await _busy(entry.id, () => _installer.install(repository, entry));
          installed.add(entry.name);
        } on Object catch (error) {
          failed[entry.name] = error;
        }
      }
      if (installed.isNotEmpty) await _reload();
      return (installed: installed, failed: failed);
    }),
  );

  /// Newer (or rolled back) versions [repository] lists of the extensions
  /// installed from it.
  List<RepositoryExtension> updatable(ExtensionRepository repository) => [
    for (final entry
        in state.indexes[repository.key]?.value?.extensions ??
            const <RepositoryExtension>[])
      if (state.installedById(entry.id) case final installed?
          when entry.isCompatible &&
              installed.record?.repositoryKey == repository.key &&
              installed.version != entry.version)
        entry,
  ];

  void _onUnreachable(String extensionId) {
    final key = state.installedById(extensionId)?.record?.repositoryKey;
    final repository = state.repositories
        .where((repository) => repository.key == key)
        .firstOrNull;
    final checked = _lastChecked[key];
    if (repository == null ||
        (checked != null && clock().difference(checked) < _recheckInterval)) {
      return;
    }
    unawaited(_autoUpdate([repository]));
  }

  Future<void> _autoUpdate(List<ExtensionRepository> repositories) async {
    for (final repository in repositories) {
      _lastChecked[repository.key] = clock();
    }
    await Future.wait(repositories.map(_fetch));
    final updated = await _exclusive(() async {
      final updated = <({String name, String version})>[];
      for (final repository in repositories) {
        if (!_has(repository)) continue;
        for (final entry in updatable(repository)) {
          try {
            await _busy(entry.id, () => _installer.install(repository, entry));
            updated.add((name: entry.name, version: entry.version));
          } on Object catch (error) {
            _log.warningWithMetadata(
              'Could not update extension',
              metadata: {'extension': entry.id, 'error': '$error'},
            );
          }
        }
      }
      if (updated.isNotEmpty) await _reload();
      return updated;
    });
    if (updated.isEmpty) return;
    state = state.copyWith(lastAutoUpdate: ExtensionAutoUpdate(updated));
  }

  /// Removes [repository] and uninstalls the extensions installed from it.
  Future<void> removeRepository(ExtensionRepository repository) => _busy(
    repository.key,
    () => _exclusive(() async {
      for (final extension in state.installed) {
        if (extension.record?.repositoryKey == repository.key) {
          await _installer.uninstall(extension.id);
        }
      }
      final repositories = [
        for (final existing in state.repositories)
          if (existing.key != repository.key) existing,
      ];
      await _store.save(repositories);
      state = state.copyWith(
        repositories: repositories,
        indexes: {...state.indexes}..remove(repository.key),
      );
      await _reload();
    }),
  );

  /// Installs or updates [entry] from [repository].
  Future<void> install(
    ExtensionRepository repository,
    RepositoryExtension entry,
  ) => _busy(
    entry.id,
    () => _exclusive(() async {
      _checkAdded(repository);
      await _installer.install(repository, entry);
      await _reload();
    }),
  );

  Future<void> uninstall(String id) => _busy(
    id,
    () => _exclusive(() async {
      await _installer.uninstall(id);
      await _reload();
    }),
  );

  Future<void> _fetch(ExtensionRepository repository) async {
    state = state.copyWith(indexes: {...state.indexes}..remove(repository.key));
    final result = await AsyncValue.guard(
      () => _installer.fetchIndex(repository),
    );
    if (!state.repositories.any((existing) => existing.key == repository.key)) {
      return;
    }
    state = state.copyWith(indexes: {...state.indexes, repository.key: result});
  }

  Future<void> _reload() async {
    final catalog = await AppPersistence.reloadSources();
    state = state.copyWith(
      catalog: catalog,
      installed: await _readInstalled(catalog),
    );
  }

  Future<List<InstalledExtension>> _readInstalled(SourceCatalog catalog) async {
    final byId = <String, SourceInfo>{
      for (final source in catalog.sources) source.id.extensionId: source,
    };
    return [
      for (final MapEntry(key: id, value: source) in byId.entries)
        InstalledExtension(
          id: id,
          name: source.extensionName,
          version: source.extensionVersion,
          iconPath: source.iconPath,
          record: await _installer.installRecord(id),
          settings: catalog.settings[id] ?? const [],
        ),
    ];
  }

  bool _has(ExtensionRepository repository) =>
      state.repositories.any((existing) => existing.key == repository.key);

  void _checkAdded(ExtensionRepository repository) {
    if (!_has(repository)) {
      throw const ExtensionRepositoryException('That repository was removed.');
    }
  }

  Future<void> _mutations = Future.value();

  /// Runs [operation] after every earlier one, so installs, updates and
  /// removals each see the others' finished result on disk and in [state].
  Future<T> _exclusive<T>(Future<T> Function() operation) {
    final result = _mutations.then((_) => operation());
    _mutations = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<T> _busy<T>(String key, Future<T> Function() operation) async {
    state = state.copyWith(busy: {...state.busy, key});
    try {
      return await operation();
    } finally {
      state = state.copyWith(busy: {...state.busy}..remove(key));
    }
  }
}
