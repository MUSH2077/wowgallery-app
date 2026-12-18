import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../plugins/creator_library.dart';
import '../plugins/local_favorites.dart';
import 'host_database.dart';
import 'public_snapshot.dart';

/// Plugin groups selected independently for works and author links. A null
/// group holds records with no known plugin, including unlinked local authors.
class LibraryBackupScope {
  LibraryBackupScope({
    required Set<String?> workPlugins,
    required Set<String?> creatorPlugins,
    required Map<String, String> instancePlugins,
  }) : workPlugins = Set.unmodifiable(workPlugins),
       creatorPlugins = Set.unmodifiable(creatorPlugins),
       instancePlugins = Map.unmodifiable(instancePlugins);

  final Set<String?> workPlugins, creatorPlugins;
  final Map<String, String> instancePlugins;
}

/// The selected groups contained no committed works or authors at export.
class LibraryBackupEmptyScope implements Exception {
  const LibraryBackupEmptyScope();
}

typedef LibraryBackupGroups = ({
  Map<String?, int> works,
  Map<String?, int> creators,
});

String? _workPlugin(Map<String, dynamic> work, Map<String, String> instances) {
  final saved = work['pluginId'];
  if (saved is String && saved.isNotEmpty) return saved;
  return instances[jsonMap(work['ref'])['instanceId']];
}

String? _accountPlugin(
  Map<String, dynamic> account,
  Map<String, String> instances,
) => instances[account['instanceId']];

/// A portable metadata backup. It never activates a source or grants access.
class LibraryBackup {
  LibraryBackup(this.database);
  final HostDatabase database;
  static const format = 'wowgallery-library';
  static String? _authorUrl(String value) {
    if (value.isEmpty) return null;
    try {
      return publicCreatorUrl(value);
    } on FormatException {
      return null;
    }
  }

  static Map<String, dynamic> _creator(Map<String, dynamic> raw) {
    final creator = LibraryCreator.fromJson(raw);
    if (creator.id.isEmpty ||
        creator.id == 'null' ||
        creator.name.trim().isEmpty) {
      throw const FormatException('作者身份或名称无效');
    }
    final ids = <String>{};
    for (final account in creator.accounts) {
      if (account.id.isEmpty || account.id == 'null' || !ids.add(account.id)) {
        throw const FormatException('账号身份重复或无效');
      }
    }
    return {
      ...creator.toJson(),
      'accounts': [
        for (final a in creator.accounts)
          {...a.toJson(), 'url': _authorUrl(a.url) ?? ''},
      ],
      'rejected': creator.rejected.map(_authorUrl).whereType<String>().toList(),
    };
  }

  static Map<String, dynamic> _work(Map<String, dynamic> raw) {
    final item = LocalFavorite.fromJson(raw);
    if (item.ref.id.isEmpty ||
        item.ref.instanceId.isEmpty ||
        item.ref.id == 'null' ||
        item.ref.instanceId == 'null') {
      throw const FormatException('作品来源引用无效');
    }
    return {
        ...item.toJson(),
        'snapshot': workSnapshot(
          SourceWork.fromJson(item.ref.instanceId, {
            ...item.snapshot,
            'id': item.ref.id,
          }),
        ),
        // A foreign cover token cannot grant access to a file on this device.
      }
      ..remove('cover')
      ..remove('coverKind')
      ..remove('coverEpoch');
  }

  Map<String, dynamic> normalize(Map<String, dynamic> value) =>
      _normalize(value);

