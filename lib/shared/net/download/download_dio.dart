import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';
import 'package:senpwai/shared/net/http_transport.dart';
import 'package:senpwai/shared/net/interceptors/connectivity.dart';

Dio createDownloadDio({required String userAgent}) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );
  // Use the native HTTP/1.1 adapter for bulk transfers.
  HttpTransportConfig(userAgent: userAgent).attachToDio(dio);
  dio.interceptors.add(ConnectivityInterceptor(dio));
  dio.interceptors.add(
    PrettyDioLogger(
      enabled: kDebugMode,
      requestHeader: false,
      responseBody: false,
    ),
  );
  return dio;
}
