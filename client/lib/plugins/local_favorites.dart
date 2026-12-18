import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../library/host_database.dart';
import '../library/public_snapshot.dart';
import 'group_tree.dart';

/// Host-only metadata. Never stores remote URLs, credentials, or media bodies.
class LocalFavorite {
  LocalFavorite.fromJson(Map<String, dynamic> value)
    : ref = WorkRef(
        '${jsonMap(value['ref'])['instanceId']}',
        '${jsonMap(value['ref'])['id']}',
      ),
      title = '${value['title'] ?? ''}',
      creator = '${value['creator'] ?? ''}',
      sourceName = '${value['sourceName'] ?? ''}',
      pluginId = '${value['pluginId'] ?? ''}',
      savedAt = '${value['savedAt'] ?? ''}',
      starred = value['starred'] != false,
      snapshot = jsonMap(value['snapshot']),
      tags = List.unmodifiable(List<String>.from(value['tags'] as List? ?? [])),
      categoryIds = Set.unmodifiable(
        Set<String>.from(value['categoryIds'] as List? ?? []),
      ),
      trashedFrom = Set.unmodifiable(
        Set<String>.from(value['trashedFrom'] as List? ?? []),
      ),
      trashedAt = value['trashedAt'] as String?,
      cover = value['cover'] as String?,
      coverKind = value['coverKind'] as String?,
      coverEpoch = (value['coverEpoch'] as num?)?.toInt() {
    if (cover != null && !RegExp(r'^[a-f0-9]{64}\.thumb$').hasMatch(cover!)) {
      throw const FormatException('收藏封面记录无效');
    }
  }
  final WorkRef ref;
  final bool starred;
  final Map<String, dynamic> snapshot;
  final String title, creator, sourceName, pluginId, savedAt;
  final List<String> tags;
  final Set<String> categoryIds;
  final Set<String> trashedFrom;
  final String? trashedAt;
  final String? cover;
  final String? coverKind;
  final int? coverEpoch;
  String get key => jsonEncode(ref.toJson());
  Map<String, dynamic> toJson() => {
    'ref': ref.toJson(),
    'title': title,
    'creator': creator,
    'sourceName': sourceName,
    'pluginId': pluginId,
    'savedAt': savedAt,
    'starred': starred,
    'snapshot': snapshot,
    'tags': tags,
    'categoryIds': categoryIds.toList(),
    if (trashedFrom.isNotEmpty) 'trashedFrom': trashedFrom.toList(),
    if (trashedAt != null) 'trashedAt': trashedAt,
    if (cover != null) 'cover': cover,
    if (coverEpoch != null) 'coverEpoch': coverEpoch,
    if (coverKind != null) 'coverKind': coverKind,
  };
}

enum LibraryBatchAction {
  star,
  unstar,
  addCategory,
  removeCategory,
  trash,
  restore,
  remove,
}

class LocalFavoriteStore extends ChangeNotifier {
  LocalFavoriteStore(this.directory, {this.writeFile, this.database});
  final HostDatabase? database;
  final Directory directory;

  /// Test seam for disk-full/failure checks; production uses flushed file IO.
  final Future<void> Function(File, String)? writeFile;
  File get file => File('${directory.path}/favorites.json');
  final Map<String, LocalFavorite> _items = {};
  final Map<String, String> _categories = {};
  final Map<String, String> _categoryParents = {};
  String? _defaultCategoryId;
  int _recycleBinRetentionDays = kDefaultRecycleBinRetentionDays;
  Future<void> _writes = Future.value();
  int _revision = 0;
  int _fileGeneration = 0;
  int? _databaseGeneration;
  int get generation => database?.libraryGeneration ?? _fileGeneration;
  bool _allItemsLoaded = false;
  StreamSubscription<int>? _databaseChanges;
  void _syncDatabaseCache() {
    final db = database;
    if (db == null || _databaseGeneration == db.libraryGeneration) return;
    _items.clear();
    _allItemsLoaded = false;
    _categories
      ..clear()
      ..addAll(db.libraryCategories);
    _categoryParents
      ..clear()
      ..addAll(db.libraryCategoryParents);
    _defaultCategoryId = db.libraryDefaultCategoryId;
    _recycleBinRetentionDays = db.libraryRecycleBinRetentionDays;
    _revision = db.libraryRevision;
    _databaseGeneration = db.libraryGeneration;
  }

  void _materializeItems() {
    _syncDatabaseCache();
    if (database == null || _allItemsLoaded) return;
    _items.clear();
    for (final value in jsonMaps(jsonMap(database!.read('library'))['items'])) {
      final item = LocalFavorite.fromJson(value);
      _items[item.key] = item;
    }
    _allItemsLoaded = true;
  }

