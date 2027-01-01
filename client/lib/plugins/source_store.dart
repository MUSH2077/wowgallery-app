import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'legacy_source_preferences.dart';
import '../library/host_database.dart';
import '../core/preference_store.dart';
import '../core/local_write_queue.dart';

class SourceSecrets {
  SourceSecrets({
    required this._read,
    required this._write,
    required this._delete,
    this.allowScopeCreation = true,
    this.storedKeys,
  });
  final Future<String?> Function(String) _read;
  final Future<void> Function(String, String) _write;
  final Future<void> Function(String) _delete;
  final Map<String, int> _revisions = {};
  final Map<String, Map<String, String>> _sessions = {};
  final Set<String> _checkedSessions = {};
  final Map<String, Future<void>> _pendingWrites = {};
  int revision(String instance) => _revisions[instance] ?? 0;

  final bool allowScopeCreation;
  final Future<Iterable<String>> Function()? storedKeys;
  bool Function(String)? writesBlocked;

  void _requireWritable(String instance) {
    if (writesBlocked?.call(instance) == true) throw StateError('来源不可用');
  }

  /// Keep an empty bundle as a read barrier until even obsolete individual
  /// fields have gone. A failed cleanup may be re-entered after process death.
  Future<void> clearInstance(String instance, Iterable<String> known) {
    final bundle = _key(instance, 'sessionBundleV1');
    final prefix = 'wowgallery_source:$instance:';
    _revisions[instance] = revision(instance) + 1;
    return _enqueue(instance, () async {
      final fields = <String>{...known, ...?_sessions[instance]?.keys};
      final keys = {for (final field in fields) _key(instance, field)};
      final enumerate = storedKeys;
      if (enumerate != null) {
        for (final key in await enumerate()) {
          if (key.startsWith(prefix) &&
              RegExp(
                r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$',
              ).hasMatch(key.substring(prefix.length))) {
            keys.add(key);
          }
        }
      }
      keys.remove(bundle);
      await _persistSession(instance, {});
      _publishSession(instance, {});
      for (final key in keys) {
        await _delete(key);
        if (await _read(key) != null) throw StateError('登录信息清理未完成');
      }
      await _delete(bundle);
      if (await _read(bundle) != null) throw StateError('登录信息清理未完成');
      _sessions.remove(instance);
      _checkedSessions.remove(instance);
    });
  }

  Future<List<int>>? _cacheScopeKey;
  Future<List<int>> _loadCacheScopeKey() async {
    const key = 'wowgallery_mixed_feed_scope_key';
    final stored = await _read(key);
    if (stored != null) return base64Url.decode(stored);
    if (!allowScopeCreation) throw StateError('Missing authorization key');
    final random = Random.secure();
    final bytes = List.generate(32, (_) => random.nextInt(256));
    await _write(key, base64UrlEncode(bytes));
    return bytes;
  }

  /// Authorizes cache reads across restart without exposing credentials or
  /// writing an unkeyed digest of potentially guessable credentials.
  Future<String> browsingCacheScope(
    String instance,
    Iterable<String> fields,
    Object context,
  ) async {
    final generation = revision(instance);
    await _pendingWrites[instance];
    final credentials = [
      for (final field in fields) await read(instance, field),
    ];
    final key = await (_cacheScopeKey ??= _loadCacheScopeKey().catchError((
      Object error,
    ) {
      _cacheScopeKey = null;
      throw error;
    }));
    if (revision(instance) != generation) {
      throw StateError('Source credentials changed during cache preparation');
    }
    return Hmac(
      sha256,
      key,
    ).convert(utf8.encode(jsonEncode([context, credentials]))).toString();
  }