  static Map<String, dynamic> _normalize(Map<String, dynamic> value) {
    if (value['format'] != format || value['version'] != 1) {
      throw const FormatException('不是受支持的图库备份');
    }
    final manifest = value['manifest'];
    if (manifest != null &&
        (manifest is! Map ||
            manifest['version'] != 1 ||
            manifest['createdAt'] is! String ||
            DateTime.tryParse(manifest['createdAt']) == null)) {
      throw const FormatException('图库备份清单损坏');
    }
    if (value['creators'] is! List ||
        value['library'] is! Map ||
        jsonMap(value['library'])['items'] is! List ||
        jsonMap(value['library'])['categories'] is! Map) {
      throw const FormatException('图库备份结构损坏');
    }
    final creators = jsonMaps(value['creators']);
    final library = jsonMap(value['library']);
    final items = jsonMaps(library['items']);
    if (creators.length != (value['creators'] as List).length ||
        items.length != (library['items'] as List).length ||
        creators.length > 10000 ||
        items.length > 100000) {
      throw const FormatException('图库记录无效或超过上限');
    }
    final creatorIds = <String>{}, workIds = <String>{};
    final categories = jsonMap(library['categories']).map((key, value) {
      if (key.isEmpty ||
          value is! String ||
          value.trim().isEmpty ||
          value.length > 64) {
        throw const FormatException('分类无效');
      }
      return MapEntry(key, value);
    });
    final safeCreators = creators.map(_creator).toList();
    for (final creator in safeCreators) {
      if (!creatorIds.add('${creator['id']}')) {
        throw const FormatException('作者 UUID 重复');
      }
    }
    final safeItems = items.map(_work).toList();
    for (final raw in safeItems) {
      final item = LocalFavorite.fromJson(raw);
      if (!workIds.add(item.key) ||
          !item.categoryIds.every(categories.containsKey)) {
        throw const FormatException('作品重复或分类关联损坏');
      }
    }
    return {
      'format': format,
      'version': 1,
      if (manifest is Map)
        'manifest': {
          'version': 1,
          'createdAt': DateTime.parse(
            manifest['createdAt'],
          ).toUtc().toIso8601String(),
          'included': [
            'creators',
            'accountLinks',
            'workMetadata',
            'categories',
            'stars',
            if (value['history'] != null) 'retainedHistory',
          ],
          'excluded': [
            'credentials',
            'permissions',
            'connections',
            'originalMedia',
            'coverFiles',
            'readingPositions',
            'seenMarks',
            'downloads',
          ],
        },
      'creators': safeCreators,
      'library': {
        'schemaVersion': 1,
        'categories': categories,
        'items': safeItems,
      },
      if (value['history'] != null)
        'history': _history(jsonMap(value['history'])),
    };
  }

  static Map<String, dynamic> _history(Map<String, dynamic> raw) => {
    for (final entry in raw.entries)
      if (entry.key.startsWith('history:browse:'))
        entry.key: [
          for (final item in jsonMaps(entry.value).take(1000))
            {
              for (final key in [
                'id',
                'title',
                'creator',
                'visitedAt',
                'type',
                'pageCount',
                'rating',
                'assets',
              ])
                if (item[key] != null) key: publicData(item[key]),
            },
        ]
      else if (entry.key.startsWith('history:search:'))
        entry.key: (entry.value as List? ?? [])
            .whereType<String>()
            .where((v) => v.length <= 4096)
            .toSet()
            .take(entry.key == 'history:search:host' ? 20 : 20)
            .toList(),
  };

  /// Counts only committed local records. Multi-plugin authors appear in
  /// each applicable group, once per group.
  Future<LibraryBackupGroups> groups(
    Map<String, String> instancePlugins,
  ) async {
    final current = await database.snapshot(
      scopes: const {'creators', 'library'},
    );
    return compute(_groups, (current, Map<String, String>.of(instancePlugins)));
  }

