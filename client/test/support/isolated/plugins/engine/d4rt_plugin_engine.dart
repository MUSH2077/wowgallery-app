import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/engine/plugin_execution_engine.dart';

/// Backward-compatible adapter wrapping the existing isolate-isolated d4rt runtime.
class D4rtPluginEngine implements PluginExecutionEngine {
  D4rtPluginEngine({PluginRuntime? runtime})
    : _runtime = runtime ?? const PluginRuntime();

  final PluginRuntime _runtime;

  @override
  PluginRuntimeKind get kind => PluginRuntimeKind.d4rt;

  @override
  Future<Object?> execute({
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    void Function()? onCancel,
    PluginCancellation? cancellation,
  }) {
    return _runtime.execute(
      source: source,
      request: request,
      host: host,
      onCancel: onCancel,
      cancellation: cancellation,
    );
  }

  @override
  Future<void> dispose() async {}
}

/// Dispatches plugin calls to the engine declared in `manifest.runtime`.
class PluginRuntimeDispatcher {
  PluginRuntimeDispatcher({
    required PluginExecutionEngine d4rtEngine,
    PluginExecutionEngine? jsEngine,
  }) : _engines = {
         PluginRuntimeKind.d4rt: d4rtEngine,
         if (jsEngine != null) PluginRuntimeKind.js01: jsEngine,
       };

  final Map<PluginRuntimeKind, PluginExecutionEngine> _engines;

  bool supports(PluginRuntimeKind kind) => _engines.containsKey(kind);

  PluginExecutionEngine engineFor(String? runtimeWireName) {
    final kind = PluginRuntimeKind.parse(runtimeWireName);
    final engine = _engines[kind];
    if (engine == null) {
      throw PluginExecutionException(
        '当前宿主未启用 ${kind.wireName} 插件运行时',
        code: 'unsupported_runtime',
      );
    }
    return engine;
  }

  Future<Object?> execute({
    required String? runtime,
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    void Function()? onCancel,
    PluginCancellation? cancellation,
  }) {
    return engineFor(runtime).execute(
      source: source,
      request: request,
      host: host,
      onCancel: onCancel,
      cancellation: cancellation,
    );
  }

  Future<void> dispose() async {
    for (final engine in _engines.values) {
      await engine.dispose();
    }
  }
}
