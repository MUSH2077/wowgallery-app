import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:d4rt/d4rt.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'engine/js_plugin_engine.dart';
import 'engine/plugin_execution_engine.dart';

typedef PluginHostCall =
    Future<Object?> Function(String operation, Map<String, dynamic> arguments);

enum PluginCancellationReason {
  unspecified,
  selectionChanged,
  accountChanged,
  offscreen,
  background,
  disposed,
  timeout,
}

class PluginCancellation {
  final _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;
  PluginCancellationReason? _reason;
  PluginCancellationReason? get reason => _reason;
  Future<void> get whenCancelled => _cancelled.future;
  void check() {
    if (isCancelled) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
  }

  /// Cancel this subscriber's wait without cancelling shared account renewal.
  Future<T> wait<T>(Future<T> work) async {
    check();
    return Future.any([
      work,
      whenCancelled.then<T>((_) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }),
    ]);
  }

  void cancel({
    PluginCancellationReason reason = PluginCancellationReason.unspecified,
  }) {
    if (!_cancelled.isCompleted) {
      _reason = reason;
      _cancelled.complete();
    }
  }
}

class PluginExecutionException implements Exception {
  const PluginExecutionException(
    this.message, {
    this.code = 'plugin',
    this.messageKey,
    this.messageArgs = const {},
    this.localization,
    this.pluginId,
  });
  final String message;
  final String code;
  final String? messageKey, pluginId;
  final Map<String, dynamic> messageArgs;
  final PluginLocalization? localization;
  PluginExecutionException withLocalization(
    PluginLocalization catalog,
    String id,
  ) {
    final reference = messageKey == null
        ? catalog.identify(message.replaceFirst('FormatException: ', ''))
        : null;
    if (messageKey == null && reference == null) return this;
    return PluginExecutionException(
      message,
      code: code,
      messageKey: messageKey ?? reference?.key,
      messageArgs: messageKey == null
          ? reference?.args ?? messageArgs
          : messageArgs,
      localization: catalog,
      pluginId: id,
    );
  }

  @override
  String toString() => message;
}

/// The host owns I/O and state; each interpreted request has a fresh worker.
class PluginRuntime {
  // Keep only one small, source-only parse. Mutable execution environments and
  // host callbacks are created in a fresh isolate for every request.
  static const _syntaxSourceLimit = 192 * 1024;
  static PrecompiledScript? _previousSyntax;
  static String? _measuredSource;
  static int _measuredBytes = 0;

  const PluginRuntime({
    Duration? deadline,
    this.maxSteps = 1000000,
    this.diagnostics = false,
    this.jsEngine,
  }) : deadline = deadline ?? const Duration(seconds: 30),
       _usesDefaultDeadline = deadline == null;
  final Duration deadline;
  final bool _usesDefaultDeadline;
  final int maxSteps;

  /// Optional custom [JsPluginEngine] for `js-0.1` packages (defaults to
  /// native QuickJS/JSC FFI transport).
  final JsPluginEngine? jsEngine;

  /// Enable only in tests with synthetic credentials; production errors omit payloads.
  final bool diagnostics;