  static LibraryBackupGroups _groups(
    (Map<String, dynamic>, Map<String, String>) input,
  ) {
    final (current, instances) = input;
    final works = <String?, int>{};
    final creators = <String?, int>{};
    for (final work in jsonMaps(jsonMap(current['library'])['items'])) {
      works.update(
        _workPlugin(work, instances),
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    for (final creator in jsonMaps(jsonMap(current['creators'])['items'])) {
      final accounts = jsonMaps(creator['accounts']);
      final plugins = accounts.isEmpty
          ? {null}
          : {
              for (final account in accounts)
                _accountPlugin(account, instances),
            };
      for (final plugin in plugins) {
        creators.update(plugin, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return (works: works, creators: creators);
  }

  /// Filters the committed snapshot at export time. Scoped library backups
  /// contain works and authors only. The older unscoped history option stays
  /// available to existing callers and the restore pipeline accepts both forms.
  Future<Map<String, dynamic>> export({
    bool includeHistory = false,
    LibraryBackupScope? scope,
  }) => database.exclusive(() async {
    final withHistory = includeHistory && scope == null;
    final current = await database.snapshot(
      scopes: withHistory ? null : const {'creators', 'library'},
    );
    return compute(_makeExport, (current, scope, withHistory));
  });

  static Map<String, dynamic> _makeExport(
    (Map<String, dynamic>, LibraryBackupScope?, bool) input,
  ) {
    final (current, scope, withHistory) = input;
    var creators = jsonMaps(jsonMap(current['creators'])['items']);
    var library = jsonMap(current['library']);
    final items = jsonMaps(library['items']);
    final categories = jsonMap(library['categories']);
    if (scope != null) {
      creators = creators
          .map((creator) => _scopedCreator(creator, scope))
          .whereType<Map<String, dynamic>>()
          .toList();
      final selected = items
          .where(
            (work) => scope.workPlugins.contains(
              _workPlugin(work, scope.instancePlugins),
            ),
          )
          .toList();
      final categoryIds = <String>{
        for (final work in selected)
          ...List<String>.from(work['categoryIds'] as List? ?? []),
      };
      if (creators.isEmpty && selected.isEmpty) {
        throw const LibraryBackupEmptyScope();
      }
      library = {
        'items': selected,
        'categories': {
          for (final category in categories.entries)
            if (categoryIds.contains(category.key))
              category.key: category.value,
        },
      };
    } else {
      library = {'items': items, 'categories': categories};
    }
    return _normalize({
      'format': format,
      'version': 1,
      'manifest': {
        'version': 1,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      },
      'creators': creators,
      'library': library,
      if (withHistory)
        'history': {
          for (final e in current.entries)
            if (e.key.startsWith('history:')) e.key: e.value,
        },
    });
  }

  static Map<String, dynamic>? _scopedCreator(
    Map<String, dynamic> creator,
    LibraryBackupScope scope,
  ) {
    final accounts = jsonMaps(creator['accounts']);
    if (accounts.isEmpty) {
      return scope.creatorPlugins.contains(null) ? creator : null;
    }
    final selected = accounts
        .where(
          (account) => scope.creatorPlugins.contains(
            _accountPlugin(account, scope.instancePlugins),
          ),
        )
        .toList();
    if (selected.isEmpty) return null;
    if (selected.length == accounts.length) return creator;

    // Filter identities within a cross-plugin author while keeping the UUID.
    // Opaque mapping and rejection records can refer to the omitted accounts.
    final retainedIds = selected.map((account) => account['id']).toSet();
    return {
        ...creator,
        'accounts': selected,
        for (final field in [
          'primaryAccount',
          'avatarAccountId',
          'headerAccountId',
        ])
          if (!retainedIds.contains(creator[field])) field: null,
      }
      ..remove('mappings')
      ..remove('rejected')
      ..remove('rejectedIdentities');
  }

  Future<LibraryBackupPreview> preview(
    Map<String, dynamic> value,
    Set<String> sources,
  ) async {
    final incoming = await compute(_normalize, value);
    final current = _backupSnapshot(await database.snapshot(), incoming);
    return compute(_preview, (
      incoming: incoming,
      current: current,
      sources: Set<String>.of(sources),
    ));
  }

  static Map<String, dynamic> _backupSnapshot(
    Map<String, dynamic> current,
    Map<String, dynamic> incoming,
  ) => {
    'creators': current['creators'],
    'library': current['library'],
    for (final key in jsonMap(incoming['history']).keys) key: current[key],
  };

  // Static callbacks transfer only detached metadata, never this.database.
  static LibraryBackupPreview _preview(
    ({
      Map<String, dynamic> incoming,
      Map<String, dynamic> current,
      Set<String> sources,
    })
    input,
  ) {
    final (:incoming, :current, :sources) = input;
    final plan = _merge(incoming, current);
    final oldCreators = jsonMaps(jsonMap(current['creators'])['items']);
    final oldCreatorIds = oldCreators.map((c) => c['id']).toSet();
    final oldWorks = jsonMaps(jsonMap(current['library'])['items']);
    final identities = {
      for (final c in oldCreators)
        for (final a in LibraryCreator.fromJson(c).accounts) a.identityKey,
    };
    final missing = <String>{};
    var conflicts = 0;
    for (final c in jsonMaps(incoming['creators'])) {
      for (final a in LibraryCreator.fromJson(c).accounts) {
        if (a.bound && !sources.contains(a.instanceId)) {
          missing.add(a.instanceId);
        }
        if (identities.contains(a.identityKey)) conflicts++;
      }
    }
    for (final w in jsonMaps(jsonMap(incoming['library'])['items'])) {
      final id = LocalFavorite.fromJson(w).ref.instanceId;
      if (!sources.contains(id)) missing.add(id);
    }
    missing.addAll(
      _historySources(incoming).where((id) => !sources.contains(id)),
    );
    final oldKeys = oldWorks.map((v) => LocalFavorite.fromJson(v).key).toSet();
    return LibraryBackupPreview(
      incoming,
      jsonMaps(incoming['creators']).length,
      jsonMaps(jsonMap(incoming['library'])['items']).length,
      jsonMap(jsonMap(incoming['library'])['categories']).length,
      jsonMaps(
            incoming['creators'],
          ).where((c) => oldCreatorIds.contains(c['id'])).length +
          jsonMaps(jsonMap(incoming['library'])['items'])
              .where((w) => oldKeys.contains(LocalFavorite.fromJson(w).key))
              .length,
      conflicts,
      missing,
      current: current,
      merged: plan.changes,
      fingerprint: _fingerprint(incoming, current),
      blockingConflicts: plan.blocking,
    );
  }

  static String _fingerprint(
    Map<String, dynamic> incoming,
    Map<String, dynamic> current,
  ) {
    final histories = jsonMap(incoming['history']).keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'incoming': incoming,
              'current': {
                'creators': current['creators'],
                'library': current['library'],
                for (final key in histories) key: current[key],
              },
            }),
          ),
        )
        .toString();
  }

  Future<void> restore(
    Map<String, dynamic> value, {
    Future<void> Function()? onCommitted,
    String? expectedFingerprint,
    bool Function()? isPreviewCurrent,
  }) => database.exclusive(() async {
    final incoming = await compute(_normalize, value);
    final current = _backupSnapshot(await database.snapshot(), incoming);
    final plan = await compute(_restorePlan, (
      incoming: incoming,
      current: current,
      expectedFingerprint: expectedFingerprint,
    ));
    // Recheck after the worker completes, immediately before queuing a write.
    if (isPreviewCurrent?.call() == false) {
      throw LibraryBackupPreviewChanged();
    }
    if (plan.blocking.isNotEmpty) {
      throw const FormatException('账号 ID 冲突，请先处理备份冲突');
    }
    await database.writeAll(plan.changes);
    await onCommitted?.call();
  });

  static _BackupMergePlan _restorePlan(
    ({
      Map<String, dynamic> incoming,
      Map<String, dynamic> current,
      String? expectedFingerprint,
    })
    input,
  ) {
    final (:incoming, :current, :expectedFingerprint) = input;
    if (expectedFingerprint != null &&
        expectedFingerprint != _fingerprint(incoming, current)) {
      throw LibraryBackupPreviewChanged();
    }
    return _merge(incoming, current);
  }

  static _BackupMergePlan _merge(
    Map<String, dynamic> incoming,
    Map<String, dynamic> current,
  ) {
    final creatorDoc = jsonMap(current['creators']);
    final blocking = <BackupAccountConflict>[];
    final priorCreators = {
      for (final c in jsonMaps(creatorDoc['items']))
        '${c['id']}': LibraryCreator.fromJson(c),
    };
    final priorAccounts = {
      for (final c in priorCreators.values)
        c.id: {for (final a in c.accounts) a.id: a},
    };
    final creators = Map<String, LibraryCreator>.of(priorCreators);
    for (final raw in jsonMaps(incoming['creators'])) {
      final added = LibraryCreator.fromJson(raw),
          old = creators['${raw['id']}'];
      if (old == null) {
        creators[added.id] = added;
        continue;
      }
      final accounts = {for (final a in old.accounts) a.id: a};
      final identities = accounts.values.map((a) => a.identityKey).toSet();
      for (final a in added.accounts) {
        if (accounts.containsKey(a.id) &&
            accounts[a.id]!.identityKey != a.identityKey) {
          blocking.add(
            BackupAccountConflict(
              old.id,
              old.name,
              a.id,
              _accountLabel(accounts[a.id]!),
              _accountLabel(a),
            ),
          );
          continue;
        }
        if (!old.acceptsAutoAccount(a) || identities.contains(a.identityKey)) {
          continue;
        }
        accounts.putIfAbsent(a.id, () => a);
        identities.add(a.identityKey);
      }
      // Current names, overrides, primary account and rejection decisions win.
      creators[old.id] = old.copy({
        'accounts': accounts.values.map((v) => v.toJson()).toList(),
        'rejected': {...old.rejected, ...added.rejected}.toList(),
        'rejectedIdentities': {
          ...old.rejectedIdentities,
          ...added.rejectedIdentities,
        }.toList(),
      });
    }
    final globalAccounts = <String, CreatorAccount>{};
    final identityOwners = <String, Set<String>>{};
    for (final c in creators.values) {
      for (final a in c.accounts) {
        identityOwners.putIfAbsent(a.identityKey, () => {}).add(c.id);
      }
    }
    for (final c in creators.values.toList()) {
      final accounts = <CreatorAccount>[];
      for (final a in c.accounts) {
        final prior = globalAccounts[a.id];
        if (prior != null && prior.identityKey != a.identityKey) {
          blocking.add(
            BackupAccountConflict(
              c.id,
              c.name,
              a.id,
              _accountLabel(prior),
              _accountLabel(a),
            ),
          );
          continue;
        }
        globalAccounts[a.id] = a;
        final peers = identityOwners[a.identityKey]!;
        final priorAccount = priorAccounts[c.id]?[a.id];
        final unapproved =
            peers.length > 1 && !a.shared && priorAccount == null;
        accounts.add(unapproved ? a.copy({'status': 'conflict'}) : a);
      }
      if (accounts.any((a) => a.status == 'conflict')) {
        creators[c.id] = c.copy({
          'accounts': accounts.map((a) => a.toJson()).toList(),
          'warning': '备份中的账号已关联其他作者，请处理共同账号冲突',
        });
      }
    }
    final oldLibrary = jsonMap(current['library']),
        addedLibrary = jsonMap(incoming['library']);
    final categories = {
      ...jsonMap(addedLibrary['categories']),
      ...jsonMap(oldLibrary['categories']),
    };
    final works = {
      for (final w in jsonMaps(oldLibrary['items']))
        LocalFavorite.fromJson(w).key: w,
    };
    for (final w in jsonMaps(addedLibrary['items'])) {
      final key = LocalFavorite.fromJson(w).key,
          old = works[LocalFavorite.fromJson(w).key];
      works[key] = old == null
          ? w
          : {
              ...w,
              ...old,
              'snapshot': {
                ...jsonMap(w['snapshot']),
                ...jsonMap(old['snapshot']),
              },
              'starred': old['starred'] == true || w['starred'] == true,
              'categoryIds': {
                ...(old['categoryIds'] as List? ?? []),
                ...(w['categoryIds'] as List? ?? []),
              }.toList(),
            };
    }
    final changes = <String, dynamic>{
      'creators': {
        ...creatorDoc,
        'undo': null,
        'schemaVersion': 1,
        'items': creators.values.map((v) => v.toJson()).toList(),
      },
      'library': {
        ...oldLibrary,
        'schemaVersion': 1,
        'categories': categories,
        'items': works.values.toList(),
      },
    };
    for (final h in jsonMap(incoming['history']).entries) {
      final merged = <String, dynamic>{};
      for (final item in [
        ...(current[h.key] as List? ?? []),
        ...(h.value as List),
      ]) {
        final key = item is String ? item : '${jsonMap(item)['id']}';
        if (key.isNotEmpty && key != 'null') {
          merged.putIfAbsent(key, () => item);
        }
      }
      changes[h.key] = merged.values
          .take(h.key.startsWith('history:browse:') ? 1000 : 20)
          .toList();
    }
    return _BackupMergePlan(changes, blocking);
  }
}

String _accountLabel(CreatorAccount account) =>
    account.verified && account.namespace.isNotEmpty
    ? '${account.namespace} / ${account.accountId}'
    : '${account.instanceId} / ${account.creatorId.isEmpty ? account.url : account.creatorId}';

Iterable<String> _historySources(Map<String, dynamic> value) sync* {
  for (final key in jsonMap(value['history']).keys) {
    if (key == 'history:search:host') continue;
    final match = RegExp(r'^history:(?:browse|search):(.+)$').firstMatch(key);
    if (match != null) yield match[1]!;
  }
}

class LibraryBackupPreviewChanged extends StateError {
  LibraryBackupPreviewChanged() : super('本地数据已变化，请重新确认合并预览');
}

class BackupAccountConflict {
  const BackupAccountConflict(
    this.creatorId,
    this.creatorName,
    this.accountId,
    this.existingIdentity,
    this.incomingIdentity,
  );
  final String creatorId,
      creatorName,
      accountId,
      existingIdentity,
      incomingIdentity;
}

class _BackupMergePlan {
  const _BackupMergePlan(this.changes, this.blocking);
  final Map<String, dynamic> changes;
  final List<BackupAccountConflict> blocking;
}

enum BackupPreviewSection {
  newCreators,
  existingCreators,
  newWorks,
  existingWorks,
  accounts,
  missingSources,
  blockedAccounts,
  history,
}

enum BackupAccountDisposition { existing, conflict, ignored }

class LibraryBackupDetail {
  LibraryBackupDetail({
    required this.title,
    required this.reference,
    this.incomingTitle,
    this.starred,
    Iterable<String> categoryNames = const [],
    this.disposition,
    this.conflict,
    this.count,
  }) : categoryNames = List.unmodifiable(categoryNames);
  final String title, reference;
  final String? incomingTitle;
  final bool? starred;
  final List<String> categoryNames;
  final BackupAccountDisposition? disposition;
  final BackupAccountConflict? conflict;
  final int? count;
}

class LibraryBackupPreview {
  LibraryBackupPreview(
    this.value,
    this.creators,
    this.works,
    this.categories,
    this.overlaps,
    this.accountConflicts,
    this.missingSources, {
    this.current = const {},
    this.merged = const {},
    this.fingerprint = '',
    this.blockingConflicts = const [],
  });
  final Map<String, dynamic> value;
  final int creators, works, categories, overlaps, accountConflicts;
  final Set<String> missingSources;
  final Map<String, dynamic> current, merged;
  final String fingerprint;
  final List<BackupAccountConflict> blockingConflicts;
  late final _oldCreators = {
    for (final c in jsonMaps(jsonMap(current['creators'])['items']))
      '${c['id']}': c,
  };
  late final _oldWorks = {
    for (final w in jsonMaps(jsonMap(current['library'])['items']))
      LocalFavorite.fromJson(w).key: w,
  };
  late final _mergedWorks = {
    for (final w in jsonMaps(jsonMap(merged['library'])['items']))
      LocalFavorite.fromJson(w).key: w,
  };
  late final _mergedCreators = {
    for (final c in jsonMaps(jsonMap(merged['creators'])['items']))
      '${c['id']}': LibraryCreator.fromJson(c),
  };
  late final _identities = {
    for (final c in _oldCreators.values)
      for (final a in LibraryCreator.fromJson(c).accounts) a.identityKey,
  };
  late final _mergedAccounts = {
    for (final c in _mergedCreators.values)
      c.id: {for (final a in c.accounts) a.identityKey: a},
  };
  late final _incomingCreators = jsonMaps(
    value['creators'],
  ).map(LibraryCreator.fromJson).toList(growable: false);
  late final _sourceNames = {
    for (final w in jsonMaps(jsonMap(value['library'])['items']))
      if ('${w['sourceName'] ?? ''}'.trim().isNotEmpty)
        LocalFavorite.fromJson(w).ref.instanceId: '${w['sourceName']}',
    for (final w in jsonMaps(jsonMap(current['library'])['items']))
      if ('${w['sourceName'] ?? ''}'.trim().isNotEmpty)
        LocalFavorite.fromJson(w).ref.instanceId: '${w['sourceName']}',
  };
  final _rows = <BackupPreviewSection, List<Object>>{};

