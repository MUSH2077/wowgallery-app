import '../plugin_runtime.dart';
import 'plugin_execution_engine.dart';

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
