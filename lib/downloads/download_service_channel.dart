import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

/// Android refused to start the download service because the app is in the
/// background and holds no exemption (or the `dataSync` budget is spent).
class DownloadServiceStartNotAllowed implements Exception {
  final String message;

  const DownloadServiceStartNotAllowed(this.message);

  @override
  String toString() => 'DownloadServiceStartNotAllowed: $message';
}

typedef DownloadServiceCommandHandler =
    Future<Object?> Function(String type, Map<Object?, Object?> payload);

/// Commands reach the Android download service through a port it registers
/// by name, so any engine in the process (the UI or a background worker) can
/// drive the same service. Service to UI broadcasts stay on the
/// foreground task plugin's channel.
abstract final class DownloadServiceChannel {
  static const portName = 'senpwai.downloads.service';
  static const _portWait = Duration(seconds: 10);
  static const _portPollInterval = Duration(milliseconds: 50);

  /// Registers the service side. Close the returned port when the service
  /// stops.
  static ReceivePort serve(DownloadServiceCommandHandler handle) {
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(portName);
    IsolateNameServer.registerPortWithName(port.sendPort, portName);
    port.listen((message) {
      if (message is! Map) return;
      final reply = message['reply'];
      if (reply is! SendPort) return;
      final type = message['type'];
      final payload = message['payload'];
      unawaited(
        Future(
          () =>
              handle(type is String ? type : '', payload is Map ? payload : {}),
        ).then(
          (result) => reply.send({'result': result}),
          onError: (Object error, StackTrace stackTrace) => reply.send({
            'error':
                '$error\n\n${stackTrace.toString().split('\n').take(8).join('\n')}',
          }),
        ),
      );
    });
    return port;
  }

  static void close(ReceivePort port) {
    if (IsolateNameServer.lookupPortByName(portName) == port.sendPort) {
      IsolateNameServer.removePortNameMapping(portName);
    }
    port.close();
  }

  /// Sends [type] to the service and waits for its result. Waits briefly for
  /// the port when the service was only just started.
  static Future<Object?> request(
    String type,
    Map<String, Object?> payload, {
    Duration? timeout,
  }) async {
    final service = await _lookup();
    final response = ReceivePort();
    try {
      service.send({
        'type': type,
        'payload': payload,
        'reply': response.sendPort,
      });
      final reply = timeout == null
          ? await response.first
          : await response.first.timeout(
              timeout,
              onTimeout: () => throw TimeoutException(
                'Timed out waiting for download command $type.',
              ),
            );
      final message = reply is Map ? reply : const {};
      final error = message['error'];
      if (error is String && error.isNotEmpty) throw StateError(error);
      return message['result'];
    } finally {
      response.close();
    }
  }

  static Future<SendPort> _lookup() async {
    final deadline = DateTime.now().add(_portWait);
    while (true) {
      final port = IsolateNameServer.lookupPortByName(portName);
      if (port != null) return port;
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Download service is not accepting commands.');
      }
      await Future<void>.delayed(_portPollInterval);
    }
  }
}
