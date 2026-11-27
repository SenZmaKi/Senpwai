import 'dart:async';

import 'package:senpwai/extensions/extension_protocol.dart';
import 'package:senpwai/extensions/transferable_error.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';

/// Worker side: forwards browser requests to the isolate that hosts the
/// WebViews, since platform views only exist in the UI engine.
class RemoteBrowserTransport implements BrowserTransport {
  final void Function(FromWorkerMessage message) _send;
  final _pending = <int, _PendingBrowserRequest>{};
  var _nextId = 0;

  RemoteBrowserTransport(this._send);

  @override
  Future<BrowserTransportResponse> send(
    BrowserTransportRequest request, {
    Future<void>? cancelFuture,
  }) {
    final id = _nextId++;
    final pending = _PendingBrowserRequest(request.onUserCancel);
    _pending[id] = pending;
    try {
      _send(
        BrowserSendMessage(
          id,
          request.withUserCancel(null),
          cancellableByUser: request.onUserCancel != null,
        ),
      );
    } on Object catch (error, stackTrace) {
      _pending.remove(id);
      return Future.error(error, stackTrace);
    }
    cancelFuture?.then((_) {
      final cancelled = _pending.remove(id);
      if (cancelled == null) return;
      _send(BrowserCancelMessage(id));
      cancelled.completer.completeError(
        const BrowserTransportException('Browser request was cancelled.'),
      );
    });
    return pending.completer.future;
  }

  @override
  BrowserFormSessionBatch openFormSessionBatch(String host) {
    final id = _nextId++;
    _send(BrowserOpenBatchMessage(id, host));
    return BrowserFormSessionBatch(
      () async => _send(BrowserCloseBatchMessage(id)),
    );
  }

  void receiveResult(BrowserResultMessage message) {
    final pending = _pending.remove(message.id);
    if (pending == null) return;
    final response = message.response;
    if (response != null) {
      pending.completer.complete(response);
    } else {
      pending.completer.completeError(
        message.error!,
        StackTrace.fromString(message.stackTrace),
      );
    }
  }

  void receiveUserCancelled(int id) => _pending[id]?.onUserCancel?.call();
}

class _PendingBrowserRequest {
  final void Function()? onUserCancel;
  final completer = Completer<BrowserTransportResponse>();

  _PendingBrowserRequest(this.onUserCancel);
}

/// UI side: runs a worker's browser requests and owns the form-session leases
/// it opened, so a crashed worker cannot leak WebViews.
class BrowserTransportServer {
  /// Null when no UI engine can host WebViews; requests then fail as
  /// retryable [BrowserUnavailableException]s.
  final BrowserTransport? transport;
  final void Function(ToWorkerMessage message) _reply;
  final _cancels = <int, Completer<void>>{};
  final _batches = <int, BrowserFormSessionBatch>{};
  var _closed = false;

  BrowserTransportServer(this.transport, this._reply);

  void handle(FromWorkerMessage message) {
    if (_closed) return;
    switch (message) {
      case BrowserSendMessage():
        unawaited(_serve(message));
      case BrowserCancelMessage(:final id):
        _cancel(id);
      case BrowserOpenBatchMessage(:final id, :final host):
        final batch = transport?.openFormSessionBatch(host);
        if (batch != null) _batches[id] = batch;
      case BrowserCloseBatchMessage(:final id):
        unawaited(_batches.remove(id)?.close());
      default:
        throw ArgumentError.value(message, 'message', 'Not a browser message');
    }
  }

  Future<void> _serve(BrowserSendMessage message) async {
    final id = message.id;
    final cancel = Completer<void>();
    _cancels[id] = cancel;
    try {
      final transport = this.transport;
      if (transport == null) {
        throw const BrowserUnavailableException(
          'No embedded browser is available to the extension runtime.',
        );
      }
      final response = await transport.send(
        message.request.withUserCancel(
          message.cancellableByUser
              ? () => _send(BrowserUserCancelledMessage(id))
              : null,
        ),
        cancelFuture: cancel.future,
      );
      _send(BrowserResultMessage.success(id, response));
    } on Object catch (error, stackTrace) {
      final transferable = transferableError(error);
      _send(
        BrowserResultMessage.failure(id, transferable, '$stackTrace'),
        fallback: (sendError) => BrowserResultMessage.failure(
          id,
          untransferable(error, sendError),
          '$stackTrace',
        ),
      );
    } finally {
      _cancels.remove(id);
    }
  }

  void _cancel(int id) {
    final cancel = _cancels.remove(id);
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  void _send(
    ToWorkerMessage message, {
    ToWorkerMessage Function(Object sendError)? fallback,
  }) {
    if (_closed) return;
    sendOrFallback(
      (message) => _reply(message as ToWorkerMessage),
      message,
      fallback ??
          (sendError) => throw StateError(
            'Browser reply could not reach the extension worker: $sendError',
          ),
    );
  }

  /// Aborts in-flight requests and releases leases of a worker that stopped.
  Future<void> close() async {
    _closed = true;
    for (final id in _cancels.keys.toList()) {
      _cancel(id);
    }
    final batches = _batches.values.toList();
    _batches.clear();
    await Future.wait(batches.map((batch) => batch.close()));
  }
}