  List<Object> _index(BackupPreviewSection section) =>
      _rows.putIfAbsent(section, () {
        switch (section) {
          case BackupPreviewSection.newCreators:
          case BackupPreviewSection.existingCreators:
            return jsonMaps(value['creators'])
                .where(
                  (c) =>
                      _oldCreators.containsKey('${c['id']}') ==
                      (section == BackupPreviewSection.existingCreators),
                )
                .toList();
          case BackupPreviewSection.newWorks:
          case BackupPreviewSection.existingWorks:
            return jsonMaps(jsonMap(value['library'])['items'])
                .where(
                  (w) =>
                      _oldWorks.containsKey(LocalFavorite.fromJson(w).key) ==
                      (section == BackupPreviewSection.existingWorks),
                )
                .toList();
          case BackupPreviewSection.accounts:
            return [
              for (final c in _incomingCreators)
                for (final account in c.accounts)
                  if (_identities.contains(account.identityKey) ||
                      _mergedAccounts[c.id]?[account.identityKey]?.status ==
                          'conflict')
                    (creator: c, account: account),
            ];
          case BackupPreviewSection.missingSources:
            return missingSources.toList();
          case BackupPreviewSection.blockedAccounts:
            return blockingConflicts;
          case BackupPreviewSection.history:
            return jsonMap(value['history']).entries.toList();
        }
      });

