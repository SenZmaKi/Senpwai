import 'dart:async';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/transferable_error.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/sources/shared/shared.dart';

/// Proves [value] can cross an isolate boundary in both directions.
Future<T> _roundTrip<T>(T value) => Isolate.run(() => value);

RawReceivePort _unsendable() => RawReceivePort()..close();

void main() {
  test('Dio errors keep type, status, headers, message and URI', () async {
    final options = RequestOptions(
      path: 'https://example.com/episode',
      method: 'POST',
      extra: {'port': _unsendable()},
      validateStatus: (status) => status == 200,
    );
    final original = DioException(
      requestOptions: options,
      response: Response<Object>(
        requestOptions: options,
        statusCode: 429,
        statusMessage: 'Too Many Requests',
        headers: Headers.fromMap({
          'retry-after': ['3'],
        }),
        data: _unsendable(),
      ),
      type: DioExceptionType.badResponse,
      error: _unsendable(),
      message: 'rate limited',
    );

    final copy = await _roundTrip(transferableError(original) as DioException);

    expect(copy.type, DioExceptionType.badResponse);
    expect(copy.message, 'rate limited');
    expect(copy.requestOptions.method, 'POST');
    expect(copy.requestOptions.uri.toString(), 'https://example.com/episode');
    expect(copy.response?.statusCode, 429);
    expect(copy.response?.statusMessage, 'Too Many Requests');
    expect(copy.response?.headers.value('retry-after'), '3');
    expect(copy.error, contains('RawReceivePort'));
  });

  test(
    'nested errors that callers inspect survive inside Dio errors',
    () async {
      final copy = await _roundTrip(
        transferableError(
              DioException(
                requestOptions: RequestOptions(path: 'https://example.com'),
                error: const BrowserUnavailableException('no browser'),
              ),
            )
            as DioException,
      );
      expect(copy.error, isA<BrowserUnavailableException>());
    },
  );

  test('source exception metadata becomes text', () async {
    final copy = await _roundTrip(
      transferableError(
            SourceException(
              message: 'No match',
              metadata: {'page': 3, 'port': _unsendable()},
            ),
          )
          as SourceException,
    );
    expect(copy.message, 'No match');
    expect(copy.metadata['page'], '3');
    expect(copy.metadata['port'], isA<String>());
  });

  test('user errors keep their copy and summarize unsendable causes', () async {
    final stackTrace = StackTrace.current;
    final copy = await _roundTrip(
      transferableError(
            DownloadUserError(
              title: 'Link expired',
              description: 'Choose the episode again.',
              cause: _unsendable(),
              stackTrace: stackTrace,
            ),
          )
          as DownloadUserError,
    );
    expect(copy.title, 'Link expired');
    expect(copy.description, 'Choose the episode again.');
    expect(copy.cause, contains('RawReceivePort'));
    expect(copy.stackTrace, isNotNull);
  });

  test('errors without a known shape pass through unchanged', () {
    final error = TimeoutException('slow');
    expect(identical(transferableError(error), error), isTrue);
  });

  test('sendOrFallback substitutes a message that can be sent', () {
    final sent = <Object>[];
    final port = RawReceivePort();
    addTearDown(port.close);
    void send(Object message) {
      port.sendPort.send(message);
      sent.add(message);
    }

    final original = _unsendable();
    final delivered = sendOrFallback(
      send,
      original,
      (sendError) => untransferable(original, sendError),
    );

    expect(delivered, isFalse);
    expect(sent.single, isA<ExtensionHostException>());
    expect(sendOrFallback(send, 'plain', (_) => 'fallback'), isTrue);
    expect(sent.last, 'plain');
  });
}
