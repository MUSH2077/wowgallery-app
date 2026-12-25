#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "wg_js_abi.h"

struct wg_js_ctx {
  uint64_t mem_limit_bytes;
  uint64_t timeout_ms;
  atomic_int interrupt_flag;
  atomic_int timed_out_flag;
  wg_js_host_call_fn host_cb;
  void* userdata;
  char last_error[512];
  JSContext* js;
};

static void wg_jsc_set_error(wg_js_ctx_t* ctx, NSString* message) {
  if (!ctx) return;
  const char* utf8 = message ? message.UTF8String : "JavaScriptCore error";
  strncpy(ctx->last_error, utf8, sizeof(ctx->last_error) - 1);
  ctx->last_error[sizeof(ctx->last_error) - 1] = '\0';
}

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

  JSVirtualMachine* vm = [[JSVirtualMachine alloc] init];
  ctx->js = [[JSContext alloc] initWithVirtualMachine:vm];
  __block wg_js_ctx_t* weakCtx = ctx;
  ctx->js.exceptionHandler = ^(JSContext* context, JSValue* exception) {
    (void)context;
    wg_jsc_set_error(weakCtx, [exception toString]);
  };
  ctx->js[@"__wgHostCall"] = ^NSString*(NSString* op, NSString* argsJson) {
    if (!weakCtx || !weakCtx->host_cb) return @"null";
    int32_t isError = 0;
    char* reply = weakCtx->host_cb(weakCtx->userdata, op.UTF8String, argsJson.UTF8String, &isError);
    NSString* out = reply ? [NSString stringWithUTF8String:reply] : @"null";
    if (reply) free(reply);
    if (isError) {
      weakCtx->js.exception = [JSValue valueWithNewErrorFromMessage:out inContext:weakCtx->js];
      return nil;
    }
    return out;
  };
  return ctx;
}

int32_t wg_js_eval_module(
    wg_js_ctx_t* ctx,
    const char* source_utf8,
    size_t source_len,
    const char* filename) {
  if (!ctx || !source_utf8) return -1;
  (void)filename;
  @autoreleasepool {
    NSString* code = [[NSString alloc] initWithBytes:source_utf8
                                              length:source_len
                                            encoding:NSUTF8StringEncoding];
    ctx->js.exception = nil;
    [ctx->js evaluateScript:code];
    if (ctx->js.exception != nil) {
      wg_jsc_set_error(ctx, [ctx->js.exception toString]);
      return -1;
    }
    return 0;
  }
}

char* wg_js_call_json(
    wg_js_ctx_t* ctx,
    const char* method_utf8,
    const char* request_json_utf8) {
  if (!ctx || !method_utf8 || !request_json_utf8) return NULL;
  if (atomic_load(&ctx->interrupt_flag)) {
    wg_jsc_set_error(ctx, @"JS execution cancelled");
    return NULL;
  }
  @autoreleasepool {
    JSValue* fn = ctx->js[@"__wgDispatch"];
    if (!fn || fn.isUndefined) {
      wg_jsc_set_error(ctx, @"Missing __wgDispatch bootstrap");
      return NULL;
    }
    ctx->js.exception = nil;
    JSValue* res = [fn callWithArguments:@[
      [NSString stringWithUTF8String:method_utf8],
      [NSString stringWithUTF8String:request_json_utf8]
    ]];
    if (ctx->js.exception != nil) {
      wg_jsc_set_error(ctx, [ctx->js.exception toString]);
      return NULL;
    }
    NSString* str = [res toString];
    return str ? strdup(str.UTF8String) : NULL;
  }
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
}

void wg_js_free_str(char* str) {
  free(str);
}

void wg_js_destroy(wg_js_ctx_t* ctx) {
  if (!ctx) return;
  ctx->js = nil;
  free(ctx);
}
