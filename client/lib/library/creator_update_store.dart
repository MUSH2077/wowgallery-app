import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'host_database.dart';
import 'public_snapshot.dart';

class UpdateTarget {
  const UpdateTarget({
    required this.instance,
    required this.scope,
    required this.creator,
    required this.binding,
    required this.stream,
    required this.kind,
  });
  final String instance, scope, creator, binding, stream, kind;
  String get owner => jsonEncode([creator, binding, instance]);
  String get rule => jsonEncode([owner, scope, stream]);
  String get key => jsonEncode([instance, scope, stream]);
}

class UpdateHead {
  UpdateHead(QueryRow row)
    : ids = List<String>.from(jsonDecode(row.read<String>('ids')) as List),
      version = row.read<int>('revision'),
      time = row.read<int>('newest'),
      checked = row.read<int>('checked'),
      gap = row.read<int>('gap') != 0;
  final List<String> ids;
  final int version, time, checked;
  final bool gap;
}

class CreatorMessage {
  CreatorMessage(QueryRow row)
    : sequence = row.read<int>('seq'),
      creator = row.read<String>('creator'),
      scope = row.read<String>('scope'),
      kind = row.read<String>('kind'),
      batch = row.read<int>('batch'),
      unread = row.read<int>('unread') != 0,
      special = row.read<int>('special') != 0,
      work = SourceWork.fromJson(
        row.read<String>('instance'),
        jsonMap(jsonDecode(row.read<String>('payload'))),
      );
  final int sequence, batch;
  final String creator, scope, kind;
  final bool unread, special;
  final SourceWork work;
}

/// A single pinned row does not establish continuity. Use the same ordered
/// adjacent-pair rule as the mixed timeline, or one ID for a one-item head.
int creatorOverlap(List<String> ids, List<String> previous) {
  if (previous.isEmpty) return ids.length;
  if (previous.length == 1) return ids.indexOf(previous.first);
  final pairs = {
    for (var i = 1; i < previous.length; i++) (previous[i - 1], previous[i]),
  };
  for (var i = 1; i < ids.length; i++) {
    if (pairs.contains((ids[i - 1], ids[i]))) return i - 1;
  }
  return -1;
}

class _Superseded implements Exception {}

// The inbox is not a library import or a reconstructible feed cache. Keep
// these additive tables outside the documents that participate in exports.
class CreatorUpdateStore {
  CreatorUpdateStore(this.db);
  final HostDatabase db;
  Future<void> initialize({bool worker = false}) async {
    if (worker) {
      if (await state('format') != '1') {
        throw StateError('Creator inbox is not initialized');
      }
      return;
    }
    await db.transaction(() async {
      for (final sql in [
        'CREATE TABLE IF NOT EXISTS creator_update_state (id TEXT PRIMARY KEY, value TEXT NOT NULL)',
        '''CREATE TABLE IF NOT EXISTS creator_update_rules (
        rule TEXT PRIMARY KEY, owner TEXT NOT NULL, instance TEXT NOT NULL, scope TEXT NOT NULL,
        enabled INTEGER NOT NULL, armed INTEGER NOT NULL DEFAULT 0)''',
        '''CREATE TABLE IF NOT EXISTS creator_update_heads (
        key TEXT PRIMARY KEY, instance TEXT NOT NULL, scope TEXT NOT NULL,
        ids TEXT NOT NULL, revision INTEGER NOT NULL, newest INTEGER NOT NULL,
        checked INTEGER NOT NULL, gap INTEGER NOT NULL)''',
        '''CREATE TABLE IF NOT EXISTS creator_update_works (
        seq INTEGER PRIMARY KEY AUTOINCREMENT, instance TEXT NOT NULL, scope TEXT NOT NULL,
        work TEXT NOT NULL, seen_at INTEGER NOT NULL, payload TEXT, batch INTEGER NOT NULL,
        kind TEXT NOT NULL, unread INTEGER NOT NULL, special INTEGER NOT NULL, pending INTEGER NOT NULL,
        UNIQUE(instance,scope,work))''',
        '''CREATE TABLE IF NOT EXISTS creator_update_owners (
        seq INTEGER NOT NULL REFERENCES creator_update_works(seq) ON DELETE CASCADE,
        rule TEXT NOT NULL, owner TEXT NOT NULL, creator TEXT NOT NULL,
        PRIMARY KEY(seq,rule))''',
        'CREATE INDEX IF NOT EXISTS creator_update_owner ON creator_update_owners(owner)',
        'CREATE TABLE IF NOT EXISTS creator_update_bindings (key TEXT NOT NULL,owner TEXT NOT NULL,PRIMARY KEY(key,owner))',
        'CREATE INDEX IF NOT EXISTS creator_update_binding ON creator_update_bindings(owner)',
        'CREATE INDEX IF NOT EXISTS creator_update_expiry ON creator_update_works(seen_at)',
        'CREATE INDEX IF NOT EXISTS creator_update_pending ON creator_update_works(pending,unread)',
        'CREATE INDEX IF NOT EXISTS creator_update_order ON creator_update_works(batch DESC,seq DESC) WHERE payload IS NOT NULL',
      ]) {
        await db.customStatement(sql);
      }
      await saveState('format', '1');
    });
  }

