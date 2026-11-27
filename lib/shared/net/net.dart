import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';
import 'package:senpwai/shared/net/browser_transport/browser_http_client_adapter.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/browser_transport/hybrid_http_client_adapter.dart';
import 'package:senpwai/shared/net/browser_transport/routing.dart';
import 'package:senpwai/shared/net/http2_preferred_adapter.dart';
import 'package:senpwai/shared/net/interceptors/connectivity.dart';
import 'package:senpwai/shared/net/interceptors/concurrency.dart';
import 'package:senpwai/shared/net/interceptors/cookie_manager.dart';
import 'package:senpwai/shared/net/interceptors/rate_limit.dart';
import 'package:senpwai/shared/net/net_config.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';

class GlobalDio {
  GlobalDio._();

  static Dio? _instance;
  static CookieJar? _cookieJar;
  static BrowserTransport? _browserTransport;
  static ConnectivityInterceptor? _connectivityInterceptor;
  static ConcurrencyInterceptor? _concurrencyInterceptor;
  static final BrowserRoutingPolicy browserRoutingPolicy =
      BrowserRoutingPolicy();

  static CookieJar get cookieJar {
    final resolved = _cookieJar;
    if (resolved == null) {
      throw StateError('GlobalDio.initialize must be called first.');
    }
    return resolved;
  }

  /// The browser that serves Cloudflare-gated hosts in this isolate, if any.
  static BrowserTransport? get browserTransport => _browserTransport;

  static ConnectivityInterceptor? get connectivityInterceptor =>
      _connectivityInterceptor;

  static void updateHostConcurrencyLimits(Map<String, int> hostLimits) {
    _concurrencyInterceptor?.updateHostLimits(hostLimits);
  }

  static void updateBrowserOrigins(Map<String, Uri> origins) {
    // Only hosts this isolate's browser can serve are routed to it.
    if (_browserTransport == null) return;
    browserRoutingPolicy.replaceBrowserOrigins(origins);
  }

  /// Without a [browserTransport] every request uses the native client.
  static Future<void> initialize({
    required Directory cookiesDirectory,
    BrowserTransport? browserTransport,
  }) async {
    if (_instance != null) {
      return;
    }

    _browserTransport = browserTransport;
    final cookieJar = PersistCookieJar(
      storage: FileStorage(cookiesDirectory.path),
    );
    _cookieJar = cookieJar;
    _instance = Dio();
    _instance!.interceptors.add(const ScopedCancelTokenInterceptor());
    _connectivityInterceptor = ConnectivityInterceptor(_instance!);
    _instance!.interceptors.add(RateLimitInterceptor(_instance!));
    _concurrencyInterceptor = ConcurrencyInterceptor(const {});
    _instance!.interceptors.add(_concurrencyInterceptor!);
    _instance!.interceptors.add(_connectivityInterceptor!);
    _instance!.interceptors.add(
      AppCookieManager(cookieJar, routingPolicy: browserRoutingPolicy),
    );
    _instance!.interceptors.add(
      PrettyDioLogger(
        enabled: kDebugMode,
        requestHeader: false,
        responseBody: false,
      ),
    );
    NetConfig.getInstance().attachToDio(_instance!);
    preferHttp2(_instance!);
    if (browserTransport == null) return;
    final nativeAdapter = _instance!.httpClientAdapter;
    _instance!.httpClientAdapter = HybridHttpClientAdapter(
      nativeAdapter: nativeAdapter,
      browserAdapter: BrowserHttpClientAdapter(
        browserTransport,
        routingPolicy: browserRoutingPolicy,
      ),
      routingPolicy: browserRoutingPolicy,
    );
  }

  static Dio getInstance() {
    final resolved = _instance;
    if (resolved == null) {
      throw StateError('GlobalDio.initialize must be called first.');
    }
    return resolved;
  }
}
