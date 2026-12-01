import 'dart:async';

import 'package:dio/dio.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/sources/shared/shared.dart';

/// Rebuilds errors that callers inspect by type with only sendable fields.
/// Request options, responses and metadata can reference sockets, closures and
/// caches, so they are reduced to what error handling reads.
Object transferableError(Object error) => switch (error) {
  DioException() => _dioException(error),
  SourceException() => SourceException(
    message: error.message,
    metadata: {
      for (final entry in error.metadata.entries) entry.key: '${entry.value}',
    },
  ),
  DownloadUserError() => DownloadUserError(
    title: error.title,
    description: error.description,
    cause: error.cause == null ? null : _leaf(error.cause!),
    stackTrace: error.stackTrace == null
        ? null
        : StackTrace.fromString('${error.stackTrace}'),
    retryable: error.retryable,
  ),
  _ => error,
};

/// Sends [message], replacing it with [fallback] when it cannot leave the
/// isolate. Returns whether the original message was sent.
bool sendOrFallback(
  void Function(Object message) send,
  Object message,
  Object Function(Object error) fallback,
) {
  try {
    send(message);
    return true;
  } on ArgumentError catch (error) {
    send(fallback(error));
    return false;
  }
}

ExtensionHostException untransferable(Object original, Object sendError) =>
    ExtensionHostException(
      '${original.runtimeType}: $original (could not cross isolates: '
      '$sendError)',
    );

DioException _dioException(DioException error) {
  final options = RequestOptions(
    path: error.requestOptions.uri.toString(),
    method: error.requestOptions.method,
  );
  final response = error.response;
  return DioException(
    requestOptions: options,
    response: response == null
        ? null
        : Response<void>(
            requestOptions: options,
            statusCode: response.statusCode,
            statusMessage: response.statusMessage,
            headers: Headers.fromMap(response.headers.map),
          ),
    type: error.type,
    error: error.error == null ? null : _leaf(error.error!),
    message: error.message,
  );
}

Object _leaf(Object error) => switch (error) {
  DioException() ||
  SourceException() ||
  DownloadUserError() => transferableError(error),
  String() ||
  TimeoutException() ||
  BrowserTransportException() ||
  BrowserUnavailableException() ||
  ExtensionHostException() ||
  RequestScopeCancelled() => error,
  _ => '${error.runtimeType}: $error',
};
