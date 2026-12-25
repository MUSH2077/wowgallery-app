import 'dart:collection';
import 'dart:typed_data';

/// Default volatile per-plugin byte cache ceiling (16 MiB, strictly in-memory).
const int kDefaultPluginCacheMaxBytes = 16 * 1024 * 1024;

class _LruEntry {
  _LruEntry(this.bytes, this.expiresAtMs);
  final Uint8List bytes;
  final int? expiresAtMs;

  bool isExpired(int nowMs) => expiresAtMs != null && nowMs >= expiresAtMs!;
}

/// Pure in-memory volatile LRU byte cache for `host.cache` (T-06).
/// Never persists to disk; supports zero-copy slice reads, concat, and TTL.
class MemoryLruByteCache {
  MemoryLruByteCache({
    this.maxBytes = kDefaultPluginCacheMaxBytes,
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int maxBytes;
  final int Function() _nowMs;
  final LinkedHashMap<String, _LruEntry> _entries =
      LinkedHashMap<String, _LruEntry>();
  int _totalBytes = 0;

  int get totalBytes => _totalBytes;
  int get length => _entries.length;

  void _pruneExpired() {
    final now = _nowMs();
    final expired = <String>[];
    _entries.forEach((key, value) {
      if (value.isExpired(now)) expired.add(key);
    });
    for (final key in expired) {
      final removed = _entries.remove(key);
      if (removed != null) _totalBytes -= removed.bytes.length;
    }
  }

  int setBytes(String key, Uint8List data, {int? ttlMs}) {
    _pruneExpired();
    if (data.length > maxBytes) {
      throw RangeError(
        'Cache entry "$key" (${data.length} B) exceeds $maxBytes B ceiling',
      );
    }
    final existing = _entries.remove(key);
    if (existing != null) {
      _totalBytes -= existing.bytes.length;
    }
    while (_totalBytes + data.length > maxBytes && _entries.isNotEmpty) {
      final oldestKey = _entries.keys.first;
      final oldest = _entries.remove(oldestKey)!;
      _totalBytes -= oldest.bytes.length;
    }
    final copy = Uint8List.fromList(data);
    final expiresAt = ttlMs != null && ttlMs > 0 ? _nowMs() + ttlMs : null;
    _entries[key] = _LruEntry(copy, expiresAt);
    _totalBytes += copy.length;
    return copy.length;
  }

  Uint8List? getBytes(String key) {
    _pruneExpired();
    final entry = _entries.remove(key);
    if (entry == null) return null;
    // Re-insert at tail to mark as most recently used.
    _entries[key] = entry;
    return entry.bytes;
  }

  Uint8List? readSlice(String key, int offset, int? length) {
    final raw = getBytes(key);
    if (raw == null) return null;
    if (offset < 0 || offset > raw.length) {
      throw RangeError.range(offset, 0, raw.length, 'offset');
    }
    final end = length == null
        ? raw.length
        : (offset + length).clamp(offset, raw.length);
    return Uint8List.sublistView(raw, offset, end);
  }

  int concat(
    String destKey,
    List<Uint8List> chunks, {
    int? ttlMs,
  }) {
    final builder = BytesBuilder(copy: false);
    for (final c in chunks) {
      builder.add(c);
    }
    return setBytes(destKey, builder.takeBytes(), ttlMs: ttlMs);
  }

  bool has(String key) => getBytes(key) != null;

  int? size(String key) => getBytes(key)?.length;

  bool remove(String key) {
    final removed = _entries.remove(key);
    if (removed == null) return false;
    _totalBytes -= removed.bytes.length;
    return true;
  }

  List<String> keys() {
    _pruneExpired();
    return _entries.keys.toList(growable: false);
  }

  void clear() {
    _entries.clear();
    _totalBytes = 0;
  }
}
