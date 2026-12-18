import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../library/host_database.dart';
import 'group_tree.dart';
import 'mixed_creator_preferences.dart';
import 'mixed_browse_scheme.dart';

String creatorUuid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String publicCreatorUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (value.length > 4096 ||
      uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.queryParameters.keys.any(
        (k) => RegExp(
          r'(token|secret|password|cookie|authorization|api.?key|signature|signed|credential|csrf|bearer|session|x-amz-|expires)',
          caseSensitive: false,
        ).hasMatch(k),
      )) {
    throw const FormatException('请填写不含凭据的公开作者主页链接');
  }
  return uri.removeFragment().toString();
}

class CreatorAccount {
  CreatorAccount.fromJson(Map<String, dynamic> value)
    : id = '${value['id']}',
      instanceId = '${value['instanceId'] ?? ''}',
      creatorId = '${value['creatorId'] ?? ''}',
      namespace = '${value['namespace'] ?? ''}',
      accountId = '${value['accountId'] ?? ''}',
      name = '${value['name'] ?? ''}',
      url = value['url'] == null || value['url'] == ''
          ? ''
          : publicCreatorUrl('${value['url']}'),
      status = '${value['status'] ?? 'ready'}',
      origin = '${value['origin'] ?? 'manual'}',
      previousCreatorIds = List<String>.unmodifiable(
        List<String>.from(value['previousCreatorIds'] as List? ?? []),
      ),
      verified = value['verified'] == true,
      shared = value['shared'] == true;
  final String id,
      instanceId,
      creatorId,
      namespace,
      accountId,
      name,
      url,
      status,
      origin;
  final bool verified, shared;
  final List<String> previousCreatorIds;
  bool get bound => instanceId.isNotEmpty && creatorId.isNotEmpty;
  CreatorRef get ref => CreatorRef(instanceId, creatorId);
  // Import eligibility compares the same accounts across many cards. Identity
  // fields are final and edits create a new account with its own key.
  late final String identityKey = jsonEncode(
    verified && namespace.isNotEmpty
        ? [namespace, accountId]
        : [instanceId, creatorId.isEmpty ? url : creatorId],
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'instanceId': instanceId,
    'creatorId': creatorId,
    'namespace': namespace,
    'accountId': accountId,
    'name': name,
    'url': url,
    'status': status,
    'origin': origin,
    'previousCreatorIds': previousCreatorIds,
    'verified': verified,
    'shared': shared,
  };
  CreatorAccount copy(Map<String, dynamic> changes) =>
      CreatorAccount.fromJson({...toJson(), ...changes});
}

typedef MixedAccountSnapshot = ({String creatorId, CreatorAccount account});

enum CreatorImageKind {
  avatar,
  header;

  String get accountField => switch (this) {
    avatar => 'avatarAccountId',
    header => 'headerAccountId',
  };
}

String? _imageAccountId(Map<String, dynamic> value, String field) {
  final id = value[field];
  return id is String &&
          jsonMaps(value['accounts']).any((account) => account['id'] == id)
      ? id
      : null;
}

class LibraryCreator {
  LibraryCreator.fromJson(Map<String, dynamic> value)
    : id = '${value['id']}',
      name = '${value['name']}',
      aliases = List<String>.from(value['aliases'] as List? ?? []),
      accounts = jsonMaps(
        value['accounts'],
      ).map(CreatorAccount.fromJson).toList(),
      manualEdits = jsonMaps(value['manualEdits'])
          .take(50)
          .map(
            (v) => <String, dynamic>{
              'at': '${v['at'] ?? ''}',
              'fields': List<String>.from(v['fields'] as List? ?? []),
            },
          )
          .toList(),
      primaryAccount = value['primaryAccount'] as String?,
      avatarAccountId = _imageAccountId(value, 'avatarAccountId'),
      headerAccountId = _imageAccountId(value, 'headerAccountId'),
      manualName = value['manualName'] == true,
      mappings = jsonMaps(value['mappings'])
          .map(
            (v) => <String, dynamic>{
              for (final key in [
                'provider',
                'namespace',
                'recordId',
                'name',
                'updatedAt',
                'deleted',
                'banned',
              ])
                if (v.containsKey(key)) key: v[key],
            },
          )
          .toList(),
      rejected = Set<String>.from(value['rejected'] as List? ?? []),
      rejectedIdentities = Set<String>.from(
        value['rejectedIdentities'] as List? ?? [],
      ),
      groupIds = Set<String>.unmodifiable(
        Set<String>.from(value['groupIds'] as List? ?? []),
      ),
      trashedFrom = Set<String>.unmodifiable(
        Set<String>.from(value['trashedFrom'] as List? ?? []),
      ),
      trashedAt = value['trashedAt'] as String?,
      starred = value['starred'] == true,
      checkedAt = value['checkedAt'] as String?,
      mappingAttemptFailed = value['mappingAttemptFailed'] == true,
      warning = value['warning'] as String?;
  final String id, name;
  final List<String> aliases;
  final List<CreatorAccount> accounts;
  final List<Map<String, dynamic>> manualEdits;
  final String? primaryAccount,
      avatarAccountId,
      headerAccountId,
      trashedAt,
      checkedAt,
      warning;
  final bool manualName, mappingAttemptFailed, starred;
  final List<Map<String, dynamic>> mappings;
  final Set<String> rejected, rejectedIdentities, groupIds, trashedFrom;
  CreatorAccount? get primaryDisplayAccount =>
      accounts.where((a) => a.id == primaryAccount).firstOrNull ??
      accounts.where((a) => a.bound).firstOrNull;
  CreatorAccount? imageAccount(CreatorImageKind kind) {
    final id = kind == CreatorImageKind.avatar
        ? avatarAccountId
        : headerAccountId;
    return accounts.where((a) => a.id == id).firstOrNull ??
        primaryDisplayAccount;
  }

  bool acceptsAutoAccount(CreatorAccount account) =>
      !rejected.contains(account.url) &&
      !rejectedIdentities.contains(account.identityKey);
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'aliases': aliases,
    'accounts': accounts.map((v) => v.toJson()).toList(),
    'manualEdits': manualEdits,
    'primaryAccount': primaryAccount,
    if (avatarAccountId != null) 'avatarAccountId': avatarAccountId,
    if (headerAccountId != null) 'headerAccountId': headerAccountId,
    'manualName': manualName,
    'mappings': mappings,
    'rejected': rejected.toList(),
    'rejectedIdentities': rejectedIdentities.toList(),
    if (groupIds.isNotEmpty) 'groupIds': groupIds.toList(),
    if (trashedFrom.isNotEmpty) 'trashedFrom': trashedFrom.toList(),
    if (trashedAt != null) 'trashedAt': trashedAt,
    if (starred) 'starred': true,
    'checkedAt': checkedAt,
    if (mappingAttemptFailed) 'mappingAttemptFailed': true,
    'warning': warning,
  };
  LibraryCreator copy(Map<String, dynamic> changes) =>
      LibraryCreator.fromJson({...toJson(), ...changes});
}