  int count(BackupPreviewSection section) => _index(section).length;
  List<LibraryBackupDetail> details(
    BackupPreviewSection section, {
    int offset = 0,
    int limit = 20,
  }) {
    if (offset < 0 || limit < 1 || limit > 100) {
      throw ArgumentError('Invalid preview page');
    }
    return _index(section)
        .skip(offset)
        .take(limit)
        .map((entry) {
          switch (section) {
            case BackupPreviewSection.newCreators:
            case BackupPreviewSection.existingCreators:
              final raw = entry as Map<String, dynamic>;
              final old = _oldCreators['${raw['id']}'];
              return LibraryBackupDetail(
                title: '${old?['name'] ?? raw['name']}',
                reference: '${raw['id']}',
                incomingTitle: '${raw['name']}',
              );
            case BackupPreviewSection.newWorks:
            case BackupPreviewSection.existingWorks:
              final raw = entry as Map<String, dynamic>;
              final incoming = LocalFavorite.fromJson(raw);
              final finalWork = _mergedWorks[incoming.key] ?? raw;
              final categories = jsonMap(
                jsonMap(merged['library'])['categories'],
              );
              return LibraryBackupDetail(
                title: '${finalWork['title'] ?? incoming.title}',
                incomingTitle: incoming.title,
                reference: '${incoming.ref.instanceId} / ${incoming.ref.id}',
                starred: finalWork['starred'] == true,
                categoryNames: (finalWork['categoryIds'] as List? ?? []).map(
                  (id) => '${categories[id] ?? id}',
                ),
              );
            case BackupPreviewSection.accounts:
              final row =
                  entry as ({LibraryCreator creator, CreatorAccount account});
              final finalAccount =
                  _mergedAccounts[row.creator.id]?[row.account.identityKey];
              return LibraryBackupDetail(
                title:
                    _mergedCreators[row.creator.id]?.name ?? row.creator.name,
                reference: _accountLabel(row.account),
                disposition: finalAccount == null
                    ? BackupAccountDisposition.ignored
                    : finalAccount.status == 'conflict'
                    ? BackupAccountDisposition.conflict
                    : BackupAccountDisposition.existing,
              );
            case BackupPreviewSection.missingSources:
              final id = entry as String;
              return LibraryBackupDetail(
                title: _sourceNames[id] ?? id,
                reference: id,
              );
            case BackupPreviewSection.blockedAccounts:
              final conflict = entry as BackupAccountConflict;
              return LibraryBackupDetail(
                title: conflict.creatorName,
                reference: conflict.accountId,
                conflict: conflict,
              );
            case BackupPreviewSection.history:
              final row = entry as MapEntry<String, dynamic>;
              return LibraryBackupDetail(
                title: row.key,
                reference: row.key,
                count: (merged[row.key] as List? ?? []).length,
              );
          }
        })
        .toList(growable: false);
  }

  Set<String> get sourceIds => {
    for (final raw in jsonMaps(value['creators']))
      for (final account in LibraryCreator.fromJson(raw).accounts)
        if (account.bound) account.instanceId,
    for (final raw in jsonMaps(jsonMap(value['library'])['items']))
      LocalFavorite.fromJson(raw).ref.instanceId,
    ..._historySources(value),
  };
  bool get hasManifest => value['manifest'] is Map;
  int get coversToRefresh => works;
}
