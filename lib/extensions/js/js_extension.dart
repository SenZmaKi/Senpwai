import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:logging/logging.dart';
import 'package:quickjs/quickjs.dart';
import 'package:senpwai/downloads/models.dart';
import 'package:senpwai/extensions/extension_host.dart';
import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/js_host_api.dart';
import 'package:senpwai/extensions/js/js_prelude.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/request_cancellation_scope.dart';
import 'package:senpwai/sources/shared/shared.dart';

final _log = Logger('senpwai.extensions.js');

/// Host requests one engine may have in flight; more are rejected.
const _maxPendingHostRequests = 1000;

const _callEndedReason = 'The extension call ended.';

class _JsCall {
  /// Scopes the call's host work. Cancelled when the call ends for any
  /// reason, so nothing outlives it.
  final token = CancelToken();
  final completer = Completer<Object?>();
  final handles = HtmlHandles();

  /// Host failures by the ref JS saw, so a rethrown one surfaces unchanged.
  final errors = <int, (Object, StackTrace)>{};

  int remember(Object error, StackTrace stackTrace) {
    errors[errors.length] = (error, stackTrace);
    return errors.length - 1;
  }

  void end(Object? value, Object? error, StackTrace? stackTrace) {
    if (error == null) {
      completer.complete(value);
    } else {
      completer.completeError(error, stackTrace);
    }
    handles.clear();
    errors.clear();
    if (!token.isCancelled) token.cancel(_callEndedReason);
  }
}

/// One installed extension on its own QuickJS runtime.
///
/// The engine starts on first use. If a script exceeds its CPU slice or the
/// engine fails, every pending call fails and the next call starts a fresh
/// engine.
class JsExtension {
  final ExtensionManifest manifest;
  final String bundle;
  final JsHostApi _host;
  final QuickJsEngine Function() _createEngine;

  /// Values passed to every call as `ctx.settings`.
  Map<String, Object?> settings;

  QuickJsEngine? _engine;
  Map<String, Set<String>> _operations = const {};
  final _calls = <int, _JsCall>{};
  var _nextCall = 1;

  /// Host requests of the current engine that have not been settled.
  var _pendingHostRequests = 0;

  JsExtension({
    required this.manifest,
    required this.bundle,
    JsHostApi? host,
    QuickJsEngine Function()? createEngine,
  }) : _host = host ?? JsHostApi(manifest),
       _createEngine = createEngine ?? QuickJsEngine.new,
       settings = manifest.settingValues();

  /// The operations [sourceId] implements. Starts the engine.
  Set<String> operations(String sourceId) {
    _ensureStarted();
    return _operations[sourceId] ?? const {};
  }

  /// Calls `sources[sourceId][op](...args, ctx)`. [args] must be JSON values.
  /// Cancelling the caller's request scope cancels the call.
  Future<Object?> invoke(String sourceId, String op, List<Object?> args) async {
    _ensureStarted();
    final id = _nextCall++;
    _host.busy();
    final call = _calls[id] = _JsCall();
    final message = jsonEncode({
      'call': id,
      'source': sourceId,
      'op': op,
      'args': args,
      'settings': settings,
    });
    final caller = currentRequestCancelToken();
    if (caller?.cancelError case final error?) {
      _end(id, error: error);
      return call.completer.future;
    }
    // Host work can cancel itself, e.g. the user closing browser
    // verification; the caller must see that as a cancellation too.
    call.token.whenCancel.then((error) {
      if (error.error != _callEndedReason && !(caller?.isCancelled ?? true)) {
        caller!.cancel(error.error);
      }
    });
    // Captures only the id, so a long-lived caller token does not keep
    // finished calls alive.
    caller?.whenCancel.then((error) {
      if (!_calls.containsKey(id)) return;
      _end(id, error: error);
      _enter((engine) => engine.call('__senpwai_cancel', '{"call":$id}'));
    });
    _enter((engine) => engine.call('__senpwai_invoke', message));
    return call.completer.future;
  }

  void dispose() {
    _stop(
      const ExtensionHostException('The extension was unloaded.'),
      StackTrace.current,
    );
    _host.releaseFormSessions();
  }

  void _ensureStarted() {
    if (_engine != null) return;
    final engine = _createEngine();
    try {
      engine.eval(jsPrelude, filename: '<senpwai>');
      engine.eval(bundle, filename: '${manifest.id}/index.js');
      final registered = engine
          .takeOutbox()
          .cast<Map<String, Object?>>()
          .where((message) => message['type'] == 'registered')
          .firstOrNull;
      if (registered == null) {
        throw const FormatException('index.js never called registerExtension');
      }
      _operations = _validate(registered['sources'] as Map<String, Object?>);
    } on Object catch (error) {
      engine.dispose();
      throw ExtensionHostException(
        '${manifest.name} ${manifest.version} failed to load: $error',
      );
    }
    _engine = engine;
  }

  Map<String, Set<String>> _validate(Map<String, Object?> registered) {
    final operations = {
      for (final MapEntry(:key, :value) in registered.entries)
        key: (value as List).cast<String>().toSet(),
    };
    for (final source in manifest.sources) {
      final implemented = operations[source.id];
      if (implemented == null) {
        throw FormatException('Source ${source.id} was not registered');
      }
      final missing = source.requiredOperations.difference(implemented);
      if (missing.isNotEmpty) {
        throw FormatException('Source ${source.id} is missing $missing');
      }
    }
    final undeclared = operations.keys.toSet().difference({
      for (final source in manifest.sources) source.id,
    });
    if (undeclared.isNotEmpty) {
      throw FormatException('Sources $undeclared are not in manifest.json');
    }
    return operations;
  }

