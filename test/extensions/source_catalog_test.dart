import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:senpwai/extensions/source_catalog.dart';

void main() {
  late Directory extensions;

  setUp(() async {
    extensions = await Directory.systemTemp.createTemp('senpwai-catalog-');
  });

  tearDown(() => extensions.delete(recursive: true));

  Future<void> install(String id, String name, List<String> sources) async {
    final folder = await Directory(path.join(extensions.path, id)).create();
    await File(path.join(folder.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'id': id,
        'name': name,
        'version': '1.0.0',
        'apiVersion': 1,
        'hosts': ['example.com'],
        'sources': [
          for (final source in sources) {'id': 'main', 'name': source},
        ],
      }),
    );
  }

  test('sources sharing a name are labelled with their extension', () async {
    await install('alpha', 'Alpha', ['Shared']);
    await install('beta', 'Beta', ['Shared']);
    await install('gamma', 'Same', ['Shared']);
    await install('delta', 'Same', ['Unique']);

    final names = {
      for (final source in (await SourceCatalog.load(extensions)).sources)
        source.id.value: source.name,
    };

    expect(names, {
      'alpha/main': 'Shared · Alpha',
      'beta/main': 'Shared · Beta',
      'gamma/main': 'Shared · gamma',
      'delta/main': 'Unique',
    });
  });
}
