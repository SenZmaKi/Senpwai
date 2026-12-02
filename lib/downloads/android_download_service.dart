import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:senpwai/downloads/android_download_notifications.dart';
import 'package:senpwai/downloads/manager.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/android_engine.dart';
import 'package:senpwai/shared/app_lifecycle.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/updates/update_transfer.dart';

final _log = Logger('senpwai.downloads.android_service');

/// Runs Android's download service (`DownloadService.kt`): keeps it in the
/// foreground while there are downloads, renders its notification and acts
/// on its buttons. The service itself only keeps the process alive.
///
/// It also decides when the download isolate may start, since starting it
/// resumes the saved queue: once an Activity shows the app, or once the
/// service runs. A background tracker check that can't start the service
/// leaves the queue untouched until the app is opened.
class AndroidDownloadService extends Notifier<void> {
  static final provider = NotifierProvider<AndroidDownloadService, void>(
    AndroidDownloadService.new,
  );

  static const _minimumRenderInterval = Duration(seconds: 1);
  static const _stopGrace = Duration(milliseconds: 1200);

  final _engine = AndroidEngine.instance;
  final _terminal = TerminalDownloadNotifications();
  var _running = false;

  /// Android refused a start; retried when the app comes to the foreground.
  var _blocked = false;
  var _baselined = false;
  var _holds = 0;
  Future<void>? _starting;
  Timer? _stopTimer;
  DateTime? _lastRender;

  /// What the last render showed: a batch status or an update phase. A
  /// change renders at once; repeats are throttled.
  Object? _lastRenderKey;
  Future<void> _rendering = Future.value();

  DownloadManagerNotifier get _manager =>
      ref.read(DownloadManagerNotifier.provider.notifier);

  DownloadManagerState get _state => ref.read(DownloadManagerNotifier.provider);

  // Downloads waiting for the app can't progress, so they don't hold the
  // service (and its wake lock) on their own.
  bool get _hasWork =>
      _holds > 0 ||
      _manager.currentUpdateState.isActive ||
      _state.items.any(
        (item) =>
            !item.status.isTerminal &&
            item.status != DownloadQueueStatus.waitingForApp,
      );

  @override
  void build() {
    final events = _engine.events.listen(_onEngineEvent);
    final updates = _manager.updateStateStream.listen((_) => _sync());
    ref.listen(DownloadManagerNotifier.provider, (_, state) {
      // The first state is the restored queue; its history is old news.
      if (!_baselined) {
        _baselined = true;
        _terminal.baseline(state);
      } else {
        _serialize(
          () => _terminal.show(
            state,
            ref.read(AppSettingsNotifier.provider).notifications,
          ),
        );
      }
      _sync();
    });
    ref.listen(
      AppSettingsNotifier.provider.select((settings) => settings.notifications),
      (_, _) => _terminal.baseline(_state),
    );
    ref.listen(AppLifecycleNotifier.provider, (_, lifecycle) {
      if (lifecycle == AppLifecycleState.resumed) _foregrounded();
    });
    _engine.activityAttached.addListener(_onActivityChanged);
    _manager.serviceBarrier = run;
    ref.onDispose(() {
      _manager.serviceBarrier = null;
      unawaited(events.cancel());
      unawaited(updates.cancel());
      _engine.activityAttached.removeListener(_onActivityChanged);
      _stopTimer?.cancel();
    });
  }

  /// Called once the native side answers, with whether the service survived
  /// the previous process (a sticky restart).
  void connected({required bool serviceRunning}) {
    _running = serviceRunning;
    if (serviceRunning || _engine.activityAttached.value) {
      _manager.startRuntime();
    }
    _sync();
  }

  /// Starts the service for [action], an enqueue, and keeps it up meanwhile.
  /// Throws [DownloadServiceStartNotAllowed] when Android refuses.
  Future<T> run<T>(Future<T> Function() action) async {
    _holds++;
    try {
      await _starting;
      if (!_running) {
        await _engine.startDownloadService();
        _running = true;
        _blocked = false;
      }
      return await action();
    } finally {
      _holds--;
      _sync();
    }
  }

