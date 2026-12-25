#ifndef WOWGALLERY_PLUGIN_JS_ABI_H
#define WOWGALLERY_PLUGIN_JS_ABI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define WG_JS_EXPORT __declspec(dllexport)
#else
#define WG_JS_EXPORT __attribute__((visibility("default")))
#endif

typedef struct wg_js_ctx wg_js_ctx_t;

typedef char* (*wg_js_host_call_fn)(
    void* userdata,
    const char* operation,
    const char* args_json,
    int32_t* out_is_error);

typedef struct wg_js_stats {
  uint64_t heap_used_bytes;
  uint64_t heap_limit_bytes;
  int32_t interrupted;
  int32_t timed_out;
  int32_t has_quickjs;
} wg_js_stats_t;

WG_JS_EXPORT void* wg_js_alloc(size_t size);
WG_JS_EXPORT void wg_js_free_str(char* str);

WG_JS_EXPORT wg_js_ctx_t* wg_js_create(
    uint64_t mem_limit_bytes,
    uint64_t timeout_ms,
    wg_js_host_call_fn host_cb,
    void* userdata);

WG_JS_EXPORT int32_t wg_js_eval_module(
    wg_js_ctx_t* ctx,
    const char* source_utf8,
    size_t source_len,
    const char* filename);

/* Evaluates a classic JS script/expression and returns its string result (malloc'd). */
WG_JS_EXPORT char* wg_js_eval_expr(
    wg_js_ctx_t* ctx,
    const char* source_utf8,
    size_t source_len,
    const char* filename);

WG_JS_EXPORT char* wg_js_call_json(
    wg_js_ctx_t* ctx,
    const char* method_utf8,
    const char* request_json_utf8);

WG_JS_EXPORT void wg_js_interrupt(wg_js_ctx_t* ctx);
WG_JS_EXPORT const char* wg_js_last_error(wg_js_ctx_t* ctx);
WG_JS_EXPORT void wg_js_get_stats(wg_js_ctx_t* ctx, wg_js_stats_t* out_stats);
WG_JS_EXPORT void wg_js_destroy(wg_js_ctx_t* ctx);

#ifdef __cplusplus
}
#endif

#endif /* WOWGALLERY_PLUGIN_JS_ABI_H */
