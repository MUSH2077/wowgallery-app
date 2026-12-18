import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../core/preference_store.dart';
import 'plugin_runtime.dart';
import 'source_registry.dart';
import 'source_operation_policy.dart';

final sourceUserBackupProvider =
    Provider.family<SourceUserBackup, SourceRegistry>((ref, registry) {
      final backup = SourceUserBackup(registry);
      ref.onDispose(backup.dispose);
      return backup;
    });

typedef _BackupList = ({
  String id,
  String category,
  String operation,
  Map<String, dynamic> parameters,
});
typedef SourceUserBackupFailure = ({String stage, String code});
typedef SourceBackupCategory = ({
  String id,
  String category,
  String? label,
  bool hasCollections,
});
typedef SourceBackupCollection = ({String id, String label});
typedef SourceBackupSelection = Map<String, Set<String>?>;
typedef SourceBackupOptions = ({
  String context,
  List<SourceBackupCategory> categories,
  SourceBackupSelection? selection,
});

enum SourceUserBackupPhase {
  preparing,
  checkingAccount,
  findingLists,
  readingFavorites,
  readingFollows,
  readingLikes,
  readingSubscriptions,
  readingProfile,
  waitingToSave,
  saving,
}

typedef SourceUserBackupProgress = ({
  SourceUserBackupPhase phase,
  int completedPages,
});

class _BackupJob {
  _BackupJob(this.context);

  final String context;
  final cancellation = PluginCancellation();
  SourceUserBackupProgress progress = (
    phase: SourceUserBackupPhase.preparing,
    completedPages: 0,
  );
}

enum SourceBackupFrequency {
  daily(1),
  everyThreeDays(3),
  weekly(7),
  everyThirtyDays(30);

  const SourceBackupFrequency(this.days);

  final int days;

  Duration get interval => Duration(days: days);
}

