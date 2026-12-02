import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:senpwai/downloads/in_process_runtime.dart';
import 'package:senpwai/downloads/http_refresh_bridge.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/downloads/runtime_codec.dart';
import 'package:senpwai/settings/settings.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/error_report.dart';
import 'package:senpwai/shared/persistence/app_paths.dart';
import 'package:senpwai/shared/performance_trace.dart';
import 'package:senpwai/updates/models.dart';
import 'package:senpwai/updates/update_transfer.dart';

typedef _CommandPayload = Map<String, Object?>;

class DownloadIsolateRuntime implements DownloadRuntime {
  final DownloadRuntimeErrorHandler onError;
  final String appDataRootPath;
  final _stateController = StreamController<DownloadManagerState>.broadcast();
  final _updateStateController =
      StreamController<UpdateTransferState>.broadcast();
  final _pendingRequests = <String, Completer<Object?>>{};
  final _pendingStarts = <String, Completer<void>>{};

  int _maxDownloadBytesPerSecond;
  int _maxActiveHttpDownloads;
  int _httpConnectionsPerDownload;
  String _downloadUserAgent;
  TorrentPreferences _torrentSettings;
  var _stateSnapshot = const DownloadManagerState();
  var _updateStateSnapshot = const UpdateTransferState();
  var _requestCounter = 0;
  final _receivedStateRate = TimelineRateCounter(
    'downloads.main_isolate_state_rate',
  );

  Isolate? _isolate;
  SendPort? _commandPort;
  ReceivePort? _receivePort;
  Completer<void>? _ready;
  final _stopped = Completer<void>();
  Future<void>? _shutdown;

  DownloadIsolateRuntime({
    required int initialMaxDownloadBytesPerSecond,
    required int initialMaxActiveHttpDownloads,
    required int initialHttpConnectionsPerDownload,
    required this._downloadUserAgent,
    required TorrentPreferences initialTorrentSettings,
    required this.appDataRootPath,
    required this.onError,
    bool startNow = true,
  }) : _maxDownloadBytesPerSecond = initialMaxDownloadBytesPerSecond,
       _maxActiveHttpDownloads = initialMaxActiveHttpDownloads,
       _httpConnectionsPerDownload = initialHttpConnectionsPerDownload,
       _torrentSettings = initialTorrentSettings {
    if (startNow) start();
  }

  /// Whether the download isolate was started; it restores and resumes the
  /// saved queue as it starts.
  bool get started => _ready != null;

  /// Starts the download isolate unless it is running. Commands start it too.
  void start() => unawaited(_start().catchError((_) {}));

  /// The queue once the isolate has restored it; [currentState] is empty
  /// until then.
  Future<DownloadManagerState> restoredState() async {
    await _ensureReady();
    return _stateSnapshot;
  }

  @override
  DownloadManagerState get currentState => _stateSnapshot;

  @override
  Stream<DownloadManagerState> get stateStream => _stateController.stream;

  @override
  UpdateTransferState get currentUpdateState => _updateStateSnapshot;

  @override
  Stream<UpdateTransferState> get updateStateStream =>
      _updateStateController.stream;

  @override
  Future<void> downloadUpdate(AppRelease release, UpdateArtifact artifact) =>
      _sendVoidCommand('downloadUpdate', {
        'release': release.toJson(),
        'artifact': artifact.toJson(),
      }, timeout: null);

  @override
  Future<void> cancelUpdateDownload() =>
      _sendVoidCommand('cancelUpdateDownload', const {});

  @override
  Future<EnqueuedDownloadsResult> enqueueBatch(
    PreparedDownloadBatch batch,
  ) async {
    final result = await _sendCommand('enqueueBatch', {
      'batch': DownloadRuntimeCodec.encodePreparedBatch(batch),
    });
    return DownloadRuntimeCodec.decodeEnqueuedResult(_map(result));
  }

  @override
  Future<void> pause(String id) => _sendVoidCommand('pause', {'id': id});

  @override
  Future<void> resume(String id) => _sendVoidCommand('resume', {'id': id});

  @override
  Future<void> cancel(String id) => _sendVoidCommand('cancel', {'id': id});

  @override
  Future<void> pauseBatch(String batchId) =>
      _sendVoidCommand('pauseBatch', {'batchId': batchId});

  @override
  Future<void> resumeBatch(String batchId) =>
      _sendVoidCommand('resumeBatch', {'batchId': batchId});

  @override
  Future<void> cancelBatch(String batchId) =>
      _sendVoidCommand('cancelBatch', {'batchId': batchId});

