import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/js_host_api.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/net.dart';

import 'support/fixture_extension.dart';

void main() {
  late List<String> unreachable;
  late void Function(RequestOptions options, RequestInterceptorHandler handler)
  respond;

  JsHostApi host() => JsHostApi(
    fixtureManifest(hosts: const ['site.example']),
    dio: () => Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => respond(options, handler),
        ),
      ),
  );

  Future<Object?> fetch({bool allowErrorStatus = false}) => host().handle(
    HtmlHandles(),
    'http',
    {'url': 'https://site.example/', 'allowErrorStatus': allowErrorStatus},
  );

  void answer(int status, {Map<String, List<String>> headers = const {}}) =>
      respond = (options, handler) {
        final response = Response<String>(
          requestOptions: options,
          statusCode: status,
          headers: Headers.fromMap(headers),
          data: '',
        );
        if (!options.validateStatus(status)) {
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: options,
              response: response,
            ),
          );
        } else {
          handler.resolve(response);
        }
      };

  setUp(() {
    unreachable = [];
    JsHostApi.onUnreachable = unreachable.add;
    answer(200);
  });

  tearDown(() => JsHostApi.onUnreachable = null);

  test('reports connection failures', () async {
    for (final type in [
      DioExceptionType.connectionError,
      DioExceptionType.connectionTimeout,
      DioExceptionType.badCertificate,
    ]) {
      respond = (options, handler) =>
          handler.reject(DioException(requestOptions: options, type: type));
      await expectLater(fetch(), throwsA(isA<DioException>()));
    }
    expect(unreachable, ['fixture', 'fixture', 'fixture']);
  });

  test('reports CDN site-down statuses, failing or returned', () async {
    answer(522);
    await expectLater(fetch(), throwsA(isA<DioException>()));
    answer(530);
    expect(await fetch(allowErrorStatus: true), containsPair('status', 530));
    expect(unreachable, ['fixture', 'fixture']);
  });

  test('reports redirects to hosts the manifest does not declare', () async {
    answer(
      301,
      headers: {
        'location': ['https://moved.example/'],
      },
    );
    await expectLater(fetch(), throwsA(isA<ExtensionHostException>()));
    expect(unreachable, ['fixture']);
  });

  test('lets the browser follow a redirect onto a browser host', () async {
    final cookies = await Directory.systemTemp.createTemp('js-host-api-');
    addTearDown(() => cookies.delete(recursive: true));
    await GlobalDio.initialize(
      cookiesDirectory: cookies,
      browserTransport: _NoBrowser(),
    );
    GlobalDio.updateBrowserOrigins({
      'cf.example': Uri.parse('https://cf.example/'),
    });
    addTearDown(() => GlobalDio.updateBrowserOrigins(const {}));
    final followed = <String, bool>{};
    respond = (options, handler) {
      followed[options.uri.host] = options.followRedirects;
      handler.resolve(
        Response<String>(
          requestOptions: options,
          statusCode: options.uri.host == 'site.example' ? 302 : 200,
          headers: Headers.fromMap({
            if (options.uri.host == 'site.example')
              'location': ['https://cf.example/'],
          }),
          data: '',
        ),
      );
    };

    await JsHostApi(
      fixtureManifest(
        hosts: const ['site.example', 'cf.example'],
        browserHosts: const ['cf.example'],
      ),
      dio: () => Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => respond(options, handler),
          ),
        ),
    ).handle(HtmlHandles(), 'http', {'url': 'https://site.example/'});

    expect(followed, {'site.example': false, 'cf.example': true});
  });

  test('surfaces a missing browser unwrapped so callers retry', () async {
    respond = (options, handler) => handler.reject(
      DioException(
        requestOptions: options,
        error: const BrowserUnavailableException('no UI'),
      ),
    );
    await expectLater(fetch(), throwsA(isA<BrowserUnavailableException>()));
    expect(unreachable, isEmpty);
  });

  test('ignores successes and ordinary failures', () async {
    await fetch();
    for (final status in [404, 500, 503]) {
      answer(status);
      await expectLater(fetch(), throwsA(isA<DioException>()));
    }
    respond = (options, handler) => handler.reject(
      DioException(requestOptions: options, type: DioExceptionType.cancel),
    );
    await expectLater(fetch(), throwsA(isA<DioException>()));
    expect(unreachable, isEmpty);
  });
}

class _NoBrowser implements BrowserTransport {
  @override
  Future<BrowserTransportResponse> send(
    BrowserTransportRequest request, {
    Future<void>? cancelFuture,
  }) => throw UnimplementedError();

  @override
  BrowserFormSessionBatch openFormSessionBatch(String host) =>
      throw UnimplementedError();
}
