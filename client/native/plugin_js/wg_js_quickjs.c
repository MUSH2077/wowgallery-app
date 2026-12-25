#include "wg_js_abi.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(WG_HAS_QUICKJS)
#include "quickjs.h"
#endif

static uint64_t wg_monotonic_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000ULL);
}

struct wg_js_ctx {
  uint64_t mem_limit_bytes;
  uint64_t timeout_ms;
  uint64_t start_ms;
  atomic_int interrupt_flag;
  atomic_int timed_out_flag;
  wg_js_host_call_fn host_cb;
  void* userdata;
  char last_error[512];
#if defined(WG_HAS_QUICKJS)
  JSRuntime* rt;
  JSContext* js;
#endif
};

static void wg_set_error(wg_js_ctx_t* ctx, const char* msg) {
  if (!ctx) return;
  if (!msg) {
    ctx->last_error[0] = '\0';
    return;
  }
  strncpy(ctx->last_error, msg, sizeof(ctx->last_error) - 1);
  ctx->last_error[sizeof(ctx->last_error) - 1] = '\0';
}

void* wg_js_alloc(size_t size) {
  return malloc(size > 0 ? size : 1);
}

void wg_js_free_str(char* str) {
  free(str);
}

#if defined(WG_HAS_QUICKJS)
static int wg_quickjs_interrupt(JSRuntime* rt, void* opaque) {
  (void)rt;
  wg_js_ctx_t* ctx = (wg_js_ctx_t*)opaque;
  if (atomic_load(&ctx->interrupt_flag)) {
    return 1;
  }
  if (ctx->timeout_ms > 0 && ctx->start_ms > 0) {
    uint64_t now = wg_monotonic_ms();
    if (now - ctx->start_ms >= ctx->timeout_ms) {
      atomic_store(&ctx->timed_out_flag, 1);
      return 1;
    }
  }
  return 0;
}

static JSValue wg_native_host_call(
    JSContext* js,
    JSValueConst this_val,
    int argc,
    JSValueConst* argv) {
  (void)this_val;
  wg_js_ctx_t* ctx = (wg_js_ctx_t*)JS_GetContextOpaque(js);
  if (!ctx || !ctx->host_cb || argc < 2) {
    return JS_ThrowTypeError(js, "hostCall(operation, argsJson) requires 2 arguments");
  }
  const char* op = JS_ToCString(js, argv[0]);
  const char* args = JS_ToCString(js, argv[1]);
  if (!op || !args) {
    if (op) JS_FreeCString(js, op);
    if (args) JS_FreeCString(js, args);
    return JS_EXCEPTION;
  }
  int32_t is_error = 0;
  char* reply = ctx->host_cb(ctx->userdata, op, args, &is_error);
  JS_FreeCString(js, op);
  JS_FreeCString(js, args);

  if (is_error) {
    JSValue err = JS_ThrowInternalError(js, "%s", reply ? reply : "host call failed");
    if (reply) free(reply);
    return err;
  }
  JSValue out = JS_NewString(js, reply ? reply : "null");
  if (reply) free(reply);
  return out;
}
#endif