/// Host-only author metadata. Every mutation commits before changing memory.
class CreatorLibraryStore extends ChangeNotifier {
  CreatorLibraryStore(
    this.directory, {
    this.writeFile,
    this.database,
    this.onCreatorAdded,
  });
  final void Function(String id, Map<String, dynamic>? selectedMapping)?
  onCreatorAdded;
  bool get mapNewCreators => _settings['mapNewCreators'] != false;
  final HostDatabase? database;
  final Directory directory;
  final Future<void> Function(File, String)? writeFile;
  File get file => File('${directory.path}/creators.json');
  Map<String, LibraryCreator> _items = {};
  Map<String, dynamic> _settings = {};
  Map<String, dynamic>? _undo;
  Future<void> _writes = Future.value();
  int _revision = 0;
  int? _databaseGeneration;
  bool _databaseUndoAvailable = false;
  List<LibraryCreator> get items => _items.values.toList();
  Map<String, dynamic> get settings => Map.unmodifiable(_settings);
  Map<String, String> get groups =>
      jsonMap(_settings['creatorGroups']).map((k, v) => MapEntry(k, '$v'));
  Map<String, String> get groupParents => jsonMap(
    _settings['creatorGroupParents'],
  ).map((k, v) => MapEntry(k, '$v'));
  GroupTree get groupTree => GroupTree(groups, groupParents);
  String? get defaultGroupId {
    final raw = _settings['defaultCreatorGroupId'];
    if (raw is! String || raw.isEmpty) return null;
    final tree = groupTree;
    if (!tree.names.containsKey(raw) || tree.isInRecycleBinSubtree(raw)) {
      return null;
    }
    return raw;
  }

  bool isInRecycleBin(LibraryCreator creator) =>
      groupTree.containsRecycleBin(creator.groupIds);

  int get recycleBinRetentionDays =>
      sanitizeRecycleBinRetentionDays(_settings['recycleBinRetentionDays']);
  bool get canUndo => database == null ? _undo != null : _databaseUndoAvailable;
  LibraryCreator? find(String id) => _items[id];
  LibraryCreator? forRef(CreatorRef ref) {
    for (final creator in _items.values) {
      for (final account in creator.accounts) {
        if (account.bound &&
            account.instanceId == ref.instanceId &&
            (account.creatorId == ref.id ||
                account.previousCreatorIds.contains(ref.id))) {
          return creator;
        }
      }
    }
    return null;
  }

  LibraryCreator? owner(CreatorAccount account, {String? except}) {
    final key = account.identityKey;
    for (final creator in _items.values) {
      if (creator.id == except) continue;
      for (final candidate in creator.accounts) {
        if (candidate.identityKey == key) return creator;
      }
    }
    return null;
  }

  Map<String, dynamic> _snapshot() => {
    'items': items.map((v) => v.toJson()).toList(),
    'settings': _settings,
  };
  Map<String, LibraryCreator> _decodeItems(Map<String, dynamic> value) {
    if (value['items'] is! List) throw const FormatException('作者库记录损坏');
    final result = <String, LibraryCreator>{};
    for (final raw in value['items'] as List) {
      if (raw is! Map) throw const FormatException('作者库记录损坏');
      final item = LibraryCreator.fromJson(jsonMap(raw));
      if (item.id.isEmpty ||
          item.name.trim().isEmpty ||
          result.containsKey(item.id)) {
        throw const FormatException('作者库记录损坏');
      }
      result[item.id] = item;
    }
    return result;
  }

  Future<void> load() async {
    if (database != null) {
      final data = jsonMap(database!.read('creators'));
      _items = _decodeItems(data);
      _settings = jsonMap(data['settings']);
      _undo = data['undo'] == null ? null : jsonMap(data['undo']);
      _revision = (data['revision'] as num? ?? 0).toInt();
      _databaseGeneration = database!.creatorsGeneration;
      _databaseUndoAvailable = _undo != null;
      return;
    }
    final backup = File('${file.path}.bak');
    Map<String, dynamic>? data;
    Map<String, dynamic> read(String raw) {
      final value = jsonMap(jsonDecode(raw));
      if (value['schemaVersion'] != 1) {
        throw UnsupportedError('作者库版本不受支持，请更新应用');
      }
      _decodeItems(value);
      if (value['undo'] != null) _decodeItems(jsonMap(value['undo']));
      return value;
    }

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
    if (data == null) return;
    _items = _decodeItems(data);
    _settings = jsonMap(data['settings']);
    _undo = data['undo'] == null ? null : jsonMap(data['undo']);
    _revision = (data['revision'] as num? ?? 0).toInt();
  }

  Future<T> _change<T>(
    T Function(Map<String, LibraryCreator>, Map<String, dynamic>) change, {
    bool undoable = true,
    bool recordManual = true,
    bool preserveUndo = false,
    bool skipUnchanged = false,
  }) {
    return _serialized(() async {
      if (database != null) await load();
      final next = Map<String, LibraryCreator>.from(_items),
          settings = Map<String, dynamic>.from(_settings);
      final previous = _snapshot();
      final result = change(next, settings);
      if (skipUnchanged &&
          jsonEncode({
                'items': next.values.map((v) => v.toJson()).toList(),
                'settings': settings,
              }) ==
              jsonEncode(previous)) {
        return result;
      }
      if (undoable && recordManual) {
        for (final item in next.values.toList()) {
          next[item.id] = _recordManual(_items[item.id], item);
        }
      }

      if (undoable &&
          jsonEncode({
                'items': next.values.map((v) => v.toJson()).toList(),
                'settings': settings,
              }) ==
              jsonEncode(previous)) {
        return result;
      }
      final undo = undoable
          ? previous
          : preserveUndo
          ? _undo
          : null;
      final raw = jsonEncode({
        'schemaVersion': 1,
        'revision': _revision + 1,
        'items': next.values.map((v) => v.toJson()).toList(),
        'settings': settings,
        'undo': undo,
      });
      if (database != null) {
        await database!.write('creators', jsonDecode(raw));
      } else {
        await directory.create(recursive: true);
        final temp = File('${file.path}.tmp'),
            backup = File('${file.path}.bak');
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
      }
      _items = next;
      _settings = settings;
      _undo = undo;
      _revision++;
      _databaseGeneration = database?.creatorsGeneration;
      _databaseUndoAvailable = undo != null;
      notifyListeners();
      return result;
    });
  }

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _writes.then(
      (_) => database == null ? operation() : database!.exclusive(operation),
    );
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  LibraryCreator _recordManual(LibraryCreator? old, LibraryCreator next) {
    final before = old?.toJson() ?? <String, dynamic>{};
    final after = next.toJson();
    final fields =
        [
              'name',
              'aliases',
              'accounts',
              'primaryAccount',
              'avatarAccountId',
              'headerAccountId',
              'rejected',
              'rejectedIdentities',
            ]
            .where((key) => jsonEncode(before[key]) != jsonEncode(after[key]))
            .toList();
    return fields.isEmpty
        ? next
        : next.copy({
            'manualEdits': [
              {
                'at': DateTime.now().toUtc().toIso8601String(),
                'fields': fields,
              },
              ...next.manualEdits,
            ].take(50).toList(),
          });
  }