  List<LocalFavorite> get items {
    _materializeItems();
    return _items.values.toList().reversed.toList();
  }

  Map<String, String> get categories {
    _syncDatabaseCache();
    return Map.unmodifiable(_categories);
  }

  Map<String, String> get categoryParents {
    _syncDatabaseCache();
    return Map.unmodifiable(_categoryParents);
  }

  GroupTree get categoryTree => GroupTree(categories, categoryParents);

  String? get defaultCategoryId {
    _syncDatabaseCache();
    final id = _defaultCategoryId;
    if (id == null || id.isEmpty) return null;
    final tree = GroupTree(_categories, _categoryParents);
    if (!tree.names.containsKey(id) || tree.isInRecycleBinSubtree(id)) {
      return null;
    }
    return id;
  }

  bool isInRecycleBin(LocalFavorite item) =>
      categoryTree.containsRecycleBin(item.categoryIds);

  int get recycleBinRetentionDays {
    _syncDatabaseCache();
    return _recycleBinRetentionDays;
  }

  LocalFavorite? find(WorkRef ref) {
    _syncDatabaseCache();
    final key = jsonEncode(ref.toJson());
    if (database != null && !_items.containsKey(key)) {
      final value = database!.readLibraryItem(ref);
      if (value != null) _items[key] = LocalFavorite.fromJson(value);
    }
    return _items[key];
  }

  File? coverFile(LocalFavorite favorite) => favorite.cover == null
      ? null
      : File('${directory.path}/covers/${favorite.cover}');

  Future<void> load() async {
    if (database != null) {
      _databaseGeneration = null;
      _syncDatabaseCache();
      _databaseChanges ??= database!.libraryChanges.listen((_) {
        _syncDatabaseCache();
        notifyListeners();
      });
      return;
    }
    final backup = File('${file.path}.bak');
    Map<String, dynamic> read(String raw) {
      final data = jsonMap(jsonDecode(raw));
      if (data['schemaVersion'] != 1) {
        throw UnsupportedError('收藏数据版本不受支持，请更新应用');
      }
      if (data['items'] is! List || data['categories'] is! Map) {
        throw const FormatException('收藏记录损坏');
      }
      for (final item in data['items'] as List) {
        if (item is! Map) throw const FormatException('收藏记录损坏');
        LocalFavorite.fromJson(jsonMap(item));
      }
      return data;
    }

    Map<String, dynamic>? data;
    try {
      if (await file.exists()) data = read(await file.readAsString());
    } on UnsupportedError {
      rethrow;
    } catch (_) {
      if (!await backup.exists()) rethrow;
    }
    if (data == null && await backup.exists()) {
      data = read(await backup.readAsString());
      if (await file.exists()) await file.delete();
      await backup.copy(file.path);
    }
    if (data == null) {
      _fileGeneration++;
      return;
    }
    _items.clear();
    for (final value in jsonMaps(data['items'])) {
      final item = LocalFavorite.fromJson(value);
      _items[item.key] = item;
    }
    _categories
      ..clear()
      ..addAll(jsonMap(data['categories']).map((k, v) => MapEntry(k, '$v')));
    _categoryParents
      ..clear()
      ..addAll(
        jsonMap(data['categoryParents']).map((k, v) => MapEntry(k, '$v')),
      );
    final rawDefault = data['defaultCategoryId'];
    final loadedTree = GroupTree(_categories, _categoryParents);
    _defaultCategoryId =
        rawDefault is String &&
            loadedTree.names.containsKey(rawDefault) &&
            !loadedTree.isInRecycleBinSubtree(rawDefault)
        ? rawDefault
        : null;
    _recycleBinRetentionDays = sanitizeRecycleBinRetentionDays(
      data['recycleBinRetentionDays'],
    );
    _revision = (data['revision'] as num? ?? 0).toInt();
    _fileGeneration++;
  }

  Future<T> _change<T>(
    FutureOr<T> Function(Map<String, LocalFavorite>, Map<String, String>)
    change,
  ) => _changeWithParents((items, categories, _) => change(items, categories));