wg_js_ctx_t* wg_js_create(
    uint64_t mem_limit_bytes,
    uint64_t timeout_ms,
    wg_js_host_call_fn host_cb,
    void* userdata) {
  wg_js_ctx_t* ctx = (wg_js_ctx_t*)calloc(1, sizeof(wg_js_ctx_t));
  if (!ctx) return NULL;
  ctx->mem_limit_bytes = mem_limit_bytes > 0 ? mem_limit_bytes : (32ULL * 1024ULL * 1024ULL);
  ctx->timeout_ms = timeout_ms > 0 ? timeout_ms : 15000ULL;
  ctx->host_cb = host_cb;
  ctx->userdata = userdata;
  atomic_init(&ctx->interrupt_flag, 0);
  atomic_init(&ctx->timed_out_flag, 0);

#if defined(WG_HAS_QUICKJS)
  ctx->rt = JS_NewRuntime();
  if (!ctx->rt) {
    free(ctx);
    return NULL;
  }
  JS_SetMemoryLimit(ctx->rt, (size_t)ctx->mem_limit_bytes);
  JS_SetMaxStackSize(ctx->rt, 512 * 1024);
  JS_SetInterruptHandler(ctx->rt, wg_quickjs_interrupt, ctx);
  ctx->js = JS_NewContext(ctx->rt);
  if (!ctx->js) {
    JS_FreeRuntime(ctx->rt);
    free(ctx);
    return NULL;
  }
  JS_SetContextOpaque(ctx->js, ctx);

  JSValue global = JS_GetGlobalObject(ctx->js);
  JS_SetPropertyStr(
      ctx->js,
      global,
      "__wgHostCall",
      JS_NewCFunction(ctx->js, wg_native_host_call, "__wgHostCall", 2));
  JS_FreeValue(ctx->js, global);
#else
  wg_set_error(ctx, "QuickJS sources not linked into libwowgallery_js.so");
#endif
  return ctx;
}

int32_t wg_js_eval_module(
    wg_js_ctx_t* ctx,
    const char* source_utf8,
    size_t source_len,
    const char* filename) {
  if (!ctx || !source_utf8) return -1;
  ctx->start_ms = wg_monotonic_ms();
  atomic_store(&ctx->timed_out_flag, 0);
#if defined(WG_HAS_QUICKJS)
  JSValue val = JS_Eval(
      ctx->js,
      source_utf8,
      source_len,
      filename ? filename : "index.js",
      JS_EVAL_TYPE_MODULE);
  if (JS_IsException(val)) {
    JSValue ex = JS_GetException(ctx->js);
    const char* msg = JS_ToCString(ctx->js, ex);
    wg_set_error(ctx, msg ? msg : "JS module eval failed");
    if (msg) JS_FreeCString(ctx->js, msg);
    JS_FreeValue(ctx->js, ex);
    return -1;
  }
  JS_FreeValue(ctx->js, val);
  return 0;
#else
  (void)source_len;
  (void)filename;
  wg_set_error(ctx, "QuickJS backend unavailable in stub build");
  return -1;
#endif
}

char* wg_js_eval_expr(
    wg_js_ctx_t* ctx,
    const char* source_utf8,
    size_t source_len,
    const char* filename) {
  if (!ctx || !source_utf8) return NULL;
  ctx->start_ms = wg_monotonic_ms();
  atomic_store(&ctx->timed_out_flag, 0);
#if defined(WG_HAS_QUICKJS)
  JSValue val = JS_Eval(
      ctx->js,
      source_utf8,
      source_len,
      filename ? filename : "eval.js",
      JS_EVAL_TYPE_GLOBAL);
  JSContext* pending_ctx = NULL;
  while (JS_ExecutePendingJob(ctx->rt, &pending_ctx) > 0) {
    if (wg_quickjs_interrupt(ctx->rt, ctx)) {
      JS_FreeValue(ctx->js, val);
      wg_set_error(ctx, atomic_load(&ctx->timed_out_flag) ? "JS execution timeout" : "JS execution cancelled");
      return NULL;
    }
  }
  if (JS_IsException(val)) {
    JSValue ex = JS_GetException(ctx->js);
    const char* msg = JS_ToCString(ctx->js, ex);
    wg_set_error(ctx, msg ? msg : "JS eval failed");
    if (msg) JS_FreeCString(ctx->js, msg);
    JS_FreeValue(ctx->js, ex);
    return NULL;
  }
  const char* str = JS_ToCString(ctx->js, val);
  char* out = str ? strdup(str) : NULL;
  if (str) JS_FreeCString(ctx->js, str);
  JS_FreeValue(ctx->js, val);
  return out;
#else
  (void)source_len;
  (void)filename;
  wg_set_error(ctx, "QuickJS backend unavailable in stub build");
  return NULL;
#endif
}