  Future<void> _changeCreators(
    Map<String, LibraryCreator> Function(Map<String, LibraryCreator>) change,
  ) {
    if (database == null) {
      return _change<void>((items, _) {
        items.addAll(change(items));
      });
    }
    return _serialized(() async {
      if (_databaseGeneration != database!.creatorsGeneration) await load();
      final changed = change(_items);
      final updates = <String, LibraryCreator>{};
      final patches = <String, Map<String, dynamic>>{};
      for (final entry in changed.entries) {
        final old = _require(_items, entry.key);
        final next = _recordManual(old, entry.value);
        final before = old.toJson(), after = next.toJson();
        final patch = <String, dynamic>{
          for (final key in {...before.keys, ...after.keys})
            if (jsonEncode(before[key]) != jsonEncode(after[key]))
              key: after[key],
        };
        if (patch.isEmpty) continue;
        if (patch.containsKey('accounts')) {
          final previous = {for (final a in old.accounts) a.id: a.toJson()};
          patch['accounts'] = [
            for (final account in next.accounts)
              {
                'id': account.id,
                for (final field in account.toJson().entries)
                  if (jsonEncode(previous[account.id]?[field.key]) !=
                      jsonEncode(field.value))
                    field.key: field.value,
              },
          ];
        }
        updates[entry.key] = next;
        patches[entry.key] = patch;
      }
      if (patches.isEmpty) return;
      final committed = await database!.writeCreatorChanges(patches);
      _items.addAll(updates);
      _revision = committed.revision;
      _databaseGeneration = committed.generation;
      // The full undo remains in the database. A subsequent domain operation,
      // including undo(), loads it before use rather than copying it here.
      _undo = null;
      _databaseUndoAvailable = true;
      notifyListeners();
    });
  }

  Future<void> reload() async {
    await load();
    notifyListeners();
  }

  /// Reports admission after commit. A chosen record represents an explicit
  /// mapping action even when automatic admission mapping is disabled.
  String? _validDefaultGroupId(Map<String, dynamic> settings) {
    final raw = settings['defaultCreatorGroupId'];
    if (raw is! String || raw.isEmpty) return null;
    final tree = GroupTree(_readGroups(settings), _readGroupParents(settings));
    if (!tree.names.containsKey(raw) || tree.isInRecycleBinSubtree(raw)) {
      return null;
    }
    return raw;
  }

  Future<LibraryCreator> add(
    String name, {
    Map<String, dynamic>? selectedMapping,
  }) async {
    final creator = await _change((items, settings) {
      if (name.trim().isEmpty) throw const FormatException('请输入作者名称');
      final defaultId = _validDefaultGroupId(settings);
      final value = LibraryCreator.fromJson({
        'id': creatorUuid(),
        'name': name.trim(),
        if (defaultId != null) 'groupIds': [defaultId],
        if (selectedMapping != null) 'mappings': [selectedMapping],
      });
      items[value.id] = value;
      return value;
    });
    if (mapNewCreators || selectedMapping != null) {
      onCreatorAdded?.call(creator.id, selectedMapping);
    }
    return creator;
  }

  LibraryCreator _require(Map<String, LibraryCreator> items, String id) =>
      items[id] ?? (throw const FormatException('作者已移除'));
  Future<void> rename(String id, String name) => _changeCreators((items) {
    if (name.trim().isEmpty) throw const FormatException('请输入作者名称');
    final c = _require(items, id);
    return {
      id: c.copy({'name': name.trim(), 'manualName': true}),
    };
  });
  Future<void> update(String id, Map<String, dynamic> changes) =>
      _change<void>((items, _) {
        items[id] = _require(items, id).copy(changes);
      });
  Future<void> setImageAccount(
    String id,
    CreatorImageKind kind,
    String? accountId, {
    CreatorAccount? expectedAccount,
    bool Function()? isCurrent,
  }) => _change<void>((items, _) {
    final creator = _require(items, id);
    final account = creator.accounts
        .where((a) => a.id == accountId)
        .firstOrNull;
    if (isCurrent?.call() == false ||
        (accountId != null &&
            (account == null ||
                !account.bound ||
                (expectedAccount != null &&
                    jsonEncode(account.toJson()) !=
                        jsonEncode(expectedAccount.toJson()))))) {
      throw const FormatException('账号关联已变化，请重新选择。');
    }
    items[id] = creator.copy({kind.accountField: accountId});
  }, skipUnchanged: true);
  bool canAutoMerge(LibraryCreator target, LibraryCreator other) =>
      _canAutoMerge(target, other, groupTree);

  bool _canAutoMerge(
    LibraryCreator target,
    LibraryCreator other,
    GroupTree tree,
  ) {
    if (target.id == other.id) return false;
    if (target.trashedAt != null || other.trashedAt != null) return false;
    if (tree.containsRecycleBin(target.groupIds) ||
        tree.containsRecycleBin(other.groupIds)) {
      return false;
    }
    for (final a in target.accounts) {
      if (a.url.isNotEmpty && other.rejected.contains(a.url)) return false;
      if (a.verified && other.rejectedIdentities.contains(a.identityKey)) {
        return false;
      }
      for (final b in other.accounts) {
        final overlaps =
            a.identityKey == b.identityKey ||
            (a.url.isNotEmpty && a.url == b.url);
        if (overlaps && (a.shared || b.shared)) return false;
      }
    }
    for (final b in other.accounts) {
      if (b.url.isNotEmpty && target.rejected.contains(b.url)) return false;
      if (b.verified && target.rejectedIdentities.contains(b.identityKey)) {
        return false;
      }
    }
    return true;
  }

  static const _conflictWarning = '存在账号关联冲突，请在站点页处理';