  @override
  void reorder(int oldIndex, int newIndex) {
    unawaited(
      _sendVoidCommand('reorder', {'oldIndex': oldIndex, 'newIndex': newIndex}),
    );
  }

  @override
  void reorderBatch(int oldIndex, int newIndex) {
    unawaited(
      _sendVoidCommand('reorderBatch', {
        'oldIndex': oldIndex,
        'newIndex': newIndex,
      }),
    );
  }

  @override
  void reorderBatchItem(String batchId, int oldIndex, int newIndex) {
    unawaited(
      _sendVoidCommand('reorderBatchItem', {
        'batchId': batchId,
        'oldIndex': oldIndex,
        'newIndex': newIndex,
      }),
    );
  }

  @override
  void clearHistory() {
    unawaited(_sendVoidCommand('clearHistory', const {}));
  }

  @override
  void dismiss(String id) {
    unawaited(_sendVoidCommand('dismiss', {'id': id}));
  }

  @override
  void seedMockDownloads() {
    unawaited(_sendVoidCommand('seedMockDownloads', const {}));
  }

  @override
  void updateHttpDownloadSettings({
    required int maxBytesPerSecond,
    required int maxActiveDownloads,
    required int connectionsPerDownload,
    required String userAgent,
  }) {
    _maxDownloadBytesPerSecond = maxBytesPerSecond;
    _maxActiveHttpDownloads = maxActiveDownloads;
    _httpConnectionsPerDownload = connectionsPerDownload;
    _downloadUserAgent = userAgent;
    unawaited(
      _sendVoidCommand('updateHttpDownloadSettings', {
        'maxBytesPerSecond': maxBytesPerSecond,
        'maxActiveDownloads': maxActiveDownloads,
        'connectionsPerDownload': connectionsPerDownload,
        'userAgent': userAgent,
      }),
    );
  }

  @override
  Future<void> resumeWaitingForApp() =>
      _sendVoidCommand('resumeWaitingForApp', const {});

  @override
  void updateTorrentSettings(TorrentPreferences settings) {
    _torrentSettings = settings;
    unawaited(
      _sendVoidCommand('updateTorrentSettings', {
        'settings': DownloadRuntimeCodec.encodeTorrentSettings(settings),
      }),
    );
  }

  @override
  Future<void> checkpoint() => _sendVoidCommand('checkpoint', const {});

  @override
  Future<void> dispose() => _shutdown ??= _dispose();