  String _key(String instance, String field) {
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,100}$').hasMatch(instance) ||
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$').hasMatch(field)) {
      throw const FormatException('凭据标识无效');
    }
    if (instance == 'auto-gallery.default' && field == 'accessToken') {
      return 'wowgallery_auth_token';
    }
    return 'wowgallery_source:$instance:$field';
  }

  Future<Map<String, String>?> _session(String instance) async {
    if (_checkedSessions.contains(instance)) return _sessions[instance];
    final raw = await _read(_key(instance, 'sessionBundleV1'));
    if (_checkedSessions.contains(instance)) return _sessions[instance];
    if (raw != null) {
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['version'] != 1 ||
          value['values'] is! Map ||
          (value['values'] as Map).entries.any(
            (e) => e.key is! String || e.value is! String,
          )) {
        throw const FormatException('凭据标识无效');
      }
      _sessions[instance] = Map<String, String>.from(value['values'] as Map);
    }
    _checkedSessions.add(instance);
    return _sessions[instance];
  }

  Future<void> _enqueue(String instance, Future<void> Function() action) {
    final next = (_pendingWrites[instance] ?? Future<void>.value()).then(
      (_) => action(),
    );
    _pendingWrites[instance] = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return next;
  }

  Future<void> _persistSession(
    String instance,
    Map<String, String> values,
  ) async {
    final encoded = jsonEncode({'version': 1, 'values': values});
    final key = _key(instance, 'sessionBundleV1');
    try {
      await _write(key, encoded);
    } catch (_) {
      // A storage error may arrive after an atomic value was persisted.
      if (await _read(key) != encoded) rethrow;
    }
  }

  void _publishSession(String instance, Map<String, String> values) {
    _sessions[instance] = Map.of(values);
    _checkedSessions.add(instance);
  }

  Future<void> _saveSession(String instance, Map<String, String> values) async {
    await _persistSession(instance, values);
    _publishSession(instance, values);
  }

  Future<String?> read(String instance, String field) async {
    final key = _key(instance, field);
    final session = await _session(instance);
    return session == null ? _read(key) : session[field];
  }

  Future<void> write(String instance, String field, String value) {
    final key = _key(instance, field);
    _revisions[instance] = revision(instance) + 1;
    return _enqueue(instance, () async {
      _requireWritable(instance);
      final session = await _session(instance);
      if (session == null) return _write(key, value);
      await _saveSession(instance, {...session, field: value});
    });
  }

  Future<void> delete(String instance, String field) {
    final key = _key(instance, field);
    _revisions[instance] = revision(instance) + 1;
    return _enqueue(instance, () async {
      _requireWritable(instance);
      final session = await _session(instance);
      if (session == null) return _delete(key);
      await _saveSession(instance, {...session}..remove(field));
    });
  }

  /// A verified login changes one secure value, rather than partially replacing fields.
  Future<void> commitSession(
    String instance,
    Map<String, String?> changes,
    Iterable<String> fields,
    void Function() checkCurrent,
  ) => _enqueue(instance, () async {
    _requireWritable(instance);
    checkCurrent();
    final previous = await _session(instance);
    checkCurrent();
    final values = previous == null
        ? <String, String>{}
        : Map<String, String>.of(previous);
    if (previous == null) {
      for (final field in fields) {
        final value = await _read(_key(instance, field));
        checkCurrent();
        if (value != null) values[field] = value;
      }
    }
    final original = Map<String, String>.of(values);
    for (final entry in changes.entries) {
      _key(instance, entry.key);
      if (entry.value == null) {
        values.remove(entry.key);
      } else {
        values[entry.key] = entry.value!;
      }
    }
    checkCurrent();
    await _persistSession(instance, values);
    try {
      checkCurrent();
    } catch (_) {
      // Keep the write queue until restoration finishes. A newer queued login
      // or logout cannot be overwritten by this candidate's old snapshot.
      await _persistSession(instance, original);
      _publishSession(instance, original);
      rethrow;
    }
    _revisions[instance] = revision(instance) + 1;
    _publishSession(instance, values);
  });
}

class SourceStore extends ChangeNotifier {
  SourceStore(this.preferences, this.secrets);
  final SharedPreferences preferences;
  final SourceSecrets secrets;
  bool Function(String)? unavailable;
  HostDatabase? database;
  Future<HostDatabase> Function()? databaseReady;
  static const instancesKey = 'wowgallery_source_instances_v1';
  static const _switcherOrderKey = 'wowgallery_source_switcher_order_v1';
  static const migrationKey = 'wowgallery_source_migration_v1';
  static const presets = {
    'pixiv': 'Pixiv',
    'danbooru': 'Danbooru',
    'x': 'X',
    'device': '手机图库',
    'auto-gallery': '服务器图库',
    'webdav': 'WebDAV',
    'smb': 'SMB',
  };
  String? _lookupJson;
  int _settingsRevision = 0;

