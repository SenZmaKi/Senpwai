import 'dart:async';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/remote_browser_transport.dart';
import 'package:senpwai/extensions/transferable_error.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';

class ExtensionWorkerContext {
  final ExtensionWorkerConfig config;
  final BrowserTransport browserTransport;
  final void Function(String text) forwardDiagnosticLog;

  /// Surfaces a request that is waiting for connectivity in the UI.
  final void Function(DioException error) reportOffline;

  /// Reports an extension whose site looks moved or down.
  final void Function(String extensionId) reportUnreachable;

  const ExtensionWorkerContext({
    required this.config,
    required this.browserTransport,
    required this.forwardDiagnosticLog,
    required this.reportOffline,
    required this.reportUnreachable,
  });
}

/// Cancels from the UI carry this reason; any other cancellation started in
/// the worker and must be reported back.
const _hostCancelReason = 'Cancelled by the app.';

abstract interface class ExtensionWorkerRuntime {
  ExtensionHost get host;

  void applySettings(ExtensionWorkerSettings settings);
}

/// Builds the worker's runtime inside the worker. Must be a top-level or
/// static function so it can be sent to the new isolate.
typedef ExtensionWorkerBootstrap =
    Future<ExtensionWorkerRuntime> Function(ExtensionWorkerContext context);

class ExtensionWorkerSpawn {
  final SendPort hostPort;
  final ExtensionWorkerConfig config;
  final ExtensionWorkerBootstrap bootstrap;

  const ExtensionWorkerSpawn({
    required this.hostPort,
    required this.config,
    required this.bootstrap,
  });
}

@pragma('vm:entry-point')
Future<void> extensionWorkerEntry(ExtensionWorkerSpawn spawn) =>
    runWithLogCapture(() => _runWorker(spawn));

Future<void> _runWorker(ExtensionWorkerSpawn spawn) async {
  final hostPort = spawn.hostPort;
  final commandPort = ReceivePort();
  final browser = RemoteBrowserTransport(hostPort.send);
  final ExtensionWorkerRuntime runtime;
  try {
    runtime = await spawn.bootstrap(
      ExtensionWorkerContext(
        config: spawn.config,
        browserTransport: browser,
        forwardDiagnosticLog: (text) => hostPort.send(WorkerLogMessage(text)),
        reportOffline: (error) => hostPort.send(
          WorkerOfflineMessage(transferableError(error) as DioException),
        ),
        reportUnreachable: (extensionId) =>
            hostPort.send(WorkerSourceUnreachableMessage(extensionId)),
      ),
    );
  } on Object catch (error, stackTrace) {
    sendOrFallback(
      hostPort.send,
      WorkerStartupFailedMessage(transferableError(error), '$stackTrace'),
      (sendError) => WorkerStartupFailedMessage(
        untransferable(error, sendError),
        '$stackTrace',
      ),
    );
    commandPort.close();
    return;
  }

  final calls = <int, CancelToken>{};
  hostPort.send(WorkerReadyMessage(commandPort.sendPort));
  await for (final message in commandPort) {
    switch (message as ToWorkerMessage) {
      case CallMessage(:final id, :final call, :final settings):
        final cancelToken = CancelToken();
        calls[id] = cancelToken;
        unawaited(
          _runCall(
            hostPort,
            runtime,
            id,
            call,
            settings,
            cancelToken,
          ).whenComplete(() => calls.remove(id)),
        );
      case CancelCallMessage(:final id):
        calls.remove(id)?.cancel(_hostCancelReason);
      case final BrowserResultMessage result:
        browser.receiveResult(result);
      case BrowserUserCancelledMessage(:final id):
        browser.receiveUserCancelled(id);
    }
  }
}

Future<void> _runCall(
  SendPort hostPort,
  ExtensionWorkerRuntime runtime,
  int id,
  ExtensionCall<Object?> call,
  ExtensionWorkerSettings? settings,
  CancelToken cancelToken,
) async {
  try {
    if (settings != null) runtime.applySettings(settings);
    final value = await runWithRequestCancelToken(
      cancelToken,
      () => call.run(
        runtime.host,
        (progress) => hostPort.send(CallProgressMessage(id, progress)),
      ),
    );
    sendOrFallback(
      hostPort.send,
      CallResultMessage(id, value),
      (sendError) => CallFailureMessage(
        id,
        ExtensionHostException(
          'The extension returned a ${value.runtimeType} that cannot leave '
          'its isolate: $sendError',
        ),
        '',
      ),
    );
  } on Object catch (error, stackTrace) {
    if (cancelToken.isCancelled &&
        cancelToken.cancelError?.error != _hostCancelReason) {
      hostPort.send(CallCancelledMessage(id));
      return;
    }
    sendOrFallback(
      hostPort.send,
      CallFailureMessage(id, transferableError(error), '$stackTrace'),
      (sendError) => CallFailureMessage(
        id,
        untransferable(error, sendError),
        '$stackTrace',
      ),
    );
  }
}