  Future<T> _changeWithParents<T>(
    FutureOr<T> Function(
      Map<String, LocalFavorite>,
      Map<String, String>,
      Map<String, String>,
    )
    change,
  ) {
    return _serialized(() async {
      if (database != null) await load();
      _materializeItems();
      final items = Map<String, LocalFavorite>.from(_items);
      final categories = Map<String, String>.from(_categories);
      final parents = Map<String, String>.from(_categoryParents);
      final previousDefault = _defaultCategoryId;
      final previousRetention = _recycleBinRetentionDays;
      try {
        final value = await change(items, categories, parents);
        final cleanTree = GroupTree(categories, parents);
        final cleanParents = cleanTree.parents;
        final cleanDefault =
            _defaultCategoryId != null &&
                cleanTree.names.containsKey(_defaultCategoryId) &&
                !cleanTree.isInRecycleBinSubtree(_defaultCategoryId!)
            ? _defaultCategoryId
            : null;
        final cleanRetention = sanitizeRecycleBinRetentionDays(
          _recycleBinRetentionDays,
        );
        await _persist(
          jsonEncode({
            'schemaVersion': 1,
            'revision': _revision + 1,
            'categories': categories,
            if (cleanParents.isNotEmpty) 'categoryParents': cleanParents,
            if (cleanDefault != null) 'defaultCategoryId': cleanDefault,
            if (cleanRetention != kDefaultRecycleBinRetentionDays)
              'recycleBinRetentionDays': cleanRetention,
            'items': items.values.map((v) => v.toJson()).toList(),
          }),
        );
        _items
          ..clear()
          ..addAll(items);
        _categories
          ..clear()
          ..addAll(categories);
        _categoryParents
          ..clear()
          ..addAll(cleanParents);
        _defaultCategoryId = cleanDefault;
        _recycleBinRetentionDays = cleanRetention;
        _revision++;
        if (database == null) _fileGeneration++;
        _databaseGeneration = database?.libraryGeneration;
        _allItemsLoaded = true;
        notifyListeners();
        return value;
      } catch (_) {
        _defaultCategoryId = previousDefault;
        _recycleBinRetentionDays = previousRetention;
        rethrow;
      }
    });
  }

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _writes.then(
      (_) => database == null ? operation() : database!.exclusive(operation),
    );
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _changePreference(
    WorkRef ref,
    ({bool? starred, Set<String>? categoryIds}) Function(
      LocalFavorite? old,
      Map<String, String> categories,
    )
    change,
  ) {
    LocalFavorite apply(
      LocalFavorite old,
      ({bool? starred, Set<String>? categoryIds}) patch,
    ) => LocalFavorite.fromJson({
      ...old.toJson(),
      if (patch.starred != null) 'starred': patch.starred,
      if (patch.categoryIds != null) 'categoryIds': patch.categoryIds!.toList(),
    });
    if (database == null) {
      return _change<void>((items, categories) {
        final old = items[jsonEncode(ref.toJson())];
        final patch = change(old, categories);
        items[old!.key] = apply(old, patch);
      });
    }
    return _serialized(() async {
      if (_databaseGeneration != database!.libraryGeneration) await load();
      final old = find(ref);
      final patch = change(old, _categories);
      final next = apply(old!, patch);
      final committed = await database!.writeLibraryPreferences(
        ref,
        starred: patch.starred,
        categoryIds: patch.categoryIds,
      );
      _items[next.key] = next;
      _revision = committed.revision;
      _databaseGeneration = committed.generation;
      notifyListeners();
    });
  }