  Future<List<QueryRow>> _rows(String sql, [List<Object> values = const []]) =>
      db
          .customSelect(
            sql,
            variables: [
              for (final value in values)
                if (value is int)
                  Variable<int>(value)
                else
                  Variable<String>(value as String),
            ],
          )
          .get();

  Future<String?> state(String id) async => (await _rows(
    'SELECT value FROM creator_update_state WHERE id=?',
    [id],
  )).firstOrNull?.read<String>('value');
  Future<void> saveState(String id, String value) => db.customStatement(
    'INSERT OR REPLACE INTO creator_update_state VALUES (?,?)',
    [id, value],
  );

  Future<Map<String, bool>> rules() async => {
    for (final row in await _rows(
      'SELECT rule,enabled FROM creator_update_rules',
    ))
      row.read<String>('rule'): row.read<int>('enabled') == 1,
  };

  Future<Set<String>> gapKeys() async => {
    for (final row in await _rows(
      'SELECT key FROM creator_update_heads WHERE gap=1',
    ))
      row.read<String>('key'),
  };

  Future<void> disarm() => db.transaction(() async {
    await db.customStatement(
      'UPDATE creator_update_rules SET armed=0 WHERE armed<>0',
    );
    await db.customStatement(
      'UPDATE creator_update_works SET pending=0 WHERE pending<>0',
    );
  });

  Future<void> setRules(
    List<UpdateTarget> options,
    Set<String> enabled,
    bool Function() current,
  ) => db.transaction(() async {
    for (final item in options) {
      final on = enabled.contains(item.rule) ? 1 : 0;
      await db.customStatement(
        '''INSERT INTO creator_update_rules(rule,owner,instance,scope,enabled)
              VALUES(?,?,?,?,?) ON CONFLICT(rule) DO UPDATE SET
              armed=CASE WHEN enabled=excluded.enabled THEN armed ELSE 0 END,
              enabled=excluded.enabled''',
        [item.rule, item.owner, item.instance, item.scope, on],
      );
    }
    await _dropDisarmed();
    if (!current()) throw StateError('Creator selection changed');
  });

  Future<void> _dropDisarmed() => db.customStatement(
    '''UPDATE creator_update_works SET pending=0 WHERE pending<>0 AND NOT EXISTS
    (SELECT 1 FROM creator_update_owners o JOIN creator_update_rules r ON o.rule=r.rule
     WHERE o.seq=creator_update_works.seq AND r.enabled=1 AND r.armed=1)''',
  );

  Future<UpdateHead?> head(UpdateTarget item) async {
    final row = (await _rows('SELECT * FROM creator_update_heads WHERE key=?', [
      item.key,
    ])).firstOrNull;
    return row == null ? null : UpdateHead(row);
  }