  void _onActivityChanged() {
    if (!_engine.activityAttached.value) return;
    _manager.startRuntime();
    _foregrounded();
  }

  void _foregrounded() {
    _blocked = false;
    _sync();
  }

  void _sync({bool force = false, BatchNotificationStatus? override}) {
    if (_hasWork) {
      _stopTimer?.cancel();
      _stopTimer = null;
      if (!_running) {
        unawaited(_starting ??= _start().whenComplete(() => _starting = null));
        return;
      }
    } else if (_running) {
      _stopTimer ??= Timer(_stopGrace, () => unawaited(_stop()));
    }
    if (_running) _serialize(() => _render(force: force, override: override));
  }

  Future<void> _start() async {
    if (_blocked) return;
    try {
      await _engine.startDownloadService();
      _running = true;
      _sync(force: true);
    } on Object catch (error) {
      _blocked = true;
      _log.warningWithMetadata(
        'Download service did not start',
        metadata: {'error': '$error'},
      );
    }
  }

  Future<void> _stop() async {
    _stopTimer = null;
    if (_hasWork) return;
    _running = false;
    _lastRenderKey = null;
    await _engine.stopDownloadService();
  }

  Future<void> _render({
    required bool force,
    BatchNotificationStatus? override,
  }) async {
    if (!_running) return;
    final state = _state;
    final update = _manager.currentUpdateState;
    final DownloadServiceNotification notification;
    BatchNotificationStatus? status;
    final batch = notifiedBatch(state);
    final items = batch == null
        ? const <DownloadQueueItem>[]
        : itemsForBatch(state, batch);
    if (update.isActive) {
      notification = updateNotification(update);
    } else if (batch != null && items.isNotEmpty) {
      status = override ?? batchNotificationStatus(items);
      notification = batchNotification(batch, items, status);
    } else if (update.phase != UpdateTransferPhase.idle) {
      notification = updateNotification(update);
    } else {
      notification = idleNotification;
    }
    final key = status ?? update.phase;
    final now = DateTime.now();
    final last = _lastRender;
    if (!force &&
        key == _lastRenderKey &&
        last != null &&
        now.difference(last) < _minimumRenderInterval) {
      return;
    }
    _lastRender = now;
    _lastRenderKey = key;
    await _engine.updateDownloadNotification(notification);
  }

  void _serialize(Future<void> Function() work) {
    _rendering = _rendering.then((_) => work()).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      _log.warningWithMetadata(
        'Failed to update download notifications',
        metadata: {'error': '$error', 'stackTrace': '$stackTrace'},
      );
    });
  }

  void _onEngineEvent(AndroidEngineEvent event) {
    switch (event.kind) {
      case AndroidEngineEventKind.button:
        unawaited(_onButton(event.buttonId!));
      case AndroidEngineEventKind.serviceStopped:
        _running = false;
        _lastRenderKey = null;
        // Android stopped it with work left: restart it, or stay blocked.
        _sync();
      case AndroidEngineEventKind.serviceTimedOut:
        _blocked = true;
        _log.warning('Download service reached its daily time limit');
    }
  }

  Future<void> _onButton(String id) async {
    if (_manager.currentUpdateState.isActive) {
      if (id == actionCancel) await _manager.cancelUpdateDownload();
      return;
    }
    final batchId = notifiedBatch(_state)?.id;
    if (batchId == null) return;
    switch (id) {
      case actionPause:
        _sync(force: true, override: BatchNotificationStatus.pausing);
        await _manager.pauseBatch(batchId);
      case actionResume:
        _sync(force: true, override: BatchNotificationStatus.resuming);
        await _manager.resumeBatch(batchId);
      case actionCancel:
        _sync(force: true, override: BatchNotificationStatus.cancelling);
        await _manager.cancelBatch(batchId);
    }
    _sync(force: true);
    // The runtime settles a moment after the command returns.
    Timer(const Duration(milliseconds: 600), () => _sync(force: true));
  }
}
