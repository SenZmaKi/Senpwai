@Tags(['local-http'])
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/shared/net/capped_bytes.dart';

void main() {
  late HttpServer server;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final chunk = List.filled(64 << 10, 0);
      if (request.uri.path == '/small') {
        request.response.add(chunk);
        await request.response.close();
        return;
      }
      // Far past the limit and declares no length; a client that read it
      // all would hold 64 MB.
      try {
        for (var sent = 0; sent < 64 << 20; sent += chunk.length) {
          request.response.add(chunk);
          await request.response.flush();
        }
        await request.response.close();
      } on Object {
        // The client hung up.
      }
    });
  });

  tearDown(() => server.close(force: true));

  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test('gives up on an oversized response at the limit', () async {
    await expectLater(
      getCappedBytes(
        Dio(),
        at('/large'),
        maxBytes: 1 << 20,
      ).timeout(const Duration(seconds: 10)),
      throwsA(isA<ResponseTooLargeException>()),
    );
  });

  test('returns responses within the limit', () async {
    final response = await getCappedBytes(
      Dio(),
      at('/small'),
      maxBytes: 1 << 20,
    );
    expect(response.data, hasLength(64 << 10));
  });
}