  /// A missing head, or an incomplete scan, must never generate historical
  /// messages. Compare the version read before network I/O inside this transaction.
  Future<int> accept(
    List<UpdateTarget> targets,
    SourcePage page, {
    required int version,
    required int batch,
    required DateTime now,
    required bool background,
    required bool Function(SourceWork) visible,
    required bool Function() current,
    bool reset = false,
  }) async {
    if (targets.isEmpty ||
        !current() ||
        page.warning != null ||
        (page.works.isEmpty && page.cursor != null)) {
      return 0;
    }
    final target = targets.first;
    final items = <String, SourceWork>{};
    for (final work in page.works) {
      if (work.instanceId != target.instance ||
          work.id.isEmpty ||
          work.id == 'null') {
        return 0;
      }
      items.putIfAbsent(work.id, () => work);
    }
    final ids = items.keys.toList();
    final stamp = now.millisecondsSinceEpoch;
    try {
      return await db.transaction(() async {
        final old = await head(target);
        if ((old?.version ?? 0) != version || !current()) return 0;
        final at = creatorOverlap(ids, old?.ids ?? const []);
        if (old != null &&
            !reset &&
            (at < 0 || ids.isEmpty && old.ids.isNotEmpty)) {
          await db.customStatement(
            'UPDATE creator_update_heads SET gap=1 WHERE key=?',
            [target.key],
          );
          if (!current()) throw _Superseded();
          return 0;
        }
        final armed = <String>{};
        for (final t in targets) {
          if (t.key != target.key) throw ArgumentError('Mixed update streams');
          if ((await _rows(
            'SELECT rule FROM creator_update_rules WHERE rule=? AND enabled=1 AND armed=1',
            [t.rule],
          )).isNotEmpty) {
            armed.add(t.rule);
          }
        }
        var added = 0;
        var newest = reset ? 0 : old?.time ?? 0;
        for (var i = 0; i < ids.length; i++) {
          final work = items[ids[i]]!;
          final pinned =
              work.data['pinned'] == true || work.data['isPinned'] == true;
          final posted =
              target.kind == 'published' &&
                  work.data['timestampKind'] != 'unknown'
              ? DateTime.tryParse(
                  '${work.data['postedAt'] ?? work.data['publishedAt']}',
                )?.millisecondsSinceEpoch
              : null;
          final reliable =
              posted != null &&
              posted > 0 &&
              posted <= stamp + const Duration(days: 1).inMilliseconds;
          if (reliable && !pinned && posted > newest) newest = posted;
          final fresh =
              !reset &&
              old != null &&
              i < at &&
              !pinned &&
              !old.ids.contains(work.id) &&
              (!reliable || posted >= old.time) &&
              visible(work);
          final kind = reliable
              ? 'published'
              : target.kind == 'indexed'
              ? 'indexed'
              : 'unknown';
          final values = [target.instance, target.scope, work.id];
          final key = await db.customInsert(
            '''INSERT OR IGNORE INTO creator_update_works
            (instance,scope,work,seen_at,payload,batch,kind,unread,special,pending)
            VALUES(?,?,?,?,?,?,?,?,?,?)''',
            variables: [
              for (final value in values) Variable<String>(value),
              Variable<int>(stamp),
              Variable<String>(fresh ? jsonEncode(_snapshot(work)) : null),
              Variable<int>(batch),
              Variable<String>(kind),
              Variable<int>(fresh ? 1 : 0),
              Variable<int>(fresh && armed.isNotEmpty ? 1 : 0),
              Variable<int>(fresh && armed.isNotEmpty && background ? 1 : 0),
            ],
          );
          // SQLite last_insert_rowid also returns the previous ID on IGNORE.
          final data = (await _rows(
            'SELECT seq,changes() AS inserted FROM creator_update_works WHERE instance=? AND scope=? AND work=?',
            values,
          )).single;
          final inserted = data.read<int>('inserted') == 1;
          final seq = inserted ? key : data.read<int>('seq');
          if (fresh && inserted) added++;
          // A second result in this batch can supply the opted-in co-author.
          // Never re-arm an older work or a message already read.
          if (!inserted && fresh && armed.isNotEmpty) {
            await db.customStatement(
              'UPDATE creator_update_works SET special=1,pending=max(pending,?) WHERE seq=? AND batch=? AND unread=1 AND special=0',
              [background ? 1 : 0, seq, batch],
            );
          }
          for (final t in targets) {
            await db.customStatement(
              'INSERT OR IGNORE INTO creator_update_owners VALUES(?,?,?,?)',
              [seq, t.rule, t.owner, t.creator],
            );
          }
        }
        await db.customStatement(
          'INSERT OR REPLACE INTO creator_update_heads VALUES(?,?,?,?,?,?,?,0)',
          [
            target.key,
            target.instance,
            target.scope,
            jsonEncode(ids.take(64).toList()),
            version + 1,
            newest,
            stamp,
          ],
        );
        for (final t in targets) {
          await db.customStatement(
            'INSERT OR IGNORE INTO creator_update_bindings VALUES(?,?)',
            [t.key, t.owner],
          );
          await db.customStatement(
            'UPDATE creator_update_rules SET armed=1 WHERE rule=? AND enabled=1',
            [t.rule],
          );
        }
        if (!current()) throw _Superseded();
        return added;
      });
    } on _Superseded {
      return 0;
    }
  }

  Map<String, dynamic> _snapshot(SourceWork work) {
    final title = work.data['title'];
    return {
      'id': work.id,
      if (title is String &&
          title.length <= 512 &&
          !RegExp(
            r'https?://|cookie|bearer |token=',
            caseSensitive: false,
          ).hasMatch(title))
        'title': title,
      'creator': {'id': publicData(work.creator['id'])},
      for (final field in [
        'type',
        'rating',
        'isAiGenerated',
        'tags',
        'postedAt',
        'timestampKind',
      ])
        if (work.data[field] != null) field: publicData(work.data[field]),
      'assets': [
        for (final a in work.assets.take(1))
          {
            for (final field in ['id', 'type', 'mediaKind', 'width', 'height'])
              if (a[field] != null) field: publicData(a[field]),
          },
      ],
      'mediaComplete': false,
    };
  }