/// Foreground-only snapshots. Each run uses the current instance's granted
/// read operations and keeps the previous complete snapshot if a read fails.
class SourceUserBackup extends ChangeNotifier {
  SourceUserBackup(this.registry, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final SourceRegistry registry;
  final DateTime Function() _now;
  final _jobs = <String, _BackupJob>{};
  final _retryAfter = <String, DateTime>{};
  final _errors = <String, SourceUserBackupFailure>{};
  final _changingSelection = <String>{};
  final _catalogs = <String, PluginCancellation>{};
  static const _retryInterval = Duration(hours: 1);
  static const _pageInterval = Duration(seconds: 1);
  // The normal interpreter budget is 30 seconds. A backup step also covers
  // registry preparation and authorization before entering the interpreter.
  static const _stepTimeout = Duration(seconds: 45);
  // A declaration selects a reviewed family of reads. It never provides
  // executable parameters or a child operation for an automatic job.
  static const _listOperations = {
    'favorites': {'browse', 'imageFavoriteItems'},
    'favoriteGroups': {'favoriteGroups', 'browse'},
    'bookmarks': {'browse'},
    'bookmarkTags': {'bookmarkTags', 'browse'},
    'likes': {'browse'},
    'followingCreators': {'followingCreators', 'browse'},
    'followingUsers': {'followingUsers', 'browse'},
    'followingGroups': {'followingGroups', 'browse'},
    'subscriptions': {'subscriptions', 'browse'},
    'videoFavorites': {'videoFavoriteFolders'},
  };
  Timer? _timer;
  bool _foreground = false;
  bool _closed = false;
  bool _sweeping = false;

  String _enabledKey(String id) => 'wowgallery_source_auto_backup_v1:$id';
  bool enabled(String id) =>
      readLocalPreference<bool>(registry.store.preferences, _enabledKey(id)) ??
      false;
  String _frequencyKey(String id) =>
      'wowgallery_source_backup_frequency_days_v1:$id';

  SourceBackupFrequency frequency(String id) {
    final days = readLocalPreference<int>(
      registry.store.preferences,
      _frequencyKey(id),
    );
    return SourceBackupFrequency.values
            .where((frequency) => frequency.days == days)
            .firstOrNull ??
        SourceBackupFrequency.everyThirtyDays;
  }

  /// Changes the interval measured from the last completed backup.
  Future<void> setFrequency(String id, SourceBackupFrequency value) async {
    registry.store.find(id);
    await commitLocalPreference(
      registry.store.preferences,
      _frequencyKey(id),
      value.days,
    );
    if (_closed) return;
    notifyListeners();
    if (_foreground && enabled(id)) unawaited(_sweep());
  }

  String _selectionKey(String accountKey) =>
      'wowgallery_source_backup_scope_v1:$accountKey';

  SourceBackupSelection? _readSelection(String accountKey) {
    final stored = readLocalPreference<String>(
      registry.store.preferences,
      _selectionKey(accountKey),
    );
    if (stored == null) return null;
    final decoded = jsonDecode(stored) as Map<String, dynamic>;
    return {
      for (final entry in decoded.entries)
        entry.key: entry.value == true
            ? null
            : (entry.value as List).cast<String>().toSet(),
    };
  }

  /// Inspects signed capability metadata locally. A scope belongs to the
  /// current connection and login identity.
  Future<SourceBackupOptions> options(String id) async {
    final context = registry.browseSessionContext(id);
    final accountKey = await _accountKey(id);
    final source = registry.store.find(id);
    final description =
        registry.cachedDescription(id) ??
        await registry.localPluginSpecification(source.pluginId);
    _checkContext(id, context);
    final labels = <String, String>{
      for (final item in description.capabilities.entries)
        if (item['id'] case final String key)
          if (item['label'] case final String label when label.isNotEmpty)
            key: label,
      for (final block
          in description.presentation.region('account.backup').blocks)
        if (block.data['label'] case final String label when label.isNotEmpty)
          block.id: label,
    };
    return (
      context: context,
      categories: [
        for (final read in _lists(description))
          (
            id: read.id,
            category: read.category,
            label: labels[read.id.split(':').first],
            hasCollections: _hasCollections(read, description),
          ),
      ],
      selection: _readSelection(accountKey),
    );
  }

  /// Persists the next scan's scope. A null scope selects all supported lists
  /// and a null entry selects the entire list.
  Future<void> setSelection(
    String id,
    SourceBackupSelection? selection, {
    required String context,
  }) async {
    _checkContext(id, context);
    if (running(id) || !_changingSelection.add(id)) {
      throw StateError('Backup scope is busy');
    }
    try {
      final accountKey = await _accountKey(id);
      _checkContext(id, context);
      await commitLocalPreference(
        registry.store.preferences,
        _selectionKey(accountKey),
        selection == null ? null : jsonEncode(_selectionJson(selection)),
      );
      if (!_closed) notifyListeners();
    } finally {
      _changingSelection.remove(id);
    }
  }

  static Map<String, Object> _selectionJson(SourceBackupSelection selection) =>
      {
        for (final entry in selection.entries)
          entry.key: entry.value?.toList() ?? true,
      };

  void _checkContext(String id, String context) {
    if (_closed || context != registry.browseSessionContext(id)) {
      throw const PluginExecutionException(
        'Source changed',
        code: 'auth_changed',
      );
    }
  }

  /// Reads only the selected parent catalog on explicit request. Child
  /// contents are collected by the backup job after the scope is saved.
  Future<List<SourceBackupCollection>> collections(
    String id,
    String category, {
    required String context,
    required PluginCancellation cancellation,
  }) async {
    _checkContext(id, context);
    if (running(id) || _catalogs.containsKey(id)) {
      throw StateError('Backup scope is busy');
    }
    _catalogs[id] = cancellation;
    try {
      cancellation.check();
      final description = await registry
          .descriptionFor(id, cancellation: cancellation)
          .timeout(_stepTimeout);
      _checkContext(id, context);
      final parent = _lists(
        description,
      ).where((read) => read.id == category).firstOrNull;
      if (parent == null || !_hasCollections(parent, description)) {
        return const [];
      }
      final choices = <String, SourceBackupCollection>{};
      final seen = <String>{};
      Object? cursor;
      for (var page = 0; page < 300; page++) {
        _checkContext(id, context);
        cancellation.check();
        final response = await registry
            .call(id, parent.operation, {
              ...parent.parameters,
              if (cursor != null) 'cursor': cursor,
            }, cancellation: cancellation)
            .timeout(_stepTimeout);
        _checkContext(id, context);
        _validateList(response, parent);
        for (final item in _collectionRows(response)) {
          final summary = _summary(item);
          if (summary == null) continue;
          final key = summary['id'] as String;
          if (_child(parent, item, key, description) == null) continue;
          choices[key] = (
            id: key,
            label:
                (summary['title'] ??
                        summary['name'] ??
                        summary['displayName'] ??
                        key)
                    as String,
          );
        }
        cursor = response['cursor'];
        if (cursor == null) return choices.values.toList();
        if (!seen.add(jsonEncode(cursor))) {
          throw const FormatException('Repeated backup cursor');
        }
        await cancellation.wait(Future<void>.delayed(_pageInterval));
      }
      throw const FormatException('Backup page limit');
    } finally {
      _catalogs.remove(id);
      cancellation.cancel();
    }
  }

  String _verificationKey(String id) =>
      'wowgallery_source_backup_verification_v1:$id';

  /// An automatic run cannot resume a source that requested verification.
  bool requiresVerification(String id) =>
      _errors[id]?.code == 'verification_required' ||
      readLocalPreference<bool>(
            registry.store.preferences,
            _verificationKey(id),
          ) ==
          true;

  bool running(String id) => _jobs.containsKey(id);
  bool failed(String id) => _errors.containsKey(id);

  /// Page counts are cumulative for the current run. An exact total is unknown.
  SourceUserBackupProgress? progress(String id) {
    final job = _jobs[id];
    return job != null &&
            !job.cancellation.isCancelled &&
            job.context == registry.browseSessionContext(id)
        ? job.progress
        : null;
  }

  /// Cancels collection or the wait for storage, before the snapshot write begins.
  void cancelRefresh(String id) {
    final job = _jobs[id];
    if (job != null && job.progress.phase != SourceUserBackupPhase.saving) {
      job.cancellation.cancel();
    }
  }

  /// In-memory diagnostic names. Payloads, parameters, and account data are excluded.
  SourceUserBackupFailure? lastFailure(String id) => _errors[id];

  Future<void> setEnabled(String id, bool value) async {
    registry.store.find(id);
    await commitLocalPreference(
      registry.store.preferences,
      _enabledKey(id),
      value,
    );
    if (_closed) return;
    if (!value) _jobs[id]?.cancellation.cancel();
    _retryAfter.remove(id);
    _errors.remove(id);
    notifyListeners();
    if (value && _foreground) unawaited(_sweep());
  }

  void setForeground(bool value) {
    if (_closed || value == _foreground) return;
    _foreground = value;
    _timer?.cancel();
    if (value) {
      _timer = Timer.periodic(const Duration(minutes: 15), (_) {
        unawaited(_sweep());
      });
      unawaited(_sweep());
    } else {
      for (final job in _jobs.values) {
        job.cancellation.cancel(reason: PluginCancellationReason.background);
      }
    }
  }

  Future<void> _sweep() async {
    if (_sweeping || !_foreground || _closed) return;
    _sweeping = true;
    try {
      for (final source in registry.store.metadataInstances) {
        if (!_foreground || _closed) break;
        if (source.enabled &&
            enabled(source.id) &&
            registry.packages.isEnabled(source.pluginId)) {
          await refresh(source.id, ifDue: true);
        }
      }
    } finally {
      _sweeping = false;
    }
  }

  Future<String> _accountKey(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    // A server or file connection change must not expose the former snapshot.
    final source = registry.store.find(id);
    final connection = [
      for (final key in [
        'baseUrl',
        'url',
        'host',
        'port',
        'share',
        'directory',
        'root',
        'path',
      ])
        source.config[key],
    ];
    String? account;
    for (final field in [
      'userId',
      'username',
      'accessToken',
      'authToken',
      'apiKey',
    ]) {
      cancellation?.check();
      account = await registry.knownInteractionAccount(id, field);
      if (account != null) break;
    }
    cancellation?.check();
    return sha256
        .convert(
          utf8.encode(jsonEncode([id, source.pluginId, connection, account])),
        )
        .toString();
  }

  /// Returns only the last complete snapshot for the current connection and
  /// account. Credentials and the internal account digest are never exported.
  Future<Map<String, dynamic>?> snapshot(String id) async {
    final current = registry.browseSessionContext(id);
    final key = await _accountKey(id);
    final database = await registry.hostDatabase;
    if (_closed ||
        current != registry.browseSessionContext(id) ||
        key != await _accountKey(id) ||
        current != registry.browseSessionContext(id)) {
      return null;
    }
    final value = database.read('source-user-backup:$key');
    return value is Map ? jsonMap(value) : null;
  }

  /// A manual refresh still requires the instance's backup switch to be on.
  Future<void> refresh(String id, {bool ifDue = false}) async {
    if (_closed ||
        !enabled(id) ||
        running(id) ||
        _changingSelection.contains(id) ||
        _catalogs.containsKey(id)) {
      return;
    }
    final instance = registry.store.findOrNull(id);
    if (instance == null ||
        !instance.enabled ||
        !registry.packages.isEnabled(instance.pluginId)) {
      return;
    }
    if (ifDue &&
        (requiresVerification(id) ||
            (_retryAfter[id]?.isAfter(_now()) ?? false))) {
      return;
    }
    final context = registry.browseSessionContext(id);
    final job = _jobs[id] = _BackupJob(context);
    final cancel = job.cancellation;
    var stage = 'storage';
    var completedPages = 0;
    notifyListeners();
    void check() {
      cancel.check();
      if (_closed ||
          !enabled(id) ||
          context != registry.browseSessionContext(id)) {
        throw const PluginExecutionException(
          'Source changed',
          code: 'auth_changed',
        );
      }
    }

    Future<T> waitForStep<T>(Future<T> Function() start) {
      check();
      return cancel
          .wait(start())
          .timeout(
            _stepTimeout,
            onTimeout: () {
              cancel.cancel(reason: PluginCancellationReason.timeout);
              throw const PluginExecutionException(
                'Backup step timed out',
                code: 'timeout',
              );
            },
          );
    }

    void updateProgress(SourceUserBackupPhase phase) {
      final next = (phase: phase, completedPages: completedPages);
      if (job.progress == next) return;
      job.progress = next;
      notifyListeners();
    }

    try {
      final database = await waitForStep(() => registry.hostDatabase);
      stage = 'account';
      updateProgress(SourceUserBackupPhase.checkingAccount);
      final key = await waitForStep(
        () => _accountKey(id, cancellation: cancel),
      );
      check();
      final selection = _readSelection(key);
      if (selection?.isEmpty == true) return;
      final scope = 'source-user-backup:$key';
      final previous = jsonMap(database.read(scope));
      final last = DateTime.tryParse('${previous['createdAt'] ?? ''}');
      if (ifDue &&
          last != null &&
          _now().difference(last) < frequency(id).interval) {
        return;
      }
      stage = 'describe';
      updateProgress(SourceUserBackupPhase.findingLists);
      final description = await waitForStep(
        () => registry.descriptionFor(id, cancellation: cancel),
      );
      check();
      final lists = <String, dynamic>{};
      var remainingPages = 300;
      var readPage = false;
      Future<Map<String, dynamic>> collect(
        _BackupList list,
        SourceUserBackupPhase phase, {
        Set<String>? selectedCollections,
      }) async {
        check();
        stage = list.operation == 'browse'
            ? 'browse:${list.parameters['entry']}'
            : list.operation;
        updateProgress(phase);
        final items = <String, Map<String, dynamic>>{};
        final creators = <String, Map<String, dynamic>>{};
        final collections = <String, Map<String, dynamic>>{};
        final tags = <String>{};
        final children = <String, _BackupList>{};
        final seen = <String>{};
        Object? cursor;
        do {
          check();
          if (remainingPages-- <= 0) {
            throw const FormatException('Backup page limit');
          }
          if (readPage) {
            // Account backup can span many lists. Give foreground browsing a
            // gap between pages and stop waiting when the source is cancelled.
            await cancel.wait(Future<void>.delayed(_pageInterval));
            check();
          }
          readPage = true;
          final response = await waitForStep(
            () => registry.call(id, list.operation, {
              ...list.parameters,
              if (cursor != null) 'cursor': cursor,
            }, cancellation: cancel),
          );
          check();
          _validateList(response, list);
          if (selectedCollections == null) {
            for (final item in jsonMaps(response['items'])) {
              if (_summary(item) case final summary?) {
                items[summary['id'] as String] = {
                  ...summary,
                  if (_summary(jsonMap(item['creator'])) case final creator?)
                    'creator': creator,
                };
              }
            }
            for (final item in jsonMaps(response['creators'])) {
              if (_summary(item) case final summary?) {
                creators[summary['id'] as String] = summary;
              }
            }
            if (list.operation == 'bookmarkTags') {
              for (final tag in jsonMaps(response['tags'])) {
                if (tag['name'] case final String name
                    when name.length <= 512) {
                  tags.add(name);
                }
              }
            }
          }
          for (final item in _collectionRows(response)) {
            if (_summary(item) case final summary?) {
              final itemId = summary['id'] as String;
              if (selectedCollections != null &&
                  !selectedCollections.contains(itemId)) {
                continue;
              }
              collections[itemId] = summary;
              if (_child(list, item, itemId, description) case final read?) {
                children[itemId] = read;
              } else if (selectedCollections != null) {
                throw const FormatException('Selected backup list unavailable');
              }
            }
          }
          cursor = response['cursor'];
          if (cursor != null && !seen.add(jsonEncode(cursor))) {
            throw const FormatException('Repeated backup cursor');
          }
          completedPages++;
          updateProgress(phase);
        } while (cursor != null);
        return {
          'items': items.values.toList(),
          'creators': creators.values.toList(),
          if (list.operation == 'bookmarkTags') 'tags': tags.toList(),
          'collections': [
            for (final entry in collections.entries)
              {
                ...entry.value,
                if (children[entry.key] case final child?)
                  'contents': await collect(child, phase),
              },
          ],
        };
      }

      final reads = _lists(description);
      // A failed authorization can hide personal entries in the description.
      // Do not replace a complete snapshot with a partially visible catalog.
      final required = selection?.keys ?? jsonMap(previous['lists']).keys;
      if (!reads.map((read) => read.id).toSet().containsAll(required)) {
        throw const FormatException('Selected backup list unavailable');
      }
      for (final read in reads) {
        if (selection != null && !selection.containsKey(read.id)) continue;
        lists[read.id] = {
          ...await collect(
            read,
            _listPhase(read),
            selectedCollections: selection?[read.id],
          ),
          'collectedAt': _now().toUtc().toIso8601String(),
        };
      }
      stage = 'profile';
      updateProgress(SourceUserBackupPhase.readingProfile);
      final profile = <String, dynamic>{};
      for (final field in ['userId', 'username', 'accountName']) {
        final value = await waitForStep(
          () => registry.store.secrets.read(id, field),
        );
        if (value != null && value.isNotEmpty && value.length <= 512) {
          profile[field] = value;
        }
      }
      check();
      if (key !=
          await waitForStep(() => _accountKey(id, cancellation: cancel))) {
        // First auth can establish a new known identity. Retry in that namespace.
        throw const PluginExecutionException(
          'Account changed',
          code: 'auth_changed',
        );
      }
      final payload = {
        'schemaVersion': 1,
        'instanceId': id,
        'pluginId': instance.pluginId,
        'createdAt': _now().toUtc().toIso8601String(),
        'profile': profile,
        'cardAndReaderSettings': registry.gallery.displayOverrides(id)
          ..remove('shareTemplate'),
        'lists': lists,
        if (selection != null) 'backupScope': _selectionJson(selection),
      };
      if (utf8.encode(jsonEncode(payload)).length > 8 * 1024 * 1024) {
        throw const FormatException('Backup size limit');
      }
      stage = 'storage';
      updateProgress(SourceUserBackupPhase.waitingToSave);
      final started = Completer<void>();
      late final Future<void> write;
      await waitForStep(() {
        write = database.exclusive(() async {
          check();
          await database.write(
            scope,
            payload,
            beforeCommit: () {
              check();
              updateProgress(SourceUserBackupPhase.saving);
              check();
              started.complete();
            },
          );
        });
        // Bound the queue wait. After the write begins, await its real outcome.
        return Future.any([started.future, write]);
      });
      await write;
      if (requiresVerification(id)) {
        check();
        await commitLocalPreference(
          registry.store.preferences,
          _verificationKey(id),
          null,
        );
      }
      _errors.remove(id);
      _retryAfter.remove(id);
    } catch (error) {
      if ((!cancel.isCancelled ||
              cancel.reason == PluginCancellationReason.timeout) &&
          !_closed &&
          context == registry.browseSessionContext(id)) {
        final code = _failureCode(error);
        _errors[id] = (stage: stage, code: code);
        if (code == 'verification_required') {
          try {
            await commitLocalPreference(
              registry.store.preferences,
              _verificationKey(id),
              true,
            );
          } on PreferenceCommitFailure {
            // The in-memory verification state still pauses this session.
          }
        }
        _retryAfter[id] = _now().add(_retryInterval);
      }
    } finally {
      _jobs.remove(id);
      if (!_closed) notifyListeners();
    }
  }

  static Iterable<Map<String, dynamic>> _collectionRows(
    Map<String, dynamic> response,
  ) sync* {
    yield* jsonMaps(response['collections']);
    yield* jsonMaps(response['records']);
  }

  static void _validateList(Map<String, dynamic> response, _BackupList list) {
    final valid =
        const [
          'items',
          'creators',
          'collections',
          'records',
        ].any((key) => response[key] is List) ||
        list.operation == 'bookmarkTags' && response['tags'] is List;
    if (!valid ||
        response['relationshipStatus'] == 'limited' ||
        response['warning'] != null &&
            response['relationshipStatus'] != 'empty') {
      throw const FormatException('Incomplete backup list');
    }
  }

  static SourceUserBackupPhase _listPhase(_BackupList list) =>
      switch (list.category) {
        'followingCreators' ||
        'followingUsers' ||
        'followingGroups' => SourceUserBackupPhase.readingFollows,
        'likes' => SourceUserBackupPhase.readingLikes,
        'subscriptions' => SourceUserBackupPhase.readingSubscriptions,
        _ => SourceUserBackupPhase.readingFavorites,
      };

  /// Pure projection for settings. No credential or network lookup.
  static List<String> availableListIds(SourceDescription description) => [
    for (final list in _lists(description)) list.id,
  ];

  static List<_BackupList> _lists(SourceDescription description) {
    final caps = description.capabilities;
    final allowed = {
      for (final destination in description.navigation.destinations)
        if (destination.section == 'personal' && destination.scope == 'remote')
          ...destination.entries,
    };
    final blocks = {
      for (final b in description.presentation.region('account.backup').blocks)
        if (b.type == 'list') b.id: b,
    };
    final lists = <_BackupList>[];
    final seen = <String>{};
    void add(String id, Object? category, Object? op, {required bool entry}) {
      if (!RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(id) ||
          category is! String ||
          op is! String ||
          _listOperations[category]?.contains(op) != true ||
          !caps.supports(op) ||
          requiresIsolatedExecution(description, op) ||
          op == 'browse' && !entry ||
          !seen.add(id)) {
        return;
      }
      for (final restrict in _restrictionValues(caps, op, id)) {
        lists.add((
          id: restrict == null ? id : '$id:$restrict',
          category: category,
          operation: op,
          parameters: {
            if (op == 'browse') 'entry': id,
            if (restrict != null) 'restrict': restrict,
          },
        ));
      }
    }

    for (final entry in caps.entries) {
      final id = entry['id'];
      if (id is! String || !allowed.contains(id)) continue;
      final block = blocks.remove(id);
      if (block?.data['enabled'] == false) continue;
      final binding = jsonMap(entry['backup']);
      if (entry.containsKey('backup') &&
          (binding['enabled'] == false || binding['category'] is! String)) {
        continue;
      }
      final category = binding['category'] ?? block?.data['category'] ?? id;
      final op =
          block?.operation ??
          entry['operation'] ??
          (category == 'subscriptions' && caps.supports('subscriptions')
              ? 'subscriptions'
              : 'browse');
      add(id, category, op, entry: true);
    }
    // Older packages also declare independent account lists, including
    // follow groups that are not personal navigation entries.
    for (final block in blocks.values) {
      if (block.data['enabled'] == false) continue;
      final category = block.data['category'] ?? block.id;
      if (!block.data.containsKey('category') &&
          const {
                'favorites': 'imageFavoriteItems',
                'videoFavorites': 'videoFavoriteFolders',
                'followingUsers': 'followingUsers',
                'followingGroups': 'followingGroups',
              }[block.id] !=
              block.operation) {
        continue;
      }
      add(block.id, category, block.operation, entry: false);
    }
    return lists;
  }

  String _failureCode(Object error) {
    if (error is FormatException) {
      return switch (error.message) {
        'Backup page limit' => 'page_limit',
        'Backup size limit' => 'size_limit',
        'Repeated backup cursor' => 'looping_cursor',
        'Incomplete backup list' ||
        'Selected backup list unavailable' => 'incomplete_list',
        _ => 'format',
      };
    }
    final code = registry.diagnosticErrorCode(error);
    if (const {
          'auth',
          'auth_changed',
          'auth_required',
          'network',
          'permission',
          'rate_limit',
          'verification_required',
          'plugin',
          'unsupported',
          'timeout',
          'storage',
        }.contains(code) ||
        RegExp(r'^http_[45][0-9]{2}$').hasMatch(code)) {
      return code;
    }
    return 'other';
  }

  static Iterable<String?> _restrictionValues(
    SourceCapabilities caps,
    String operation,
    String entry,
  ) {
    final privacy = caps
        .controls(operation, entry)
        .leaves
        .where((field) => field['key'] == 'restrict')
        .firstOrNull;
    final options = jsonMaps(
      privacy?['options'],
    ).map((option) => option['value']).toSet();
    return options.contains('public') && options.contains('private')
        ? const ['public', 'private']
        : const [null];
  }

  static const _childOperations = {
    'favoriteGroups': 'favoriteGroupWorks',
    'followingGroups': 'followingGroupMembers',
    'videoFavorites': 'videoFavoriteFolderItems',
  };

  static bool _hasCollections(_BackupList list, SourceDescription description) {
    final operation = _childOperations[list.category];
    final caps = description.capabilities;
    return operation != null &&
            caps.supports(operation) &&
            !requiresIsolatedExecution(description, operation) ||
        list.category == 'favorites' &&
            list.operation == 'browse' &&
            caps
                .controls('browse', list.parameters['entry'] as String?)
                .leaves
                .any((field) => field['key'] == 'collection');
  }

  static _BackupList? _child(
    _BackupList parent,
    Map<String, dynamic> item,
    String id,
    SourceDescription description,
  ) {
    final operation = item['browseOperation'] ?? item['operation'];
    final params = jsonMap(item['parameters']);
    if (operation is! String ||
        !description.capabilities.supports(operation) ||
        requiresIsolatedExecution(description, operation)) {
      return null;
    }
    if (parent.category == 'favorites' &&
        parent.operation == 'browse' &&
        !parent.parameters.containsKey('collection') &&
        operation == 'browse' &&
        params['entry'] == parent.parameters['entry'] &&
        params['collection'] == id) {
      return (
        id: id,
        category: parent.category,
        operation: 'browse',
        parameters: {...parent.parameters, 'collection': id},
      );
    }
    final known = _childOperations[parent.category];
    return operation == known
        ? (
            id: id,
            category: parent.category,
            operation: operation,
            parameters: {'id': id},
          )
        : null;
  }

  static Map<String, dynamic>? _summary(Map<String, dynamic> entity) {
    final id = entity['id'] ?? entity['lookupKey'];
    if (id is! int && id is! String ||
        '$id'.isEmpty ||
        '$id'.length > 256 ||
        !RegExp(r'^[a-zA-Z0-9_.:@-]+$').hasMatch('$id')) {
      return null;
    }
    return {
      'id': '$id',
      for (final field in [
        'title',
        'name',
        'displayName',
        'postedAt',
        'savedAt',
      ])
        if (entity[field] case final String value when value.length <= 1024)
          field: value,
    };
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    for (final cancellation in _catalogs.values) {
      cancellation.cancel(reason: PluginCancellationReason.disposed);
    }
    for (final job in _jobs.values) {
      job.cancellation.cancel(reason: PluginCancellationReason.disposed);
    }
    super.dispose();
  }
}
