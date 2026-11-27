@DefaultAsset('package:quickjs/src/bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class SqEngine extends Opaque {}

@Native<Pointer<SqEngine> Function(Int64, Int64, Int64)>(symbol: 'sq_new')
external Pointer<SqEngine> sqNew(
  int memoryLimit,
  int stackSize,
  int sliceMilliseconds,
);

@Native<Void Function(Pointer<SqEngine>)>(symbol: 'sq_free')
external void sqFree(Pointer<SqEngine> engine);

@Native<
  Pointer<Utf8> Function(Pointer<SqEngine>, Pointer<Utf8>, Int64, Pointer<Utf8>)
>(symbol: 'sq_eval')
external Pointer<Utf8> sqEval(
  Pointer<SqEngine> engine,
  Pointer<Utf8> code,
  int length,
  Pointer<Utf8> filename,
);

@Native<
  Pointer<Utf8> Function(Pointer<SqEngine>, Pointer<Utf8>, Pointer<Utf8>, Int64)
>(symbol: 'sq_call')
external Pointer<Utf8> sqCall(
  Pointer<SqEngine> engine,
  Pointer<Utf8> name,
  Pointer<Utf8> argument,
  int length,
);

@Native<Pointer<Utf8> Function(Pointer<SqEngine>)>(symbol: 'sq_take_outbox')
external Pointer<Utf8> sqTakeOutbox(Pointer<SqEngine> engine);

@Native<Void Function(Pointer<Utf8>)>(symbol: 'sq_free_string')
external void sqFreeString(Pointer<Utf8> text);
