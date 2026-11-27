import 'dart:async';

import 'package:dio/dio.dart';

final _cancelTokenZoneKey = Object();

class RequestScopeCancelled implements Exception {
  const RequestScopeCancelled();
}

Future<T> runWithRequestCancelToken<T>(
  CancelToken cancelToken,
  Future<T> Function() operation,
) => runZoned(operation, zoneValues: {_cancelTokenZoneKey: cancelToken});

/// The token installed by the innermost [runWithRequestCancelToken], if any.
CancelToken? currentRequestCancelToken() =>
    Zone.current[_cancelTokenZoneKey] as CancelToken?;

void throwIfRequestScopeCancelled() {
  final cancelToken = currentRequestCancelToken();
  if (cancelToken?.isCancelled ?? false) {
    throw const RequestScopeCancelled();
  }
}

class ScopedCancelTokenInterceptor extends Interceptor {
  const ScopedCancelTokenInterceptor();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.cancelToken ??= currentRequestCancelToken();
    handler.next(options);
  }
}
