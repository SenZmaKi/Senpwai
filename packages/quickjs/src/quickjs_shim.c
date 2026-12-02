// A message-passing wrapper around QuickJS so Dart never handles a JSValue.
//
// Dart drives the engine: it evaluates scripts and calls global functions with
// one string argument. Scripts talk back by calling the global `__post(string)`
// function, which appends to an outbox that Dart drains after every entry.
// Every entry runs the job queue to completion before returning.

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef _WIN32
#include <windows.h>
#define SQ_EXPORT __declspec(dllexport)
#else
#define SQ_EXPORT __attribute__((visibility("default")))
#endif

#include "quickjs.h"

typedef struct {
  char *data;
  size_t length;
  size_t capacity;
  int count;
} SqBuffer;

typedef struct {
  JSRuntime *runtime;
  JSContext *context;
  SqBuffer outbox;
  int64_t slice_ms;
  int64_t deadline_ms;
  int interrupted;
} SqEngine;

static int64_t sq_now_ms(void) {
#ifdef _WIN32
  return (int64_t)GetTickCount64();
#else
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
#endif
}

// Posted messages are held outside the JS heap limit, so they get their own.
#define SQ_MAX_OUTBOX_BYTES ((size_t)32 << 20)

// Fails when the outbox would exceed SQ_MAX_OUTBOX_BYTES.
static int sq_buffer_append(SqBuffer *buffer, const char *text, size_t length) {
  if (length > SQ_MAX_OUTBOX_BYTES - buffer->length) return -1;
  size_t needed = buffer->length + length + 1;
  if (needed > buffer->capacity) {
    size_t capacity = buffer->capacity ? buffer->capacity : 1024;
    while (capacity < needed) capacity *= 2;
    char *data = realloc(buffer->data, capacity);
    if (!data) return -1;
    buffer->data = data;
    buffer->capacity = capacity;
  }
  memcpy(buffer->data + buffer->length, text, length);
  buffer->length += length;
  buffer->data[buffer->length] = '\0';
  return 0;
}

static char *sq_copy(const char *text, size_t length) {
  char *copy = malloc(length + 1);
  if (!copy) return NULL;
  memcpy(copy, text, length);
  copy[length] = '\0';
  return copy;
}

static int sq_interrupt(JSContext *context, void *opaque) {
  (void)context;
  SqEngine *engine = opaque;
  if (sq_now_ms() <= engine->deadline_ms) return 0;
  engine->interrupted = 1;
  return 1;
}

static JSValue sq_post(JSContext *context, JSValueConst this_value, int argc,
                       JSValueConst *argv) {
  (void)this_value;
  SqEngine *engine = JS_GetContextOpaque(context);
  if (argc < 1 || !JS_IsString(argv[0])) {
    return JS_ThrowTypeError(context, "__post expects a string");
  }
  size_t length;
  const char *text = JS_ToCStringLen(context, &length, argv[0]);
  if (!text) return JS_EXCEPTION;
  SqBuffer *outbox = &engine->outbox;
  size_t restore = outbox->length;
  int failed = (outbox->count > 0 && sq_buffer_append(outbox, ",", 1) != 0) ||
               sq_buffer_append(outbox, text, length) != 0;
  JS_FreeCString(context, text);
  if (failed) {
    outbox->length = restore;
    if (outbox->data) outbox->data[restore] = '\0';
    return JS_ThrowRangeError(context, "__post: outbox limit exceeded");
  }
  outbox->count++;
  return JS_UNDEFINED;
}

static void sq_set_string(JSContext *context, JSValue target, const char *key,
                          JSValueConst source) {
  JSValue value = JS_GetPropertyStr(context, source, key);
  if (JS_IsException(value)) {
    JS_FreeValue(context, JS_GetException(context));
    return;
  }
  if (!JS_IsUndefined(value) && !JS_IsNull(value)) {
    JSValue text = JS_ToString(context, value);
    if (JS_IsException(text)) {
      JS_FreeValue(context, JS_GetException(context));
    } else {
      JS_SetPropertyStr(context, target, key, text);
    }
  }
  JS_FreeValue(context, value);
}

// Time allowed for describing an error, which can run script getters.
#define SQ_DESCRIBE_MS 100

// Converts the pending exception into a JSON object string. Never returns
// NULL, so a failure is always reported.
static char *sq_take_error(SqEngine *engine) {
  static const char fallback[] =
      "{\"name\":\"InternalError\",\"message\":\"Could not describe the "
      "JavaScript error\"}";
  JSContext *context = engine->context;
  int interrupted = engine->interrupted;
  // Describing the error can run script code (getters, toString), so it gets
  // a fresh, short slice; failures fall back to fewer details.
  engine->deadline_ms = sq_now_ms() + SQ_DESCRIBE_MS;
  JSValue error = JS_GetException(context);
  // No prototype, so an inherited toJSON cannot run during serialization.
  JSValue description = JS_NewObjectProto(context, JS_NULL);
  if (JS_IsException(description)) {
    JS_FreeValue(context, error);
    return sq_copy(fallback, sizeof(fallback) - 1);
  }
  if (JS_IsObject(error)) {
    sq_set_string(context, description, "name", error);
    sq_set_string(context, description, "message", error);
    sq_set_string(context, description, "stack", error);
  } else {
    JSValue text = JS_ToString(context, error);
    if (JS_IsException(text)) {
      JS_FreeValue(context, JS_GetException(context));
    } else {
      JS_SetPropertyStr(context, description, "message", text);
    }
  }
  JS_SetPropertyStr(context, description, "interrupted",
                    JS_NewBool(context, interrupted));
  JS_FreeValue(context, error);
  // The description only holds primitives the shim created, so serializing
  // it runs no script code.
  engine->deadline_ms = INT64_MAX;
  JSValue json = JS_JSONStringify(context, description, JS_UNDEFINED,
                                  JS_UNDEFINED);
  JS_FreeValue(context, description);
  char *result = NULL;
  if (!JS_IsException(json)) {
    size_t length;
    const char *text = JS_ToCStringLen(context, &length, json);
    if (text) {
      result = sq_copy(text, length);
      JS_FreeCString(context, text);
    }
  } else {
    JS_FreeValue(context, JS_GetException(context));
  }
  JS_FreeValue(context, json);
  return result ? result : sq_copy(fallback, sizeof(fallback) - 1);
}