  Future<List<CreatorMessage>> messages({
    bool pendingOnly = false,
    int limit = 10000,
  }) async {
    final rows = await _rows(
      '''SELECT w.*,
      (SELECT o.creator FROM creator_update_owners o LEFT JOIN creator_update_rules r ON r.rule=o.rule
        WHERE o.seq=w.seq ORDER BY coalesce(r.enabled,0) DESC,o.creator LIMIT 1) AS creator
      FROM creator_update_works w WHERE payload IS NOT NULL
      ${pendingOnly ? 'AND pending=1 AND unread=1' : ''}
      ORDER BY batch DESC,seq DESC LIMIT ?''',
      [limit],
    );
    return rows
        .where((r) => r.data['creator'] != null)
        .map(CreatorMessage.new)
        .toList();
  }

  Future<List<CreatorMessage>> pending() => messages(pendingOnly: true);
  Future<void> delivered(int through) => db.customStatement(
    'UPDATE creator_update_works SET pending=0 WHERE seq<=? AND pending=1',
    [through],
  );

  Future<void> read({required int through, Iterable<int>? ids}) =>
      db.transaction(() async {
        if (ids == null) {
          await db.customStatement(
            'UPDATE creator_update_works SET unread=0,pending=0 WHERE seq<=?',
            [through],
          );
        } else {
          for (final id in ids.where((id) => id <= through)) {
            await db.customStatement(
              'UPDATE creator_update_works SET unread=0,pending=0 WHERE seq=?',
              [id],
            );
          }
        }
      });

  Future<void> pruneBindings(Set<String> owners) => db.transaction(() async {
    final rows = await _rows(
      'SELECT owner FROM creator_update_rules UNION SELECT owner FROM creator_update_bindings UNION SELECT owner FROM creator_update_owners',
    );
    var removed = false;
    for (final row in rows) {
      final id = row.read<String>('owner');
      if (owners.contains(id)) continue;
      removed = true;
      await db.customStatement(
        'DELETE FROM creator_update_bindings WHERE owner=?',
        [id],
      );
      await db.customStatement(
        'DELETE FROM creator_update_rules WHERE owner=?',
        [id],
      );
      await db.customStatement(
        'DELETE FROM creator_update_owners WHERE owner=?',
        [id],
      );
    }
    if (!removed) return;
    await db.customStatement(
      'DELETE FROM creator_update_heads WHERE NOT EXISTS (SELECT 1 FROM creator_update_bindings WHERE key=creator_update_heads.key)',
    );
    await db.customStatement(
      'DELETE FROM creator_update_works WHERE NOT EXISTS (SELECT 1 FROM creator_update_owners WHERE seq=creator_update_works.seq)',
    );
    await _dropDisarmed();
  });

  Future<void> revoke(String instance) => db.transaction(() async {
    await db.customStatement(
      'DELETE FROM creator_update_bindings WHERE key IN (SELECT key FROM creator_update_heads WHERE instance=?)',
      [instance],
    );
    await db.customStatement(
      'DELETE FROM creator_update_owners WHERE seq IN (SELECT seq FROM creator_update_works WHERE instance=?)',
      [instance],
    );
    await db.customStatement(
      'DELETE FROM creator_update_state WHERE id IN (?, ?, ?)',
      ['retry:$instance', 'attempts:$instance', 'error:$instance'],
    );
    for (final table in [
      'creator_update_rules',
      'creator_update_heads',
      'creator_update_works',
    ]) {
      await db.customStatement('DELETE FROM $table WHERE instance=?', [
        instance,
      ]);
    }
  });

  Future<void> expire(DateTime now) => db.transaction(() async {
    await db.customStatement(
      'UPDATE creator_update_works SET payload=NULL,unread=0,pending=0 WHERE payload IS NOT NULL AND seen_at<?',
      [now.subtract(const Duration(days: 90)).millisecondsSinceEpoch],
    );
    await db.customStatement(
      'DELETE FROM creator_update_owners WHERE seq IN (SELECT seq FROM creator_update_works WHERE seen_at<?)',
      [now.subtract(const Duration(days: 180)).millisecondsSinceEpoch],
    );
    await db.customStatement(
      'DELETE FROM creator_update_works WHERE seen_at<?',
      [now.subtract(const Duration(days: 180)).millisecondsSinceEpoch],
    );
  });
}
