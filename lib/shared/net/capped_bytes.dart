import 'dart:async';

import 'package:dio/dio.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';

/// The response to a [getCappedBytes] request grew past its limit.
class ResponseTooLargeException implements Exception {
  final Uri uri;
  final int maxBytes;

  const ResponseTooLargeException(this.uri, this.maxBytes);

  @override
  String toString() =>
      'ResponseTooLargeException: $uri exceeds $maxBytes bytes';
}

/// GETs [uri] into memory, cancelling as soon as more than [maxBytes] arrive
/// so an untrusted server cannot exhaust memory before a size check.
Future<Response<List<int>>> getCappedBytes(
  Dio dio,
  Uri uri, {
  required int maxBytes,
  Options? options,
}) async {
  final token = CancelToken();
  final scope = currentRequestCancelToken();
  if (scope != null) {
    unawaited(scope.whenCancel.then((error) => token.cancel(error.error)));
  }
  var tooLarge = false;
  try {
    return await dio.getUri<List<int>>(
      uri,
      options: (options ?? Options()).copyWith(
        responseType: ResponseType.bytes,
      ),
      cancelToken: token,
      onReceiveProgress: (received, total) {
        if (tooLarge || (received <= maxBytes && total <= maxBytes)) return;
        tooLarge = true;
        token.cancel('Response is larger than $maxBytes bytes.');
      },
    );
  } on DioException {
    if (tooLarge) throw ResponseTooLargeException(uri, maxBytes);
    rethrow;
  }
}
