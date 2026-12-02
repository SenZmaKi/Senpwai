import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/source_catalog.dart';

import '../support/support.dart';

void main() {
  _recovery();

  late Directory extensions;
  late Map<String, List<int>> served;
  late ExtensionInstaller installer;

  setUpAll(setupTestApp);

  setUp(() async {
    extensions = await Directory.systemTemp.createTemp('senpwai-repos-');
    served = {};
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final body = served['${options.uri}'];
            if (body == null) {
              final response = Response<Object?>(
                requestOptions: options,
                statusCode: 404,
              );
              handler.reject(
                DioException.badResponse(
                  statusCode: 404,
                  requestOptions: options,
                  response: response,
                ),
              );
              return;
            }
            handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: body),
            );
          },
        ),
      );
    installer = ExtensionInstaller(extensionsDirectory: extensions, dio: dio);
  });

  tearDown(() => extensions.delete(recursive: true));

  final repository = UrlRepository.parse('https://repo.example/ext');
  const base = 'https://repo.example/ext';

  /// Serves an extension and an index listing it, returning the entry.
  Future<RepositoryExtension> publish({
    String version = '1.0.0',
    String? indexVersion,
    String bundle =
        'registerExtension({sources: {site: {searchTorrents() {}}}})',
    bool corruptIndex = false,
  }) async {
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
    final script = utf8.encode(bundle);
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
            'version': indexVersion ?? version,
            'apiVersion': 1,
            'path': 'example',
            'files': {
              'manifest.json': sha256.convert(manifest).toString(),
              'index.js': corruptIndex
                  ? sha256.convert(utf8.encode('other')).toString()
                  : sha256.convert(script).toString(),
            },
          },
        ],
      }),
    );
    return (await installer.fetchIndex(repository)).extensions.single;
  }

  String installedVersion() =>
      (jsonDecode(
                File(
                  path.join(extensions.path, 'example', 'manifest.json'),
                ).readAsStringSync(),
              )
              as Map)['version']
          as String;

  group('repositories', () {
    test('GitHub repositories read the default branch', () {
      final github = GitHubRepository(owner: 'someone', repo: 'exts.git');
      expect(
        github.indexUri.toString(),
        'https://raw.githubusercontent.com/someone/exts/HEAD/index.json',
      );
      expect(github.key, 'github:someone/exts');
      expect(
        () => GitHubRepository(owner: 'bad owner', repo: 'x'),
        throwsA(isA<ExtensionRepositoryException>()),
      );
    });

    test('owner/repo and GitHub root links yield a GitHub repository', () {
      for (final link in [
        'https://github.com/someone/exts',
        'https://github.com/someone/exts.git',
        'https://www.github.com/someone/exts?tab=readme',
        'git@github.com:someone/exts.git',
        'https://raw.githubusercontent.com/someone/exts/HEAD/index.json',
        'someone/exts',
      ]) {
        final parsed = GitHubRepository.tryParse(link);
        expect(parsed, isA<GitHubRepository>(), reason: link);
        expect(parsed?.label, 'someone/exts');
      }
      expect(GitHubRepository.tryParse('https://github.com/someone'), null);
      expect(GitHubRepository.tryParse('https://a.example/x/y'), null);
      expect(GitHubRepository.tryParse('someone'), null);
      expect(GitHubRepository.tryParse('a.example/index.json'), null);
    });

    test('GitHub links into a folder or branch read that folder', () {
      const raw = 'https://raw.githubusercontent.com/someone/exts';
      for (final (link, index) in [
        ('github.com/someone/exts/tree/dev', '$raw/dev/index.json'),
        ('github.com/someone/exts/tree/main/sub', '$raw/main/sub/index.json'),
        (
          'https://github.com/someone/exts/blob/main/sub/index.json',
          '$raw/main/sub/index.json',
        ),
        ('$raw/main/index.json', '$raw/main/index.json'),
        ('$raw/HEAD/sub/index.json', '$raw/HEAD/sub/index.json'),
      ]) {
        final parsed = GitHubRepository.tryParse(link);
        expect(parsed, isA<UrlRepository>(), reason: link);
        expect(parsed?.indexUri.toString(), index, reason: link);
      }
    });

    test('URLs point at an index or the folder holding one', () {
      expect(
        UrlRepository.parse('https://a.example/x/').indexUri.toString(),
        'https://a.example/x/index.json',
      );
      expect(
        UrlRepository.parse('https://a.example/repo.json').indexUri.toString(),
        'https://a.example/repo.json',
      );
      expect(
        () => UrlRepository.parse('ftp://a.example'),
        throwsA(isA<ExtensionRepositoryException>()),
      );
    });

    test('indexes with unsafe paths or file names are refused', () {
      Map<String, Object?> index(String folder, String file) => {
        'formatVersion': 1,
        'name': 'Bad',
        'extensions': [
          {
            'id': 'bad',
            'name': 'Bad',
            'version': '1',
            'apiVersion': 1,
            'path': folder,
            'files': {
              'manifest.json': 'a' * 64,
              'index.js': 'a' * 64,
              file: 'a' * 64,
            },
          },
        ],
      };
      expect(
        () => RepositoryIndex.fromJson(index('../escape', 'icon.png')),
        throwsFormatException,
      );
      expect(
        () => RepositoryIndex.fromJson(index('bad', '../icon.png')),
        throwsFormatException,
      );
      expect(RepositoryIndex.fromJson(index('bad', 'icon.png')).name, 'Bad');
    });

    test('a missing index is reported plainly', () async {
      await expectLater(
        installer.fetchIndex(repository),
        throwsA(
          isA<ExtensionRepositoryException>().having(
            (e) => e.message,
            'message',
            contains('Nothing was found'),
          ),
        ),
      );
    });
  });

  group('installing', () {
    test('installs, records the repository and updates in place', () async {
      await installer.install(repository, await publish());
      final record = await installer.installRecord('example');
      expect(record?.repositoryKey, repository.key);
      expect(installedVersion(), '1.0.0');

      final catalog = await SourceCatalog.load(extensions);
      expect(catalog.sources.single.id.value, 'example/site');
      expect(catalog.sources.single.kind, SourceKind.torrents);

      await installer.install(repository, await publish(version: '1.1.0'));
      expect(installedVersion(), '1.1.0');
      expect(extensions.listSync().map((e) => path.basename(e.path)), [
        'example',
      ], reason: 'No staging or backup folders are left behind');
    });

    test(
      'a file that does not match the index keeps the old version',
      () async {
        await installer.install(repository, await publish());
        final corrupt = await publish(version: '2.0.0', corruptIndex: true);
        await expectLater(
          installer.install(repository, corrupt),
          throwsA(isA<ExtensionRepositoryException>()),
        );
        expect(installedVersion(), '1.0.0');
        expect(extensions.listSync(), hasLength(1));
      },
    );

    test('a manifest that disagrees with the index is refused', () async {
      final entry = await publish(version: '1.0.0', indexVersion: '9.9.9');
      await expectLater(
        installer.install(repository, entry),
        throwsA(isA<ExtensionRepositoryException>()),
      );
      expect(
        Directory(path.join(extensions.path, 'example')).existsSync(),
        isFalse,
      );
    });

    test(
      'another repository cannot overwrite an installed extension',
      () async {
        await installer.install(repository, await publish());
        final other = UrlRepository.parse('https://other.example/');
        await expectLater(
          installer.install(other, await publish(version: '3.0.0')),
          throwsA(isA<ExtensionRepositoryException>()),
        );
        expect(installedVersion(), '1.0.0');
      },
    );

    test('a hand-copied extension is not overwritten', () async {
      await Directory(path.join(extensions.path, 'example')).create();
      await expectLater(
        installer.install(repository, await publish()),
        throwsA(isA<ExtensionRepositoryException>()),
      );
    });

    test('uninstalling removes the extension', () async {
      await installer.install(repository, await publish());
      await installer.uninstall('example');
      expect((await SourceCatalog.load(extensions)).sources, isEmpty);
    });
  });

  test('the repository list survives a restart', () async {
    final store = ExtensionRepositoryStore(
      File(path.join(extensions.path, 'repositories.json')),
    );
    await store.save([
      GitHubRepository(owner: 'someone', repo: 'exts'),
      repository,
    ]);
    final restored = await store.load();
    expect(restored.map((repo) => repo.key), [
      'github:someone/exts',
      repository.key,
    ]);
  });
}

void _recovery() {
  test('recovers an update interrupted between its two renames', () async {
    final root = await Directory.systemTemp.createTemp('extensions-recovery-');
    addTearDown(() => root.delete(recursive: true));
    Future<void> folder(String name) async {
      final directory = Directory(path.join(root.path, name));
      await directory.create();
      await File(path.join(directory.path, 'index.js')).writeAsString(name);
    }

    // Moved aside, replacement never landed.
    await folder('.backup-my-ext-1a2b');
    await folder('.staging-my-ext-1a2b');
    // Replacement landed, the old copy was never deleted.
    await folder('done');
    await folder('.backup-done-3c4d');

    await ExtensionInstaller.recoverInterrupted(root);

    final names = [
      for (final entry in root.listSync()) path.basename(entry.path),
    ]..sort();
    expect(names, ['done', 'my-ext']);
    expect(
      File(path.join(root.path, 'my-ext', 'index.js')).readAsStringSync(),
      '.backup-my-ext-1a2b',
    );
    expect(
      File(path.join(root.path, 'done', 'index.js')).readAsStringSync(),
      'done',
    );
  });
}