  /// One local transaction, with the complete selected range validated before
  /// any record changes. No source operation or media-file deletion is involved.
  Future<void> editMany(
    Iterable<WorkRef> refs, {
    required LibraryBatchAction action,
    String? categoryId,
  }) {
    final keys = refs.map((ref) => jsonEncode(ref.toJson())).toSet();
    if (keys.isEmpty) return Future.value();
    return _serialized(() async {
      await load();
      final document = database != null
          ? jsonMap(database!.read('library'))
          : jsonMap(jsonDecode(await file.readAsString()));
      final items = {
        for (final raw in jsonMaps(document['items']))
          LocalFavorite.fromJson(raw).key: raw,
      };
      final categories = jsonMap(
        document['categories'],
      ).map((k, v) => MapEntry(k, '$v'));
      final parents = jsonMap(
        document['categoryParents'],
      ).map((k, v) => MapEntry(k, '$v'));
      if (action == LibraryBatchAction.trash &&
          !categories.containsKey(kRecycleBinGroupId)) {
        categories[kRecycleBinGroupId] = kRecycleBinGroupName;
      }
      final tree = GroupTree(categories, parents);
      final recycleIds = tree.recycleBinIds;
      if (keys.any((key) => !items.containsKey(key))) {
        throw const FormatException('部分所选作品已变化，请重新选择');
      }
      if ((action == LibraryBatchAction.addCategory ||
              action == LibraryBatchAction.removeCategory) &&
          !categories.containsKey(categoryId)) {
        throw const FormatException('所选分类已不存在，请重新选择');
      }
      for (final key in keys) {
        final raw = items[key]!;
        final old = LocalFavorite.fromJson(raw);
        if (action == LibraryBatchAction.remove) {
          items.remove(key);
          continue;
        }
        if (action == LibraryBatchAction.trash) {
          final previous = old.categoryIds
              .where(
                (id) => !recycleIds.contains(id) && categories.containsKey(id),
              )
              .toList();
          final updated = Map<String, dynamic>.from(raw)
            ..['categoryIds'] = [kRecycleBinGroupId]
            ..['trashedAt'] = DateTime.now().toUtc().toIso8601String();
          if (previous.isNotEmpty) {
            updated['trashedFrom'] = previous;
          } else {
            updated.remove('trashedFrom');
          }
          items[key] = updated;
          continue;
        }
        if (action == LibraryBatchAction.restore) {
          final restored = <String>{
            for (final id in old.categoryIds)
              if (!recycleIds.contains(id) && categories.containsKey(id)) id,
            for (final id in old.trashedFrom)
              if (!recycleIds.contains(id) && categories.containsKey(id)) id,
          };
          final updated = Map<String, dynamic>.from(raw)
            ..['categoryIds'] = restored.toList()
            ..remove('trashedFrom')
            ..remove('trashedAt');
          items[key] = updated;
          continue;
        }
        final nextCategories = {...old.categoryIds};
        if (action == LibraryBatchAction.addCategory) {
          nextCategories.add(categoryId!);
        }
        if (action == LibraryBatchAction.removeCategory) {
          nextCategories.remove(categoryId);
        }
        items[key] = {
          ...raw,
          if (action == LibraryBatchAction.star) 'starred': true,
          if (action == LibraryBatchAction.unstar) 'starred': false,
          'categoryIds': nextCategories.toList(),
        };
      }
      await _persist(
        jsonEncode({
          ...document,
          'categories': categories,
          'revision': _revision + 1,
          'items': items.values.toList(),
        }),
      );
      await load();
      notifyListeners();
    });
  }

  Future<void> _changeStar(WorkRef ref, bool Function(bool) change) =>
      _changePreference(ref, (old, _) {
        if (old == null) throw const FormatException('请先收录作品');
        return (starred: change(old.starred), categoryIds: null);
      });

  Future<void> _persist(String raw) async {
    if (database != null) {
      await database!.write('library', jsonDecode(raw));
      return;
    }
    await directory.create(recursive: true);
    final temp = File('${file.path}.tmp');
    final backup = File('${file.path}.bak');
    if (writeFile != null) {
      await writeFile!(temp, raw);
    } else {
      await temp.writeAsString(raw, flush: true);
    }
    if (await backup.exists()) await backup.delete();
    if (await file.exists()) await file.rename(backup.path);
    try {
      await temp.rename(file.path);
    } catch (_) {
      if (await backup.exists() && !await file.exists()) {
        await backup.rename(file.path);
      }
      rethrow;
    }
    // Retain last committed backup for interruption/corruption recovery.
  }

