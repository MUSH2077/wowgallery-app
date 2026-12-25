import '../plugin_runtime.dart';

/// Supported plugin execution engines in the dual-track runtime (T-04).
enum PluginRuntimeKind {
  d4rt('d4rt'),
  js01('js-0.1');

  const PluginRuntimeKind(this.wireName);
  final String wireName;

  static PluginRuntimeKind parse(String? raw) {
    return switch (raw) {
      null || '' || 'd4rt' => PluginRuntimeKind.d4rt,
      'js-0.1' => PluginRuntimeKind.js01,
      _ => throw PluginExecutionException(
        '不支持的插件运行时：$raw',
        code: 'unsupported_runtime',
      ),
    };
  }
}

/// Unified execution contract shared by legacy d4rt and next-gen js-0.1 runtimes.
abstract interface class PluginExecutionEngine {
  PluginRuntimeKind get kind;

  Future<Object?> execute({
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    void Function()? onCancel,
    PluginCancellation? cancellation,
  });

  Future<void> dispose();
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
