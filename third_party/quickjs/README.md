# QuickJS native runtime inputs (T-05)

Android builds link QuickJS into `libwowgallery_js.so` via
`client/native/plugin_js/CMakeLists.txt` using `-Os` + `--gc-sections` +
16 KiB page alignment (`-Wl,-z,max-page-size=16384`).

To enable the full QuickJS engine in local Android builds:
1. Unpack the reviewed QuickJS release (`quickjs.c`, `quickjs.h`, `libregexp.c`,
   `libunicode.c`, `cutils.c` and accompanying headers) into `third_party/quickjs/src/`.
2. Verify the archive SHA-256 against your reviewed release pin.
3. Pass `-DQUICKJS_DIR=<path>` (or rely on the default `third_party/quickjs/src`)
   when configuring `client/native/plugin_js/CMakeLists.txt`.

iOS links against the system `JavaScriptCore.framework` via
`client/native/plugin_js/wg_js_jsc.m` with zero additional binary footprint.