  Future<void> add(
    SourceWork work,
    SourceInstance source, {
    File? cachedCover,
    int? coverEpoch,
    String? coverKind,
    bool starred = true,
    bool toggleStar = false,
  }) => _change<void>((items, categories) async {
    String? cover;
    if (cachedCover != null &&
        await cachedCover.exists() &&
        await cachedCover.length() <= 8 * 1024 * 1024) {
      cover =
          '${sha256.convert(utf8.encode(jsonEncode(work.ref.toJson())))}.thumb';
      final target = File('${directory.path}/covers/$cover');
      await target.parent.create(recursive: true);
      await cachedCover.copy(target.path);
    }
    final old = items[jsonEncode(work.ref.toJson())];
    final tree = GroupTree(categories, _categoryParents);
    final defaultCat =
        _defaultCategoryId != null &&
            categories.containsKey(_defaultCategoryId) &&
            !tree.isInRecycleBinSubtree(_defaultCategoryId!)
        ? _defaultCategoryId
        : null;
    final List<String> initialCategories;
    final List<String> nextTrashedFrom;
    if (old == null) {
      initialCategories = defaultCat == null ? const [] : [defaultCat];
      nextTrashedFrom = const [];
    } else if (tree.containsRecycleBin(old.categoryIds)) {
      // Re-collecting a trashed work restores it out of the Recycle Bin.
      final restored = {
        for (final id in old.trashedFrom)
          if (categories.containsKey(id) && !tree.isInRecycleBinSubtree(id)) id,
      };
      if (restored.isEmpty && defaultCat != null) restored.add(defaultCat);
      initialCategories = restored.toList();
      nextTrashedFrom = const [];
    } else {
      initialCategories = old.categoryIds.toList();
      nextTrashedFrom = old.trashedFrom.toList();
    }
    final item = LocalFavorite.fromJson({
      'ref': work.ref.toJson(),
      'title': work.data['title'] == null
          ? old?.title ?? work.title
          : work.title,
      'creator':
          work.creator['displayName'] ??
          work.creator['name'] ??
          old?.creator ??
          '',
      'tags': work.data['tags'] == null ? old?.tags ?? work.tags : work.tags,
      'sourceName': source.name,
      'pluginId': source.pluginId,
      'savedAt': old?.savedAt ?? DateTime.now().toUtc().toIso8601String(),
      'starred': toggleStar
          ? !(old?.starred ?? false)
          : old?.starred ?? starred,
      'snapshot': {
        ...?old?.snapshot,
        ...workSnapshot(work),
        if (work.creator.isEmpty && old != null)
          'creator': old.snapshot['creator'],
        if (work.assets.isEmpty && old != null)
          'assets': old.snapshot['assets'] ?? [],
      },
      'categoryIds': initialCategories,
      if (nextTrashedFrom.isNotEmpty) 'trashedFrom': nextTrashedFrom,
      'cover': cover ?? old?.cover,
      'coverEpoch': cover != null ? coverEpoch : old?.coverEpoch,
      'coverKind': cover != null ? coverKind : old?.coverKind,
    });
    items[item.key] = item;
  });
  Future<void> setStar(WorkRef ref, bool value) =>
      _changeStar(ref, (_) => value);
  Future<void> toggleStar(WorkRef ref) => _changeStar(ref, (value) => !value);

  /// Retains a newly authorized visible cover without rewriting work metadata.
  Future<bool> cacheCover(
    WorkRef ref,
    File file, {
    required String kind,
    required int epoch,
    required bool Function() isCurrent,
  }) => _serialized(() async {
    if (!isCurrent()) return false;
    final old = find(ref);
    if (old == null ||
        !await file.exists() ||
        await file.length() > 8 * 1024 * 1024) {
      return false;
    }
    final token =
        '${sha256.convert(utf8.encode(jsonEncode([ref.toJson(), epoch, DateTime.now().microsecondsSinceEpoch, Random.secure().nextInt(1 << 32)])))}.thumb';
    final target = File('${directory.path}/covers/$token');
    await target.parent.create(recursive: true);
    var committed = false;
    try {
      await file.copy(target.path);
      if (!isCurrent()) return false;
      final next = LocalFavorite.fromJson({
        ...old.toJson(),
        'cover': token,
        'coverKind': kind,
        'coverEpoch': epoch,
      });
      if (database case final db?) {
        final result = await db.writeLibraryPreferences(
          ref,
          cover: (token: token, kind: kind, epoch: epoch),
        );
        _revision = result.revision;
        _databaseGeneration = result.generation;
      } else {
        await _persist(
          jsonEncode({
            'schemaVersion': 1,
            'revision': _revision + 1,
            'categories': _categories,
            if (_categoryParents.isNotEmpty)
              'categoryParents': _categoryParents,
            if (_defaultCategoryId != null)
              'defaultCategoryId': _defaultCategoryId,
            if (_recycleBinRetentionDays != kDefaultRecycleBinRetentionDays)
              'recycleBinRetentionDays': _recycleBinRetentionDays,
            'items': [
              for (final item in _items.values)
                (item.key == old.key ? next : item).toJson(),
            ],
          }),
        );
        _revision++;
        _fileGeneration++;
      }
      committed = true;
      _items[old.key] = next;
      notifyListeners();
      return true;
    } finally {
      if (!committed && await target.exists()) await target.delete();
    }
  });

  Future<void> reload() async {
    await load();
    notifyListeners();
  }

  Future<void> remove(WorkRef ref) => _change<void>((items, _) {
    items.remove(jsonEncode(ref.toJson()));
  });

