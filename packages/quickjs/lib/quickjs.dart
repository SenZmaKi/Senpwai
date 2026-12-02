import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:quickjs/src/bindings.dart' as native;

/// A JavaScript exception, or a limit the engine enforced.
class JsError implements Exception {
  final String name;
  final String message;
  final String? stack;

  /// The script exceeded its CPU slice and was stopped.
  final bool interrupted;

  const JsError({
    required this.name,
    required this.message,
    this.stack,
    this.interrupted = false,
  });

  factory JsError._fromJson(String json) {
    final value = jsonDecode(json) as Map<String, Object?>;
    return JsError(
      name: value['name'] as String? ?? 'Error',
      message: value['message'] as String? ?? '',
      stack: value['stack'] as String?,
      interrupted: value['interrupted'] as bool? ?? false,
    );
  }

  @override
  String toString() => '$name: $message';
}

/// One isolated JavaScript runtime. Not thread-safe; use it from one isolate.
///
/// Scripts reach the host by calling `__post(json)`. Posted messages queue
/// until [takeOutbox]. Every [eval] and [call] runs the job queue until it is
/// empty, so promise chains settle before control returns.
class QuickJsEngine implements Finalizable {
  /// Frees engines that were never disposed, e.g. when their isolate is
  /// killed.
  static final _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<native.SqEngine>)>>(
      native.sqFree,
    ).cast(),
  );

  Pointer<native.SqEngine> _engine;

  /// [sliceLimit] caps the synchronous CPU time of one [eval] or [call],
  /// including the jobs it queues.
  QuickJsEngine({
    int memoryLimitBytes = 64 << 20,
    int stackSizeBytes = 256 << 10,
    Duration sliceLimit = const Duration(seconds: 1),
  }) : _engine = native.sqNew(
         memoryLimitBytes,
         stackSizeBytes,
         sliceLimit.inMilliseconds,
       ) {
    if (_engine == nullptr) {
      throw StateError('Could not create a QuickJS runtime.');
    }
    _finalizer.attach(this, _engine.cast(), detach: this);
  }

  bool get isDisposed => _engine == nullptr;

  void eval(String code, {String filename = '<eval>'}) => using((arena) {
    final (source, length) = _encode(code, arena);
    _check(
      native.sqEval(
        _live,
        source,
        length,
        filename.toNativeUtf8(allocator: arena),
      ),
    );
  });

  /// Calls `globalThis[function](argument)`.
  void call(String function, String argument) => using((arena) {
    final (value, length) = _encode(argument, arena);
    _check(
      native.sqCall(
        _live,
        function.toNativeUtf8(allocator: arena),
        value,
        length,
      ),
    );
  });

  /// Every message posted since the last call, decoded, in order.
  List<Object?> takeOutbox() {
    final result = native.sqTakeOutbox(_live);
    if (result == nullptr) throw StateError('QuickJS outbox out of memory.');
    try {
      return jsonDecode(result.toDartString()) as List<Object?>;
    } finally {
      native.sqFreeString(result);
    }
  }

  void dispose() {
    if (_engine == nullptr) return;
    _finalizer.detach(this);
    native.sqFree(_engine);
    _engine = nullptr;
  }

  Pointer<native.SqEngine> get _live {
    if (_engine == nullptr) throw StateError('QuickJS engine was disposed.');
    return _engine;
  }

  static (Pointer<Utf8>, int) _encode(String text, Allocator allocator) {
    final bytes = utf8.encode(text);
    final pointer = allocator<Uint8>(bytes.length + 1);
    pointer.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    return (pointer.cast(), bytes.length);
  }

  static void _check(Pointer<Utf8> error) {
    if (error == nullptr) return;
    try {
      throw JsError._fromJson(error.toDartString());
    } finally {
      native.sqFreeString(error);
    }
  }
}