  /// Runs [action] on the live engine, then handles what scripts posted.
  void _enter(void Function(QuickJsEngine engine) action) {
    final engine = _engine;
    if (engine == null) return;
    try {
      action(engine);
    } on JsError catch (error, stackTrace) {
      _log.warningWithMetadata(
        'Extension engine failed',
        metadata: {'extension': manifest.id, 'error': '$error'},
      );
      _stop(
        ExtensionHostException(
          error.interrupted
              ? '${manifest.name} ran too long without yielding and was stopped.'
              : '${manifest.name} stopped: $error',
        ),
        stackTrace,
      );
      return;
    }
    for (final message in engine.takeOutbox().cast<Map<String, Object?>>()) {
      switch (message['type']) {
        case 'host':
          _pendingHostRequests++;
          unawaited(_runHost(engine, message));
        case 'result':
          _complete(message);
        case 'log':
          _logFromScript(message);
      }
    }
    // JS has no timers of its own: with no host request left to settle,
    // nothing can resume the remaining calls.
    if (_pendingHostRequests == 0 && _calls.isNotEmpty) {
      for (final id in [..._calls.keys]) {
        _end(
          id,
          error: SourceException(
            message: '${manifest.name}: the operation never finished',
            metadata: {'extension': manifest.id},
          ),
        );
      }
    }
  }

  Future<void> _runHost(
    QuickJsEngine engine,
    Map<String, Object?> message,
  ) async {
    final call = _calls[message['call']];
    Object? value;
    Map<String, Object?>? error;
    if (call == null) {
      error = {'message': 'The call has ended.', 'cancelled': true};
    } else if (_pendingHostRequests > _maxPendingHostRequests) {
      error = {'message': 'Too many pending host requests.'};
    } else {
      try {
        value = await runWithRequestCancelToken(
          call.token,
          () => _host.handle(
            call.handles,
            message['op'] as String,
            (message['args'] as Map?)?.cast<String, Object?>() ?? const {},
          ),
        );
      } on Object catch (failure, stackTrace) {
        error = {
          'message': '$failure',
          'ref': call.remember(failure, stackTrace),
          'cancelled':
              failure is RequestScopeCancelled ||
              (failure is DioException &&
                  failure.type == DioExceptionType.cancel),
        };
      }
    }
    // A restarted engine never sees results meant for its predecessor.
    if (!identical(engine, _engine)) return;
    _pendingHostRequests--;
    final settle = jsonEncode({
      'id': message['id'],
      'ok': error == null,
      'value': value,
      'error': error,
    });
    _enter((engine) => engine.call('__senpwai_settle', settle));
  }

  void _complete(Map<String, Object?> message) {
    final id = message['call'];
    final call = _calls[id];
    if (id is! int || call == null) return;
    if (message['ok'] == true) {
      _end(id, value: message['value']);
      return;
    }
    try {
      final (error, stackTrace) = _mapError(call, message['error']);
      _end(id, error: error, stackTrace: stackTrace);
    } on Object catch (error, stackTrace) {
      _end(
        id,
        error: SourceException(
          message: '${manifest.name} returned a malformed error: $error',
          metadata: {'extension': manifest.id},
        ),
        stackTrace: stackTrace,
      );
    }
  }

  (Object, StackTrace?) _mapError(_JsCall call, Object? raw) {
    final error = (raw as Map).cast<String, Object?>();
    if (call.errors[error['ref']] case final original?) return original;
    String? text(String key) => switch (error[key]) {
      null => null,
      final String value => value,
      final value => '$value',
    };
    return (
      switch (error['kind']) {
        'user' => DownloadUserError(
          title: text('title') ?? manifest.name,
          description: text('description') ?? '',
        ),
        'cancelled' => const RequestScopeCancelled(),
        _ => SourceException(
          message: '${manifest.name}: ${text('message')}',
          metadata: {
            ..._metadata(error['metadata']),
            'extension': manifest.id,
            'version': manifest.version,
            'jsStack': text('stack'),
          },
        ),
      },
      null,
    );
  }

  static Map<String, Object?> _metadata(Object? value) => switch (value) {
    null => const {},
    final Map map => map.cast<String, Object?>(),
    final other => {'metadata': other},
  };

  void _logFromScript(Map<String, Object?> message) {
    final log = switch (message['level']) {
      'warning' => _log.warningWithMetadata,
      'info' => _log.infoWithMetadata,
      _ => _log.fineWithMetadata,
    };
    log(
      message['message'],
      metadata: {..._metadata(message['metadata']), 'extension': manifest.id},
    );
  }

  /// Completes call [id] if it is still running.
  void _end(int id, {Object? value, Object? error, StackTrace? stackTrace}) {
    _calls.remove(id)?.end(value, error, stackTrace);
    if (_calls.isEmpty) _host.idle();
  }

  void _stop(Object error, StackTrace stackTrace) {
    _engine?.dispose();
    _engine = null;
    _operations = const {};
    _pendingHostRequests = 0;
    for (final id in [..._calls.keys]) {
      _end(id, error: error, stackTrace: stackTrace);
    }
  }
}
