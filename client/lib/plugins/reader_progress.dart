import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../core/preferences.dart';

class ReaderPosition {
  const ReaderPosition(this.assetId, this.index, this.fraction);
  final String assetId;
  final int index;
  final double fraction;
  int resolve(List<Map<String, dynamic>> assets) {
    if (assets.isEmpty) return 0;
    final matching = assets.indexWhere((asset) => '${asset['id']}' == assetId);
    return matching >= 0 ? matching : index.clamp(0, assets.length - 1);
  }
}

/// Reading progress contains references and normalized positions, never media,
/// credentials or transport URLs. It is excluded from presentation backups.
class ReaderProgressStore {
  factory ReaderProgressStore(SharedPreferences storage) =>
      _instances[storage] ??= ReaderProgressStore._(storage);
  ReaderProgressStore._(this.storage);
  static final _instances = Expando<ReaderProgressStore>();
  static const key = 'wowgallery_reader_progress_v1';
  final SharedPreferences storage;
  Future<void> _writes = Future.value();
  int _globalEpoch = 0;
  final Map<String, int> _epochs = {};
  String epoch(String instance, String work) => jsonEncode([
    _globalEpoch,
    _epochs[instance] ?? 0,
    _epochs[jsonEncode([instance, work])] ?? 0,
  ]);
  Future<void> prune() => _serialize(() => _save(_items));
  // The withdrawn archive/directory readers shared the image key. Keep their
  // rows dormant without applying image retention or exposing them as progress.
  bool _retired(Map<String, dynamic> row) =>
      '${row['asset']}'.startsWith('archive:') ||
      '${row['work']}'.startsWith('directory:');
  List<Map<String, dynamic>> get _stored {
    try {
      return jsonMaps(jsonDecode(storage.getString(key) ?? '[]'));
    } on FormatException {
      return [];
    }
  }

  List<Map<String, dynamic>> get _items {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .millisecondsSinceEpoch;
    try {
      final values = _stored
          .where(
            (row) =>
                !_retired(row) &&
                row['instance'] is String &&
                row['account'] is String &&
                row['work'] is String &&
                row['asset'] is String &&
                row['index'] is int &&
                row['index'] >= 0 &&
                row['fraction'] is num &&
                (row['fraction'] as num).isFinite &&
                row['savedAt'] is int &&
                row['savedAt'] > cutoff,
          )
          .toList();
      values.sort(
        (a, b) => (b['savedAt'] as int).compareTo(a['savedAt'] as int),
      );
      return values.take(500).toList();
    } on FormatException {
      return [];
    }
  }

  int count([String? instance]) => _items
      .where((row) => instance == null || row['instance'] == instance)
      .length;
  Map<String, int> countsByInstance() {
    final result = <String, int>{};
    for (final row in _items) {
      result.update(row['instance'] as String, (n) => n + 1, ifAbsent: () => 1);
    }
    return Map.unmodifiable(result);
  }

  /// Local references only, filtered against current account identities.
  List<
    ({
      String instance,
      String work,
      int index,
      double fraction,
      DateTime savedAt,
    })
  >
  recent(Map<String, String> accounts) => List.unmodifiable([
    for (final row in _items)
      if (accounts[row['instance']] == row['account'])
        (
          instance: row['instance'] as String,
          work: row['work'] as String,
          index: row['index'] as int,
          fraction: (row['fraction'] as num).toDouble().clamp(0, 1),
          savedAt: DateTime.fromMillisecondsSinceEpoch(row['savedAt'] as int),
        ),
  ]);
  ReaderPosition? read(String instance, String account, String work) {
    final row = _items
        .where(
          (row) =>
              row['instance'] == instance &&
              row['account'] == account &&
              row['work'] == work,
        )
        .firstOrNull;
    return row == null
        ? null
        : ReaderPosition(
            row['asset'],
            row['index'],
            (row['fraction'] as num).toDouble().clamp(0, 1),
          );
  }

  Future<void> _serialize(Future<void> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> _save(List<Map<String, dynamic>> items) async {
    try {
      if (!await storage.setString(
        key,
        jsonEncode([...items, ..._stored.where(_retired)]),
      )) {
        throw StateError('浏览记录保存失败');
      }
    } catch (_) {
      await storage.reload();
      rethrow;
    }
  }

  Future<void> save(
    String instance,
    String account,
    String work,
    ReaderPosition position, {
    bool recordHistory = true,
    bool remember = true,
    String? expectedEpoch,
  }) => _serialize(() async {
    if (expectedEpoch != null && expectedEpoch != epoch(instance, work)) return;
    if (!recordHistory ||
        !remember ||
        isGlobalIncognitoEnabled(storage) ||
        position.index < 0 ||
        !position.fraction.isFinite) {
      return;
    }
    await _save(
      [
        {
          'instance': instance,
          'account': account,
          'work': work,
          'asset': position.assetId,
          'index': position.index,
          'fraction': position.fraction.clamp(0, 1),
          'savedAt': DateTime.now().millisecondsSinceEpoch,
        },
        ..._items.where(
          (row) =>
              !(row['instance'] == instance &&
                  row['account'] == account &&
                  row['work'] == work),
        ),
      ].take(500).toList(),
    );
  });
  Future<void> clear({String? instance, Set<String>? works}) =>
      _serialize(() async {
        await _save(
          _items
              .where(
                (row) =>
                    !((instance == null || row['instance'] == instance) &&
                        (works == null || works.contains(row['work']))),
              )
              .toList(),
        );
        if (instance == null) {
          _globalEpoch++;
        } else if (works == null) {
          _epochs[instance] = (_epochs[instance] ?? 0) + 1;
        } else {
          for (final work in works) {
            final key = jsonEncode([instance, work]);
            _epochs[key] = (_epochs[key] ?? 0) + 1;
          }
        }
      });
}