  /// Changes when the persisted instance snapshot changes, including imports.
  /// This does not track live database history or credential revisions.
  int get settingsRevision {
    _refreshLookup();
    return _settingsRevision;
  }

  final _saves = LocalWriteQueue();
  final _pendingSaves = <Future<void>>{};
  Future<void> get pendingSaves async {
    while (_pendingSaves.isNotEmpty) {
      await Future.wait(
        _pendingSaves.toList().map(
          (f) => f.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        ),
      );
    }
  }

  List<SourceInstance> _lookupInstances = const [];
  final _configurationJson = <SourceInstance, String>{};

  List<SourceInstance> _decodeInstances(String? raw) {
    if (raw == null) {
      return [];
    }
    return jsonMaps(jsonDecode(raw)).map(SourceInstance.fromJson).toList();
  }

  SourceInstance _withSearchHistory(SourceInstance instance) => database == null
      ? instance
      : instance.copyWith(
          navigation: {
            ...instance.navigation,
            'searchHistory':
                database!.read('history:search:${instance.id}') ?? [],
          },
        );

  List<SourceInstance> get instances => _decodeInstances(
    readLocalPreference<String>(preferences, instancesKey),
  ).map(_withSearchHistory).toList();

  /// Orders this selector without changing source priority or instance data.
  List<SourceInstance> switcherOrder(Iterable<SourceInstance> sources) {
    final remaining = {for (final source in sources) source.id: source};
    final ids =
        readLocalPreference<List<String>>(preferences, _switcherOrderKey) ??
        const <String>[];
    return [
      for (final id in ids)
        if (remaining.remove(id) case final source?) source,
      ...remaining.values,
    ];
  }

  /// Stores an ordered list of existing identities. New instances append in
  /// their normal order, and deleted or unrecognised identities are ignored.
  Future<void> saveSwitcherOrder(Iterable<String> ids) {
    final order = ids.toSet().toList(growable: false);
    return _saves.run(() async {
      _refreshLookup();
      final known = _lookupInstances.map((instance) => instance.id).toSet();
      await commitLocalPreference(
        preferences,
        _switcherOrderKey,
        order.where(known.contains).toList(),
      );
      notifyListeners();
    });
  }

  void _refreshLookup() {
    final raw = readLocalPreference<String>(preferences, instancesKey);
    if (raw != _lookupJson) {
      // Validate the whole replacement before retaining its private snapshot.
      final next = _decodeInstances(raw);
      _settingsRevision++;
      _configurationJson.clear();
      _lookupInstances = next;
      _lookupJson = raw;
    }
  }

  /// Search and selectors need identity, not configuration or history overlays.
  List<({String id, String name, String pluginId, bool enabled})>
  get metadataInstances {
    _refreshLookup();
    return [
      for (final instance in _lookupInstances)
        (
          id: instance.id,
          name: instance.name,
          pluginId: instance.pluginId,
          enabled: instance.enabled,
        ),
    ];
  }

  SourceInstance? _lookup(String id) {
    _refreshLookup();
    return _lookupInstances.where((item) => item.id == id).firstOrNull;
  }

  /// Detached immutable values for titles, localization and authorization contexts.
  /// Browsing pages and live search history are not needed by these readers.
  ({
    String name,
    String pluginId,
    bool enabled,
    String configurationJson,
    SourcePluginRole role,
  })?
  metadata(String id) {
    final instance = _lookup(id);
    return instance == null
        ? null
        : (
            name: instance.name,
            pluginId: instance.pluginId,
            role: instance.role,
            enabled: instance.enabled,
            configurationJson: _configurationJson.putIfAbsent(
              instance,
              () => jsonEncode(instance.config),
            ),
          );
  }

