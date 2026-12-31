import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../plugins/group_tree.dart';
import 'library_list_query.dart';
import 'work_local_media.dart';

export 'library_list_query.dart';
export 'work_local_media.dart';

part 'host_database.g.dart';
part 'library_list_sql.dart';

// Keep the isolate closure outside HostDatabase so no connection or cache is
// captured. Encoding happened synchronously before the write was enqueued.
Future<Map<String, dynamic>> _decodeWrite(String encoded) =>
    Isolate.run(() => jsonMap(jsonDecode(encoded)));

class HostDocuments extends Table {
  TextColumn get scope => text()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {scope};
}

class HostCreators extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {id};
}

class HostAccounts extends Table {
  TextColumn get id => text()();
  TextColumn get identity => text()();
  TextColumn get instanceId => text()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {id};
}

class HostCreatorAccounts extends Table {
  TextColumn get creatorId => text().references(HostCreators, #id)();
  TextColumn get accountId => text().references(HostAccounts, #id)();
  @override
  Set<Column> get primaryKey => {creatorId, accountId};
}

class HostWorks extends Table {
  TextColumn get ref => text()();
  TextColumn get instanceId => text()();
  TextColumn get workId => text()();
  BoolColumn get starred => boolean().withDefault(const Constant(false))();
  TextColumn get savedAt => text()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {ref};
}

class HostMedia extends Table {
  TextColumn get workRef => text().references(HostWorks, #ref)();
  IntColumn get position => integer()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {workRef, position};
}

class HostCategories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  @override
  Set<Column> get primaryKey => {id};
}

class HostWorkCategories extends Table {
  TextColumn get workRef => text().references(HostWorks, #ref)();
  TextColumn get categoryId => text().references(HostCategories, #id)();
  @override
  Set<Column> get primaryKey => {workRef, categoryId};
}

class HostHistory extends Table {
  TextColumn get scope => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {scope, id};
}

@TableIndex(name: 'host_seen_instance', columns: {#instanceId})
class HostSeen extends Table {
  TextColumn get ref => text()();
  TextColumn get instanceId => text()();
  BoolColumn get seen => boolean()();
  DateTimeColumn get updatedAt => dateTime()();
  @override
  Set<Column> get primaryKey => {ref};
}

class HostDownloads extends Table {
  TextColumn get id => text()();
  TextColumn get instanceId => text()();
  TextColumn get workId => text()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {id};
}

/// One host-owned persistence boundary. SQLite executes outside the UI isolate.
/// Documents contain compatibility metadata; entity identities and joins are
/// separately indexed and checked in the same transaction.
@DriftDatabase(
  tables: [
    HostDocuments,
    HostCreators,
    HostAccounts,
    HostCreatorAccounts,
    HostWorks,
    HostMedia,
    HostCategories,
    HostWorkCategories,
    HostHistory,
    HostSeen,
    HostDownloads,
  ],
)
class HostDatabase extends _$HostDatabase {
  HostDatabase(super.executor) : _updatesOnly = false;

  /// Opens an existing migrated file for the creator inbox only.
  /// Never rebuild projections, backfill downloads or import legacy files here.
  HostDatabase.forCreatorUpdates(File file)
    : _updatesOnly = true,
      super(NativeDatabase.createInBackground(file));

  final bool _updatesOnly;

  Future<void> loadCreatorSnapshot() async {
    final row = await (select(
      hostDocuments,
    )..where((d) => d.scope.equals('creators'))).getSingle();
    _cache['creators'] = jsonDecode(row.payload);
    _indexCreatorCache();
  }

  factory HostDatabase.open(File file) =>
      HostDatabase(NativeDatabase.createInBackground(file));

  /// Local execution ownership follows the actual SQLite file across connection
  /// replacement. This identity is never part of plugin data or exports.
  Future<Object> videoExecutionScopeIdentity() async {
    final rows = await customSelect('PRAGMA database_list').get();
    final main = rows.where((row) => row.read<String>('name') == 'main').single;
    final file = main.read<String>('file');
    if (file.isEmpty) return this;
    final canonical = await File(file).resolveSymbolicLinks();
    return Platform.isWindows ? canonical.toLowerCase() : canonical;
  }

  @override
  int get schemaVersion => 5;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      if (_updatesOnly) throw StateError('Host initialization required');
      await m.createAll();
      await _createMixedFeedCache();
      await _createWorkLocalMedia();
      await _createMangaDetailCache();
    },
    onUpgrade: (m, from, to) async {
      if (_updatesOnly) throw StateError('Host migration required');
      if (from < 2) {
        await m.createTable(hostSeen);
        await m.createIndex(hostSeenInstance);
      }
      if (from < 3) await _createMixedFeedCache();
      if (from < 4) await _createWorkLocalMedia();
      if (from < 5) await _createMangaDetailCache();
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      if (_updatesOnly) return;
      await _createLibraryProjection();
      await _createWorkLocalMedia();
      await _createMangaDetailCache();
    },
  );
  // Disposable rows are outside the library documents and exports.
  Future<void> _createMixedFeedCache() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS mixed_feed_pages (
        stream_key TEXT PRIMARY KEY,
        instance_id TEXT NOT NULL,
        authorization_scope TEXT NOT NULL,
        head_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        bytes INTEGER NOT NULL,
        works TEXT NOT NULL
      )
    ''');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS mixed_feed_instance ON mixed_feed_pages (instance_id)',
    );
  }

  Future<void> _createWorkLocalMedia() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS work_local_media (
        id TEXT PRIMARY KEY,
        work_ref TEXT NOT NULL,
        instance_id TEXT NOT NULL,
        work_id TEXT NOT NULL,
        asset_id TEXT NOT NULL,
        variant_id TEXT,
        quality TEXT NOT NULL,
        format TEXT NOT NULL,
        media_kind TEXT NOT NULL,
        local_uri TEXT NOT NULL,
        media_store_id TEXT,
        display_name TEXT NOT NULL,
        mime_type TEXT NOT NULL,
        size_bytes INTEGER,
        status TEXT NOT NULL,
        saved_at TEXT NOT NULL
      )
    ''');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS work_local_media_work_ref ON work_local_media (work_ref)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS work_local_media_store_id ON work_local_media (media_store_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS work_local_media_instance ON work_local_media (instance_id)',
    );
  }

  Future<void> _createMangaDetailCache() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS manga_detail_cache (
        cache_key TEXT PRIMARY KEY,
        instance_id TEXT NOT NULL,
        account_scope TEXT NOT NULL,
        work_id TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        bytes INTEGER NOT NULL,
        payload TEXT NOT NULL
      )
    ''');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS manga_detail_cache_instance ON manga_detail_cache (instance_id)',
    );
  }

  final Map<String, dynamic> _cache = {};
  final Map<String, int> _libraryPositions = {};
  int _libraryGeneration = 0;
  final _libraryChanges = StreamController<int>.broadcast();
  Stream<int> get libraryChanges => _libraryChanges.stream;
  final Map<String, WorkLocalMediaBinding> _localMediaById = {};
  final Map<String, List<WorkLocalMediaBinding>> _localMediaByWork = {};
  final Map<String, WorkLocalMediaBinding> _localMediaByStoreId = {};
  int _localMediaGeneration = 0;
  int get localMediaGeneration => _localMediaGeneration;
  final _localMediaChanges = StreamController<int>.broadcast();
  Stream<int> get localMediaChanges => _localMediaChanges.stream;
  final Map<String, int> _creatorPositions = {};
  final Map<String, Set<String>> _creatorAccountOwners = {};
  int _creatorsGeneration = 0;
  int get creatorsGeneration => _creatorsGeneration;
  int get libraryGeneration => _libraryGeneration;
  int get libraryRevision =>
      (jsonMap(_cache['library'])['revision'] as num? ?? 0).toInt();
  Future<void> _writes = Future.value();
  Future<void> _operations = Future.value();

  /// Serializes domain read/modify/commit and restores without stale snapshots.
  Future<T> exclusive<T>(Future<T> Function() operation) {
    final result = _operations.then((_) => operation());
    _operations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  dynamic read(String scope) =>
      _cache[scope] == null ? null : jsonDecode(jsonEncode(_cache[scope]));

  Map<String, String> get libraryCategories => jsonMap(
    jsonMap(_cache['library'])['categories'],
  ).map((key, value) => MapEntry(key, '$value'));

  Map<String, String> get libraryCategoryParents => jsonMap(
    jsonMap(_cache['library'])['categoryParents'],
  ).map((key, value) => MapEntry(key, '$value'));

  String? get libraryDefaultCategoryId {
    final raw = jsonMap(_cache['library'])['defaultCategoryId'];
    if (raw is! String || raw.isEmpty) return null;
    final tree = GroupTree(libraryCategories, libraryCategoryParents);
    if (!tree.names.containsKey(raw) || tree.isInRecycleBinSubtree(raw)) {
      return null;
    }
    return raw;
  }

  int get libraryRecycleBinRetentionDays => sanitizeRecycleBinRetentionDays(
    jsonMap(_cache['library'])['recycleBinRetentionDays'],
  );

  Map<String, dynamic>? readLibraryItem(WorkRef ref) {
    final position = _libraryPositions[jsonEncode(ref.toJson())];
    if (position == null) return null;
    final items = jsonMap(_cache['library'])['items'] as List;
    return jsonMap(jsonDecode(jsonEncode(items[position])));
  }

  void _publishLibraryChange() {
    _libraryGeneration++;
    _libraryChanges.add(_libraryGeneration);
  }

  Future<void> load() => _commit(() async {
    for (final row in await select(hostDocuments).get()) {
      _cache[row.scope] = jsonDecode(row.payload);
    }
    _indexLibraryCache();
    _indexCreatorCache();
    await _loadWorkLocalMedia();
  });

  void _publishLocalMediaChange() {
    _localMediaGeneration++;
    _localMediaChanges.add(_localMediaGeneration);
  }

  void _rebuildLocalMediaProjection(Iterable<WorkLocalMediaBinding> bindings) {
    _localMediaById.clear();
    _localMediaByWork.clear();
    _localMediaByStoreId.clear();
    for (final binding in bindings) {
      _localMediaById[binding.id] = binding;
      _localMediaByWork.putIfAbsent(binding.workRefKey, () => []).add(binding);
      final storeId = binding.mediaStoreId;
      if (storeId != null && storeId.isNotEmpty) {
        _localMediaByStoreId[storeId] = binding;
      }
    }
    _publishLocalMediaChange();
  }

  Future<void> _loadWorkLocalMedia() async {
    final rows = await customSelect('SELECT * FROM work_local_media').get();
    if (rows.isEmpty) {
      final backfilled = _backfillLocalMediaFromDownloads();
      if (backfilled.isNotEmpty) {
        await transaction(() async {
          for (final binding in backfilled) {
            await _upsertWorkLocalMediaRow(binding);
          }
        });
        _rebuildLocalMediaProjection(backfilled);
        return;
      }
    }
    final bindings = [
      for (final row in rows)
        WorkLocalMediaBinding(
          id: row.read<String>('id'),
          workRef: WorkRef(
            row.read<String>('instance_id'),
            row.read<String>('work_id'),
          ),
          assetId: row.read<String>('asset_id'),
          variantId: row.readNullable<String>('variant_id'),
          quality: row.read<String>('quality'),
          format: row.read<String>('format'),
          mediaKind: row.read<String>('media_kind'),
          localUri: row.read<String>('local_uri'),
          mediaStoreId: row.readNullable<String>('media_store_id'),
          displayName: row.read<String>('display_name'),
          mimeType: row.read<String>('mime_type'),
          sizeBytes: row.readNullable<int>('size_bytes'),
          status: row.read<String>('status'),
          savedAt: row.read<String>('saved_at'),
        ),
    ];
    _rebuildLocalMediaProjection(bindings);
  }

  List<WorkLocalMediaBinding> _backfillLocalMediaFromDownloads() {
    final raw = _cache['downloads'];
    if (raw is! List || raw.isEmpty) return const [];
    final results = <String, WorkLocalMediaBinding>{};
    for (final entry in jsonMaps(raw)) {
      if (entry['status'] != 'completed') continue;
      final localUri = entry['localUri'] as String?;
      if (localUri == null || extractMediaStoreId(localUri) == null) continue;
      final ref = jsonMap(entry['ref']);
      final instanceId = '${ref['instanceId'] ?? ''}';
      final workId = '${ref['workId'] ?? ''}';
      final assetId = '${ref['id'] ?? ''}';
      if (instanceId.isEmpty || workId.isEmpty || assetId.isEmpty) continue;
      final binding = WorkLocalMediaBinding.create(
        workRef: WorkRef(instanceId, workId),
        assetId: assetId,
        variantId: ref['variantId'] as String?,
        quality: '${ref['quality'] ?? 'original'}',
        format: entry['format'] == 'gif' ? 'gif' : 'original',
        localUri: localUri,
        displayName: '${entry['fileName'] ?? assetId}',
        mimeType: '${entry['mimeType'] ?? 'application/octet-stream'}',
        savedAt: entry['createdAt'] as String?,
      );
      results[binding.id] = binding;
    }
    return results.values.toList();
  }

  Future<void> _upsertWorkLocalMediaRow(WorkLocalMediaBinding binding) =>
      customStatement(
        '''
        INSERT INTO work_local_media (
          id, work_ref, instance_id, work_id, asset_id, variant_id, quality,
          format, media_kind, local_uri, media_store_id, display_name,
          mime_type, size_bytes, status, saved_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          local_uri = excluded.local_uri,
          media_store_id = excluded.media_store_id,
          display_name = excluded.display_name,
          mime_type = excluded.mime_type,
          size_bytes = excluded.size_bytes,
          quality = excluded.quality,
          media_kind = excluded.media_kind,
          status = excluded.status,
          saved_at = excluded.saved_at
        ''',
        [
          binding.id,
          binding.workRefKey,
          binding.workRef.instanceId,
          binding.workRef.id,
          binding.assetId,
          binding.variantId,
          binding.quality,
          binding.format,
          binding.mediaKind,
          binding.localUri,
          binding.mediaStoreId,
          binding.displayName,
          binding.mimeType,
          binding.sizeBytes,
          binding.status,
          binding.savedAt,
        ],
      );

  List<WorkLocalMediaBinding> readWorkLocalMedia(WorkRef ref) =>
      List.unmodifiable(
        _localMediaByWork[jsonEncode(ref.toJson())] ?? const [],
      );

  Set<String> readOfflineAssetIds(WorkRef ref) => {
    for (final b in readWorkLocalMedia(ref))
      if (b.isAvailable) b.assetId,
  };

  WorkLocalMediaBinding? readLocalMediaByStoreId(String mediaStoreId) =>
      _localMediaByStoreId[mediaStoreId];

  WorkLocalMediaBinding? readLocalMediaForAsset(
    WorkRef ref,
    String assetId, {
    String? variantId,
  }) {
    final list = _localMediaByWork[jsonEncode(ref.toJson())];
    if (list == null || list.isEmpty) return null;
    for (final b in list) {
      if (b.isAvailable &&
          b.assetId == assetId &&
          (variantId == null || b.variantId == variantId)) {
        return b;
      }
    }
    return null;
  }

  Future<void> upsertWorkLocalMedia(WorkLocalMediaBinding binding) =>
      upsertManyWorkLocalMedia([binding]);

  Future<void> upsertManyWorkLocalMedia(
    Iterable<WorkLocalMediaBinding> bindings,
  ) {
    final list = bindings.toList();
    if (list.isEmpty) return Future.value();
    return _commit(() async {
      await transaction(() async {
        for (final binding in list) {
          await _upsertWorkLocalMediaRow(binding);
        }
      });
      final next = Map<String, WorkLocalMediaBinding>.from(_localMediaById);
      for (final binding in list) {
        next[binding.id] = binding;
      }
      _rebuildLocalMediaProjection(next.values);
    });
  }

  Future<void> markWorkLocalMediaStatus(String id, String status) =>
      _commit(() async {
        final existing = _localMediaById[id];
        if (existing == null || existing.status == status) return;
        await customStatement(
          'UPDATE work_local_media SET status = ? WHERE id = ?',
          [status, id],
        );
        final next = Map<String, WorkLocalMediaBinding>.from(_localMediaById);
        next[id] = existing.copyWith(status: status);
        _rebuildLocalMediaProjection(next.values);
      });

  Future<void> removeWorkLocalMediaForWorks(Iterable<WorkRef> refs) {
    final keys = refs.map((ref) => jsonEncode(ref.toJson())).toSet();
    if (keys.isEmpty) return Future.value();
    return _commit(() async {
      await transaction(() async {
        for (final key in keys) {
          await customStatement(
            'DELETE FROM work_local_media WHERE work_ref = ?',
            [key],
          );
        }
      });
      final next = Map<String, WorkLocalMediaBinding>.from(_localMediaById)
        ..removeWhere((_, binding) => keys.contains(binding.workRefKey));
      _rebuildLocalMediaProjection(next.values);
    });
  }

  void _indexLibraryCache() {
    _libraryPositions.clear();
    final items = jsonMap(_cache['library'])['items'] as List? ?? [];
    for (var i = 0; i < items.length; i++) {
      final ref = jsonMap(jsonMap(items[i])['ref']);
      _libraryPositions[jsonEncode(
            WorkRef('${ref['instanceId']}', '${ref['id']}').toJson(),
          )] =
          i;
    }
    _publishLibraryChange();
  }

  void _indexCreatorCache() {
    _creatorPositions.clear();
    _creatorAccountOwners.clear();
    final items = jsonMap(_cache['creators'])['items'] as List? ?? [];
    for (var i = 0; i < items.length; i++) {
      final creator = jsonMap(items[i]);
      final id = '${creator['id']}';
      _creatorPositions[id] = i;
      for (final account in jsonMaps(creator['accounts'])) {
        _creatorAccountOwners.putIfAbsent('${account['id']}', () => {}).add(id);
      }
    }
    _creatorsGeneration++;
  }

  /// Patches existing authors while retaining a compatible full undo snapshot.
  /// JSON text is still rewritten by SQLite, outside the UI isolate.
  Future<({int generation, int revision})> writeCreatorChanges(
    Map<String, Map<String, dynamic>> changes,
  ) {
    final detached = jsonMap(jsonDecode(jsonEncode(changes)));
    if (detached.isEmpty || detached.values.any((v) => jsonMap(v).isEmpty)) {
      throw ArgumentError('No author fields supplied');
    }
    return _commit(() async {
      final state = _cache['creators'] as Map<String, dynamic>;
      final items = state['items'] as List;
      final updated = <int, Map<String, dynamic>>{};
      final paths = <(String, dynamic)>[];
      for (final entry in detached.entries) {
        final position = _creatorPositions[entry.key];
        if (position == null) throw const FormatException('作者已移除');
        final fields = jsonMap(entry.value);
        if (fields.containsKey('id')) {
          throw ArgumentError('Author identity is immutable');
        }
        if (fields.containsKey('accounts')) {
          final previous = {
            for (final account in jsonMaps(
              jsonMap(items[position])['accounts'],
            ))
              '${account['id']}': account,
          };
          final accounts = jsonMaps(fields['accounts']);
          if (fields['accounts'] is! List ||
              accounts.length != (fields['accounts'] as List).length ||
              accounts.any(
                (a) => a['id'] is! String || (a['id'] as String).isEmpty,
              ) ||
              accounts.map((a) => a['id']).toSet().length != accounts.length) {
            throw const FormatException('账号关联记录无效');
          }
          // Ordered sparse account patches retain unknown fields and unchanged
          // payloads instead of normalizing every account in this author.
          fields['accounts'] = [
            for (final account in accounts)
              {...?previous[account['id']], ...account},
          ];
          detached[entry.key] = fields;
        }
        if (fields.containsKey('name') &&
            '${fields['name'] ?? ''}'.trim().isEmpty) {
          throw const FormatException('请输入作者名称');
        }
        updated[position] = {...jsonMap(items[position]), ...fields};
        for (final field in fields.entries) {
          paths.add((
            '\$.items[$position].${jsonEncode(field.key)}',
            field.value,
          ));
        }
      }
      final revision = (state['revision'] as num? ?? 0).toInt() + 1;
      final undo = {
        'items': List<dynamic>.of(items),
        'settings': state['settings'] ?? <String, dynamic>{},
      };
      var owners = <String, Set<String>>{};
      await transaction(() async {
        for (final entry in detached.entries) {
          final fields = jsonMap(entry.value)..remove('accounts');
          if (fields.isEmpty) continue;
          final rows = await customUpdate(
            "UPDATE host_creators SET payload = json_set(payload, ${List.filled(fields.length, '?, json(?)').join(', ')}) WHERE id = ?",
            variables: [
              for (final field in fields.entries) ...[
                Variable('\$.${jsonEncode(field.key)}'),
                Variable(jsonEncode(field.value)),
              ],
              Variable(entry.key),
            ],
            updates: {hostCreators},
          );
          if (rows != 1) throw StateError('作者索引与记录不一致');
        }
        owners = await _writeCreatorAccounts(updated);
        // Bound JSON function arguments for older supported SQLite builds.
        for (var offset = 0; offset < paths.length; offset += 30) {
          final chunk = paths.skip(offset).take(30);
          final rows = await customUpdate(
            "UPDATE host_documents SET payload = json_set(payload, ${offset == 0 ? "'\$.undo', json_object('items', json_extract(payload, '\$.items'), 'settings', json(coalesce(json_extract(payload, '\$.settings'), '{}'))), '\$.revision', ?, " : ''}${List.filled(chunk.length, '?, json(?)').join(', ')}) WHERE scope = 'creators'",
            variables: [
              if (offset == 0) Variable(revision),
              for (final (path, value) in chunk) ...[
                Variable(path),
                Variable(jsonEncode(value)),
              ],
            ],
            updates: {hostDocuments},
          );
          if (rows != 1) throw StateError('作者文档不存在');
        }
      });
      for (final entry in updated.entries) {
        items[entry.key] = entry.value;
      }
      for (final entry in owners.entries) {
        if (entry.value.isEmpty) {
          _creatorAccountOwners.remove(entry.key);
        } else {
          _creatorAccountOwners[entry.key] = entry.value;
        }
      }
      state['undo'] = undo;
      state['revision'] = revision;
      _creatorsGeneration++;
      return (generation: _creatorsGeneration, revision: revision);
    });
  }

  /// Keeps the old global account representation: the last owning author in
  /// document order supplies its payload. Per-author variants stay in JSON.
  Future<Map<String, Set<String>>> _writeCreatorAccounts(
    Map<int, Map<String, dynamic>> updated,
  ) async {
    final items = jsonMap(_cache['creators'])['items'] as List;
    final affected = <String>{};
    final removed = <(String, String)>[], added = <(String, String)>[];
    final owners = <String, Set<String>>{};
    for (final entry in updated.entries) {
      final old = jsonMap(items[entry.key]), next = entry.value;
      if (identical(old['accounts'], next['accounts'])) continue;
      final oldAccounts = {
        for (final a in jsonMaps(old['accounts'])) '${a['id']}': a,
      };
      final nextAccounts = {
        for (final a in jsonMaps(next['accounts'])) '${a['id']}': a,
      };
      final creator = '${next['id']}';
      for (final id in {...oldAccounts.keys, ...nextAccounts.keys}) {
        if (jsonEncode(oldAccounts[id]) != jsonEncode(nextAccounts[id])) {
          affected.add(id);
        }
        if (oldAccounts.containsKey(id) && !nextAccounts.containsKey(id)) {
          removed.add((creator, id));
        }
        if (!oldAccounts.containsKey(id) && nextAccounts.containsKey(id)) {
          added.add((creator, id));
        }
      }
    }
    if (affected.isEmpty) return owners;
    for (final id in affected) {
      final current = {...?_creatorAccountOwners[id]};
      for (final entry in updated.entries) {
        final creator = '${entry.value['id']}';
        if (jsonMaps(entry.value['accounts']).any((a) => a['id'] == id)) {
          current.add(creator);
        } else {
          current.remove(creator);
        }
      }
      owners[id] = current;
    }
    final pending = <void Function(Batch)>[
      for (final (creator, account) in removed)
        (b) => b.deleteWhere(
          hostCreatorAccounts,
          (row) =>
              row.creatorId.equals(creator) & row.accountId.equals(account),
        ),
    ];
    final ids = affected.toList();
    for (var offset = 0; offset < ids.length; offset += 256) {
      final chunk = ids.skip(offset).take(256);
      final rows = await (select(
        hostAccounts,
      )..where((a) => a.id.isIn(chunk))).get();
      final existing = {for (final row in rows) row.id: row};
      for (final id in chunk) {
        final candidates = owners[id]!;
        if (candidates.isEmpty) continue;
        final owner = candidates.reduce(
          (a, b) => _creatorPositions[a]! > _creatorPositions[b]! ? a : b,
        );
        final position = _creatorPositions[owner]!;
        final creator = updated[position] ?? jsonMap(items[position]);
        final account = jsonMaps(
          creator['accounts'],
        ).singleWhere((a) => a['id'] == id);
        final payload = jsonEncode(account);
        final identity = jsonEncode(
          account['verified'] == true
              ? [account['namespace'], account['accountId']]
              : [account['instanceId'], account['creatorId']],
        );
        final instanceId = '${account['instanceId'] ?? ''}';
        final prior = existing[id];
        if (prior?.payload == payload &&
            prior?.identity == identity &&
            prior?.instanceId == instanceId) {
          continue;
        }
        final value = HostAccountsCompanion.insert(
          id: id,
          identity: identity,
          instanceId: instanceId,
          payload: payload,
        );
        pending.add((b) => b.insertAllOnConflictUpdate(hostAccounts, [value]));
      }
    }
    pending.addAll([
      for (final (creator, account) in added)
        (b) => b.insert(
          hostCreatorAccounts,
          HostCreatorAccountsCompanion.insert(
            creatorId: creator,
            accountId: account,
          ),
        ),
      for (final id in ids.where((id) => owners[id]!.isEmpty))
        (b) => b.deleteWhere(hostAccounts, (row) => row.id.equals(id)),
    ]);
    for (var offset = 0; offset < pending.length; offset += 256) {
      await batch((b) {
        for (final change in pending.skip(offset).take(256)) {
          change(b);
        }
      });
    }
    return owners;
  }

  Future<T> _commit<T>(Future<T> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// Updates one indexed work and its legacy document atomically. The document
  /// remains readable by older hosts; SQLite still rewrites that text value.
  Future<({int generation, int revision})> writeLibraryPreferences(
    WorkRef ref, {
    bool? starred,
    Set<String>? categoryIds,
    ({String token, String kind, int epoch})? cover,
  }) {
    final selected = categoryIds?.toList(growable: false);
    return _commit(() async {
      final position = _libraryPositions[jsonEncode(ref.toJson())];
      if (position == null) throw const FormatException('请先收录作品');
      final state = _cache['library'] as Map<String, dynamic>;
      if (selected != null &&
          !selected.every(jsonMap(state['categories']).containsKey)) {
        throw const FormatException('分类已被删除，请重新选择');
      }
      final items = state['items'] as List;
      final old = jsonMap(items[position]);
      final key = jsonEncode(old['ref']);
      final revision = libraryRevision + 1;
      final patch = <String, Object>{
        if (starred != null) 'starred': starred,
        if (selected != null) 'categoryIds': selected,
        if (cover != null) ...{
          'cover': cover.token,
          'coverKind': cover.kind,
          'coverEpoch': cover.epoch,
        },
      };
      if (patch.isEmpty) throw ArgumentError('No library preference supplied');
      final paths = <String>[];
      final values = <Variable>[];
      for (final entry in patch.entries) {
        paths.add('?, json(?)');
        values.addAll([
          Variable('\$.${entry.key}'),
          Variable(jsonEncode(entry.value)),
        ]);
      }
      await transaction(() async {
        await _ensureLibraryProjection();
        final workRows = await customUpdate(
          "UPDATE host_works SET ${starred == null ? '' : 'starred = ?, '}payload = json_set(payload, ${paths.join(', ')}) WHERE ref = ?",
          variables: [
            if (starred != null) Variable(starred),
            ...values,
            Variable(key),
          ],
          updates: {hostWorks},
        );
        if (workRows != 1) throw StateError('图库索引与作品记录不一致');
        if (starred != null) {
          final projected = await customUpdate(
            'UPDATE host_library_list_v1 SET starred = ? WHERE ref = ?',
            variables: [Variable(starred ? 1 : 0), Variable(key)],
          );
          if (projected != 1) throw StateError('图库列表投影与作品记录不一致');
        }
        if (selected != null) {
          final previous = Set<String>.from(old['categoryIds'] as List? ?? []);
          final next = selected.toSet();
          final changes = <void Function(Batch)>[
            for (final id in previous.difference(next))
              (b) => b.deleteWhere(
                hostWorkCategories,
                (row) => row.workRef.equals(key) & row.categoryId.equals(id),
              ),
            for (final id in next.difference(previous))
              (b) => b.insert(
                hostWorkCategories,
                HostWorkCategoriesCompanion.insert(
                  workRef: key,
                  categoryId: id,
                ),
              ),
          ];
          for (var offset = 0; offset < changes.length; offset += 256) {
            await batch((b) {
              for (final change in changes.skip(offset).take(256)) {
                change(b);
              }
            });
          }
        }
        final documents = await customUpdate(
          "UPDATE host_documents SET payload = json_set(payload, '\$.revision', ?, ${paths.join(', ')}) WHERE scope = 'library'",
          variables: [
            Variable(revision),
            for (final entry in patch.entries) ...[
              Variable('\$.items[$position].${entry.key}'),
              Variable(jsonEncode(entry.value)),
            ],
          ],
          updates: {hostDocuments},
        );
        if (documents != 1) throw StateError('图库文档不存在');
        await _markLibraryProjectionCurrent();
      });
      items[position] = {...old, ...patch};
      state['revision'] = revision;
      _publishLibraryChange();
      return (generation: _libraryGeneration, revision: revision);
    });
  }

  /// Writes one document using the same commit guard as [writeAll].
  Future<void> write(
    String scope,
    dynamic value, {
    void Function()? beforeCommit,
  }) => writeAll({scope: value}, beforeCommit: beforeCommit);

  /// Legacy whole-list persistence may update ordinary task presentation and
  /// remove rows while retaining their private orphan, but cannot replace an
  /// existing video cursor. Cursor changes require the exact CAS method below.
  Future<void> saveDownloadRecords(
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> privateUpdates,
  ) {
    final encoded = jsonEncode({'rows': rows, 'updates': privateUpdates});
    return _commit(() async {
      const publicScope = 'downloads', privateScope = 'video-save-private-v1';
      final input = jsonMap(jsonDecode(encoded));
      final nextRows = jsonMaps(input['rows']);
      final updates = jsonMap(input['updates']);
      late Map<String, dynamic> private;
      await transaction(() async {
        final documents = await (select(
          hostDocuments,
        )..where((t) => t.scope.isIn([publicScope, privateScope]))).get();
        final actual = {
          for (final d in documents) d.scope: jsonDecode(d.payload),
        };
        final currentRows = actual[publicScope] ?? [];
        if (currentRows is! List ||
            currentRows.any((v) => v is! Map) ||
            actual.containsKey(privateScope) && actual[privateScope] is! Map) {
          throw const FormatException('Invalid persisted video documents');
        }
        final existing = jsonMap(actual[privateScope]);
        for (final entry in updates.entries) {
          if (existing.containsKey(entry.key) &&
              jsonEncode(existing[entry.key]) != jsonEncode(entry.value)) {
            throw StateError(
              'Private video cursor changes require compare-and-swap',
            );
          }
        }
        final currentById = <Object?, List<Map<String, dynamic>>>{};
        for (final current in jsonMaps(currentRows)) {
          (currentById[current['id']] ??= []).add(current);
        }
        for (final row in nextRows) {
          for (final current
              in currentById[row['id']] ?? <Map<String, dynamic>>[]) {
            final owned = current.containsKey('_videoSaveExecution');
            if (owned) {
              if (!row.containsKey('_videoSaveExecution') ||
                  jsonEncode(row['_videoSaveExecution']) !=
                      jsonEncode(current['_videoSaveExecution'])) {
                throw StateError('Original video execution must be retained');
              }
              for (final field in [
                'ref',
                'videoSelection',
                'mimeType',
                'format',
              ]) {
                if (jsonEncode(row[field]) != jsonEncode(current[field])) {
                  throw StateError('Original video selection must be retained');
                }
              }
            }
            if ((owned || current['videoSelection'] != null) &&
                current['localUri'] != null &&
                (row['localUri'] != current['localUri'] ||
                    !owned && row.containsKey('_videoSaveExecution'))) {
              throw StateError('Original committed video URI must be retained');
            }
          }
        }
        private = {...existing, ...updates};
        // Keep normal image/list persistence and legitimate row removal intact.
        // A removed row never removes its private execution or files.
        await _index(publicScope, nextRows);
        for (final entry in <String, dynamic>{
          publicScope: nextRows,
          privateScope: private,
        }.entries) {
          await into(hostDocuments).insertOnConflictUpdate(
            HostDocumentsCompanion.insert(
              scope: entry.key,
              payload: jsonEncode(entry.value),
            ),
          );
        }
      });
      _cache.addAll({publicScope: nextRows, privateScope: private});
    });
  }

  /// Fixed download/private-state CAS. Reads the actual SQLite documents inside
  /// the same transaction as both writes and the single indexed-row update.
  /// Neither the cache nor a phase label establishes source/native authority.
  Future<void> compareAndWriteVideoDownloadState({
    required Map<String, dynamic> expectedRow,
    required Map<String, dynamic>? expectedPrivateState,
    required String executionId,
    required Map<String, dynamic> nextPrivateState,
    String? commitUri,
  }) {
    final encoded = jsonEncode({
      'row': expectedRow,
      'private': expectedPrivateState,
      'execution': executionId,
      'next': nextPrivateState,
      'uri': commitUri,
    });
    return _commit(() async {
      const publicScope = 'downloads', privateScope = 'video-save-private-v1';
      final input = jsonMap(jsonDecode(encoded));
      final original = jsonMap(input['row']);
      final taskId = original['id'];
      final execution = input['execution'] as String;
      final nextPrivate = jsonMap(input['next']);
      final nextBinding = jsonMap(nextPrivate['binding']);
      final uri = input['uri'] as String?;
      if (taskId is! String ||
          taskId.isEmpty ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(execution) ||
          nextBinding['taskId'] != taskId ||
          nextBinding['executionId'] != execution ||
          uri != null &&
              (uri.length > 4096 ||
                  !RegExp(
                    r'^content://media/external_primary/video/media/[1-9][0-9]*$',
                  ).hasMatch(uri))) {
        throw const FormatException('Invalid private video state update');
      }
      late List<Map<String, dynamic>> rows;
      late Map<String, dynamic> private;
      await transaction(() async {
        final documents = await (select(
          hostDocuments,
        )..where((t) => t.scope.isIn([publicScope, privateScope]))).get();
        final actual = {
          for (final d in documents) d.scope: jsonDecode(d.payload),
        };
        final rawRows = actual[publicScope];
        if (rawRows is! List ||
            rawRows.any((v) => v is! Map) ||
            actual.containsKey(privateScope) && actual[privateScope] is! Map) {
          throw const FormatException('Invalid persisted video documents');
        }
        rows = rawRows.map(jsonMap).toList();
        private = jsonMap(actual[privateScope]);
        final positions = [
          for (var i = 0; i < rows.length; i++)
            if (rows[i]['id'] == taskId) i,
        ];
        if (positions.length != 1 ||
            jsonEncode(rows[positions.single]) != jsonEncode(original)) {
          throw StateError('Original persisted video row changed');
        }
        final previousExecution = original['_videoSaveExecution'];
        if (original.containsKey('_videoSaveExecution')) {
          if (previousExecution != execution ||
              input['private'] is! Map ||
              !private.containsKey(execution) ||
              jsonEncode(private[execution]) != jsonEncode(input['private'])) {
            throw StateError('Original persisted private cursor changed');
          }
        } else if (input['private'] != null ||
            private.containsKey(execution) ||
            original['localUri'] != null) {
          throw StateError('Original private execution must not be adopted');
        }
        if (uri != null &&
            original['localUri'] != null &&
            original['localUri'] != uri) {
          throw StateError('Original committed URI must be retained');
        }
        final indexed = await (select(
          hostDownloads,
        )..where((t) => t.id.equals(taskId))).getSingleOrNull();
        final ref = jsonMap(original['ref']);
        if (indexed == null ||
            indexed.instanceId != ref['instanceId'] ||
            indexed.workId != ref['workId'] ||
            jsonEncode(jsonDecode(indexed.payload)) != jsonEncode(original)) {
          throw StateError('Original download index changed');
        }
        final updated = <String, dynamic>{
          ...original,
          '_videoSaveExecution': execution,
          if (uri != null) 'localUri': uri,
        };
        rows[positions.single] = updated;
        private[execution] = nextPrivate;
        final changed =
            await (update(
              hostDownloads,
            )..where((t) => t.id.equals(taskId))).write(
              HostDownloadsCompanion(payload: Value(jsonEncode(updated))),
            );
        if (changed != 1) throw StateError('Original download index changed');
        for (final entry in <String, dynamic>{
          publicScope: rows,
          privateScope: private,
        }.entries) {
          await into(hostDocuments).insertOnConflictUpdate(
            HostDocumentsCompanion.insert(
              scope: entry.key,
              payload: jsonEncode(entry.value),
            ),
          );
        }
      });
      // A failed/unknown commit never advances this in-memory cursor.
      _cache.addAll({publicScope: rows, privateScope: private});
    });
  }

  /// Writes detached documents atomically. A synchronous [beforeCommit] guard
  /// runs inside the transaction before its first mutation. Throwing prevents
  /// both persistent and cached updates.
  Future<void> writeAll(
    Map<String, dynamic> changes, {
    void Function()? beforeCommit,
  }) {
    // Detach inputs before queuing; callers cannot mutate an in-flight commit.
    final encoded = jsonEncode(changes);
    return _commit(() async {
      // Keep the immutable serialized input at enqueue time. Only large JSON
      // decoding leaves this isolate, and it stays inside the one write queue.
      final detached = encoded.length < 256 * 1024
          ? jsonMap(jsonDecode(encoded))
          : await _decodeWrite(encoded);
      await transaction(() async {
        beforeCommit?.call();
        for (final entry in detached.entries) {
          await _index(entry.key, entry.value);
          await into(hostDocuments).insertOnConflictUpdate(
            HostDocumentsCompanion.insert(
              scope: entry.key,
              payload: jsonEncode(entry.value),
            ),
          );
        }
        if (detached.containsKey('library')) {
          await _markLibraryProjectionCurrent();
        }
      });
      _cache.addAll(detached);
      if (detached.containsKey('library')) _indexLibraryCache();
      if (detached.containsKey('creators')) _indexCreatorCache();
    });
  }

  Future<void> _index(String scope, dynamic value) async {
    if (scope == 'creators') {
      final items = jsonMaps(jsonMap(value)['items']);
      final pending = <void Function(Batch)>[];
      Future<void> flush({bool yieldEvents = false}) async {
        if (pending.isEmpty) return;
        await batch((b) {
          for (final insert in pending) {
            insert(b);
          }
        });
        pending.clear();
        // Native in-memory executors can otherwise complete every Future in
        // microtasks. Yield without releasing this transaction or write queue.
        if (yieldEvents) await Future<void>.delayed(Duration.zero);
      }

      Future<void> enqueue(void Function(Batch) insert) {
        pending.add(insert);
        return pending.length >= 256
            ? flush(yieldEvents: true)
            : Future<void>.value();
      }

      await delete(hostCreatorAccounts).go();
      await delete(hostAccounts).go();
      await delete(hostCreators).go();
      for (final creator in items) {
        final id = '${creator['id']}';
        if (id.isEmpty || '${creator['name'] ?? ''}'.trim().isEmpty) {
          throw const FormatException('作者记录缺少身份或名称');
        }
        final accounts = jsonMaps(creator['accounts']);
        final indexedCreator = HostCreatorsCompanion.insert(
          id: id,
          payload: jsonEncode({...creator}..remove('accounts')),
        );
        await enqueue((b) => b.insert(hostCreators, indexedCreator));
        for (final account in accounts) {
          final identity = jsonEncode(
            account['verified'] == true
                ? [account['namespace'], account['accountId']]
                : [account['instanceId'], account['creatorId']],
          );
          final indexedAccount = HostAccountsCompanion.insert(
            id: '${account['id']}',
            identity: identity,
            instanceId: '${account['instanceId'] ?? ''}',
            payload: jsonEncode(account),
          );
          await enqueue(
            (b) => b.insert(
              hostAccounts,
              indexedAccount,
              onConflict: DoUpdate((_) => indexedAccount),
            ),
          );
          final indexedLink = HostCreatorAccountsCompanion.insert(
            creatorId: id,
            accountId: '${account['id']}',
          );
          await enqueue((b) => b.insert(hostCreatorAccounts, indexedLink));
        }
      }
      await flush();
    } else if (scope == 'library') {
      final state = jsonMap(value);
      // Keep the surrounding transaction, but avoid an isolate round trip for
      // every indexed row. Flush by statements so a work with many media rows
      // cannot grow the pending queue without a bound.
      final pending = <void Function(Batch)>[];
      Future<void> flush() async {
        if (pending.isEmpty) return;
        await batch((b) {
          for (final insert in pending) {
            insert(b);
          }
        });
        pending.clear();
      }

      Future<void> enqueue(void Function(Batch) insert) {
        pending.add(insert);
        return pending.length >= 256 ? flush() : Future<void>.value();
      }

      await delete(hostWorkCategories).go();
      await delete(hostMedia).go();
      await delete(hostWorks).go();
      await delete(hostCategories).go();
      for (final category in jsonMap(state['categories']).entries) {
        await into(hostCategories).insert(
          HostCategoriesCompanion.insert(
            id: category.key,
            name: '${category.value}',
          ),
        );
      }
      for (final work in jsonMaps(state['items'])) {
        final ref = jsonMap(work['ref']);
        final key = jsonEncode(ref);
        if ('${ref['instanceId'] ?? ''}'.isEmpty ||
            '${ref['id'] ?? ''}'.isEmpty) {
          throw const FormatException('作品来源引用无效');
        }
        final indexedWork = HostWorksCompanion.insert(
          ref: key,
          instanceId: '${ref['instanceId']}',
          workId: '${ref['id']}',
          starred: Value(work['starred'] == true),
          savedAt: '${work['savedAt'] ?? ''}',
          payload: jsonEncode(work),
        );
        await enqueue((b) => b.insert(hostWorks, indexedWork));
        var position = 0;
        for (final media in jsonMaps(jsonMap(work['snapshot'])['assets'])) {
          final indexedMedia = HostMediaCompanion.insert(
            workRef: key,
            position: position++,
            payload: jsonEncode(media),
          );
          await enqueue((b) => b.insert(hostMedia, indexedMedia));
        }
        for (final category in (work['categoryIds'] as List? ?? [])) {
          final indexedCategory = HostWorkCategoriesCompanion.insert(
            workRef: key,
            categoryId: '$category',
          );
          await enqueue((b) => b.insert(hostWorkCategories, indexedCategory));
        }
      }
      await flush();
      await _replaceLibraryProjection(state);
    } else if (scope == 'downloads') {
      await delete(hostDownloads).go();
      for (final task in jsonMaps(value)) {
        final ref = jsonMap(task['ref']);
        await into(hostDownloads).insert(
          HostDownloadsCompanion.insert(
            id: '${task['id']}',
            instanceId: '${ref['instanceId']}',
            workId: '${ref['workId']}',
            payload: jsonEncode(task),
          ),
        );
      }
    } else if (scope.startsWith('history:')) {
      await (delete(hostHistory)..where((t) => t.scope.equals(scope))).go();
      // Preserve the document's exact ordering and duplicate-key failures,
      // but avoid one isolate round trip per history item during detail entry.
      await batch((batch) {
        var position = 0;
        for (final item in value as List) {
          batch.insert(
            hostHistory,
            HostHistoryCompanion.insert(
              scope: scope,
              id: item is String ? item : '${jsonMap(item)['id']}',
              position: position++,
              payload: jsonEncode(item),
            ),
          );
        }
      });
    }
  }

  /// Produces one coherent committed snapshot, including concurrent domain writes.
  /// When supplied, [scopes] limits which documents are read in that snapshot.
  Future<Map<String, dynamic>> snapshot({Set<String>? scopes}) async {
    await _writes;
    return transaction(() async {
      final query = select(hostDocuments);
      if (scopes != null) query.where((row) => row.scope.isIn(scopes));
      return {
        for (final row in await query.get()) row.scope: jsonDecode(row.payload),
      };
    });
  }

  @override
  Future<void> close() async {
    await _libraryChanges.close();
    await _localMediaChanges.close();
    await super.close();
  }
}
