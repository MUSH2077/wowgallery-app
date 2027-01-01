import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../plugins/work_cover.dart';
import 'host_database.dart';
import 'public_snapshot.dart';

String mixedFeedStreamKey(
  String instance,
  String creator,
  CreatorWorkStream stream,
) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          instance,
          creator,
          stream.id,
          stream.operation,
          stream.parameters,
        ]),
      ),
    )
    .toString();

class MixedFeedPolicy {
  MixedFeedPolicy(Map<String, dynamic> settings)
    : refreshMinutes = _value(
        settings['mixedFeedRefreshMinutes'],
        0,
        maxRefreshMinutes,
      ),
      cacheMiB = _value(settings['mixedFeedCacheMiB'], 16, maxCacheMiB);

  static const maxRefreshMinutes = 10080;
  static const maxCacheMiB = 1024;

  final int refreshMinutes, cacheMiB;
  Duration? get refreshInterval =>
      refreshMinutes == 0 ? null : Duration(minutes: refreshMinutes);
  int get cacheBytes => cacheMiB * 1024 * 1024;

  static int _value(Object? value, int fallback, int maximum) =>
      value is int ? value.clamp(0, maximum) : fallback;
}

class MixedFeedSnapshot {
  MixedFeedSnapshot(this.works, this.headAt);
  final List<Map<String, dynamic>> works;
  final DateTime? headAt;
}

/// Rebuildable metadata. A snapshot neither certifies a page boundary nor
/// carries remote cursors, resources or authority to request media.
class MixedFeedCache {
  MixedFeedCache(this.database);
  final HostDatabase database;
  int _generation = 0;

  int get generation => _generation;

  Future<MixedFeedSnapshot?> read(String key, String scope) async {
    final row = await database
        .customSelect(
          'SELECT head_at, works FROM mixed_feed_pages '
          'WHERE stream_key = ? AND authorization_scope = ?',
          variables: [Variable(key), Variable(scope)],
        )
        .getSingleOrNull();
    return row == null ? null : _decode(row);
  }

  /// Reads a bounded group in a single authorization scope. Missing and
  /// malformed rows are misses. The caller rechecks live access after I/O.
  Future<Map<String, MixedFeedSnapshot>> readBatch(
    Set<String> keys,
    String scope,
  ) async {
    if (keys.isEmpty) return const {};
    final slots = List.filled(keys.length, '?').join(',');
    final rows = await database
        .customSelect(
          'SELECT stream_key, head_at, works FROM mixed_feed_pages '
          'WHERE authorization_scope = ? AND stream_key IN ($slots)',
          variables: [Variable(scope), for (final key in keys) Variable(key)],
        )
        .get();
    final result = <String, MixedFeedSnapshot>{};
    for (final row in rows) {
      try {
        result[row.read<String>('stream_key')] = _decode(row);
      } on FormatException {
        // A damaged page must not discard other authors' cached pages.
        continue;
      }
    }
    return result;
  }

  MixedFeedSnapshot _decode(QueryRow row) {
    final head = row.read<int>('head_at');
    return MixedFeedSnapshot(
      jsonMaps(jsonDecode(row.read<String>('works'))),
      head == 0 ? null : DateTime.fromMillisecondsSinceEpoch(head),
    );
  }

  Future<void> write({
    required String key,
    required String instance,
    required String scope,
    required List<SourceWork> works,
    required bool head,
    required bool Function() current,
    required int Function() byteBudget,
  }) => database.transaction(() async {
    if (!current()) return;
    final budget = byteBudget();
    if (budget <= 0) return;
    final previous = await read(key, scope);
    if (!current()) return;
    final fresh = works.map((work) {
      // Rich descriptions and source extensions can embed resource URLs
      // inside strings. Fetch those fields again when opening the work.
      // A standalone jacket is not a page. Keep only its opaque ID and
      // dimensions, even though arbitrary plugin extensions are stripped.
      final snapshot = workSnapshot(work);
      final cover = work.declaredMangaCover;
      final coverId = jsonMap(snapshot['extensions'])['coverAssetId'];
      return {
          ...snapshot,
          'id': work.id,
          if (cover != null && coverId is String)
            'cover': {
              'id': coverId,
              for (final key in ['width', 'height'])
                if (cover[key] case final num value
                    when value.isFinite && value > 0)
                  key: value,
            },
        }
        ..remove('description')
        ..remove('descriptionHtml')
        ..remove('extensions')
        ..remove('pageUrl');
    });
    final candidates = head
        ? [...fresh, ...?previous?.works]
        : [...?previous?.works, ...fresh];
    final seen = <String>{}, rows = <String>[];
    var bytes = 2;
    for (final work in candidates) {
      final id = work['id'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;
      final encoded = jsonEncode(work);
      final size = utf8.encode(encoded).length + (rows.isEmpty ? 0 : 1);
      if (bytes + size > budget) break;
      bytes += size;
      rows.add(encoded);
    }
    if (rows.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await database.customStatement(
      '''
      INSERT OR REPLACE INTO mixed_feed_pages
        (stream_key, instance_id, authorization_scope, head_at, updated_at, bytes, works)
        VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        key,
        instance,
        scope,
        head ? now : (previous?.headAt?.millisecondsSinceEpoch ?? 0),
        now,
        bytes,
        '[${rows.join(',')}]',
      ],
    );
    await _trim(byteBudget());
  });

  Future<void> trim(int budget) => database.transaction(() => _trim(budget));

  Future<void> _trim(int budget) => database.customStatement(
    '''
    DELETE FROM mixed_feed_pages WHERE stream_key IN (
      SELECT stream_key FROM (
        SELECT stream_key,
          SUM(bytes) OVER (ORDER BY updated_at DESC, stream_key) AS running_bytes
        FROM mixed_feed_pages
      ) WHERE running_bytes > ?
    )
    ''',
    [budget],
  );

  Future<int> usage() async =>
      (await database
              .customSelect(
                'SELECT COALESCE(SUM(bytes), 0) AS size FROM mixed_feed_pages',
              )
              .getSingle())
          .read<int>('size');

  Future<void> clear({String? instance}) {
    _generation++;
    if (instance == null) {
      return database.customStatement('DELETE FROM mixed_feed_pages');
    }
    return database.customStatement(
      'DELETE FROM mixed_feed_pages WHERE instance_id = ?',
      [instance],
    );
  }
}
