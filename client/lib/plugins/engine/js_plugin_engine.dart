import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import '../manga_performance_trace.dart';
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

/// JavaScript bootstrap injected into every `js-0.1` sandbox context.
/// Bridges both `hostCall(op, args)` and ergonomic `host.*` helpers across
/// an async Promise queue pumped by the parent Dart isolate.
const String kJsHostBootstrapSource = r'''
(function (g) {
  var __seq = 0;
  var __pending = [];
  var __resolvers = Object.create(null);
  var __state = { done: false, ok: false, value: null, error: null, code: null };

  function __hostCall(op, args) {
    return new Promise(function (resolve, reject) {
      var id = ++__seq;
      __resolvers[id] = { resolve: resolve, reject: reject };
      __pending.push({ id: id, operation: String(op), arguments: args || {} });
    });
  }

  g.hostCall = __hostCall;
  g.host = {
    http: {
      request: function (opts) { return __hostCall('http', opts || {}); }
    },
    html: {
      parse: function (opts) { return __hostCall('html', opts || {}); }
    },
    crypto: {
      call: function (opts) { return __hostCall('crypto', opts || {}); },
      md5: function (text) {
        return __hostCall('crypto', { kind: 'md5', text: String(text) })
          .then(function (r) { return r && r.value; });
      },
      md5Batch: function (texts) {
        return __hostCall('crypto', { kind: 'md5Batch', texts: texts })
          .then(function (r) { return (r && r.values) || []; });
      },
      sha256: function (text) {
        return __hostCall('crypto', { kind: 'sha256', text: String(text) })
          .then(function (r) { return r && r.value; });
      },
      hmacSha256: function (key, message) {
        return __hostCall('crypto', {
          kind: 'hmacSha256',
          key: String(key),
          message: String(message)
        }).then(function (r) { return r && r.value; });
      },
      randomHex: function (bytes) {
        return __hostCall('crypto', { kind: 'randomHex', bytes: bytes || 16 })
          .then(function (r) { return r && r.value; });
      }
    },
    credentials: function () { return __hostCall('credentials', {}); },
    secretWrite: function (field, value) {
      return __hostCall('secretWrite', { field: field, value: value });
    },
    sessionCache: {
      get: function (key) {
        return __hostCall('sessionCache', { action: 'get', key: key });
      },
      put: function (key, value, expectedRevision, ttlSeconds) {
        return __hostCall('sessionCache', {
          action: 'put',
          key: key,
          value: value,
          expectedRevision: expectedRevision,
          ttlSeconds: ttlSeconds
        });
      }
    }
  };

  g.__wgDrainPending = function () {
    if (__pending.length === 0) return '[]';
    var batch = __pending;
    __pending = [];
    return JSON.stringify(batch);
  };

  g.__wgResolveBatch = function (repliesJson) {
    var replies = JSON.parse(repliesJson || '[]');
    for (var i = 0; i < replies.length; i++) {
      var item = replies[i];
      var slot = __resolvers[item.id];
      if (!slot) continue;
      delete __resolvers[item.id];
      if (item.ok) {
        slot.resolve(item.value);
      } else {
        var err = new Error(item.error || 'host call failed');
        if (item.code) err.code = item.code;
        slot.reject(err);
      }
    }
    return 'ok';
  };

  g.__wgFinish = function (ok, payload, code) {
    __state.done = true;
    __state.ok = Boolean(ok);
    if (ok) {
      __state.value = payload === undefined ? null : payload;
      __state.error = null;
      __state.code = null;
    } else {
      __state.value = null;
      __state.error = String(payload || 'JS plugin error');
      __state.code = code ? String(code) : 'plugin';
    }
  };

  g.__wgPollDone = function () {
    return JSON.stringify(__state);
  };
})(globalThis);
''';