  Future<void> moveToRecycleBin(WorkRef ref, {DateTime? now}) =>
      _changeWithParents<void>((items, categories, parents) {
        final key = jsonEncode(ref.toJson());
        final old = items[key];
        if (old == null) return;
        if (!categories.containsKey(kRecycleBinGroupId)) {
          categories[kRecycleBinGroupId] = kRecycleBinGroupName;
        }
        final recycleIds = GroupTree(categories, parents).recycleBinIds;
        final previous = old.categoryIds
            .where(
              (id) => !recycleIds.contains(id) && categories.containsKey(id),
            )
            .toList();
        final nextJson = Map<String, dynamic>.from(old.toJson())
          ..['categoryIds'] = [kRecycleBinGroupId]
          ..['trashedAt'] = (now ?? DateTime.now()).toUtc().toIso8601String();
        if (previous.isNotEmpty) {
          nextJson['trashedFrom'] = previous;
        } else {
          nextJson.remove('trashedFrom');
        }
        items[key] = LocalFavorite.fromJson(nextJson);
      });

  Future<void> restoreFromRecycleBin(WorkRef ref) =>
      _changeWithParents<void>((items, categories, parents) {
        final key = jsonEncode(ref.toJson());
        final old = items[key];
        if (old == null) return;
        final recycleIds = GroupTree(categories, parents).recycleBinIds;
        final restored = <String>{
          for (final id in old.categoryIds)
            if (!recycleIds.contains(id) && categories.containsKey(id)) id,
          for (final id in old.trashedFrom)
            if (!recycleIds.contains(id) && categories.containsKey(id)) id,
        };
        final nextJson = Map<String, dynamic>.from(old.toJson())
          ..['categoryIds'] = restored.toList()
          ..remove('trashedFrom')
          ..remove('trashedAt');
        items[key] = LocalFavorite.fromJson(nextJson);
      });

  Future<void> setRecycleBinRetentionDays(int days, {DateTime? now}) async {
    final normalized = sanitizeRecycleBinRetentionDays(days);
    await _changeWithParents<void>((items, categories, parents) {
      _recycleBinRetentionDays = normalized;
      if (normalized <= 0) return;
      final recycleIds = GroupTree(categories, parents).recycleBinIds;
      final expired = [
        for (final entry in items.entries)
          if (entry.value.categoryIds.any(recycleIds.contains) &&
              isRecycleBinItemExpired(
                entry.value.trashedAt,
                normalized,
                now: now,
              ))
            entry.key,
      ];
      for (final key in expired) {
        items.remove(key);
      }
    });
  }

  Future<int> purgeExpiredRecycleBin({DateTime? now}) async {
    _syncDatabaseCache();
    _materializeItems();
    final retention = _recycleBinRetentionDays;
    final tree = GroupTree(_categories, _categoryParents);
    final recycleIds = tree.recycleBinIds;
    final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();
    var needsWrite = false;
    for (final item in _items.values) {
      if (!item.categoryIds.any(recycleIds.contains)) continue;
      if (item.trashedAt == null ||
          isRecycleBinItemExpired(item.trashedAt, retention, now: now)) {
        needsWrite = true;
        break;
      }
    }
    if (!needsWrite) return 0;
    return _changeWithParents<int>((items, categories, parents) {
      final ids = GroupTree(categories, parents).recycleBinIds;
      final toRemove = <String>[];
      for (final entry in items.entries.toList()) {
        final item = entry.value;
        if (!item.categoryIds.any(ids.contains)) continue;
        if (item.trashedAt == null) {
          // Stamp legacy Recycle Bin records so their countdown starts safely.
          items[entry.key] = LocalFavorite.fromJson({
            ...item.toJson(),
            'trashedAt': timestamp,
          });
          continue;
        }
        if (isRecycleBinItemExpired(item.trashedAt, retention, now: now)) {
          toRemove.add(entry.key);
        }
      }
      for (final key in toRemove) {
        items.remove(key);
      }
      return toRemove.length;
    });
  }

  Future<int> emptyRecycleBin() =>
      _changeWithParents<int>((items, categories, parents) {
        final recycleIds = GroupTree(categories, parents).recycleBinIds;
        final toDelete = [
          for (final entry in items.entries)
            if (entry.value.categoryIds.any(recycleIds.contains)) entry.key,
        ];
        for (final key in toDelete) {
          items.remove(key);
        }
        return toDelete.length;
      });

  Future<void> setDefaultCategory(String? id) =>
      _changeWithParents<void>((_, categories, parents) {
        if (id == null || id.isEmpty) {
          _defaultCategoryId = null;
          return;
        }
        final tree = GroupTree(categories, parents);
        if (isBuiltInSystemGroupId(id) || tree.isInRecycleBinSubtree(id)) {
          throw const FormatException('系统分组不可设为默认分组');
        }
        if (!categories.containsKey(id)) {
          throw const FormatException('分类已不存在');
        }
        _defaultCategoryId = id;
      });
  Future<void> setCategories(WorkRef ref, Set<String> ids) {
    final selected = Set<String>.of(ids);
    return _changePreference(ref, (old, categories) {
      _validateCategories(old, selected, categories);
      return (starred: null, categoryIds: selected);
    });
  }