  /// Detached selection of persisted settings, without live history overlays.
  /// Full instance readers must continue to use [findOrNull] or [find].
  ({Map<String, dynamic> config, Map<String, dynamic> navigation})?
  selectSettings(
    String id, {
    required Set<String> configKeys,
    required Set<String> navigationKeys,
  }) {
    final instance = _lookup(id);
    if (instance == null) return null;
    final selected = jsonMap(
      jsonDecode(
        jsonEncode({
          'config': {
            for (final key in configKeys)
              if (instance.config.containsKey(key)) key: instance.config[key],
          },
          'navigation': {
            for (final key in navigationKeys)
              if (instance.navigation.containsKey(key))
                key: instance.navigation[key],
          },
        }),
      ),
    );
    return (
      config: jsonMap(selected['config']),
      navigation: jsonMap(selected['navigation']),
    );
  }

  /// Detached identity and configuration for execution and permission checks.
  /// Returns null if removed. Never save this projection: navigation and live
  /// search history are deliberately omitted from the authorization boundary.
  SourceInstance? executionInstanceOrNull(String id) {
    final instance = _lookup(id);
    if (instance == null) return null;
    final encoded = _configurationJson.putIfAbsent(
      instance,
      () => jsonEncode(instance.config),
    );
    return instance.copyWith(
      config: jsonMap(jsonDecode(encoded)),
      navigation: const {},
    );
  }

  SourceInstance? findOrNull(String id) {
    final instance = _lookup(id);
    if (instance == null) return null;
    // Never expose the parsed snapshot; database history remains live and is
    // not copied from the legacy navigation value it replaces.
    final navigation = Map<String, dynamic>.from(instance.navigation);
    if (database != null) navigation.remove('searchHistory');
    final detached = jsonMap(
      jsonDecode(
        jsonEncode({'config': instance.config, 'navigation': navigation}),
      ),
    );
    return _withSearchHistory(
      instance.copyWith(
        config: jsonMap(detached['config']),
        navigation: jsonMap(detached['navigation']),
      ),
    );
  }

  SourceInstance find(String id) =>
      findOrNull(id) ?? (throw StateError('No element'));

  Future<void> save(
    SourceInstance instance, {
    bool persistSearchHistory = false,
  }) {
    final result = _prepareSave(instance, persistSearchHistory);
    _pendingSaves.add(result);
    result.then<void>(
      (_) => _pendingSaves.remove(result),
      onError: (Object _, StackTrace __) {
        _pendingSaves.remove(result);
      },
    );
    return result;
  }

  Future<void> _prepareSave(
    SourceInstance instance,
    bool persistSearchHistory,
  ) async {
    var historyCommitted = false;
    validate(instance);
    if (persistSearchHistory &&
        database == null &&
        databaseReady != null &&
        instance.navigation.containsKey('searchHistory')) {
      database = await databaseReady!();
    }
    if (persistSearchHistory &&
        database != null &&
        instance.navigation.containsKey('searchHistory')) {
      final scope = 'history:search:${instance.id}';
      // A config/display save carries navigation too, but must not write an
      // unchanged history snapshot over a concurrently restored history.
      if (jsonEncode(database!.read(scope) ?? []) !=
          jsonEncode(instance.navigation['searchHistory'])) {
        await database!.exclusive(
          () => database!.write(scope, instance.navigation['searchHistory']),
        );
        historyCommitted = true;
      }
    }
    // Acquire the SQL lock before joining the preferences queue. GalleryState
    // already holds that lock when saving navigation; the reverse order would
    // deadlock a concurrent explicit history save.
    return _saves.run(() => _save(instance, historyCommitted));
  }

  Future<void> _save(SourceInstance instance, bool historyCommitted) async {
    validate(instance);
    final values = instances;
    final index = values.indexWhere((value) => value.id == instance.id);
    if (index < 0) {
      values.add(instance);
    } else {
      values[index] = instance;
    }
    try {
      await commitLocalPreference(
        preferences,
        instancesKey,
        jsonEncode(
          values
              .map(
                (item) => item.toJson()
                  ..['navigation'] = (Map<String, dynamic>.from(item.navigation)
                    ..removeWhere(
                      (key, _) => database != null && key == 'searchHistory',
                    )),
              )
              .toList(),
        ),
      );
    } catch (error) {
      if (historyCommitted) {
        notifyListeners();
        throw PartialLocalSaveFailure(error);
      }
      rethrow;
    }
    // The instances document is authoritative. A legacy mirror failure is a
    // partial save; publish the committed source before reporting that failure.
    notifyListeners();
    if (instance.id == 'auto-gallery.default') {
      try {
        await commitLocalPreference(
          preferences,
          'wowgallery_base_url',
          '${instance.config['baseUrl'] ?? ''}',
        );
      } catch (error) {
        throw PartialLocalSaveFailure(error);
      }
    }
  }

