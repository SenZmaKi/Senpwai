import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

/// Decides who runs a tracker check when several engines share the process.
///
/// The UI engine serves [uiPortName] while it is alive; a background run
/// holds [headlessPortName]. A name can outlive its engine and swallow sends,
/// so every lookup pings first and drops names that don't answer.
abstract final class TrackingCoordinator {
  static const uiPortName = 'senpwai.tracking.ui';
  static const headlessPortName = 'senpwai.tracking.headless';
  static const _pingTimeout = Duration(seconds: 2);

  /// Serves the UI side: background runs hand their check to [run] and
  /// announce file changes through [changed].
  static ReceivePort serveUi({
    required Future<void> Function() run,
    required Future<void> Function() changed,
  }) {
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(uiPortName);
    IsolateNameServer.registerPortWithName(port.sendPort, uiPortName);
    port.listen((message) {
      if (message is! Map) return;
      final reply = message['reply'];
      switch (message['kind']) {
        case 'ping':
          if (reply is SendPort) reply.send(null);
        case 'run':
          unawaited(
            run().whenComplete(() {
              if (reply is SendPort) reply.send(null);
            }),
          );
        case 'changed':
          unawaited(changed());
      }
    });
    return port;
  }

  static void close(String name, ReceivePort port) {
    if (IsolateNameServer.lookupPortByName(name) == port.sendPort) {
      IsolateNameServer.removePortNameMapping(name);
    }
    port.close();
  }

  /// Asks a live UI to run the check and waits for it. Returns false when no
  /// UI is alive.
  static Future<bool> runInUi({required Duration timeout}) async {
    final ui = await _live(uiPortName);
    if (ui == null) return false;
    await _request(ui, 'run', timeout);
    return true;
  }

  static Future<bool> isUiAlive() async => await _live(uiPortName) != null;

  static Future<void> notifyUiChanged() async {
    (await _live(uiPortName))?.send({'kind': 'changed'});
  }

  /// Claims the background run. Returns null when another live run holds it.
  static Future<HeadlessTrackingClaim?> claimHeadless() async {
    if (await _live(headlessPortName) != null) return null;
    final port = ReceivePort();
    if (!IsolateNameServer.registerPortWithName(
      port.sendPort,
      headlessPortName,
    )) {
      port.close();
      return null;
    }
    return HeadlessTrackingClaim._(port);
  }

  /// Waits for a live background run to finish. Returns whether there was
  /// one, i.e. whether the tracked anime file may have changed.
  static Future<bool> awaitHeadless({required Duration timeout}) async {
    final headless = await _live(headlessPortName);
    if (headless == null) return false;
    try {
      await _request(headless, 'awaitDone', timeout);
    } on TimeoutException {
      // Fall through: the reload picks up whatever it saved so far.
    }
    return true;
  }

  static Future<SendPort?> _live(String name) async {
    final port = IsolateNameServer.lookupPortByName(name);
    if (port == null) return null;
    try {
      await _request(port, 'ping', _pingTimeout);
      return port;
    } on TimeoutException {
      if (IsolateNameServer.lookupPortByName(name) == port) {
        IsolateNameServer.removePortNameMapping(name);
      }
      return null;
    }
  }

  static Future<void> _request(
    SendPort port,
    String kind,
    Duration timeout,
  ) async {
    final reply = ReceivePort();
    try {
      port.send({'kind': kind, 'reply': reply.sendPort});
      await reply.first.timeout(timeout);
    } finally {
      reply.close();
    }
  }
}

/// A held background run. [release] wakes everything waiting on it.
class HeadlessTrackingClaim {
  final ReceivePort _port;
  final _waiters = <SendPort>[];

  HeadlessTrackingClaim._(this._port) {
    _port.listen((message) {
      if (message is! Map) return;
      final reply = message['reply'];
      if (reply is! SendPort) return;
      switch (message['kind']) {
        case 'ping':
          reply.send(null);
        case 'awaitDone':
          _waiters.add(reply);
      }
    });
  }

  void release() {
    TrackingCoordinator.close(TrackingCoordinator.headlessPortName, _port);
    for (final waiter in _waiters) {
      waiter.send(null);
    }
    _waiters.clear();
  }
}