  Future<void> setCategory(WorkRef ref, String id, bool selected) =>
      _changePreference(ref, (old, categories) {
        _validateCategories(old, {id}, categories);
        final ids = {...old!.categoryIds};
        if (selected) {
          ids.add(id);
        } else {
          ids.remove(id);
        }
        return (starred: null, categoryIds: ids);
      });

  void _validateCategories(
    LocalFavorite? old,
    Set<String> ids,
    Map<String, String> categories,
  ) {
    if (!ids.every(categories.containsKey)) {
      throw const FormatException('分类已被删除，请重新选择');
    }
    if (old == null) throw const FormatException('此内容尚未加入本地收藏');
  }

  String _name(
    String value,
    Map<String, String> categories,
    Map<String, String> parents, {
    String? parentId,
    String? except,
  }) {
    final name = value.trim();
    if (name.isEmpty || name.length > 64) {
      throw const FormatException('分类名称需要 1–64 个字符');
    }
    if (GroupTree(
      categories,
      parents,
    ).hasDuplicateSiblingName(name, parentId, exceptId: except)) {
      throw const FormatException('已有同名分类');
    }
    return name;
  }

  Future<void> ensureDefaultGroups() async {
    _syncDatabaseCache();
    if (_categories.containsKey(kRecycleBinGroupId)) return;
    if (GroupTree(
      _categories,
      _categoryParents,
    ).hasDuplicateSiblingName(kRecycleBinGroupName, null)) {
      return;
    }
    await _changeWithParents<void>((_, categories, parents) {
      if (categories.containsKey(kRecycleBinGroupId)) return;
      if (GroupTree(
        categories,
        parents,
      ).hasDuplicateSiblingName(kRecycleBinGroupName, null)) {
        return;
      }
      categories[kRecycleBinGroupId] = kRecycleBinGroupName;
    });
  }

