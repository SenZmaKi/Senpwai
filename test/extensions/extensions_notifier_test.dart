import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/shared/net/net.dart';
import 'package:senpwai/shared/persistence/app_persistence.dart';

import '../support/support.dart';

void main() {
  late Map<String, List<int>> served;
  late Interceptor serving;
  final repository = UrlRepository.parse('https://repo.example/ext');
  const base = 'https://repo.example/ext';

  setUpAll(setupTestApp);

  setUp(() async {
    served = {};
    serving = InterceptorsWrapper(
      onRequest: (options, handler) {
        final body = served['${options.uri}'];
        if (body == null) {
          handler.reject(
            DioException.badResponse(
              statusCode: 404,
              requestOptions: options,
              response: Response<Object?>(
                requestOptions: options,
                statusCode: 404,
              ),
            ),
          );
        } else {
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: body),
          );
        }
      },
    );
    GlobalDio.getInstance().interceptors.insert(0, serving);
  });

  tearDown(() async {
    GlobalDio.getInstance().interceptors.remove(serving);
    ExtensionsNotifier.clock = DateTime.now;
    final extensions = AppPersistence.paths.extensionsDirectory;
    if (await extensions.exists()) await extensions.delete(recursive: true);
    final repositories = AppPersistence.paths.extensionRepositoriesFile;
    if (await repositories.exists()) await repositories.delete();
    await AppPersistence.reloadSources();
  });

  /// Serves version [version] of an extension and an index listing it.
  void publish(String version) {
    final manifest = utf8.encode(
      jsonEncode({
        'id': 'example',
        'name': 'Example',
        'version': version,
        'apiVersion': 1,
        'hosts': ['index.example'],
        'sources': [
          {
            'id': 'site',
            'name': 'Example Index',
            'capabilities': ['torrentSearch'],
          },
        ],
      }),
    );
    final script = utf8.encode(
      'registerExtension({sources: {site: {searchTorrents() {}}}})',
    );
    served['$base/example/manifest.json'] = manifest;
    served['$base/example/index.js'] = script;
    served['$base/index.json'] = utf8.encode(
      jsonEncode({
        'formatVersion': 1,
        'name': 'Example Repository',
        'extensions': [
          {
            'id': 'example',
            'name': 'Example',
            'version': version,
            'apiVersion': 1,
            'path': 'example',
            'files': {
              'manifest.json': sha256.convert(manifest).toString(),
              'index.js': sha256.convert(script).toString(),
            },
          },
        ],
      }),
    );
  }

  /// Installs [version] from the repository, as an earlier run would have.
  Future<void> installed(String version) async {
    publish(version);
    final installer = ExtensionInstaller(
      extensionsDirectory: AppPersistence.paths.extensionsDirectory,
      dio: GlobalDio.getInstance(),
    );
    final index = await installer.fetchIndex(repository);
    await installer.install(repository, index.extensions.single);
    await ExtensionRepositoryStore(
      AppPersistence.paths.extensionRepositoriesFile,
    ).save([repository]);
    await AppPersistence.reloadSources();
  }

  /// Starts the notifier the way the app root does.
  ProviderContainer launch() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(ExtensionsNotifier.provider, (_, _) {});
    return container;
  }

  Future<void> eventually(bool Function() condition) async {
    for (var attempt = 0; attempt < 250; attempt++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('Condition was not met in time.');
  }

  ExtensionsState stateOf(ProviderContainer container) =>
      container.read(ExtensionsNotifier.provider);

  test('updates installed extensions at launch', () async {
    await installed('1.0.0');
    publish('2.0.0');
    final container = launch();
    await eventually(() => stateOf(container).lastAutoUpdate != null);
    expect(stateOf(container).lastAutoUpdate!.updated, [
      (name: 'Example', version: '2.0.0'),
    ]);
    expect(stateOf(container).installedById('example')?.version, '2.0.0');
  });

  test('rechecks an unreachable source at most once an hour', () async {
    await installed('1.0.0');
    final container = launch();
    await eventually(
      () =>
          stateOf(container).indexes[repository.key]?.hasValue == true &&
          stateOf(container).installedById('example') != null,
    );

    publish('2.0.0');
    AppPersistence.reportUnreachableExtension('example');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(stateOf(container).lastAutoUpdate, isNull);
    expect(stateOf(container).installedById('example')?.version, '1.0.0');

    final later = DateTime.now().add(const Duration(hours: 1, minutes: 1));
    ExtensionsNotifier.clock = () => later;
    AppPersistence.reportUnreachableExtension('other');
    AppPersistence.reportUnreachableExtension('example');
    await eventually(() => stateOf(container).lastAutoUpdate != null);
    expect(stateOf(container).lastAutoUpdate!.updated, [
      (name: 'Example', version: '2.0.0'),
    ]);
  });

  test('removing a repository mid-install leaves nothing behind', () async {
    publish('1.0.0');
    final container = launch();
    final notifier = container.read(ExtensionsNotifier.provider.notifier);
    await notifier.addRepository(repository);
    final entry = stateOf(
      container,
    ).indexes[repository.key]!.value!.extensions.single;

    final installing = notifier.install(repository, entry);
    final removing = notifier.removeRepository(repository);
    await Future.wait([installing, removing]);

    expect(stateOf(container).repositories, isEmpty);
    expect(stateOf(container).installedById('example'), isNull);
  });

  test('leaves extensions alone when nothing changed', () async {
    await installed('1.0.0');
    final container = launch();
    await eventually(
      () => stateOf(container).indexes[repository.key]?.hasValue == true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(stateOf(container).lastAutoUpdate, isNull);
    expect(stateOf(container).installedById('example')?.version, '1.0.0');
  });
}