  void validate(SourceInstance instance) {
    _validateConfig(instance.config);
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,100}$').hasMatch(instance.id)) {
      throw const FormatException('来源标识无效');
    }
    final old = instances.where((item) => item.id == instance.id).firstOrNull;
    if (old == null && unavailable?.call(instance.pluginId) == true) {
      throw StateError('插件不可用');
    }
    if (old != null &&
        (old.pluginId != instance.pluginId ||
            old.role != instance.role ||
            old.sourceId != instance.sourceId)) {
      throw const FormatException('已有来源的插件身份不能更改');
    }
  }

  Future<SourceInstance> add(
    String pluginId,
    String name, {
    SourcePluginRole role = SourcePluginRole.content,
  }) async {
    final random = Random.secure();
    final suffix = List.generate(
      12,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final instance = SourceInstance(
      id: '$pluginId.$suffix',
      pluginId: pluginId,
      // Match SourceInstance.toJson so the returned instance can be edited
      // immediately, without a reload or relaxing identity validation.
      sourceId: pluginId,
      name: name,
      role: role,
    );
    await save(instance);
    return instance;
  }

  /// Removes a source instance from persisted instances and switcher order.
  Future<void> remove(String id) => removeInstances({id});

  /// Serialize with settings edits. Keep the source available for a retry
  /// if updating its switcher order or auxiliary settings fails.
  Future<void> removeInstances(
    Set<String> ids, {
    void Function()? checkCurrent,
  }) => _saves.run(() async {
    checkCurrent?.call();
    final previous = readLocalPreference<List<String>>(
      preferences,
      _switcherOrderKey,
    );
    if (previous != null && previous.any(ids.contains)) {
      await commitLocalPreference(
        preferences,
        _switcherOrderKey,
        previous.where((id) => !ids.contains(id)).toList(),
      );
    }
    checkCurrent?.call();
    final values = instances.where((item) => !ids.contains(item.id)).toList();
    await commitLocalPreference(
      preferences,
      instancesKey,
      jsonEncode(
        values
            .map(
              (item) => item.toJson()
                ..['navigation'] = (Map<String, dynamic>.from(item.navigation)
                  ..removeWhere(
                    (key, _) => database != null && key == 'searchHistory',
                  )),
            )
            .toList(),
      ),
    );
    notifyListeners();
  });

  /// Fresh installations seed only shipped plugins. Old instances and
  /// pre-plugin credentials must remain recoverable after a package split.
  Future<void> migrate({Set<String>? bundledIds}) async {
    if (preferences.getBool(migrationKey) == true) {
      return;
    }
    final oldBase = preferences.getString('wowgallery_base_url') ?? '';
    final oldX = await secrets._read('remote_x_bearer_token');
    final browse = legacySourcePreferences(preferences, 'browse');
    final legacy =
        oldBase.isNotEmpty ||
        oldX?.isNotEmpty == true ||
        preferences.getKeys().any((k) => k.startsWith('wowgallery_remote_')) ||
        (await secrets._read('remote_pixiv_refresh_token'))?.isNotEmpty ==
            true ||
        (await secrets._read('remote_pixiv_access_token'))?.isNotEmpty ==
            true ||
        (await secrets._read('remote_danbooru_api_key'))?.isNotEmpty == true ||
        (await secrets._read('wowgallery_auth_token'))?.isNotEmpty == true;
    for (final entry in presets.entries) {
      if (!legacy && bundledIds != null && !bundledIds.contains(entry.key)) {
        continue;
      }
      final id = '${entry.key}.default';
      if (!instances.any((value) => value.id == id)) {
        await save(
          SourceInstance(
            id: id,
            pluginId: entry.key,
            name: entry.value,
            config: {
              if (entry.key == 'auto-gallery') 'baseUrl': oldBase,
              if (entry.key == 'pixiv')
                ...legacySourcePreferences(preferences, 'pixiv'),
              if (entry.key == 'danbooru')
                ...legacySourcePreferences(preferences, 'danbooru'),
              if (entry.key == 'x')
                ...legacySourcePreferences(preferences, 'x'),
              if (entry.key == 'x')
                'authMode': oldX?.isNotEmpty == true ? 'official' : 'web',
            },
            navigation: {
              'entry': browse['startTab'] == 'ranking' ? 'ranking' : 'home',
              'filters': {
                if (entry.key == 'pixiv')
                  'ranking': legacyRankingValue(
                    legacySourcePreferences(
                      preferences,
                      'pixiv',
                    )['rankingMode'],
                  ),
                'includeRestricted':
                    browse['includeRestricted'] ??
                    preferences.getBool(
                      'wowgallery_remote_include_restricted',
                    ) ??
                    false,
              },
              'searchHistory':
                  browse['searchHistory'] ??
                  preferences.getStringList(
                    'wowgallery_remote_search_history',
                  ) ??
                  [],
              'gridDensity':
                  browse['gridDensity'] ??
                  preferences.getString('wowgallery_remote_grid_density') ??
                  'balanced',
            },
          ),
        );
      }
    }
    const migration = {
      'pixiv': {
        'accessToken': 'remote_pixiv_access_token',
        'refreshToken': 'remote_pixiv_refresh_token',
        'expiresAt': 'remote_pixiv_access_token_expires_at',
        'userId': 'remote_pixiv_user_id',
        'accountName': 'remote_pixiv_name',
      },
      'danbooru': {
        'username': 'remote_danbooru_username',
        'apiKey': 'remote_danbooru_api_key',
      },
      'x': {
        'bearerToken': 'remote_x_bearer_token',
        'costAcknowledged': 'remote_x_cost_acknowledged',
      },
    };
    for (final entry in migration.entries) {
      for (final field in entry.value.entries) {
        final value = await secrets._read(field.value);
        if (value != null &&
            value.isNotEmpty &&
            await secrets.read('${entry.key}.default', field.key) == null) {
          await secrets.write('${entry.key}.default', field.key, value);
        }
      }
    }
    // Keep originals until migration and application activation are verified.
    await commitLocalPreference(preferences, migrationKey, true);
  }

  Map<String, dynamic> exportSettings() => {
    'version': 1,
    'instances': instances.map((value) => _exportSafe(value.toJson())).toList(),
  };
  void validatePortable(SourceInstance value) {
    if (jsonEncode(_exportSafe(value.toJson())) != jsonEncode(value.toJson())) {
      throw const FormatException('设置导入不能包含凭据、服务器地址或设备授权路径');
    }
  }

  Object? _exportSafe(Object? value) {
    if (value is List) {
      return value.map(_exportSafe).toList();
    }
    if (value is Map) {
      return value.map((key, child) => MapEntry('$key', child))
        ..removeWhere(
          (key, child) => RegExp(
            r'(password|token|cookie|secret|api.?key|url|uri|path|headers|authorization|credentials|searchHistory|^host$|^share$|^domain$)',
            caseSensitive: false,
          ).hasMatch(key),
        )
        ..updateAll((key, child) => _exportSafe(child));
    }
    if (value is String &&
        RegExp(
          r'^(https?|content|file|smb|photo):',
          caseSensitive: false,
        ).hasMatch(value)) {
      return null;
    }
    return value;
  }

  void _validateConfig(Map<String, dynamic> config) {
    for (final entry in config.entries) {
      if (RegExp(
        r'(password|token|cookie|secret|api.?key)',
        caseSensitive: false,
      ).hasMatch(entry.key)) {
        throw const FormatException('凭据必须存放于安全存储');
      }
      if (entry.value is Map) {
        _validateConfig(Map<String, dynamic>.from(entry.value as Map));
      }
      if (entry.value is List) {
        for (final value in entry.value as List) {
          if (value is Map) {
            _validateConfig(Map<String, dynamic>.from(value));
          }
        }
      }
    }
  }
}
