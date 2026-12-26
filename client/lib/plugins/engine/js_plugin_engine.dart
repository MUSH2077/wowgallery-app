import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import '../plugin_runtime.dart';
import 'plugin_execution_engine.dart';

/// Default per-plugin QuickJS/JSC heap ceiling (32 MiB).
const int kDefaultJsHeapLimitBytes = 32 * 1024 * 1024;

base class _WgJsStats extends ffi.Struct {
  @ffi.Uint64()
  external int heapUsedBytes;
  @ffi.Uint64()
  external int heapLimitBytes;
  @ffi.Int32()
  external int interrupted;
  @ffi.Int32()
  external int timedOut;
  @ffi.Int32()
  external int hasQuickJs;
}

typedef _AllocNative = ffi.Pointer<ffi.Uint8> Function(ffi.Size);
typedef _AllocDart = ffi.Pointer<ffi.Uint8> Function(int);
typedef _FreeNative = ffi.Void Function(ffi.Pointer<ffi.Uint8>);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Uint8>);
typedef _CreateNative =
    ffi.Pointer<ffi.Void> Function(
      ffi.Uint64,
      ffi.Uint64,
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Void>,
    );
typedef _CreateDart =
    ffi.Pointer<ffi.Void> Function(
      int,
      int,
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Void>,
    );
typedef _EvalExprNative =
    ffi.Pointer<ffi.Uint8> Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
      ffi.Pointer<ffi.Uint8>,
    );
typedef _EvalExprDart =
    ffi.Pointer<ffi.Uint8> Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint8>,
      int,
      ffi.Pointer<ffi.Uint8>,
    );
typedef _LastErrorNative =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef _LastErrorDart = ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef _GetStatsNative =
    ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<_WgJsStats>);
typedef _GetStatsDart =
    void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<_WgJsStats>);
typedef _DestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _DestroyDart = void Function(ffi.Pointer<ffi.Void>);

/// Result of a direct native QuickJS/JSC evaluation probe.
class NativeJsProbeResult {
  const NativeJsProbeResult({
    required this.output,
    required this.heapUsedBytes,
    required this.heapLimitBytes,
    required this.hasQuickJs,
    required this.elapsedMs,
  });

  final String output;
  final int heapUsedBytes;
  final int heapLimitBytes;
  final bool hasQuickJs;
  final int elapsedMs;
}

/// Transport abstraction allowing native QuickJS/JSC FFI on mobile devices
/// and deterministic in-memory runtimes during unit testing.
abstract interface class JsRuntimeTransport {
  bool get isAvailable;

  Future<Object?> invoke({
    required String source,
    required String method,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    required int memoryLimitBytes,
    required Duration deadline,
    PluginCancellation? cancellation,
  });

  Future<void> dispose();
}

/// Real `dart:ffi` binding to `client/native/plugin_js/wg_js_abi.h`
/// (`libwowgallery_js.so` on Android, linked JSC symbols on iOS).
class NativeFfiJsTransport implements JsRuntimeTransport {
  NativeFfiJsTransport([this._library]);

  ffi.DynamicLibrary? _library;
  bool _probed = false;

  ffi.DynamicLibrary? _resolveLibrary() {
    if (_probed) return _library;
    _probed = true;
    if (_library != null) return _library;
    try {
      if (Platform.isAndroid) {
        _library = ffi.DynamicLibrary.open('libwowgallery_js.so');
      } else if (Platform.isIOS) {
        _library = ffi.DynamicLibrary.process();
      }
    } catch (_) {
      _library = null;
    }
    return _library;
  }

  @override
  bool get isAvailable {
    final lib = _resolveLibrary();
    if (lib == null) return false;
    try {
      lib.lookup<ffi.NativeFunction<_EvalExprNative>>('wg_js_eval_expr');
      return true;
    } catch (_) {
      return false;
    }
  }

