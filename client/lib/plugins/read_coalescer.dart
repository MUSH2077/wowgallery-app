import 'dart:async';
import 'dart:convert';
import 'plugin_runtime.dart';

/// Shares only a running read. Completed results are never retained.
class SourceReadCoalescer {
  final _reads = <String, _SharedRead>{};

  Future<Map<String, dynamic>> run(
    String instance,
    String key,
    Future<Map<String, dynamic>> Function(PluginCancellation) load, {
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    final entry = _reads.putIfAbsent(key, () {
      final created = _SharedRead(instance);
      created.result = Future.sync(() => load(created.cancellation))
          .whenComplete(() {
            if (identical(_reads[key], created)) _reads.remove(key);
          });
      return created;
    });
    entry.subscribers++;
    try {
      final result = entry.cancellation.wait(entry.result);
      final value = await (cancellation?.wait(result) ?? result);
      return Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
    } finally {
      entry.subscribers--;
      if (entry.subscribers == 0) {
        if (identical(_reads[key], entry)) _reads.remove(key);
        entry.cancellation.cancel();
      }
    }
  }

  void clearInstance(String instance, {PluginCancellation? completingRead}) {
    for (final key in _reads.keys.toList()) {
      if (_reads[key]!.instance == instance) {
        final entry = _reads.remove(key)!;
        if (!identical(entry.cancellation, completingRead)) {
          entry.cancellation.cancel();
        }
      }
    }
  }

  void clear() {
    for (final entry in _reads.values) {
      entry.cancellation.cancel();
    }
    _reads.clear();
  }
}

class _SharedRead {
  _SharedRead(this.instance);
  final String instance;
  final cancellation = PluginCancellation();
  late final Future<Map<String, dynamic>> result;
  int subscribers = 0;
}