char* wg_js_call_json(
    wg_js_ctx_t* ctx,
    const char* method_utf8,
    const char* request_json_utf8) {
  if (!ctx || !method_utf8 || !request_json_utf8) return NULL;
  ctx->start_ms = wg_monotonic_ms();
  atomic_store(&ctx->timed_out_flag, 0);
#if defined(WG_HAS_QUICKJS)
  JSValue global = JS_GetGlobalObject(ctx->js);
  JSValue dispatch = JS_GetPropertyStr(ctx->js, global, "__wgDispatch");
  JS_FreeValue(ctx->js, global);
  if (!JS_IsFunction(ctx->js, dispatch)) {
    JS_FreeValue(ctx->js, dispatch);
    wg_set_error(ctx, "Missing __wgDispatch bootstrap");
    return NULL;
  }
  JSValue argv[2];
  argv[0] = JS_NewString(ctx->js, method_utf8);
  argv[1] = JS_NewString(ctx->js, request_json_utf8);
  JSValue res = JS_Call(ctx->js, dispatch, JS_UNDEFINED, 2, argv);
  JS_FreeValue(ctx->js, argv[0]);
  JS_FreeValue(ctx->js, argv[1]);
  JS_FreeValue(ctx->js, dispatch);

  JSContext* pending_ctx = NULL;
  while (JS_ExecutePendingJob(ctx->rt, &pending_ctx) > 0) {
    if (wg_quickjs_interrupt(ctx->rt, ctx)) {
      JS_FreeValue(ctx->js, res);
      wg_set_error(ctx, atomic_load(&ctx->timed_out_flag) ? "JS execution timeout" : "JS execution cancelled");
      return NULL;
    }
  }

  if (JS_IsException(res)) {
    JSValue ex = JS_GetException(ctx->js);
    const char* msg = JS_ToCString(ctx->js, ex);
    wg_set_error(ctx, msg ? msg : "JS call failed");
    if (msg) JS_FreeCString(ctx->js, msg);
    JS_FreeValue(ctx->js, ex);
    return NULL;
  }
  const char* str = JS_ToCString(ctx->js, res);
  char* out = str ? strdup(str) : NULL;
  if (str) JS_FreeCString(ctx->js, str);
  JS_FreeValue(ctx->js, res);
  return out;
#else
  wg_set_error(ctx, "QuickJS backend unavailable in stub build");
  return NULL;
#endif
}

void wg_js_interrupt(wg_js_ctx_t* ctx) {
  if (!ctx) return;
  atomic_store(&ctx->interrupt_flag, 1);
}

const char* wg_js_last_error(wg_js_ctx_t* ctx) {
  return ctx ? ctx->last_error : "null context";
}

void wg_js_get_stats(wg_js_ctx_t* ctx, wg_js_stats_t* out_stats) {
  if (!ctx || !out_stats) return;
  memset(out_stats, 0, sizeof(*out_stats));
  out_stats->heap_limit_bytes = ctx->mem_limit_bytes;
  out_stats->interrupted = atomic_load(&ctx->interrupt_flag);
  out_stats->timed_out = atomic_load(&ctx->timed_out_flag);
#if defined(WG_HAS_QUICKJS)
  out_stats->has_quickjs = 1;
  JSMemoryUsage usage;
  JS_ComputeMemoryUsage(ctx->rt, &usage);
  out_stats->heap_used_bytes = (uint64_t)usage.memory_used_size;
#else
  out_stats->has_quickjs = 0;
#endif
}

void wg_js_destroy(wg_js_ctx_t* ctx) {
  if (!ctx) return;
#if defined(WG_HAS_QUICKJS)
  if (ctx->js) {
    JS_FreeContext(ctx->js);
  }
  if (ctx->rt) {
    JS_FreeRuntime(ctx->rt);
  }
#endif
  free(ctx);
}