  Future<void> _dispose() async {
    if (_commandPort == null && _ready != null) {
      try {
        await _ready!.future.timeout(const Duration(seconds: 15));
      } on Object {
        /* Startup failure has already been reported. */
      }
    }
    final port = _commandPort;
    if (port != null) {
      port.send(const {'kind': 'shutdown'});
    }
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Download isolate detached.'));
      }
    }
    _pendingRequests.clear();
    for (final completer in _pendingStarts.values) {
      if (!completer.isCompleted) completer.complete();
    }
    _pendingStarts.clear();
    if (port != null) {
      try {
        await _stopped.future.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        /* Periodic checkpoints cover forced termination. */
      }
    }
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    await _stateController.close();
    await _updateStateController.close();
  }

  Future<void> _sendVoidCommand(
    String type,
    _CommandPayload payload, {
    Duration? timeout = const Duration(seconds: 30),
  }) async {
    await _sendCommand(type, payload, timeout: timeout);
  }

  Future<Object?> _sendCommand(
    String type,
    _CommandPayload payload, {
    Duration? timeout = const Duration(seconds: 30),
  }) async {
    if (_shutdown != null) {
      throw StateError('Download worker is shutting down.');
    }
    await _ensureReady();
    if (_shutdown != null) {
      throw StateError('Download worker is shutting down.');
    }
    final requestId = _nextRequestId();
    final completer = Completer<Object?>();
    final started = Completer<void>();
    _pendingRequests[requestId] = completer;
    _pendingStarts[requestId] = started;
    _commandPort?.send({
      'kind': 'command',
      'requestId': requestId,
      'type': type,
      'payload': payload,
    });
    final future = completer.future;
    if (timeout == null) return future;
    try {
      await started.future.timeout(const Duration(minutes: 2));
    } on TimeoutException {
      _pendingStarts.remove(requestId);
      _pendingRequests.remove(requestId);
      throw TimeoutException('Timed out queueing download command $type.');
    }
    return future.timeout(
      timeout,
      onTimeout: () {
        _pendingStarts.remove(requestId);
        _pendingRequests.remove(requestId);
        throw TimeoutException('Timed out waiting for download command $type.');
      },
    );
  }

  Future<void> _ensureReady() {
    final ready = _ready;
    return (ready?.future ?? _start()).timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw TimeoutException(
        'Timed out while starting the download engine.',
      ),
    );
  }

  Future<void> _start() {
    final existing = _ready;
    if (existing != null) return existing.future;

    final ready = Completer<void>();
    _ready = ready;
    final receivePort = ReceivePort();
    _receivePort = receivePort;
    receivePort.listen(_onIsolateMessage);

    unawaited(_spawnIsolate(receivePort.sendPort, ready));
    return ready.future;
  }

  Future<void> _spawnIsolate(SendPort sendPort, Completer<void> ready) async {
    try {
      _isolate = await Isolate.spawn(_downloadIsolateEntry, {
        'sendPort': sendPort,
        'settings': DownloadRuntimeCodec.encodeTorrentSettings(
          _torrentSettings,
        ),
        'maxDownloadBytesPerSecond': _maxDownloadBytesPerSecond,
        'maxActiveHttpDownloads': _maxActiveHttpDownloads,
        'httpConnectionsPerDownload': _httpConnectionsPerDownload,
        'downloadUserAgent': _downloadUserAgent,
        'appDataRootPath': appDataRootPath,
      });
    } on Object catch (error, stackTrace) {
      if (!ready.isCompleted) ready.completeError(error, stackTrace);
      _handleIsolateFailure(error, stackTrace);
    }
  }

  void _onIsolateMessage(Object? data) {
    final message = _mapString(data);
    switch (_string(message['kind'])) {
      case 'diagnosticLog':
        receiveDiagnosticLog(_string(message['text']));
      case 'ready':
        _commandPort = message['sendPort'] as SendPort?;
        final stateValue = message['state'];
        if (stateValue != null) {
          _publishState(DownloadRuntimeCodec.decodeState(_map(stateValue)));
        }
        final updateStateValue = message['updateState'];
        if (updateStateValue != null) {
          _updateStateSnapshot = UpdateTransferState.fromJson(
            _map(updateStateValue),
          );
        }
        final ready = _ready;
        if (ready != null && !ready.isCompleted) ready.complete();
      case 'refreshHttp':
        unawaited(
          HttpRefreshBridge.handle(
            message,
            (reply) => _commandPort?.send(reply),
          ),
        );
      case 'stopped':
        if (!_stopped.isCompleted) _stopped.complete();
      case 'state':
        final encodedState = _map(message['state']);
        final itemCount = _list(encodedState['items']).length;
        _receivedStateRate.record(
          units: itemCount,
          arguments: {'queueItems': itemCount},
        );
        _publishState(
          traceSync(
            'downloads.decode_state',
            () => DownloadRuntimeCodec.decodeState(encodedState),
            arguments: {'queueItems': itemCount},
          ),
        );
      case 'updateState':
        final next = UpdateTransferState.fromJson(_map(message['state']));
        _updateStateSnapshot = next;
        if (!_updateStateController.isClosed) {
          _updateStateController.add(next);
        }
      case 'response':
        _onResponse(message);
      case 'started':
        final requestId = message['requestId'];
        if (requestId is String) {
          _pendingStarts.remove(requestId)?.complete();
        }
      case 'error':
        onError(
          title: _string(message['title']),
          description: _string(message['description']),
          copyPayload: _stringOrNull(message['copyPayload']),
        );
      case 'fatal':
        _handleIsolateFailure(
          StateError(_string(message['error'])),
          StackTrace.fromString(_string(message['stackTrace'])),
        );
    }
  }

  void _publishState(DownloadManagerState next) {
    _stateSnapshot = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  void _onResponse(Map<String, Object?> message) {
    final requestId = message['requestId'];
    if (requestId is! String) return;
    final completer = _pendingRequests.remove(requestId);
    _pendingStarts.remove(requestId)?.complete();
    if (completer == null || completer.isCompleted) return;
    final error = message['error'];
    if (error is String && error.isNotEmpty) {
      completer.completeError(StateError(error));
    } else {
      completer.complete(message['result']);
    }
  }

  void _handleIsolateFailure(Object error, StackTrace stackTrace) {
    // A failure before the isolate sends its ready message used to leave
    // [_ready] unresolved. Any preview submission then waited forever at
    // “Queueing downloads” in [_sendCommand]. Complete the startup handshake
    // as an error so the submission can show the actual engine failure.
    final ready = _ready;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(error, stackTrace);
    }
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
    _pendingRequests.clear();
    for (final completer in _pendingStarts.values) {
      if (!completer.isCompleted) completer.complete();
    }
    _pendingStarts.clear();
    onError(
      title: 'Download engine failed',
      description: '$error',
      copyPayload: formatDiagnosticError(error, stackTrace),
    );
  }

  String _nextRequestId() {
    _requestCounter += 1;
    return '${DateTime.now().microsecondsSinceEpoch}-$_requestCounter';
  }
}