  Future<String> createCategory(String name, {String? parentId}) =>
      _changeWithParents((_, categories, parents) {
        if (parentId != null && !categories.containsKey(parentId)) {
          throw const FormatException('父分组已不存在');
        }
        final id = List.generate(
          16,
          (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        categories[id] = _name(name, categories, parents, parentId: parentId);
        if (parentId != null) parents[id] = parentId;
        return id;
      });

  Future<void> renameCategory(String id, String name) =>
      _changeWithParents<void>((_, categories, parents) {
        if (isBuiltInSystemGroupId(id)) {
          throw const FormatException('系统分组「回收站」不可重命名');
        }
        if (!categories.containsKey(id)) throw const FormatException('分类已不存在');
        categories[id] = _name(
          name,
          categories,
          parents,
          parentId: parents[id],
          except: id,
        );
      });

  Future<void> moveCategory(String id, String? parentId) =>
      _changeWithParents<void>((_, categories, parents) {
        if (isBuiltInSystemGroupId(id)) {
          throw const FormatException('系统分组「回收站」不可移动');
        }
        if (!categories.containsKey(id)) throw const FormatException('分类已不存在');
        final tree = GroupTree(categories, parents);
        if (!tree.canReparent(id, parentId)) {
          throw const FormatException('不能移动到自身或子分组下');
        }
        if (tree.hasDuplicateSiblingName(
          categories[id]!,
          parentId,
          exceptId: id,
        )) {
          throw const FormatException('目标分组下已有同名分类');
        }
        if (parentId == null) {
          parents.remove(id);
        } else {
          parents[id] = parentId;
        }
      });

  Future<void> deleteCategory(String id) =>
      _changeWithParents<void>((items, categories, parents) {
        if (isBuiltInSystemGroupId(id)) {
          throw const FormatException('系统分组「回收站」不可删除');
        }
        final oldParent = parents.remove(id);
        categories.remove(id);
        for (final entry in parents.entries.toList()) {
          if (entry.value == id) {
            if (oldParent != null && categories.containsKey(oldParent)) {
              parents[entry.key] = oldParent;
            } else {
              parents.remove(entry.key);
            }
          }
        }
        for (final item in items.values.toList()) {
          if (item.categoryIds.contains(id)) {
            items[item.key] = LocalFavorite.fromJson({
              ...item.toJson(),
              'categoryIds': item.categoryIds.where((v) => v != id).toList(),
            });
          }
        }
      });

  Future<LocalFavoritePage> page(
    LibraryListQuery query, {
    LibraryListCursor? after,
    int limit = 60,
  }) async {
    if (database != null) {
      final page = await database!.libraryPage(
        query,
        after: after,
        limit: limit,
      );
      return LocalFavoritePage(
        page.records.map(LocalFavorite.fromJson).toList(),
        page.total,
        page.generation,
        page.next,
      );
    }
    if (limit < 1 || limit > 200) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
    if (after != null &&
        (!identical(after.owner, this) ||
            after.generation != generation ||
            after.queryKey != query.key)) {
      throw const StaleLibraryListCursor();
    }
    final source =
        _items.values.any((item) => item.ref.instanceId == query.sourceId)
        ? query.sourceId
        : null;
    final tree = GroupTree(_categories, _categoryParents);
    final wantsStarredGroup = query.categories.contains(kStarredGroupId);
    final rawQueryCategories = query.categories
        .where((id) => !isStarredGroupId(id))
        .toSet();
    final targetsRecycleBin =
        rawQueryCategories.isNotEmpty &&
        rawQueryCategories.any(tree.isInRecycleBinSubtree);
    final recycleIds = tree.recycleBinIds;
    final valid = tree.expandSelection(rawQueryCategories);
    final selected = _items.values.indexed.where((entry) {
      final item = entry.$2;
      final inRecycleBin = item.categoryIds.any(recycleIds.contains);
      if (!targetsRecycleBin && inRecycleBin) return false;
      final creator = jsonMap(item.snapshot['creator']);
      return (query.instanceId == null ||
              item.ref.instanceId == query.instanceId) &&
          (source == null || item.ref.instanceId == source) &&
          (!wantsStarredGroup || item.starred) &&
          (query.starred == LibraryStarFilter.ignore ||
              item.starred == (query.starred == LibraryStarFilter.include)) &&
          (query.author == null ||
              '${item.ref.instanceId}:${creator['lookupKey'] ?? creator['id'] ?? ''}' ==
                  query.author) &&
          (valid.isEmpty ||
              valid.any(
                (id) => id.isEmpty
                    ? item.categoryIds.isEmpty
                    : item.categoryIds.contains(id),
              )) &&
          '${item.title} ${item.creator} ${item.tags.join(' ')} ${item.ref.id}'
              .toLowerCase()
              .contains(query.text.toLowerCase());
    }).toList();
    String key(LocalFavorite item) =>
        query.sort == LibraryListSort.title ? item.title : item.savedAt;
    int compare((int, LocalFavorite) a, (int, LocalFavorite) b) {
      var order = key(a.$2).compareTo(key(b.$2));
      if (query.sort == LibraryListSort.newest) order = -order;
      return order == 0 ? b.$1.compareTo(a.$1) : order;
    }

    selected.sort(compare);
    final total = selected.length;
    final remaining = selected
        .where((entry) {
          if (after == null) return true;
          final order = key(entry.$2).compareTo(after.sortKey);
          return (query.sort == LibraryListSort.newest
                  ? order < 0
                  : order > 0) ||
              (order == 0 && entry.$1 < after.position);
        })
        .take(limit + 1)
        .toList();
    final visible = remaining.take(limit).toList();
    final last = visible.lastOrNull;
    return LocalFavoritePage(
      visible.map((v) => v.$2).toList(),
      total,
      generation,
      remaining.length <= limit || last == null
          ? null
          : LibraryListCursor(
              this,
              query.key,
              generation,
              key(last.$2),
              last.$1,
            ),
    );
  }

  Future<LibraryListOptions> listOptions() async {
    if (database != null) return database!.libraryListOptions();
    return LibraryListOptions(
      sources: {for (final item in items) item.ref.instanceId: item.sourceName},
      authors: {
        for (final item in items)
          if ('${jsonMap(item.snapshot['creator'])['lookupKey'] ?? jsonMap(item.snapshot['creator'])['id'] ?? ''}'
              .isNotEmpty)
            '${item.ref.instanceId}:${jsonMap(item.snapshot['creator'])['lookupKey'] ?? jsonMap(item.snapshot['creator'])['id']}':
                '${item.creator} · ${item.sourceName}',
      },
      categories: categories,
    );
  }

  @override
  void dispose() {
    _databaseChanges?.cancel();
    super.dispose();
  }
}

class LocalFavoritePage {
  const LocalFavoritePage(this.items, this.total, this.generation, this.next);
  final List<LocalFavorite> items;
  final int total, generation;
  final LibraryListCursor? next;
}