  Future<Object?> execute({
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    String runtime = 'd4rt',
    void Function()? onCancel,
    PluginCancellation? cancellation,
  }) async {
    final kind = PluginRuntimeKind.parse(runtime);
    if (kind == PluginRuntimeKind.js01) {
      final engine = jsEngine ?? JsPluginEngine(deadline: deadline);
      return engine.execute(
        source: source,
        request: request,
        host: host,
        onCancel: onCancel,
        cancellation: cancellation,
      );
    }
    // A reviewed image search can include a bounded public preflight followed
    // by a signed queued-response upload of at most 90 seconds. The bounded
    // worker margin must not terminate that owned request prematurely.
    // An active host-created comment grant may prepare and upload several
    // images before the script submits one comment. Wire arguments alone
    // cannot select this worker budget.
    final operationDeadline =
        _usesDefaultDeadline &&
            (request['operation'] == 'imageSearch' ||
                request['_hostScopedCommentUpload'] == true)
        ? const Duration(seconds: 105)
        : deadline;
    // Packaged source is immutable. Keep only the last accepted source,
    // never a request, credentials, or a rejected oversized string.
    final sourceBytes = identical(source, _measuredSource)
        ? _measuredBytes
        : utf8.encode(source).length;
    if (sourceBytes > 2 * 1024 * 1024) {
      throw const PluginExecutionException('插件代码超过大小限制');
    }
    _measuredSource = source;
    _measuredBytes = sourceBytes;
    final cacheSyntax = sourceBytes <= _syntaxSourceLimit;
    final previousSyntax = _previousSyntax;
    final syntax = cacheSyntax && previousSyntax?.source == source
        ? previousSyntax
        : null;
    final messages = ReceivePort();
    final workerExit = ReceivePort();
    final exited = Completer<void>();
    final exitSubscription = workerExit.listen((_) {
      if (!exited.isCompleted) exited.complete();
    });
    final completion = Completer<Object?>();
    Isolate? worker;
    SendPort? replies;
    var finished = false;
    final traces = <String>[];
    final subscription = messages.listen((dynamic message) {
      if (finished || message is! Map) {
        return;
      }
      if (message['type'] == 'syntax' && cacheSyntax) {
        final parsed = message['script'];
        if (parsed is PrecompiledScript &&
            parsed.source == source &&
            parsed.uri == null &&
            parsed.basePath == null) {
          _previousSyntax = parsed;
        }
      } else if (message['type'] == 'trace') {
        if (traces.length < 100) {
          traces.add('${message['value']}');
        }
      } else if (message['type'] == 'ready') {
        replies = message['port'] as SendPort;
      } else if (message['type'] == 'host') {
        if (diagnostics) {
          traces.add('host:${message['operation']}');
        }
        final id = message['id'];
        late final Map<String, dynamic> arguments;
        Future<Object?>.sync(() {
              arguments = Map<String, dynamic>.from(
                jsonDecode(message['arguments'] as String) as Map,
              );
              return host(message['operation'] as String, arguments);
            })
            .then<void>((value) {
              if (!finished) {
                // d4rt 0.2.4 may re-enter a catch that rethrows an interpreted
                // exception; terminate network failures in the native parent.
                if (message['operation'] == 'http' &&
                    value is Map &&
                    value['status'] is int &&
                    value['status'] >= 400 &&
                    arguments['allowHttpErrors'] != true) {
                  final status = value['status'] as int;
                  if (!completion.isCompleted) {
                    completion.completeError(
                      PluginExecutionException(
                        status == 401
                            ? '账号认证已过期，请重新登录'
                            : status == 403
                            ? '账号没有此操作权限'
                            : status == 429
                            ? '请求过于频繁，请稍后重试'
                            : '来源请求失败（$status）',
                        code: status == 401
                            ? 'auth'
                            : status == 403
                            ? 'permission'
                            : status == 429
                            ? 'rate_limit'
                            : 'network',
                      ),
                    );
                  }
                  return;
                }
                replies?.send({'id': id, 'value': _encodeJson(value)});
              }
            })
            .catchError((Object error, StackTrace stack) {
              if (!finished) {
                if (!completion.isCompleted) {
                  completion.completeError(
                    error is PluginExecutionException
                        ? error
                        : const PluginExecutionException(
                            '来源请求失败，请检查网络与登录状态',
                            code: 'network',
                          ),
                  );
                }
              }
            });
      } else if (message['type'] == 'result') {
        if (!completion.isCompleted) {
          completion.complete(jsonDecode(message['value'] as String));
        }
      } else if (message['type'] == 'error') {
        if (!completion.isCompleted) {
          completion.completeError(
            PluginExecutionException(
              message['error'] as String,
              code: message['code'] as String? ?? 'plugin',
            ),
          );
        }
      }
    });
    try {
      worker = await Isolate.spawn(_pluginWorker, {
        'port': messages.sendPort,
        'source': source,
        'cacheSyntax': cacheSyntax,
        if (syntax != null) 'syntax': syntax,
        'request': _encodeJson(request),
        'deadlineMs': operationDeadline.inMilliseconds,
        'maxSteps': maxSteps,
        'diagnostics': diagnostics,
      }, onExit: workerExit.sendPort);
      cancellation?._cancelled.future.then((_) {
        if (!finished && !completion.isCompleted) {
          completion.completeError(
            const PluginExecutionException('插件请求已取消', code: 'cancelled'),
          );
        }
      });
      return await completion.future.timeout(
        operationDeadline,
        onTimeout: () {
          throw PluginExecutionException(
            diagnostics ? '插件请求超时：$traces' : '插件请求超时',
            code: 'timeout',
          );
        },
      );
    } finally {
      finished = true;
      try {
        onCancel?.call();
      } finally {
        worker?.kill(priority: Isolate.immediate);
        if (worker != null) {
          // kill requests shutdown; wait for the VM to confirm worker exit.
          // VM exit is a wall-clock event, independent of the UI scheduler.
          await Zone.root.run(
            () => exited.future.timeout(
              const Duration(seconds: 2),
              onTimeout: () {},
            ),
          );
        }
        await subscription.cancel();
        messages.close();
        await exitSubscription.cancel();
        workerExit.close();
      }
    }
  }
}