  List<Map<String, dynamic>> _dedupMappings(
    Iterable<Map<String, dynamic>> raw,
  ) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final m in raw) {
      final key =
          '${m['provider'] ?? ''}|${m['namespace'] ?? ''}|${m['recordId'] ?? ''}';
      if (seen.add(key)) out.add(m);
    }
    return out;
  }

  LibraryCreator _mergeInto(LibraryCreator a, LibraryCreator b) {
    final accounts = <String, CreatorAccount>{
      for (final v in a.accounts) v.identityKey: v,
    };
    for (final bv in b.accounts) {
      final existing = accounts[bv.identityKey];
      if (existing != null) {
        final preferB = !existing.bound && bv.bound;
        final base = preferB ? bv : existing;
        final other = preferB ? existing : bv;
        accounts[bv.identityKey] = base.copy({
          if (base.url.isEmpty && other.url.isNotEmpty) 'url': other.url,
          if (base.origin != 'manual' && other.origin == 'manual')
            'origin': 'manual',
          if (other.shared) 'shared': true,
          if (base.status == 'conflict' && other.status == 'ready')
            'status': 'ready',
          'previousCreatorIds': {
            ...base.previousCreatorIds,
            ...other.previousCreatorIds,
            if (other.bound && other.creatorId != base.creatorId)
              other.creatorId,
          }.toList(),
        });
        continue;
      }
      if (bv.url.isNotEmpty) {
        final sameUrlKey = accounts.entries
            .where((e) => e.value.url == bv.url)
            .map((e) => e.key)
            .firstOrNull;
        if (sameUrlKey != null) {
          final sameUrl = accounts[sameUrlKey]!;
          if (bv.bound && !sameUrl.bound) {
            accounts.remove(sameUrlKey);
            accounts[bv.identityKey] = bv;
          }
          continue;
        }
      }
      accounts[bv.identityKey] = bv;
    }
    final adoptBName =
        !a.manualName && b.manualName && b.name.trim().isNotEmpty;
    final nextName = adoptBName ? b.name : a.name;
    final primaryAccount = accounts.values.any((v) => v.id == a.primaryAccount)
        ? a.primaryAccount
        : accounts.values.where((v) => v.bound).firstOrNull?.id ??
              b.primaryAccount;
    return a.copy({
      if (adoptBName) 'name': nextName,
      if (adoptBName) 'manualName': true,
      'accounts': accounts.values.map((v) => v.toJson()).toList(),
      'primaryAccount': primaryAccount,
      'aliases': {
        ...a.aliases,
        ...b.aliases,
        if (adoptBName && a.name.trim().isNotEmpty && a.name != nextName)
          a.name,
        if (!adoptBName && b.name.trim().isNotEmpty && b.name != nextName)
          b.name,
      }.toList(),
      'rejected': {...a.rejected, ...b.rejected}.toList(),
      'rejectedIdentities': {
        ...a.rejectedIdentities,
        ...b.rejectedIdentities,
      }.toList(),
      'groupIds': {...a.groupIds, ...b.groupIds}.toList(),
      'starred': a.starred || b.starred,
      'mappings': _dedupMappings([...a.mappings, ...b.mappings]),
    });
  }

  LibraryCreator _reconcileConflicts(
    String id,
    LibraryCreator creator,
    Map<String, LibraryCreator> items, {
    required bool resolveClearedConflicts,
  }) {
    final accounts = creator.accounts.map((a) {
      final conflict = items.values.any(
        (c) =>
            c.id != id &&
            c.accounts.any((other) => other.identityKey == a.identityKey),
      );
      if (conflict && !a.shared && a.status == 'ready') {
        return a.copy({'status': 'conflict'});
      }
      if (!conflict && resolveClearedConflicts && a.status == 'conflict') {
        return a.copy({'status': 'ready'});
      }
      return a;
    }).toList();
    final hasConflict = accounts.any((a) => a.status == 'conflict');
    var warning = creator.warning;
    if (hasConflict) {
      warning = {
        ...?warning?.split('\n'),
        _conflictWarning,
      }.where((line) => line.isNotEmpty).join('\n');
    } else if (resolveClearedConflicts && warning != null) {
      final kept = warning
          .split('\n')
          .where((line) => line.isNotEmpty && line != _conflictWarning)
          .toList();
      warning = kept.isEmpty ? null : kept.join('\n');
    }
    return creator.copy({
      'accounts': accounts.map((a) => a.toJson()).toList(),
      'warning': warning,
    });
  }

  Future<bool> updateIfUnchanged(
    String id,
    String snapshot,
    Map<String, dynamic> changes, {
    Iterable<String> mergeFromIds = const [],
    bool Function()? isCurrent,
    bool undoable = true,
  }) => _change(
    (items, settings) {
      final current = items[id];
      if (isCurrent?.call() == false ||
          current == null ||
          jsonEncode(current.toJson()) != snapshot) {
        return false;
      }
      var next = current.copy(changes);
      final tree = GroupTree(
        _readGroups(settings),
        _readGroupParents(settings),
      );
      var mergedAny = false;
      for (final otherId in mergeFromIds.toSet()) {
        if (otherId == id) continue;
        final other = items[otherId];
        if (other == null) continue;
        if (!_canAutoMerge(current, other, tree) ||
            !_canAutoMerge(next, other, tree)) {
          continue;
        }
        next = _mergeInto(next, other);
        items.remove(otherId);
        mergedAny = true;
      }
      items[id] = _reconcileConflicts(
        id,
        next,
        items,
        resolveClearedConflicts: mergedAny,
      );
      return true;
    },
    recordManual: false,
    undoable: undoable,
    preserveUndo: !undoable,
  );
  Future<String> addAccount(String name, CreatorAccount account) async =>
      (await addAccounts([(name, account)])).single.id;

  /// One transaction and undo snapshot for all valid candidates.
  Future<List<({String id, bool added})>> addAccounts(
    List<(String, CreatorAccount)> accounts,
  ) async {
    final saved = await _change((items, settings) {
      final groups = _readGroups(settings);
      final tree = GroupTree(groups, _readGroupParents(settings));
      final defaultId = _validDefaultGroupId(settings);
      final result = <({String id, bool added})>[];
      for (final (name, account) in accounts) {
        final existing = items.values
            .where(
              (c) =>
                  c.accounts.any((a) => a.identityKey == account.identityKey),
            )
            .firstOrNull;
        if (existing != null) {
          if (tree.containsRecycleBin(existing.groupIds)) {
            final restored = <String>{
              for (final id in existing.trashedFrom)
                if (groups.containsKey(id) && !tree.isInRecycleBinSubtree(id))
                  id,
            };
            if (restored.isEmpty && defaultId != null) restored.add(defaultId);
            items[existing.id] = existing.copy({
              'groupIds': restored.toList(),
              'trashedFrom': const <String>[],
              'trashedAt': null,
            });
          }
          result.add((id: existing.id, added: false));
          continue;
        }
        final c = LibraryCreator.fromJson({
          'id': creatorUuid(),
          'name': name.trim().isEmpty ? account.name : name.trim(),
          'accounts': [account.toJson()],
          'primaryAccount': account.id,
          if (defaultId != null) 'groupIds': [defaultId],
        });
        items[c.id] = c;
        result.add((id: c.id, added: true));
      }
      return result;
    });
    if (mapNewCreators) {
      for (final entry in saved.where((entry) => entry.added)) {
        onCreatorAdded?.call(entry.id, null);
      }
    }
    return saved;
  }

  Future<void> bind(String id, CreatorAccount account, {bool shared = false}) =>
      _changeCreators((items) {
        final c = _require(items, id);
        final other = items.values
            .where(
              (v) =>
                  v.id != id &&
                  v.accounts.any((a) => a.identityKey == account.identityKey),
            )
            .firstOrNull;
        if (other != null && !shared) {
          throw const FormatException('此账号已关联其他作者，请处理冲突');
        }
        final changes = <String, LibraryCreator>{};
        if (shared) {
          for (final owner in items.values) {
            if (owner.id == id ||
                !owner.accounts.any(
                  (a) => a.identityKey == account.identityKey,
                )) {
              continue;
            }
            changes[owner.id] = owner.copy({
              'accounts': owner.accounts
                  .map(
                    (v) => v.identityKey == account.identityKey
                        ? v.copy({'shared': true, 'status': 'ready'}).toJson()
                        : v.toJson(),
                  )
                  .toList(),
            });
          }
        }
        final list = c.accounts
            .where(
              (v) =>
                  v.id != account.id &&
                  v.identityKey != account.identityKey &&
                  (account.url.isEmpty || v.url != account.url),
            )
            .toList();
        list.add(shared ? account.copy({'shared': true}) : account);
        changes[id] = c.copy({
          'accounts': list.map((v) => v.toJson()).toList(),
          'primaryAccount': list.any((a) => a.id == c.primaryAccount)
              ? c.primaryAccount
              : account.id,
          'rejected': c.rejected.where((url) => url != account.url).toList(),
          'rejectedIdentities': c.rejectedIdentities
              .where((key) => key != account.identityKey)
              .toList(),
        });
        return changes;
      });
  Future<void> removeAccount(String id, String accountId) =>
      _changeCreators((items) {
        final c = _require(items, id),
            a = c.accounts.firstWhere((v) => v.id == accountId);
        final list = c.accounts.where((v) => v.id != accountId).toList();
        return {
          id: c.copy({
            'accounts': list.map((v) => v.toJson()).toList(),
            'rejected': {...c.rejected, a.url}.toList(),
            'rejectedIdentities': {
              ...c.rejectedIdentities,
              if (a.verified) a.identityKey,
            }.toList(),
            'primaryAccount': c.primaryAccount == accountId
                ? list.firstOrNull?.id
                : c.primaryAccount,
          }),
        };
      });
  Future<void> rejectAccount(String id, CreatorAccount account) =>
      _changeCreators((items) {
        final c = _require(items, id);
        final list = c.accounts
            .where(
              (a) => a.id != account.id && a.identityKey != account.identityKey,
            )
            .toList();
        return {
          id: c.copy({
            'accounts': list.map((a) => a.toJson()).toList(),
            'rejected': {...c.rejected, account.url}.toList(),
            'rejectedIdentities': {
              ...c.rejectedIdentities,
              if (account.verified) account.identityKey,
            }.toList(),
            'primaryAccount': list.any((a) => a.id == c.primaryAccount)
                ? c.primaryAccount
                : list.firstOrNull?.id,
          }),
        };
      });
  Future<void> remove(String id) => _change<void>((items, _) {
    items.remove(id);
  });
  Future<void> setSetting(String key, dynamic value) => _change<void>(
    (_, settings) {
      settings[key] = value;
    },
    undoable: false,
    preserveUndo: true,
  );
  Future<void> setScopedSetting(String scope, String key, dynamic value) =>
      _change<void>(
        (_, settings) {
          settings[scope] = {
            ...jsonMap(settings[scope]),
            key: value,
            if (scope == 'mixed/all' && value == null && key == 'authors')
              'excludedAuthors': <String>[],
            if (scope == 'mixed/all' && value == null && key == 'accounts')
              'excludedAccounts': <String>[],
          };
        },
        undoable: false,
        preserveUndo: true,
      );
  MixedCreatorPreferences get mixedPreferences =>
      MixedCreatorPreferences(settings);

  /// One-time, user-approved switch from the historical fixed default list.
  /// Source/entry overrides and all named scheme definitions stay untouched.
  Future<void> migrateDefaultMixedSelection() => _change<void>(
    (_, settings) {
      final current = jsonMap(settings['mixed/all']);
      if (current['selectionVersion'] == 1) return;
      settings['mixed/all'] =
          {
              ...current,
              'selectionVersion': 1,
              'excludedAuthors': <String>[],
              'excludedAccounts': <String>[],
            }
            ..remove('authors')
            ..remove('accounts');
    },
    undoable: false,
    preserveUndo: true,
    skipUnchanged: true,
  );

  List<MixedBrowseScheme> get mixedSchemes => List.unmodifiable(
    jsonMaps(
      settings[MixedBrowseScheme.settingsKey],
    ).map(MixedBrowseScheme.fromJson),
  );
  void _checkMixedAccounts(
    Map<String, LibraryCreator> items,
    Iterable<MixedAccountSnapshot> expected,
  ) {
    for (final snapshot in expected) {
      final account = snapshot.account;
      if (items[snapshot.creatorId]?.accounts.any(
            (a) =>
                a.id == account.id &&
                a.instanceId == account.instanceId &&
                a.creatorId == account.creatorId,
          ) !=
          true) {
        throw const FormatException('账号已变化，请重新选择');
      }
    }
  }

  Future<void> saveMixedScheme(
    MixedBrowseScheme scheme, {
    List<MixedAccountSnapshot> expectedAccounts = const [],
  }) => _change<void>(
    (items, settings) {
      _checkMixedAccounts(items, expectedAccounts);
      settings[MixedBrowseScheme.settingsKey] = [
        for (final value in jsonMaps(settings[MixedBrowseScheme.settingsKey]))
          if (value['id'] != scheme.id) value,
        scheme.toJson(),
      ];
    },
    undoable: false,
    preserveUndo: true,
  );
  Future<void> saveMixedDefaultDraft(
    MixedBrowseScheme scheme, {
    required Map<String, bool> authorChanges,
    required Map<String, bool> accountChanges,
    required Set<String> streamChanges,
    List<MixedAccountSnapshot> expectedAccounts = const [],
  }) => _change<void>(
    (items, settings) {
      _checkMixedAccounts(items, expectedAccounts);
      settings['mixed/defaultDraft'] = mergeMixedDefaultDraft(
        jsonMap(settings['mixed/defaultDraft'] ?? settings['mixed/all']),
        scheme,
        authorChanges: authorChanges,
        accountChanges: accountChanges,
        streamChanges: streamChanges,
      );
    },
    undoable: false,
    preserveUndo: true,
  );

  Future<void> includeMixedMembers(
    String scope,
    Map<String, List<CreatorAccount>> groups,
  ) => _change<void>(
    (items, settings) {
      _checkMixedAccounts(items, [
        for (final group in groups.entries)
          for (final account in group.value)
            (creatorId: group.key, account: account),
      ]);
      var current = jsonMap(settings[scope]);
      for (final group in groups.entries) {
        current = MixedCreatorSelection(current, all: scope == 'mixed/all')
            .changeMembers(
              creatorId: group.key,
              accountIds: group.value.map((a) => a.id),
              selected: true,
              authorSelected: true,
              allAuthors: items.keys,
              allAccounts: items.values
                  .expand((c) => c.accounts)
                  .map((a) => a.id),
            );
      }
      settings[scope] = current;
    },
    undoable: false,
    preserveUndo: true,
  );
  Future<void> deleteMixedScheme(String id) => _change<void>(
    (_, settings) {
      settings[MixedBrowseScheme.settingsKey] = jsonMaps(
        settings[MixedBrowseScheme.settingsKey],
      ).where((v) => v['id'] != id).toList();
    },
    undoable: false,
    preserveUndo: true,
  );

  Future<void> setMixedParticipation(
    String instance, {
    String? creatorId,
    String? entryId,
    bool? value,
    bool reset = false,
  }) => _change<void>(
    (_, settings) {
      final scope = creatorId == null
          ? mixedSourceScope(instance)
          : mixedAuthorScope(creatorId);
      final root = jsonMap(settings[scope]);
      final sources = jsonMap(root['sources']);
      final current = creatorId == null ? root : jsonMap(sources[instance]);
      if (reset) {
        current.remove('enabled');
        current.remove('entries');
      } else if (entryId == null) {
        if (value == null) {
          current.remove('enabled');
        } else {
          current['enabled'] = value;
        }
      } else {
        final entries = jsonMap(current['entries']);
        if (value == null) {
          entries.remove(entryId);
        } else {
          entries[entryId] = value;
        }
        if (entries.isEmpty) {
          current.remove('entries');
        } else {
          current['entries'] = entries;
        }
      }
      if (creatorId != null) {
        if (current.isEmpty) {
          sources.remove(instance);
        } else {
          sources[instance] = current;
        }
        if (sources.isEmpty) {
          root.remove('sources');
        } else {
          root['sources'] = sources;
        }
      }
      if (root.isEmpty) {
        settings.remove(scope);
      } else {
        settings[scope] = root;
      }
    },
    undoable: false,
    preserveUndo: true,
  );

  /// An author gesture is one serialized save and one feed notification.
  Future<void> setMixedMembers(
    String scope,
    String creatorId,
    List<CreatorAccount> accounts,
    bool selected, {
    bool? authorSelected,
    List<CreatorAccount> eligibleAccounts = const [],
  }) => _change<void>(
    (items, settings) {
      final creator = items[creatorId];
      if (creator == null ||
          accounts.any(
            (a) => !creator.accounts.any(
              (current) =>
                  current.id == a.id &&
                  current.instanceId == a.instanceId &&
                  current.creatorId == a.creatorId,
            ),
          )) {
        throw const FormatException('账号已变化，请重新选择');
      }
      _checkMixedAccounts(
        items,
        eligibleAccounts.map((a) => (creatorId: creatorId, account: a)),
      );
      settings[scope] =
          MixedCreatorSelection(
            jsonMap(settings[scope]),
            all: scope == 'mixed/all',
          ).changeMembers(
            creatorId: creatorId,
            accountIds: accounts.map((a) => a.id),
            selected: selected,
            authorSelected: authorSelected,
            eligibleAccountIds: eligibleAccounts.map((a) => a.id),
            allAuthors: items.keys,
            allAccounts: items.values
                .expand((c) => c.accounts)
                .map((a) => a.id),
          );
    },
    undoable: false,
    preserveUndo: true,
  );

  Future<void> setScopedMember(
    String scope,
    String key,
    String member,
    bool selected,
    Iterable<String> defaults,
  ) => _change<void>(
    (_, settings) {
      final current = jsonMap(settings[scope]);
      if (scope == 'mixed/all' && (key == 'authors' || key == 'accounts')) {
        final exclusion = key == 'authors'
            ? 'excludedAuthors'
            : 'excludedAccounts';
        final excluded = Set<String>.from(
          current[exclusion] as List? ?? const [],
        );
        selected ? excluded.remove(member) : excluded.add(member);
        settings[scope] =
            {...current, 'selectionVersion': 1, exclusion: excluded.toList()}
              ..remove('authors')
              ..remove('accounts');
        return;
      }
      final members =
          (current[key] as List?)?.cast<String>().toSet() ?? defaults.toSet();
      if (selected) {
        members.add(member);
      } else {
        members.remove(member);
      }
      settings[scope] = {...current, key: members.toList()};
    },
    undoable: false,
    preserveUndo: true,
  );
  Future<void> merge(String into, String from) => _change<void>((items, _) {
    if (into == from) return;
    final a = _require(items, into), b = _require(items, from);
    items.remove(from);
    items[into] = _reconcileConflicts(
      into,
      _mergeInto(a, b),
      items,
      resolveClearedConflicts: true,
    );
  });
  Future<String> split(String id, Set<String> accounts, String name) =>
      _change((items, _) {
        final c = _require(items, id);
        if (name.trim().isEmpty ||
            accounts.isEmpty ||
            accounts.length >= c.accounts.length) {
          throw const FormatException('请选择要拆分的部分账号并填写名称');
        }
        final moved = c.accounts.where((v) => accounts.contains(v.id)).toList();
        if (moved.length != accounts.length) {
          throw const FormatException('账号已变化，请重新选择');
        }
        final rest = c.accounts.where((v) => !accounts.contains(v.id)).toList();
        final created = LibraryCreator.fromJson({
          'id': creatorUuid(),
          'name': name.trim(),
          'manualName': true,
          'accounts': moved.map((v) => v.toJson()).toList(),
          'primaryAccount': moved.first.id,
          'avatarAccountId': c.avatarAccountId,
          'headerAccountId': c.headerAccountId,
        });
        items[id] = c.copy({
          'accounts': rest.map((v) => v.toJson()).toList(),
          'primaryAccount': rest.any((v) => v.id == c.primaryAccount)
              ? c.primaryAccount
              : rest.first.id,
          'rejected': {...c.rejected, ...moved.map((v) => v.url)}.toList(),
          'rejectedIdentities': {
            ...c.rejectedIdentities,
            ...moved.where((v) => v.verified).map((v) => v.identityKey),
          }.toList(),
        });
        items[created.id] = created;
        return created.id;
      });
  Map<String, String> _readGroups(Map<String, dynamic> settings) =>
      jsonMap(settings['creatorGroups']).map((k, v) => MapEntry(k, '$v'));

  Map<String, String> _readGroupParents(Map<String, dynamic> settings) =>
      jsonMap(settings['creatorGroupParents']).map((k, v) => MapEntry(k, '$v'));

  void _writeGroupMaps(
    Map<String, dynamic> settings,
    Map<String, String> groups,
    Map<String, String> parents,
  ) {
    final cleanParents = GroupTree(groups, parents).parents;
    settings['creatorGroups'] = groups;
    if (cleanParents.isEmpty) {
      settings.remove('creatorGroupParents');
    } else {
      settings['creatorGroupParents'] = cleanParents;
    }
  }

  String _validateGroupName(
    String value,
    Map<String, String> groups,
    Map<String, String> parents, {
    String? parentId,
    String? exceptId,
  }) {
    final name = value.trim();
    if (name.isEmpty || name.length > 64) {
      throw const FormatException('分组名称需要 1–64 个字符');
    }
    if (GroupTree(
      groups,
      parents,
    ).hasDuplicateSiblingName(name, parentId, exceptId: exceptId)) {
      throw const FormatException('已有同名分组');
    }
    return name;
  }

  Future<void> ensureDefaultGroups() => _change<void>(
    (_, settings) {
      final groups = _readGroups(settings);
      final parents = _readGroupParents(settings);
      if (groups.containsKey(kRecycleBinGroupId)) return;
      if (GroupTree(
        groups,
        parents,
      ).hasDuplicateSiblingName(kRecycleBinGroupName, null)) {
        return;
      }
      groups[kRecycleBinGroupId] = kRecycleBinGroupName;
      _writeGroupMaps(settings, groups, parents);
    },
    undoable: false,
    preserveUndo: true,
    skipUnchanged: true,
  );

  Future<String> createGroup(String name, {String? parentId}) =>
      _change<String>((_, settings) {
        final groups = _readGroups(settings);
        final parents = _readGroupParents(settings);
        if (parentId != null && !groups.containsKey(parentId)) {
          throw const FormatException('父分组已不存在');
        }
        final id = creatorUuid();
        groups[id] = _validateGroupName(
          name,
          groups,
          parents,
          parentId: parentId,
        );
        if (parentId != null) parents[id] = parentId;
        _writeGroupMaps(settings, groups, parents);
        return id;
      });

  Future<void> renameGroup(String id, String name) =>
      _change<void>((_, settings) {
        if (isBuiltInSystemGroupId(id)) {
          throw const FormatException('系统分组「回收站」不可重命名');
        }
        final groups = _readGroups(settings);
        final parents = _readGroupParents(settings);
        if (!groups.containsKey(id)) throw const FormatException('分组已不存在');
        groups[id] = _validateGroupName(
          name,
          groups,
          parents,
          parentId: parents[id],
          exceptId: id,
        );
        _writeGroupMaps(settings, groups, parents);
      });

  Future<void> moveGroup(String id, String? parentId) =>
      _change<void>((_, settings) {
        if (isBuiltInSystemGroupId(id)) {
          throw const FormatException('系统分组「回收站」不可移动');
        }
        final groups = _readGroups(settings);
        final parents = _readGroupParents(settings);
        if (!groups.containsKey(id)) throw const FormatException('分组已不存在');
        final tree = GroupTree(groups, parents);
        if (!tree.canReparent(id, parentId)) {
          throw const FormatException('不能移动到自身或子分组下');
        }
        if (tree.hasDuplicateSiblingName(groups[id]!, parentId, exceptId: id)) {
          throw const FormatException('目标分组下已有同名分组');
        }
        if (parentId == null) {
          parents.remove(id);
        } else {
          parents[id] = parentId;
        }
        _writeGroupMaps(settings, groups, parents);
      });

  Future<void> deleteGroup(String id) => _change<void>((items, settings) {
    if (isBuiltInSystemGroupId(id)) {
      throw const FormatException('系统分组「回收站」不可删除');
    }
    final groups = _readGroups(settings);
    final parents = _readGroupParents(settings);
    final oldParent = parents.remove(id);
    groups.remove(id);
    if (settings['defaultCreatorGroupId'] == id) {
      settings.remove('defaultCreatorGroupId');
    }
    for (final entry in parents.entries.toList()) {
      if (entry.value == id) {
        if (oldParent != null && groups.containsKey(oldParent)) {
          parents[entry.key] = oldParent;
        } else {
          parents.remove(entry.key);
        }
      }
    }
    _writeGroupMaps(settings, groups, parents);
    for (final c in items.values.toList()) {
      if (c.groupIds.contains(id)) {
        items[c.id] = c.copy({
          'groupIds': c.groupIds.where((v) => v != id).toList(),
        });
      }
    }
  });

  Future<void> setDefaultGroup(String? id) => _change<void>((_, settings) {
    if (id == null || id.isEmpty) {
      settings.remove('defaultCreatorGroupId');
      return;
    }
    final groups = _readGroups(settings);
    final tree = GroupTree(groups, _readGroupParents(settings));
    if (isBuiltInSystemGroupId(id) || tree.isInRecycleBinSubtree(id)) {
      throw const FormatException('系统分组不可设为默认分组');
    }
    if (!groups.containsKey(id)) {
      throw const FormatException('分组已不存在');
    }
    settings['defaultCreatorGroupId'] = id;
  });

  Future<void> setStar(String creatorId, bool starred) =>
      _change<void>((items, _) {
        final c = items[creatorId];
        if (c == null) throw const FormatException('作者已不存在');
        items[creatorId] = c.copy({'starred': starred});
      });

  Future<void> toggleStar(String creatorId) => _change<void>((items, _) {
    final c = items[creatorId];
    if (c == null) throw const FormatException('作者已不存在');
    items[creatorId] = c.copy({'starred': !c.starred});
  });

  Future<void> setManyStar(Iterable<String> creatorIds, bool starred) =>
      _change<void>((items, _) {
        for (final id in creatorIds) {
          final c = items[id];
          if (c == null) continue;
          items[id] = c.copy({'starred': starred});
        }
      });

  Future<void> moveToRecycleBin(String creatorId, {DateTime? now}) =>
      moveManyToRecycleBin([creatorId], now: now);

  Future<void> moveManyToRecycleBin(
    Iterable<String> creatorIds, {
    DateTime? now,
  }) => _change<void>((items, settings) {
    final groups = _readGroups(settings);
    final parents = _readGroupParents(settings);
    if (!groups.containsKey(kRecycleBinGroupId)) {
      groups[kRecycleBinGroupId] = kRecycleBinGroupName;
      _writeGroupMaps(settings, groups, parents);
    }
    final tree = GroupTree(groups, parents);
    final recycleIds = tree.recycleBinIds;
    final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();
    for (final id in creatorIds) {
      final c = items[id];
      if (c == null) continue;
      final previous = c.groupIds
          .where((gid) => !recycleIds.contains(gid) && groups.containsKey(gid))
          .toList();
      items[id] = c.copy({
        'groupIds': [kRecycleBinGroupId],
        'trashedFrom': previous,
        'trashedAt': timestamp,
      });
    }
  });

  Future<void> restoreFromRecycleBin(String creatorId) =>
      restoreManyFromRecycleBin([creatorId]);

  Future<void> restoreManyFromRecycleBin(Iterable<String> creatorIds) =>
      _change<void>((items, settings) {
        final groups = _readGroups(settings);
        final tree = GroupTree(groups, _readGroupParents(settings));
        final recycleIds = tree.recycleBinIds;
        for (final id in creatorIds) {
          final c = items[id];
          if (c == null) continue;
          final restored = <String>{
            for (final gid in c.groupIds)
              if (!recycleIds.contains(gid) && groups.containsKey(gid)) gid,
            for (final gid in c.trashedFrom)
              if (!recycleIds.contains(gid) && groups.containsKey(gid)) gid,
          };
          items[id] = c.copy({
            'groupIds': restored.toList(),
            'trashedFrom': const <String>[],
            'trashedAt': null,
          });
        }
      });

  Future<void> setRecycleBinRetentionDays(int days, {DateTime? now}) =>
      _change<void>(
        (items, settings) {
          final normalized = sanitizeRecycleBinRetentionDays(days);
          if (normalized == kDefaultRecycleBinRetentionDays) {
            settings.remove('recycleBinRetentionDays');
          } else {
            settings['recycleBinRetentionDays'] = normalized;
          }
          if (normalized <= 0) return;
          final tree = GroupTree(
            _readGroups(settings),
            _readGroupParents(settings),
          );
          final recycleIds = tree.recycleBinIds;
          final expired = [
            for (final c in items.values)
              if (c.groupIds.any(recycleIds.contains) &&
                  isRecycleBinItemExpired(c.trashedAt, normalized, now: now))
                c.id,
          ];
          for (final id in expired) {
            items.remove(id);
          }
        },
        undoable: false,
        preserveUndo: true,
      );

  Future<int> purgeExpiredRecycleBin({DateTime? now}) => _change<int>(
    (items, settings) {
      final retention = sanitizeRecycleBinRetentionDays(
        settings['recycleBinRetentionDays'],
      );
      final tree = GroupTree(
        _readGroups(settings),
        _readGroupParents(settings),
      );
      final recycleIds = tree.recycleBinIds;
      final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();
      final toRemove = <String>[];
      for (final c in items.values.toList()) {
        if (!c.groupIds.any(recycleIds.contains)) continue;
        if (c.trashedAt == null) {
          items[c.id] = c.copy({'trashedAt': timestamp});
          continue;
        }
        if (isRecycleBinItemExpired(c.trashedAt, retention, now: now)) {
          toRemove.add(c.id);
        }
      }
      for (final id in toRemove) {
        items.remove(id);
      }
      return toRemove.length;
    },
    undoable: false,
    preserveUndo: true,
    skipUnchanged: true,
  );

  Future<int> emptyRecycleBin() => _change<int>((items, settings) {
    final tree = GroupTree(_readGroups(settings), _readGroupParents(settings));
    final recycleIds = tree.recycleBinIds;
    final toRemove = [
      for (final c in items.values)
        if (c.groupIds.any(recycleIds.contains)) c.id,
    ];
    for (final id in toRemove) {
      items.remove(id);
    }
    return toRemove.length;
  });

  Future<void> setCreatorGroups(String creatorId, Set<String> groupIds) =>
      _change<void>((items, settings) {
        final c = items[creatorId];
        if (c == null) throw const FormatException('作者已不存在');
        final groups = _readGroups(settings);
        if (!groupIds.every(groups.containsKey)) {
          throw const FormatException('分组已被删除，请重新选择');
        }
        items[creatorId] = c.copy({'groupIds': groupIds.toList()});
      });

  Future<void> editManyGroups(
    Iterable<String> creatorIds, {
    required String groupId,
    required bool add,
  }) => _change<void>((items, settings) {
    final groups = _readGroups(settings);
    if (!groups.containsKey(groupId)) {
      throw const FormatException('分组已不存在');
    }
    for (final id in creatorIds) {
      final c = items[id];
      if (c == null) continue;
      final next = {...c.groupIds};
      if (add) {
        next.add(groupId);
      } else {
        next.remove(groupId);
      }
      items[id] = c.copy({'groupIds': next.toList()});
    }
  });

  Future<void> undo() => _change<void>((items, settings) {
    final previous = _undo;
    if (previous == null) return;
    final restored = _decodeItems(previous);
    for (final old in restored.values.toList()) {
      final added =
          items[old.id]?.accounts
              .where((v) => !old.accounts.any((a) => a.url == v.url))
              .map((v) => v.url) ??
          const Iterable<String>.empty();
      restored[old.id] = old.copy({
        'rejected': {...old.rejected, ...added}.toList(),
        'rejectedIdentities': {
          ...old.rejectedIdentities,
          ...?items[old.id]?.accounts
              .where(
                (v) =>
                    v.verified &&
                    !old.accounts.any((a) => a.identityKey == v.identityKey),
              )
              .map((v) => v.identityKey),
        }.toList(),
      });
    }
    items
      ..clear()
      ..addAll(restored);
    final prevSettings = jsonMap(previous['settings']);
    if (prevSettings.containsKey('creatorGroups')) {
      settings['creatorGroups'] = prevSettings['creatorGroups'];
    } else {
      settings.remove('creatorGroups');
    }
    if (prevSettings.containsKey('creatorGroupParents')) {
      settings['creatorGroupParents'] = prevSettings['creatorGroupParents'];
    } else {
      settings.remove('creatorGroupParents');
    }
  }, undoable: false);
}
