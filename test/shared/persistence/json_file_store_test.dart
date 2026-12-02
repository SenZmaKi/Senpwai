import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/shared/persistence/json_file_store.dart';

void main() {
  test('keeps the previous save as the backup', () async {
    final folder = await Directory.systemTemp.createTemp('json-file-store-');
    addTearDown(() => folder.delete(recursive: true));
    final store = JsonFileStore(File('${folder.path}/tracked.json'));

    await store.write({'version': 1});
    await store.write({'version': 2});

    expect(await store.read(), {'version': 2});
    expect(await store.backup.readAsString(), contains('"version": 1'));
    expect(
      folder.listSync().where((entry) => entry.path.endsWith('.tmp')),
      isEmpty,
    );
  });
}