  String _readCString(ffi.Pointer<ffi.Uint8> ptr) {
    if (ptr == ffi.nullptr) return '';
    final bytes = <int>[];
    var i = 0;
    while (true) {
      final b = ptr[i];
      if (b == 0) break;
      bytes.add(b);
      i++;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  ffi.Pointer<ffi.Uint8> _allocCString(_AllocDart alloc, String text) {
    final encoded = utf8.encode(text);
    final ptr = alloc(encoded.length + 1);
    for (var i = 0; i < encoded.length; i++) {
      ptr[i] = encoded[i];
    }
    ptr[encoded.length] = 0;
    return ptr;
  }

  /// Evaluates a sandboxed JS expression directly inside `libwowgallery_js.so`
  /// (QuickJS on Android / JSC on iOS) with hard memory & timeout ceilings.
  NativeJsProbeResult evalExpression(
    String jsSource, {
    int memoryLimitBytes = kDefaultJsHeapLimitBytes,
    Duration deadline = const Duration(seconds: 5),
  }) {
    final lib = _resolveLibrary();
    if (lib == null || !isAvailable) {
      throw const PluginExecutionException(
        '当前平台未加载原生 JS 沙箱库（libwowgallery_js / JavaScriptCore）',
        code: 'unsupported_runtime',
      );
    }
    final alloc = lib.lookupFunction<_AllocNative, _AllocDart>('wg_js_alloc');
    final free = lib.lookupFunction<_FreeNative, _FreeDart>('wg_js_free_str');
    final create = lib.lookupFunction<_CreateNative, _CreateDart>(
      'wg_js_create',
    );
    final evalExpr = lib.lookupFunction<_EvalExprNative, _EvalExprDart>(
      'wg_js_eval_expr',
    );
    final lastErr = lib.lookupFunction<_LastErrorNative, _LastErrorDart>(
      'wg_js_last_error',
    );
    final getStats = lib.lookupFunction<_GetStatsNative, _GetStatsDart>(
      'wg_js_get_stats',
    );
    final destroy = lib.lookupFunction<_DestroyNative, _DestroyDart>(
      'wg_js_destroy',
    );

    final sw = Stopwatch()..start();
    final ctx = create(
      memoryLimitBytes,
      deadline.inMilliseconds,
      ffi.nullptr,
      ffi.nullptr,
    );
    if (ctx == ffi.nullptr) {
      throw const PluginExecutionException(
        '无法创建原生 QuickJS 沙箱上下文',
        code: 'plugin_sandbox_error',
      );
    }

    final srcBytesLen = utf8.encode(jsSource).length;
    final srcPtr = _allocCString(alloc, jsSource);
    final filePtr = _allocCString(alloc, 'plugin.js');
    final statsPtr = alloc(ffi.sizeOf<_WgJsStats>()).cast<_WgJsStats>();
    try {
      final resPtr = evalExpr(ctx, srcPtr, srcBytesLen, filePtr);
      getStats(ctx, statsPtr);
      sw.stop();
      if (resPtr == ffi.nullptr) {
        final msg = _readCString(lastErr(ctx));
        final code = statsPtr.ref.timedOut != 0
            ? 'timeout'
            : 'plugin_sandbox_error';
        throw PluginExecutionException(
          msg.isEmpty ? 'QuickJS 执行失败' : msg,
          code: code,
        );
      }
      try {
        final out = _readCString(resPtr);
        return NativeJsProbeResult(
          output: out,
          heapUsedBytes: statsPtr.ref.heapUsedBytes,
          heapLimitBytes: statsPtr.ref.heapLimitBytes,
          hasQuickJs: statsPtr.ref.hasQuickJs != 0,
          elapsedMs: sw.elapsedMilliseconds,
        );
      } finally {
        free(resPtr);
      }
    } finally {
      free(srcPtr);
      free(filePtr);
      free(statsPtr.cast<ffi.Uint8>());
      destroy(ctx);
    }
  }

  @override
  Future<Object?> invoke({
    required String source,
    required String method,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    required int memoryLimitBytes,
    required Duration deadline,
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    final reqJson = jsonEncode(request);
    final wrapped =
        '''
(function() {
  const __req = $reqJson;
  const __factory = (function() {
    ${source.replaceFirst(RegExp(r'export\s+default\s+'), 'return ')}
  })();
  const __plugin = typeof __factory === 'function' ? __factory({}) : __factory;
  if (!__plugin || typeof __plugin[${jsonEncode(method)}] !== 'function') {
    throw new Error('Plugin method not found: ' + ${jsonEncode(method)});
  }
  const __out = __plugin[${jsonEncode(method)}](__req);
  return JSON.stringify(__out);
})();
''';
    final probe = evalExpression(
      wrapped,
      memoryLimitBytes: memoryLimitBytes,
      deadline: deadline,
    );
    return probe.output.isEmpty ? null : jsonDecode(probe.output);
  }

  @override
  Future<void> dispose() async {}
}

/// Isolated `js-0.1` plugin execution engine with strict memory limit,
/// wall-clock timeout, cancellation propagation, and fault containment (T-05).
class JsPluginEngine implements PluginExecutionEngine {
  JsPluginEngine({
    JsRuntimeTransport? transport,
    this.memoryLimitBytes = kDefaultJsHeapLimitBytes,
    this.deadline = const Duration(seconds: 15),
    this.maxSourceBytes = 2 * 1024 * 1024,
  }) : _transport = transport ?? NativeFfiJsTransport();

  final JsRuntimeTransport _transport;
  final int memoryLimitBytes;
  final Duration deadline;
  final int maxSourceBytes;

  bool get isAvailable => _transport.isAvailable;

  @override
  PluginRuntimeKind get kind => PluginRuntimeKind.js01;

  @override
  Future<Object?> execute({
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    void Function()? onCancel,
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    final sourceBytes = utf8.encode(source).length;
    if (sourceBytes == 0 || sourceBytes > maxSourceBytes) {
      throw const PluginExecutionException(
        'JS 插件源码为空或超过大小限制',
        code: 'invalid_source',
      );
    }
    final method = request['operation']?.toString();
    if (method == null || method.isEmpty) {
      throw const PluginExecutionException(
        '缺少 JS 插件调用方法名（operation）',
        code: 'invalid_request',
      );
    }

    final work = _transport.invoke(
      source: source,
      method: method,
      request: request,
      host: host,
      memoryLimitBytes: memoryLimitBytes,
      deadline: deadline,
      cancellation: cancellation,
    );

    try {
      final raced = cancellation == null ? work : cancellation.wait(work);
      return await raced.timeout(
        deadline,
        onTimeout: () {
          onCancel?.call();
          throw const PluginExecutionException(
            'JS 插件执行超时，已强制中断沙箱',
            code: 'timeout',
          );
        },
      );
    } on PluginExecutionException {
      if (cancellation?.isCancelled == true) {
        onCancel?.call();
      }
      rethrow;
    } catch (error) {
      if (cancellation?.isCancelled == true) {
        onCancel?.call();
        throw const PluginExecutionException('插件请求已取消', code: 'cancelled');
      }
      throw PluginExecutionException(
        'JS 插件沙箱异常：$error',
        code: 'plugin_sandbox_error',
      );
    }
  }

  @override
  Future<void> dispose() => _transport.dispose();
}