static void sq_enter(SqEngine *engine) {
  // A Dart isolate may resume on another thread, so the stack limit must be
  // measured from the current one.
  JS_UpdateStackTop(engine->runtime);
  engine->interrupted = 0;
  engine->deadline_ms = sq_now_ms() + engine->slice_ms;
}

static char *sq_finish(SqEngine *engine, JSValue result) {
  if (JS_IsException(result)) return sq_take_error(engine);
  JS_FreeValue(engine->context, result);
  for (;;) {
    JSContext *job_context;
    int status = JS_ExecutePendingJob(engine->runtime, &job_context);
    if (status == 0) return NULL;
    if (status < 0) return sq_take_error(engine);
  }
}

SQ_EXPORT SqEngine *sq_new(int64_t memory_limit, int64_t stack_size,
                           int64_t slice_ms) {
  SqEngine *engine = calloc(1, sizeof(SqEngine));
  if (!engine) return NULL;
  engine->runtime = JS_NewRuntime();
  if (!engine->runtime) {
    free(engine);
    return NULL;
  }
  JS_SetMemoryLimit(engine->runtime, (size_t)memory_limit);
  JS_SetMaxStackSize(engine->runtime, (size_t)stack_size);
  JS_SetInterruptHandler(engine->runtime, sq_interrupt, engine);
  engine->slice_ms = slice_ms;
  engine->deadline_ms = INT64_MAX;
  engine->context = JS_NewContext(engine->runtime);
  if (!engine->context) {
    JS_FreeRuntime(engine->runtime);
    free(engine);
    return NULL;
  }
  JS_SetContextOpaque(engine->context, engine);
  JSValue global = JS_GetGlobalObject(engine->context);
  JS_SetPropertyStr(engine->context, global, "__post",
                    JS_NewCFunction(engine->context, sq_post, "__post", 1));
  JS_FreeValue(engine->context, global);
  return engine;
}

SQ_EXPORT void sq_free(SqEngine *engine) {
  if (!engine) return;
  JS_FreeContext(engine->context);
  JS_FreeRuntime(engine->runtime);
  free(engine->outbox.data);
  free(engine);
}

// Returns NULL on success, otherwise an error JSON string to free.
SQ_EXPORT char *sq_eval(SqEngine *engine, const char *code, int64_t length,
                        const char *filename) {
  sq_enter(engine);
  JSValue result = JS_Eval(engine->context, code, (size_t)length, filename,
                           JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_STRICT);
  return sq_finish(engine, result);
}

// Calls `globalThis[name](argument)`. Returns NULL on success, otherwise an
// error JSON string to free.
SQ_EXPORT char *sq_call(SqEngine *engine, const char *name,
                        const char *argument, int64_t length) {
  sq_enter(engine);
  JSContext *context = engine->context;
  JSValue global = JS_GetGlobalObject(context);
  JSValue function = JS_GetPropertyStr(context, global, name);
  JS_FreeValue(context, global);
  if (JS_IsException(function)) return sq_take_error(engine);
  if (!JS_IsFunction(context, function)) {
    JS_FreeValue(context, function);
    JS_ThrowTypeError(context, "%s is not a function", name);
    return sq_take_error(engine);
  }
  JSValue arg = JS_NewStringLen(context, argument, (size_t)length);
  if (JS_IsException(arg)) {
    JS_FreeValue(context, function);
    return sq_take_error(engine);
  }
  JSValue result = JS_Call(context, function, JS_UNDEFINED, 1, &arg);
  JS_FreeValue(context, arg);
  JS_FreeValue(context, function);
  return sq_finish(engine, result);
}

// Returns every posted message as a JSON array string and empties the outbox.
// Messages must be JSON. Returns NULL only when out of memory.
SQ_EXPORT char *sq_take_outbox(SqEngine *engine) {
  SqBuffer *outbox = &engine->outbox;
  char *result = malloc(outbox->length + 3);
  if (!result) return NULL;
  result[0] = '[';
  if (outbox->length) memcpy(result + 1, outbox->data, outbox->length);
  result[outbox->length + 1] = ']';
  result[outbox->length + 2] = '\0';
  outbox->length = 0;
  outbox->count = 0;
  return result;
}

SQ_EXPORT void sq_free_string(char *text) { free(text); }