/// Wraps a `js-0.1` plugin source supporting both `export default createPlugin(host)`
/// and `function sourcePlugin(request)` entrypoints.
String buildJsPluginInvocationScript(
  String source,
  String method,
  Map<String, dynamic> request,
) {
  final rewritten = source.replaceFirst(
    RegExp(r'\bexport\s+default\s+'),
    'return ',
  );
  final reqJson = jsonEncode(request);
  final methodJson = jsonEncode(method);
  return '''
(function () {
  var __req = $reqJson;
  var __method = $methodJson;
  try {
    var __factory = (function () {
      $rewritten
      if (typeof sourcePlugin === 'function') {
        return function () {
          return {
            __wgInvoke: function (r) { return sourcePlugin(r); }
          };
        };
      }
      return null;
    })();
    var __plugin = typeof __factory === 'function' ? __factory(globalThis.host) : __factory;
    var __fn = null;
    if (__plugin && typeof __plugin[__method] === 'function') {
      __fn = __plugin[__method];
    } else if (__plugin && typeof __plugin.__wgInvoke === 'function') {
      __fn = __plugin.__wgInvoke;
    } else if (typeof globalThis.sourcePlugin === 'function') {
      __fn = globalThis.sourcePlugin;
    }
    if (!__fn) {
      globalThis.__wgFinish(false, 'Plugin method not found: ' + __method, 'unsupported');
      return 'done';
    }
    Promise.resolve(__fn.call(__plugin, __req)).then(
      function (res) { globalThis.__wgFinish(true, res, null); },
      function (err) {
        var msg = (err && err.message) ? err.message : String(err);
        var code = (err && err.code) ? err.code : 'plugin';
        globalThis.__wgFinish(false, msg, code);
      }
    );
    return 'started';
  } catch (err) {
    var msg = (err && err.message) ? err.message : String(err);
    var code = (err && err.code) ? err.code : 'plugin';
    globalThis.__wgFinish(false, msg, code);
    return 'done';
  }
})();
''';
}

/// Processes concurrent host calls returned by a `js-0.1` worker batch,
/// matching `d4rt`'s HTTP 4xx termination guard when `allowHttpErrors != true`.
Future<List<Map<String, dynamic>>> executeJsHostBatch(
  List<dynamic> calls,
  PluginHostCall host,
) async {
  return Future.wait(
    calls.map((raw) async {
      final call = raw as Map;
      final id = call['id'];
      final op = '${call['operation'] ?? ''}';
      final argsRaw = call['arguments'];
      final args = argsRaw is Map
          ? Map<String, dynamic>.from(argsRaw)
          : <String, dynamic>{};
      try {
        final value = await host(op, args);
        if (op == 'http' &&
            value is Map &&
            value['status'] is int &&
            value['status'] >= 400 &&
            args['allowHttpErrors'] != true) {
          final status = value['status'] as int;
          final code = status == 401
              ? 'auth'
              : status == 403
              ? 'permission'
              : status == 429
              ? 'rate_limit'
              : 'network';
          final message = status == 401
              ? '账号认证已过期，请重新登录'
              : status == 403
              ? '账号没有此操作权限'
              : status == 429
              ? '请求过于频繁，请稍后重试'
              : '来源请求失败（$status）';
          return <String, dynamic>{
            'id': id,
            'ok': false,
            'error': message,
            'code': code,
          };
        }
        return <String, dynamic>{'id': id, 'ok': true, 'value': value};
      } on PluginExecutionException catch (error) {
        return <String, dynamic>{
          'id': id,
          'ok': false,
          'error': error.message,
          'code': error.code,
        };
      } catch (_) {
        return <String, dynamic>{
          'id': id,
          'ok': false,
          'error': '来源请求失败，请检查网络与登录状态',
          'code': 'network',
        };
      }
    }),
  );
}

