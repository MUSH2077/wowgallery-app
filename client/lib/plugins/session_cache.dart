import 'dart:convert';

import 'plugin_runtime.dart';

/// Bounded JSON preparation state, never persisted or used for content caching.
class SourceSessionCache {
  SourceSessionCache({
    Duration Function()? now,
    this.maxEntryBytes = 256 * 1024,
    this.maxInstanceBytes = 512 * 1024,
    this.maxBytes = 4 * 1024 * 1024,
  }) {
    final clock = Stopwatch()..start();
    _now = now ?? (() => clock.elapsed);
  }

  late final Duration Function() _now;
  final int maxEntryBytes, maxInstanceBytes, maxBytes;
  final _entries = <String, _SessionEntry>{};
  int _revision = 0;

  Map<String, dynamic> call(
    String instance,
    String scope,
    Map<String, dynamic> args,
  ) {
    _expire();
    final key = args['key'];
    if (key is! String || !RegExp(r'^[A-Za-z0-9_.:-]{1,200}$').hasMatch(key)) {
      throw const PluginExecutionException('会话缓存标识无效', code: 'query');
    }
    final address = jsonEncode([instance, scope, key]);
    int revision() => _entries[address]?.revision ?? -_revision - 1;
    switch (args['action']) {
      case 'get':
        final entry = _entries.remove(address);
        if (entry == null) return {'hit': false, 'revision': revision()};
        _entries[address] = entry;
        return {
          'hit': true,
          'revision': entry.revision,
          'value': jsonDecode(entry.json),
        };
      case 'put':
      case 'remove':
        if (args['expectedRevision'] is! int ||
            args['expectedRevision'] != revision()) {
          return {'stored': false, 'revision': revision()};
        }
        if (args['action'] == 'remove') {
          _entries.remove(address);
          _revision++;
          return {'stored': true, 'revision': revision()};
        }
        final ttl = args['ttlSeconds'];
        if (ttl is! int || ttl < 1 || ttl > 120 || !args.containsKey('value')) {
          throw const PluginExecutionException('会话缓存有效期或数据无效', code: 'query');
        }
        final json = jsonEncode(args['value']);
        final payload = utf8.encode(json).length;
        // Include keys and fixed entry bookkeeping in the storage budget.
        final size = payload + utf8.encode(address).length + 128;
        if (payload > maxEntryBytes ||
            size > maxInstanceBytes ||
            size > maxBytes) {
          return {'stored': false, 'revision': revision()};
        }
        final previous = _entries.remove(address);
        while (_instanceBytes(instance) + size > maxInstanceBytes) {
          _entries.remove(
            _entries.entries
                .firstWhere((e) => e.value.instance == instance)
                .key,
          );
        }
        while (_entries.values.fold<int>(0, (n, e) => n + e.bytes) + size >
            maxBytes) {
          _entries.remove(_entries.keys.first);
        }
        final deadline = _now() + Duration(seconds: ttl);
        _revision++;
        _entries[address] = _SessionEntry(
          instance,
          json,
          size,
          previous != null && previous.expires < deadline
              ? previous.expires
              : deadline,
          _revision,
        );
        return {'stored': true, 'revision': _revision};
      default:
        throw const PluginExecutionException('会话缓存操作无效', code: 'query');
    }
  }

  int _instanceBytes(String instance) => _entries.values
      .where((e) => e.instance == instance)
      .fold(0, (n, e) => n + e.bytes);

  void _expire() {
    final now = _now();
    final old = _entries.length;
    _entries.removeWhere((_, e) => e.expires <= now);
    if (old != _entries.length) _revision++;
  }

  void clearInstance(String instance) {
    _entries.removeWhere((_, e) => e.instance == instance);
    _revision++;
  }

  void clear() {
    _entries.clear();
    _revision++;
  }
}

class _SessionEntry {
  const _SessionEntry(
    this.instance,
    this.json,
    this.bytes,
    this.expires,
    this.revision,
  );
  final String instance, json;
  final int bytes;
  final Duration expires;
  final int revision;
}
