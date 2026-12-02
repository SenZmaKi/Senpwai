import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/shared/persistence/json_file_store.dart';

void main() {
  test('stores in different engines save the same file at once', () async {
    final folder = await Directory.systemTemp.createTemp('json-file-store-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/tracked.json');
    final ui = JsonFileStore(file);
    final background = JsonFileStore(file);

    for (var round = 0; round < 20; round++) {
      await Future.wait([
        ui.replace('{"writer":"ui"}'),
        background.replace('{"writer":"background"}'),
      ]);
    }

    expect(await ui.read(), anyOf({'writer': 'ui'}, {'writer': 'background'}));
    expect(
      folder.listSync().where((entry) => entry.path.endsWith('.tmp')),
      isEmpty,
    );
  });
}