@pragma('vm:entry-point')
Future<void> _jsPluginWorker(Map<String, dynamic> args) async {
  final parent = args['port'] as SendPort;
  final responses = ReceivePort();
  Completer<String>? pendingReply;
  responses.listen((dynamic message) {
    if (message is Map && message['type'] == 'hostReply') {
      final c = pendingReply;
      pendingReply = null;
      c?.complete(message['replies'] as String);
    } else if (message is Map && message['type'] == 'cancel') {
      final c = pendingReply;
      pendingReply = null;
      c?.completeError(
        const PluginExecutionException('插件请求已取消', code: 'cancelled'),
      );
    }
  });
  parent.send({'type': 'ready', 'port': responses.sendPort});

  final ffi.DynamicLibrary lib;
  try {
    lib = Platform.isAndroid
        ? ffi.DynamicLibrary.open('libwowgallery_js.so')
        : ffi.DynamicLibrary.process();
  } catch (_) {
    parent.send({
      'type': 'error',
      'error': '当前平台未加载原生 JS 沙箱库（libwowgallery_js / JavaScriptCore）',
      'code': 'unsupported_runtime',
    });
    responses.close();
    return;
  }

  final alloc = lib.lookupFunction<_AllocNative, _AllocDart>('wg_js_alloc');
  final free = lib.lookupFunction<_FreeNative, _FreeDart>('wg_js_free_str');
  final create = lib.lookupFunction<_CreateNative, _CreateDart>('wg_js_create');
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

  String readC(ffi.Pointer<ffi.Uint8> ptr) {
    if (ptr == ffi.nullptr) return '';
    final bytes = <int>[];
    var i = 0;
    while (ptr[i] != 0) {
      bytes.add(ptr[i]);
      i++;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  ffi.Pointer<ffi.Uint8> allocC(String text) {
    final encoded = utf8.encode(text);
    final ptr = alloc(encoded.length + 1);
    for (var i = 0; i < encoded.length; i++) {
      ptr[i] = encoded[i];
    }
    ptr[encoded.length] = 0;
    return ptr;
  }

  final ctx = create(
    args['memoryLimitBytes'] as int,
    args['deadlineMs'] as int,
    ffi.nullptr,
    ffi.nullptr,
  );
  if (ctx == ffi.nullptr) {
    parent.send({
      'type': 'error',
      'error': '无法创建原生 QuickJS 沙箱上下文',
      'code': 'plugin_sandbox_error',
    });
    responses.close();
    return;
  }

  final statsPtr = alloc(ffi.sizeOf<_WgJsStats>()).cast<_WgJsStats>();
  String evalOrThrow(String code, String file) {
    final bytesLen = utf8.encode(code).length;
    final srcPtr = allocC(code);
    final filePtr = allocC(file);
    try {
      final resPtr = evalExpr(ctx, srcPtr, bytesLen, filePtr);
      getStats(ctx, statsPtr);
      if (resPtr == ffi.nullptr) {
        final msg = readC(lastErr(ctx));
        final codeName = statsPtr.ref.timedOut != 0
            ? 'timeout'
            : 'plugin_sandbox_error';
        throw PluginExecutionException(
          msg.isEmpty ? 'QuickJS 执行失败' : msg,
          code: codeName,
        );
      }
      try {
        return readC(resPtr);
      } finally {
        free(resPtr);
      }
    } finally {
      free(srcPtr);
      free(filePtr);
    }
  }

  try {
    evalOrThrow(kJsHostBootstrapSource, 'bootstrap.js');
    evalOrThrow(args['wrapped'] as String, 'plugin.js');

    for (var round = 0; round < 512; round++) {
      final doneRaw = evalOrThrow('globalThis.__wgPollDone()', 'poll.js');
      final done = jsonDecode(doneRaw) as Map;
      if (done['done'] == true) {
        if (done['ok'] == true) {
          parent.send({'type': 'result', 'value': jsonEncode(done['value'])});
        } else {
          parent.send({
            'type': 'error',
            'error': '${done['error'] ?? 'JS plugin error'}',
            'code': '${done['code'] ?? 'plugin'}',
          });
        }
        return;
      }

      final pendingRaw = evalOrThrow(
        'globalThis.__wgDrainPending()',
        'drain.js',
      );
      final pending = jsonDecode(pendingRaw) as List;
      if (pending.isEmpty) {
        parent.send({
          'type': 'error',
          'error': 'JS 插件存在未决异步任务但无待处理宿主调用',
          'code': 'plugin_sandbox_error',
        });
        return;
      }

      final replyCompleter = Completer<String>();
      pendingReply = replyCompleter;
      parent.send({'type': 'hostBatch', 'calls': pendingRaw});
      final repliesJson = await replyCompleter.future;
      evalOrThrow(
        'globalThis.__wgResolveBatch(${jsonEncode(repliesJson)})',
        'reply.js',
      );
    }
    parent.send({
      'type': 'error',
      'error': 'JS 插件宿主调用轮次超出限制',
      'code': 'plugin_sandbox_error',
    });
  } on PluginExecutionException catch (error) {
    parent.send({'type': 'error', 'error': error.message, 'code': error.code});
  } catch (error) {
    parent.send({
      'type': 'error',
      'error': 'JS 插件执行失败：${error.runtimeType}',
      'code': 'plugin_sandbox_error',
    });
  } finally {
    free(statsPtr.cast<ffi.Uint8>());
    destroy(ctx);
    responses.close();
  }
}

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
    final wrapped = buildJsPluginInvocationScript(source, method, request);
    final totalWatch = MangaPerformanceTrace.enabled
        ? (Stopwatch()..start())
        : null;
    var hostRpcCount = 0;

    final messages = ReceivePort();
    final workerExit = ReceivePort();
    final exited = Completer<void>();
    final exitSub = workerExit.listen((_) {
      if (!exited.isCompleted) exited.complete();
    });
    final completion = Completer<Object?>();
    Isolate? worker;
    SendPort? replies;
    var finished = false;

    final sub = messages.listen((dynamic message) {
      if (finished || message is! Map) return;
      final type = message['type'];
      if (type == 'ready') {
        replies = message['port'] as SendPort;
      } else if (type == 'hostBatch') {
        final calls = jsonDecode(message['calls'] as String) as List;
        hostRpcCount += calls.length;
        executeJsHostBatch(calls, host)
            .then((batchReplies) {
              if (!finished) {
                replies?.send({
                  'type': 'hostReply',
                  'replies': jsonEncode(batchReplies),
                });
              }
            })
            .catchError((Object error) {
              if (!finished && !completion.isCompleted) {
                completion.completeError(
                  error is PluginExecutionException
                      ? error
                      : const PluginExecutionException(
                          'JS 宿主调用失败',
                          code: 'network',
                        ),
                );
              }
            });
      } else if (type == 'result') {
        if (!completion.isCompleted) {
          completion.complete(jsonDecode(message['value'] as String));
        }
      } else if (type == 'error') {
        if (!completion.isCompleted) {
          completion.completeError(
            PluginExecutionException(
              '${message['error'] ?? 'QuickJS 执行失败'}',
              code: '${message['code'] ?? 'plugin_sandbox_error'}',
            ),
          );
        }
      }
    });

    Timer? deadlineTimer;
    try {
      worker = await Isolate.spawn(_jsPluginWorker, {
        'port': messages.sendPort,
        'wrapped': wrapped,
        'memoryLimitBytes': memoryLimitBytes,
        'deadlineMs': deadline.inMilliseconds,
      }, onExit: workerExit.sendPort);
      deadlineTimer = Timer(deadline, () {
        if (!completion.isCompleted) {
          completion.completeError(
            const PluginExecutionException(
              'JS 插件执行超时，已强制中断沙箱',
              code: 'timeout',
            ),
          );
        }
      });
      final pending = cancellation == null
          ? completion.future
          : cancellation.wait(completion.future);
      return await pending;
    } finally {
      deadlineTimer?.cancel();
      finished = true;
      if (totalWatch != null) {
        MangaPerformanceTrace.record(
          'plugin_exec',
          runtime: 'js-0.1',
          count: hostRpcCount,
          extraMs: totalWatch.elapsedMilliseconds,
        );
      }
      if (worker != null) {
        replies?.send({'type': 'cancel'});
        await Zone.root.run(
          () => exited.future.timeout(
            const Duration(milliseconds: 150),
            onTimeout: () {},
          ),
        );
        if (!exited.isCompleted) {
          worker.kill(priority: Isolate.immediate);
          await Zone.root.run(
            () => exited.future.timeout(
              const Duration(seconds: 2),
              onTimeout: () {},
            ),
          );
        }
      }
      await sub.cancel();
      messages.close();
      await exitSub.cancel();
      workerExit.close();
    }
  }

  @override
  Future<void> dispose() async {}
}

/// Isolated `js-0.1` plugin execution engine with strict memory limit,
/// wall-clock timeout, cancellation propagation, and fault containment.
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
