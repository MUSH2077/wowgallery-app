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