@pragma('vm:entry-point')
Future<void> _downloadIsolateEntry(Map<Object?, Object?> config) =>
    runWithLogCapture(() => _runDownloadIsolate(config));

Future<void> _runDownloadIsolate(Map<Object?, Object?> config) async {
  DartPluginRegistrant.ensureInitialized();
  final mainPort = config['sendPort'] as SendPort;
  setupLogger(
    forwardDiagnosticLog: (text) =>
        mainPort.send({'kind': 'diagnosticLog', 'text': text}),
  );
  final appDataRootPath = _string(config['appDataRootPath']);
  if (appDataRootPath.isEmpty) {
    throw StateError('Download isolate app data path is missing.');
  }
  // path_provider can remain pending when invoked from a background isolate
  // on macOS. The main isolate has already resolved this application path, so
  // use the explicit root and keep download-engine startup plugin-free.
  final paths = await AppPaths.fromRootDirectory(Directory(appDataRootPath));
  await configureFileLogging(paths.logsDirectory, fileName: 'downloads.log');

  final commandPort = ReceivePort();
  InProcessDownloadRuntime? runtime;
  final refreshBridge = HttpRefreshBridge(mainPort.send);
  StreamSubscription<DownloadManagerState>? stateSubscription;
  StreamSubscription<UpdateTransferState>? updateStateSubscription;
  final sentStateRate = TimelineRateCounter('downloads.worker_state_rate');

  void sendState(DownloadManagerState state) {
    sentStateRate.record(
      units: state.items.length,
      arguments: {'queueItems': state.items.length},
    );
    mainPort.send({
      'kind': 'state',
      'state': traceSync(
        'downloads.encode_state',
        () => DownloadRuntimeCodec.encodeState(state),
        arguments: {'queueItems': state.items.length},
      ),
    });
  }

  void sendError({
    required String title,
    required String description,
    String? copyPayload,
  }) {
    mainPort.send({
      'kind': 'error',
      'title': title,
      'description': description,
      'copyPayload': copyPayload,
    });
  }

  try {
    final downloadUserAgent = _string(config['downloadUserAgent']);
    if (downloadUserAgent.isEmpty) {
      throw StateError('Download isolate user agent is missing.');
    }
    runtime = InProcessDownloadRuntime(
      downloadUserAgent: downloadUserAgent,
      initialMaxDownloadBytesPerSecond: _int(
        config['maxDownloadBytesPerSecond'],
      ),
      initialMaxActiveHttpDownloads: _queueLimit(
        config['maxActiveHttpDownloads'],
        2,
      ),
      initialHttpConnectionsPerDownload: _connectionsPerDownload(
        config['httpConnectionsPerDownload'],
      ),
      initialTorrentSettings: DownloadRuntimeCodec.decodeTorrentSettings(
        _map(config['settings']),
      ),
      paths: paths,
      onError: sendError,
      refreshHttp: refreshBridge.refresh,
    );
    await runtime.initialize();
    stateSubscription = runtime.stateStream.listen(sendState);
    updateStateSubscription = runtime.updateStateStream.listen((state) {
      mainPort.send({'kind': 'updateState', 'state': state.toJson()});
    });
    mainPort.send({
      'kind': 'ready',
      'sendPort': commandPort.sendPort,
      'state': DownloadRuntimeCodec.encodeState(runtime.currentState),
      'updateState': runtime.currentUpdateState.toJson(),
    });

    await for (final data in commandPort) {
      final message = _mapString(data);
      if (_string(message['kind']) == 'shutdown') break;
      if (_string(message['kind']) == 'httpRefreshed') {
        refreshBridge.receive(message);
        continue;
      }
      if (_string(message['kind']) != 'command') continue;
      if (_string(message['type']) == 'downloadUpdate') {
        // Keep consuming commands so a desktop update can be cancelled while
        // its long-running transfer is in progress.
        unawaited(_handleDownloadCommand(runtime, mainPort, message));
      } else {
        await _handleDownloadCommand(runtime, mainPort, message);
      }
    }
  } on Object catch (error, stackTrace) {
    mainPort.send({
      'kind': 'fatal',
      'error': '$error',
      'stackTrace': '$stackTrace',
    });
  } finally {
    try {
      await stateSubscription?.cancel();
      await updateStateSubscription?.cancel();
      refreshBridge.close();
      await runtime?.dispose();
    } finally {
      await flushAppLogs();
      mainPort.send({'kind': 'stopped'});
      commandPort.close();
    }
  }
}

