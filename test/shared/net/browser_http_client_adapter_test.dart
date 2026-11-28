import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/shared/net/browser_transport/browser_http_client_adapter.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/browser_transport/routing.dart';

void main() {
  late _RecordingBrowser browser;
  late Dio dio;

  setUp(() {
    browser = _RecordingBrowser();
    dio = Dio()
      ..httpClientAdapter = BrowserHttpClientAdapter(
        browser,
        routingPolicy: BrowserRoutingPolicy()
          ..replaceBrowserOrigins({
            'site.example': Uri.parse('https://site.example/'),
          }),
      );
  });

  test('upgrades plain HTTP links before choosing the session', () async {
    final response = await dio.get<String>('http://redirect.example/DXlOl');

    final request = browser.requests.single;
    expect(request.uri.toString(), 'https://redirect.example/DXlOl');
    expect(request.bootstrapUri.toString(), 'https://redirect.example/');
    expect(response.realUri.toString(), 'https://redirect.example/DXlOl');
  });

  test('keeps HTTPS links and configured origins unchanged', () async {
    final response = await dio.get<String>('https://site.example/api?m=x');

    final request = browser.requests.single;
    expect(request.uri.toString(), 'https://site.example/api?m=x');
    expect(request.bootstrapUri.toString(), 'https://site.example/');
    expect(response.realUri.toString(), 'https://site.example/api?m=x');
  });
}

class _RecordingBrowser implements BrowserTransport {
  final requests = <BrowserTransportRequest>[];

  @override
  Future<BrowserTransportResponse> send(
    BrowserTransportRequest request, {
    Future<void>? cancelFuture,
  }) async {
    requests.add(request);
    return BrowserTransportResponse(
      statusCode: 200,
      body: Uint8List.fromList('ok'.codeUnits),
      finalUri: request.uri,
      headers: const {
        'content-type': ['text/plain'],
      },
    );
  }

  @override
  BrowserFormSessionBatch openFormSessionBatch(String host) =>
      BrowserFormSessionBatch(() async {});
}