// A validated JSON string crosses isolates without another object-graph copy.
// Decode only on the receiving side; source scripts still see ordinary JSON.
String _encodeJson(Object? value) {
  final encoded = jsonEncode(value);
  if (encoded.length > 8 * 1024 * 1024) {
    throw const PluginExecutionException('插件响应超过大小限制');
  }
  return encoded;
}

@pragma('vm:entry-point')
Future<void> _pluginWorker(Map<String, dynamic> args) async {
  final parent = args['port'] as SendPort;
  final responses = ReceivePort();
  final pending = <int, Completer<Object?>>{};
  var sequence = 0;
  responses.listen((dynamic message) {
    if (message is! Map) {
      return;
    }
    final completer = pending.remove(message['id']);
    if (completer == null) {
      return;
    }
    if (message.containsKey('error')) {
      completer.completeError(
        PluginExecutionException(
          message['error'] as String,
          code: message['code'] as String? ?? 'network',
        ),
      );
    } else {
      completer.complete(jsonDecode(message['value'] as String));
    }
  });
  parent.send({'type': 'ready', 'port': responses.sendPort});
  final interpreter = D4rt(
    onPrint: (value) {
      if (args['diagnostics'] == true) {
        parent.send({'type': 'trace', 'value': value});
      }
    },
  );
  interpreter.registertopLevelFunction('hostCall', (
    visitor,
    positional,
    named,
    typeArguments,
  ) {
    final id = ++sequence;
    final completion = Completer<Object?>();
    pending[id] = completion;
    try {
      parent.send({
        'type': 'host',
        'id': id,
        'operation': positional[0] as String,
        'arguments': _encodeJson(positional[1]),
      });
    } catch (error) {
      pending.remove(id);
      parent.send({
        'type': 'error',
        'error': args['diagnostics'] == true ? '$error' : '插件宿主参数无法序列化',
        'code': 'plugin',
      });
    }
    return completion.future;
  });
  try {
    final Object? value;
    if (args['cacheSyntax'] == true) {
      final parsing = Stopwatch()..start();
      final cached = args['syntax'];
      final PrecompiledScript script;
      if (cached is PrecompiledScript &&
          cached.source == args['source'] &&
          cached.uri == null &&
          cached.basePath == null) {
        script = cached;
      } else {
        script = interpreter.compile(source: args['source'] as String);
        // Send before evaluation. Isolate messaging copies the AST, so later
        // script execution cannot mutate the parent's syntax or another call.
        try {
          parent.send({'type': 'syntax', 'script': script});
        } on ArgumentError {
          if (args['diagnostics'] == true) {
            parent.send({
              'type': 'trace',
              'value': 'Syntax transfer unavailable',
            });
          }
        } on UnsupportedError {
          if (args['diagnostics'] == true) {
            parent.send({
              'type': 'trace',
              'value': 'Syntax transfer unavailable',
            });
          }
        }
      }
      final remaining =
          Duration(milliseconds: args['deadlineMs'] as int) - parsing.elapsed;
      if (remaining <= Duration.zero) {
        throw const PluginExecutionException('插件请求超时', code: 'timeout');
      }
      value = await interpreter.executeCompiled(
        script,
        name: 'sourcePlugin',
        positionalArgs: [jsonDecode(args['request'] as String)],
        maxSteps: args['maxSteps'] as int,
        timeout: remaining,
        allowFileSystemImports: false,
      );
    } else {
      value = await interpreter.execute(
        source: args['source'] as String,
        name: 'sourcePlugin',
        positionalArgs: [jsonDecode(args['request'] as String)],
        maxSteps: args['maxSteps'] as int,
        timeout: Duration(milliseconds: args['deadlineMs'] as int),
        allowFileSystemImports: false,
      );
    }
    parent.send({'type': 'result', 'value': _encodeJson(value)});
  } catch (error) {
    parent.send({
      'type': 'error',
      'error': error is PluginExecutionException
          ? error.message
          : args['diagnostics'] == true
          ? '$error'
          : '插件执行失败：${error.runtimeType}',
      'code': error is PluginExecutionException ? error.code : 'plugin',
    });
  } finally {
    responses.close();
  }
}