Future<void> _handleDownloadCommand(
  InProcessDownloadRuntime runtime,
  SendPort mainPort,
  Map<String, Object?> message,
) async {
  final requestId = _string(message['requestId']);
  final type = _string(message['type']);
  final payload = _map(message['payload']);
  mainPort.send({'kind': 'started', 'requestId': requestId});
  try {
    final Object? result;
    switch (type) {
      case 'checkpoint':
        await runtime.checkpoint();
        result = null;
      case 'enqueueBatch':
        final batch = DownloadRuntimeCodec.decodePreparedBatch(
          _map(payload['batch']),
        );
        result = DownloadRuntimeCodec.encodeEnqueuedResult(
          await runtime.enqueueBatch(batch),
        );
      case 'downloadUpdate':
        await runtime.downloadUpdate(
          AppRelease.fromJson(
            Map<String, dynamic>.from(_map(payload['release'])),
          ),
          UpdateArtifact.fromJson(
            Map<String, dynamic>.from(_map(payload['artifact'])),
          ),
        );
        result = null;
      case 'cancelUpdateDownload':
        await runtime.cancelUpdateDownload();
        result = null;
      case 'pause':
        await runtime.pause(_string(payload['id']));
        result = null;
      case 'resume':
        await runtime.resume(_string(payload['id']));
        result = null;
      case 'cancel':
        await runtime.cancel(_string(payload['id']));
        result = null;
      case 'pauseBatch':
        await runtime.pauseBatch(_string(payload['batchId']));
        result = null;
      case 'resumeBatch':
        await runtime.resumeBatch(_string(payload['batchId']));
        result = null;
      case 'cancelBatch':
        await runtime.cancelBatch(_string(payload['batchId']));
        result = null;
      case 'reorder':
        runtime.reorder(_int(payload['oldIndex']), _int(payload['newIndex']));
        result = null;
      case 'reorderBatch':
        runtime.reorderBatch(
          _int(payload['oldIndex']),
          _int(payload['newIndex']),
        );
        result = null;
      case 'reorderBatchItem':
        runtime.reorderBatchItem(
          _string(payload['batchId']),
          _int(payload['oldIndex']),
          _int(payload['newIndex']),
        );
        result = null;
      case 'clearHistory':
        runtime.clearHistory();
        result = null;
      case 'dismiss':
        runtime.dismiss(_string(payload['id']));
        result = null;
      case 'seedMockDownloads':
        runtime.seedMockDownloads();
        result = null;
      case 'updateHttpDownloadSettings':
        runtime.updateHttpDownloadSettings(
          maxBytesPerSecond: _int(payload['maxBytesPerSecond']),
          maxActiveDownloads: _queueLimit(payload['maxActiveDownloads'], 2),
          connectionsPerDownload: _connectionsPerDownload(
            payload['connectionsPerDownload'],
          ),
          userAgent: _string(payload['userAgent']),
        );
        result = null;
      case 'updateTorrentSettings':
        runtime.updateTorrentSettings(
          DownloadRuntimeCodec.decodeTorrentSettings(_map(payload['settings'])),
        );
        result = null;
      case 'resumeWaitingForApp':
        await runtime.resumeWaitingForApp();
        result = null;
      default:
        throw UnsupportedError('Unknown download command: $type');
    }
    mainPort.send({
      'kind': 'response',
      'requestId': requestId,
      'result': result,
    });
  } on Object catch (error, stackTrace) {
    mainPort.send({
      'kind': 'response',
      'requestId': requestId,
      'error':
          '$error\n\n${stackTrace.toString().split('\n').take(8).join('\n')}',
    });
  }
}

Map<Object?, Object?> _map(Object? value) {
  if (value is! Map) return const {};
  return {for (final entry in value.entries) entry.key: entry.value};
}

Map<String, Object?> _mapString(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final entry in value.entries)
      if (entry.key is String) entry.key as String: entry.value,
  };
}

String _string(Object? value) => value is String ? value : '';

String? _stringOrNull(Object? value) => value is String ? value : null;

int _int(Object? value) => value is int ? value : 0;

int _queueLimit(Object? value, int fallback) {
  if (value is! int || value < -1) return fallback;
  return value;
}

int _connectionsPerDownload(Object? value) {
  if (value is! int ||
      value < DownloadPreferences.automaticConnectionsPerDownload ||
      value > DownloadPreferences.maxConnectionsPerDownload) {
    return DownloadPreferences.automaticConnectionsPerDownload;
  }
  return value;
}

List<Object?> _list(Object? value) => value is List ? value : const [];
