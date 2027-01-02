import 'dart:convert';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'source_store.dart';
import 'work_cover.dart';
import '../library/host_database.dart';
import '../core/preference_store.dart';
import '../core/preferences.dart';
import '../core/local_write_queue.dart';
import 'gallery_preferences.dart';
import 'reader_progress.dart';
import 'seen_works.dart';

/// Host-owned presentation state. No plugin credentials or resolved URLs live here.
class GalleryState extends ChangeNotifier {
  GalleryState(this.store, {this.databaseReady, this.descriptionFor});
  final SourceDescription? Function(String id)? descriptionFor;
  final Future<HostDatabase> Function()? databaseReady;
  final SourceStore store;
  final _presentation = ValueNotifier<int>(0);

  /// Gallery updates that may change card content, visibility or styling.
  /// History views listen to this state directly. Seen badges use [seen].
  Listenable get presentation => _presentation;

  @override
  void notifyListeners() {
    _presentation.value++;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _presentation.dispose();
    super.dispose();
  }

  int _historyClearVersion = 0;
  int get historyClearVersion => _historyClearVersion;
  late final seen = SeenWorks(() async {
    if (databaseReady != null) await databaseReady!();
    return store.database;
  }, (id) => jsonMaps(local(id)['history']).map((row) => '${row['id']}'));
  String? _sortPreferenceKey(
    BrowseControls controls,
    Map<String, dynamic> values,
  ) => controls
      .forValues(controls.normalize(values))
      .sorts
      .map((sort) => sort['preferenceKey'])
      .whereType<String>()
      .firstOrNull;

  /// Share an opted-in ordering across browse/search without sharing query state.
  Map<String, dynamic> restoreSortPreference(
    String instanceId,
    BrowseControls controls,
    Map<String, dynamic> values,
  ) {
    final key = _sortPreferenceKey(controls, values);
    if (key == null) return values;
    final saved = jsonMap(
      store.find(instanceId).navigation['sortPreferences'],
    )[key];
    final sort = saved == null
        ? null
        : controls.normalize({...values, 'sort': saved})['sort'];
    return {...values, if (sort != null) 'sort': sort};
  }

  Future<void> rememberSortPreference(
    String instanceId,
    BrowseControls controls,
    Map<String, dynamic> values,
  ) {
    final key = _sortPreferenceKey(controls, values);
    if (key == null) return Future.value();
    final sort = controls.normalize(values)['sort'];
    return updateNavigation(
      instanceId,
      (navigation) => {
        ...navigation,
        'sortPreferences': {
          ...jsonMap(navigation['sortPreferences']),
          key: sort,
        },
      },
    );
  }

  void notifyInteraction() => notifyListeners();
  final _patches = <(String, String), Map<String, dynamic>>{};
  int _patchRevision = 0;
  final _blocks = <String, (String?, List<Map<String, dynamic>>)>{};
  final Map<String, Map<String, dynamic>> _entities = {};
  final Map<String, Map<String, dynamic>> _mutations = {};
  Map<String, dynamic> mutation(String id) => _mutations[id] ?? const {};
  void didMutate(
    String instanceId,
    String operation, {
    Iterable<String> dependencies = const [],
  }) {
    _mutations[instanceId] = {
      'operation': operation,
      'dependencies': dependencies.toList(),
      'version': ((_mutations[instanceId]?['version'] as int?) ?? 0) + 1,
    };
    notifyListeners();
  }

  Map<String, dynamic> entity(
    String instanceId,
    String kind,
    Map<String, dynamic> value,
  ) => {
    ...value,
    ...?_entities[jsonEncode([instanceId, kind, '${value['id']}'])],
  };
  void patchEntity(
    String instanceId,
    String kind,
    String id,
    Map<String, dynamic> value,
  ) {
    final key = jsonEncode([instanceId, kind, id]);
    _entities[key] = {...?_entities[key], ...value};
    notifyListeners();
  }

  final _writes = LocalWriteQueue();
  Future<void> get pendingWrites => _writes.settled;

  final _previewWidths = <(bool, String), ({Object owner, int width})>{};

  /// A settings session can preview width across its actual browse surfaces
  /// without adding an override or changing exports/persistence.
  void previewColumnWidth(
    String scope,
    int width, {
    required Object owner,
    bool host = false,
  }) {
    GalleryPreferences.validate({'columnWidth': width});
    final key = (host, scope);
    final previous = _previewWidths[key];
    if (previous?.owner == owner && previous?.width == width) return;
    _previewWidths[key] = (owner: owner, width: width);
    notifyListeners();
  }

  void clearPreviewColumnWidth(
    String scope, {
    required Object owner,
    bool host = false,
  }) {
    final key = (host, scope);
    if (_previewWidths[key]?.owner != owner) return;
    _previewWidths.remove(key);
    notifyListeners();
  }

  Map<String, dynamic> _preview(String scope, {bool host = false}) => {
    if (_previewWidths[(host, scope)] case final value?)
      'columnWidth': value.width,
  };

  static const _defaultsKey = 'wowgallery_gallery_defaults_v1';
  static const legacySlotsKey = 'wowgallery_declarative_card_slots_v1';
  static const _slotsMigrated = 'wowgallery_card_slots_imported_v1';

  /// The old editor had a single global key, even on instance pages.
  /// Import only recognized placements and never replay after a reset.
  Future<void> migrateCardSlots() => _serialize(() async {
    final prefs = store.preferences;
    if (prefs.getBool(_slotsMigrated) == true) return;
    final raw = prefs.get(legacySlotsKey);
    if (raw is String) {
      Map<String, dynamic> legacy;
      try {
        legacy = jsonMap(jsonDecode(raw));
      } on FormatException {
        legacy = {};
      }
      final values = _readDisplay(_defaultsKey);
      final saved = jsonMap(values['cardSlots']);
      final reset = values.containsKey('cardSlots') && saved.isEmpty;
      if (!reset) {
        const fields = {
          'showTitle',
          'showCreator',
          'showSourceBadge',
          'showMediaBadges',
          'showLocalStatus',
          'showTime',
          'restrictedMask',
        };
        final slots = {...saved};
        for (final key in fields) {
          if (slots.length >= 80) break;
          if (CardSnapSlot.values.any((s) => s.name == legacy[key])) {
            slots.putIfAbsent(key, () => legacy[key]);
          }
        }
        if (slots.length != saved.length) {
          await _writeDisplay(_defaultsKey, {...values, 'cardSlots': slots});
        }
      }
    }
    await commitLocalPreference(prefs, _slotsMigrated, true);
  });

  static const _scopePrefix = 'wowgallery_host_display_';
  Map<String, dynamic> _readDisplay(String key) {
    try {
      return GalleryPreferences.normalize(
        jsonDecode(readLocalPreference<String>(store.preferences, key) ?? '{}'),
      );
    } on FormatException {
      return {};
    }
  }

  Map<String, dynamic> get defaultDisplay {
    final saved = _readDisplay(_defaultsKey);
    return GalleryPreferences.resolveGranularBadges({
      ...GalleryPreferences.defaults,
      ...saved,
    }, saved);
  }

  bool hasHostDisplay(String scope) =>
      readLocalPreference<String>(store.preferences, '$_scopePrefix$scope') !=
      null;
  Future<void> migrateHostDisplay(String scope, Object? legacy) =>
      _serialize(() async {
        if (hasHostDisplay(scope)) return;
        await _writeDisplay(
          '$_scopePrefix$scope',
          GalleryPreferences.normalize(legacy),
        );
        notifyListeners();
      });
  Map<String, dynamic> hostDisplay(String scope) {
    final globalSaved = _readDisplay(_defaultsKey);
    final scopeOverrides = hostDisplayOverrides(scope);
    final preview = _preview(scope, host: true);
    return GalleryPreferences.resolveGranularBadges(
      {...defaultDisplay, ...scopeOverrides, ...preview},
      {...globalSaved, ...scopeOverrides, ...preview},
    );
  }

  Map<String, dynamic> hostDisplayOverrides(String scope) =>
      _readDisplay('$_scopePrefix$scope');
  Future<void> _writeDisplay(String key, Map<String, dynamic> value) async {
    GalleryPreferences.validate(value);
    await commitLocalPreference(store.preferences, key, jsonEncode(value));
  }

  Future<void> setDefaultDisplay(String key, dynamic value) =>
      changeDefaults({key: value});

  Future<void> changeDefaults(Map<String, dynamic> changes) =>
      _serialize(() async {
        await _writeDisplay(_defaultsKey, {
          ..._readDisplay(_defaultsKey),
          ...changes,
        });
        notifyListeners();
      });
  Future<void> setHostDisplay(String scope, String key, dynamic value) =>
      changeHostDisplay(scope, {key: value});
  Future<void> changeHostDisplay(String scope, Map<String, dynamic> patch) =>
      _serialize(() async {
        final values = hostDisplayOverrides(scope);
        for (final entry in patch.entries) {
          if (entry.value == null) {
            values.remove(entry.key);
          } else {
            values[entry.key] = entry.value;
          }
        }
        await _writeDisplay('$_scopePrefix$scope', values);
        notifyListeners();
      });

  final _sourceDisplays = <String, Map<String, dynamic>?>{};
  int _settingsRevision = -1;

  Map<String, dynamic>? _sourceDisplayOverrides(String instanceId) {
    final revision = store.settingsRevision;
    if (revision != _settingsRevision) {
      _sourceDisplays.clear();
      _settingsRevision = revision;
    }
    final values = _sourceDisplays.putIfAbsent(
      instanceId,
      () => _readSourceDisplay(instanceId),
    );
    if (values == null) return null;
    // Reset actions mutate their input. Detach the nested card switches too.
    return {
      ...values,
      if (values['cardFields'] case final Map fields)
        'cardFields': jsonMap(fields),
      if (values['cardSlots'] case final Map slots) 'cardSlots': jsonMap(slots),
      if (values['cardSlotDirections'] case final Map dirs)
        'cardSlotDirections': jsonMap(dirs),
    };
  }

  Map<String, dynamic>? _readSourceDisplay(String instanceId) {
    final settings = store.selectSettings(
      instanceId,
      configKeys: const {
        'previewQuality',
        'detailQuality',
        'fullscreenQuality',
        'detailLayout',
      },
      navigationKeys: const {'gallery', 'galleryVersion', 'gridDensity'},
    );
    if (settings == null) return null;
    final config = settings.config;
    final navigation = settings.navigation;
    final saved = jsonMap(navigation['gallery']);
    final legacy = navigation['galleryVersion'] == 2
        ? <String, dynamic>{}
        : <String, dynamic>{
            if (navigation['gridDensity'] != null) ...{
              'densityPortrait': navigation['gridDensity'],
              'densityLandscape': navigation['gridDensity'],
            },
            for (final key in [
              'previewQuality',
              'detailQuality',
              'fullscreenQuality',
              'detailLayout',
            ])
              if (config.containsKey(key)) key: config[key],
            if (config.containsKey('detailLayout'))
              'fullscreenLayout': config['detailLayout'],
            if (saved['detailQuality'] != null ||
                config['detailQuality'] != null)
              'mangaQuality': saved['detailQuality'] ?? config['detailQuality'],
          };
    return GalleryPreferences.normalize({...legacy, ...saved});
  }

  Map<String, dynamic> displayOverrides(String instanceId) =>
      _sourceDisplayOverrides(instanceId) ?? {};

  bool usesHorizontalDetail(String instanceId, {required bool imageOnly}) =>
      (displayOverrides(instanceId)['detailLayout'] ??
          _readDisplay(_defaultsKey)['detailLayout'] ??
          (imageOnly
              ? GalleryPreferences.defaults['detailLayout']
              : 'vertical')) ==
      'horizontal';

  Set<String> displayOverrideKeys(String instanceId) => {
    ..._readDisplay(_defaultsKey).keys,
    ...displayOverrides(instanceId).keys,
    ..._preview(instanceId).keys,
  };

  Map<String, dynamic> display(String instanceId) {
    final overrides = _sourceDisplayOverrides(instanceId);
    if (overrides == null) return hostDisplay('library');
    final manual = _readDisplay(_defaultsKey);
    final preview = _preview(instanceId);
    final defaults = {
      ...GalleryPreferences.defaults,
      ...GalleryPreferences.sourceDefaults(descriptionFor?.call(instanceId), {
        ...manual.keys,
        ...overrides.keys,
        ...preview.keys,
      }),
      ...manual,
    };
    return GalleryPreferences.resolveGranularBadges(
      {
        ...defaults,
        ...overrides,
        if (overrides.containsKey('cardSlots'))
          'cardSlots': {
            ...jsonMap(defaults['cardSlots']),
            ...jsonMap(overrides['cardSlots']),
          },
        if (overrides.containsKey('cardSlotDirections'))
          'cardSlotDirections': {
            ...jsonMap(defaults['cardSlotDirections']),
            ...jsonMap(overrides['cardSlotDirections']),
          },
        ...preview,
      },
      {...manual, ...overrides, ...preview},
    );
  }

  Future<void> setDisplay(String id, String key, dynamic value) =>
      changeDisplay(id, {key: value});

  Future<void> changeDisplay(String id, Map<String, dynamic> changes) =>
      _serialize(() async {
        final instance = store.find(id);
        final current = displayOverrides(id);
        if (changes.containsKey('showTime') &&
            current.containsKey('cardFields')) {
          final fields = jsonMap(current['cardFields']);
          for (final block in GalleryPreferences.publicationFields(
            descriptionFor?.call(id),
          )) {
            fields.remove(block.id);
          }
          current['cardFields'] = fields;
        }
        await _saveDisplay(
          instance.copyWith(
            navigation: {
              ...instance.navigation,
              'galleryVersion': 2,
              'gallery': GalleryPreferences.validate({...current, ...changes}),
            },
          ),
        );
        notifyListeners();
      });
  Future<void> resetDisplay(String id, [String? key]) => _serialize(() async {
    final instance = store.find(id);
    final values = key == null
        ? <String, dynamic>{}
        : (displayOverrides(id)..remove(key));
    await _saveDisplay(
      instance.copyWith(
        navigation: {
          ...instance.navigation,
          'galleryVersion': 2,
          'gallery': values,
        },
      ),
    );
    notifyListeners();
  });

  /// Save placement and visibility together so a drag cannot briefly show
  /// a second copy. Merge inside the queue to preserve concurrent field edits.
  Future<void> editCardComponent(
    String? id,
    String key,
    bool enabled, {
    CardSnapSlot? slot,
  }) => _serialize(() async {
    final values = id == null
        ? _readDisplay(_defaultsKey)
        : displayOverrides(id);
    final migrateLegacyMediaBadges =
        enabled &&
        GalleryPreferences.granularBadgeKeys.contains(key) &&
        values['showMediaBadges'] == false;
    final updated = GalleryPreferences.validate({
      ...values,
      if (migrateLegacyMediaBadges) ...{
        'showMediaBadges': true,
        for (final badgeKey in GalleryPreferences.granularBadgeKeys)
          if (badgeKey != key && values[badgeKey] != true) badgeKey: false,
      },
      if (key.startsWith('field.'))
        'cardFields': {
          ...jsonMap(values['cardFields']),
          key.substring(6): enabled,
        }
      else
        key: enabled,
      if (slot != null)
        'cardSlots': {...jsonMap(values['cardSlots']), key: slot.name},
    });
    if (id == null) {
      await _writeDisplay(_defaultsKey, updated);
    } else {
      final instance = store.find(id);
      await _saveDisplay(
        instance.copyWith(
          navigation: {
            ...instance.navigation,
            'galleryVersion': 2,
            'gallery': updated,
          },
        ),
      );
    }
    notifyListeners();
  });

  /// Updates a single card field without discarding other field selections.
  Future<void> setCardField(String id, String key, bool value) =>
      editCardComponent(id, 'field.$key', value);

  Future<void> setCardSlotDirection(
    String? id,
    CardSnapSlot slot,
    CardSlotDirection direction,
  ) => _serialize(() async {
    final values = id == null
        ? _readDisplay(_defaultsKey)
        : displayOverrides(id);
    final updated = GalleryPreferences.validate({
      ...values,
      'cardSlotDirections': {
        ...jsonMap(values['cardSlotDirections']),
        slot.name: direction.name,
      },
    });
    if (id == null) {
      await _writeDisplay(_defaultsKey, updated);
    } else {
      final instance = store.find(id);
      await _saveDisplay(
        instance.copyWith(
          navigation: {
            ...instance.navigation,
            'galleryVersion': 2,
            'gallery': updated,
          },
        ),
      );
    }
    notifyListeners();
  });

  /// Restore exactly the fields on one settings page with one durable write.
  Future<void> resetDisplayKeys(String id, Iterable<String> keys) =>
      _serialize(() async {
        final instance = store.find(id);
        final values = displayOverrides(id)
          ..removeWhere((key, _) => keys.contains(key));
        await _saveDisplay(
          instance.copyWith(
            navigation: {
              ...instance.navigation,
              'galleryVersion': 2,
              'gallery': values,
            },
          ),
        );
        notifyListeners();
      });

  Future<void> _saveDisplay(SourceInstance instance) => store.save(instance);

  Map<String, dynamic> exportDisplay() => {
    'defaults': _readDisplay(_defaultsKey),
    'scopes': {
      for (final key in store.preferences.getKeys().where(
        (k) => k.startsWith(_scopePrefix),
      ))
        key.substring(_scopePrefix.length): _readDisplay(key),
    },
  };
  Future<void> importDisplay(Map<String, dynamic> value) =>
      _serialize(() async {
        validateDisplayImport(value);
        final defaults = GalleryPreferences.validate(value['defaults']);
        final scopes = jsonMap(
          value['scopes'],
        ).map((k, v) => MapEntry(k, GalleryPreferences.validate(v)));
        await _writeDisplay(_defaultsKey, defaults);
        for (final entry in scopes.entries) {
          await _writeDisplay('$_scopePrefix${entry.key}', entry.value);
        }
        notifyListeners();
      });
  static void validateDisplayImport(Object? raw) {
    if (raw is! Map || raw['defaults'] is! Map || raw['scopes'] is! Map) {
      throw const FormatException('浏览与阅读设置值无效');
    }
    GalleryPreferences.validate(raw['defaults']);
    for (final value in (raw['scopes'] as Map).values) {
      if (value is! Map) throw const FormatException('浏览与阅读设置值无效');
      GalleryPreferences.validate(value);
    }
  }

  Future<void> resetHostDisplay(String scope, [String? key]) =>
      _serialize(() async {
        final value = key == null
            ? <String, dynamic>{}
            : (hostDisplayOverrides(scope)..remove(key));
        await _writeDisplay('$_scopePrefix$scope', value);
        notifyListeners();
      });

  Future<void> resetHostDisplayKeys(String scope, Iterable<String> keys) =>
      _serialize(() async {
        final values = hostDisplayOverrides(scope)
          ..removeWhere((key, _) => keys.contains(key));
        await _writeDisplay('$_scopePrefix$scope', values);
        notifyListeners();
      });

  static String pageKey(
    String operation,
    String? entry,
    Map<String, dynamic> parameters,
  ) => jsonEncode([
    operation,
    entry,
    parameters['id'],
    parameters['collection'],
    parameters['tag'],
    parameters['destination'],
  ]);
  Map<String, dynamic> page(String id, String key) {
    final settings = store.selectSettings(
      id,
      configKeys: const {},
      navigationKeys: const {'pages'},
    );
    return jsonMap(jsonMap(settings?.navigation['pages'])[key]);
  }

  /// Save the page and optional section state in one serialized preferences
  /// write. The section callback runs at commit time so an outgoing pane
  /// cannot select itself again. It must leave search history untouched.
  Future<void> savePage(
    String id,
    String key,
    Map<String, dynamic> value, {
    Map<String, dynamic> Function(Map<String, dynamic>)? withSection,
  }) {
    Map<String, dynamic> save(Map<String, dynamic> navigation) {
      final pages = jsonMap(navigation['pages']);
      pages.remove(key);
      pages[key] = value;
      while (pages.length > 100) {
        pages.remove(pages.keys.first);
      }
      return {...(withSection?.call(navigation) ?? navigation), 'pages': pages};
    }

    if (withSection != null) {
      return _updateNavigation(id, save, persistHistory: false);
    }
    // Nested routes only persist preferences. Their disposal must not
    // enqueue work on the host database while the library is closing.
    return _serialize(() async {
      final instance = store.find(id);
      await store.save(
        instance.copyWith(navigation: save(instance.navigation)),
      );
    });
  }

  Future<void> updateNavigation(
    String id,
    Map<String, dynamic> Function(Map<String, dynamic>) change,
  ) => _updateNavigation(id, change, persistHistory: true);

  Future<void> _updateNavigation(
    String id,
    Map<String, dynamic> Function(Map<String, dynamic>) change, {
    required bool persistHistory,
  }) => _serialize(() async {
    if (databaseReady != null) await databaseReady!();
    Future<void> commit() async {
      final current = store.find(id);
      final navigation = change(current.navigation);
      // An outgoing root tab often has the exact state already committed on
      // entry. Preserve page eviction order and never skip a history write.
      if (!persistHistory &&
          const DeepCollectionEquality().equals(
            navigation,
            current.navigation,
          ) &&
          listEquals(
            jsonMap(navigation['pages']).keys.toList(),
            jsonMap(current.navigation['pages']).keys.toList(),
          )) {
        return;
      }
      // Commit inside the same lock as backup restore. SourceStore.save is
      // used only for preferences here to avoid nesting that lock.
      if (persistHistory &&
          store.database != null &&
          navigation.containsKey('searchHistory')) {
        await store.database!.write(
          'history:search:$id',
          navigation['searchHistory'],
        );
      }
      try {
        await store.save(current.copyWith(navigation: navigation));
      } catch (error) {
        if (persistHistory &&
            store.database != null &&
            navigation.containsKey('searchHistory')) {
          notifyListeners();
          throw PartialLocalSaveFailure(error);
        }
        rethrow;
      }
    }

    if (store.database == null) {
      await commit();
    } else {
      await store.database!.exclusive(commit);
    }
  });

  /// Read-only projection for lists. Never mutate the returned work or its
  /// data, since unpatched entries share the original page snapshot.
  SourceWork forDisplay(SourceWork work) =>
      _patches.containsKey((work.instanceId, work.id)) ? present(work) : work;

  SourceWork present(SourceWork work) => SourceWork.fromJson(work.instanceId, {
    ...work.data,
    ...?_patches[(work.instanceId, work.id)],
  });
  void patch(WorkRef ref, Map<String, dynamic> value) {
    final key = (ref.instanceId, ref.id);
    _patchRevision++;
    _patches[key] = {...?_patches[key], ...value};
    notifyListeners();
  }

  // Geometry only. A recycled card still needs normal media authorization.
  // Limit metadata to the active registry, not a global pixel or URL cache.
  final _coverRatios = <(String, Object), double>{};
  double? coverRatio(String instance, Object key) =>
      _coverRatios[(instance, key)];
  void rememberCoverRatio(String instance, Object key, double ratio) {
    if (!ratio.isFinite || ratio <= 0) return;
    _coverRatios.remove((instance, key));
    _coverRatios[(instance, key)] = ratio;
    if (_coverRatios.length > 512) _coverRatios.remove(_coverRatios.keys.first);
  }

  void invalidate(String id) {
    _coverRatios.removeWhere((key, _) => key.$1 == id);
    _patchRevision++;
    _blocks.remove(id);
    _patches.removeWhere((key, value) => key.$1 == id);
    _entities.removeWhere((key, _) => (jsonDecode(key) as List).first == id);
    notifyListeners();
  }

  String _localKey(String id) => 'wowgallery_gallery_local_v1:$id';
  Map<String, dynamic> _localPreferences(String id) => jsonMap(
    jsonDecode(
      readLocalPreference<String>(store.preferences, _localKey(id)) ?? '{}',
    ),
  );
  Map<String, dynamic> local(String id) => {
    ..._localPreferences(id),
    if (store.database != null)
      'history': store.database!.read('history:browse:$id') ?? [],
  };
  Future<void> updateLocal(
    String id,
    Map<String, dynamic> Function(Map<String, dynamic>) change, {
    bool Function()? current,
  }) => _updateLocal(id, change, current: current, recording: false);

  Future<void> _updateLocal(
    String id,
    Map<String, dynamic> Function(Map<String, dynamic>) change, {
    required bool Function()? current,
    required bool recording,
  }) => _serialize(() async {
    if (databaseReady != null) await databaseReady!();
    Future<void> commit() async {
      if (current?.call() == false) return;
      final previous = local(id);
      final value = change(previous);
      final removed =
          jsonMaps(previous['history']).map((row) => '${row['id']}').toSet()
            ..removeAll(
              jsonMaps(value['history']).map((row) => '${row['id']}'),
            );
      if (value.containsKey('history') && removed.isNotEmpty) {
        await ReaderProgressStore(
          store.preferences,
        ).clear(instance: id, works: removed);
      }
      if (current?.call() == false) return;
      if (store.database != null && value.containsKey('history')) {
        try {
          await store.database!.write('history:browse:$id', value['history']);
        } catch (error) {
          if (removed.isNotEmpty) {
            _historyClearVersion++;
            notifyListeners();
            throw PartialLocalSaveFailure(error);
          }
          rethrow;
        }
        if (removed.isNotEmpty) _historyClearVersion++;
      }
      try {
        await commitLocalPreference(
          store.preferences,
          _localKey(id),
          jsonEncode(
            {...value}
              ..removeWhere((k, _) => store.database != null && k == 'history'),
          ),
        );
      } catch (error) {
        // SQL history/progress may already be committed. Do not restore an old
        // snapshot over concurrent changes; readers must see the actual state.
        notifyListeners();
        if (store.database != null && value.containsKey('history')) {
          throw PartialLocalSaveFailure(error);
        }
        rethrow;
      }
      if (store.database == null && removed.isNotEmpty) _historyClearVersion++;
      // Recording a visit cannot change a card filter. Keep the history
      // notification without reprojecting every retained grid under the route.
      if (recording) {
        super.notifyListeners();
      } else {
        notifyListeners();
      }
    }

    if (store.database == null) {
      await commit();
    } else {
      await store.database!.exclusive(commit);
    }
  });
  Future<void> clearHistory(String id) async {
    await ReaderProgressStore(store.preferences).clear(instance: id);
    try {
      await updateLocal(id, (value) => {...value, 'history': []});
      await seen.clear(id);
    } finally {
      _historyClearVersion++;
      notifyListeners();
    }
  }

  // History already keeps the cover ID. Only use it as a playback hint for
  // one complete, validated video part. The new detail must still match it.
  String? _historyPlaybackPart(SourceWork work) {
    if (work.type != 'video' ||
        !work.mediaComplete ||
        work.pageCount != 1 ||
        work.assets.length != 1) {
      return null;
    }
    try {
      final id = work.playbackSequence?.assetIds.singleOrNull;
      if (id == null ||
          id != work.displayCover?['id'] ||
          work.data.containsKey('initialPlaybackAssetId') &&
              work.initialPlaybackAssetId != id) {
        return null;
      }
      // A route hint has stricter syntax than a general asset ID.
      return SourceWork.fromJson(work.instanceId, {
        'id': work.id,
        'type': 'video',
        'initialPlaybackAssetId': id,
      }).initialPlaybackAssetId;
    } on FormatException {
      return null;
    }
  }

  Future<void> record(SourceWork work, {bool Function()? current}) async {
    if (isGlobalIncognitoEnabled(store.preferences)) return;
    var accepted = false;
    await _updateLocal(
      work.instanceId,
      (value) {
        if (value['recordHistory'] == false) return value;
        accepted = true;
        return {
          ...value,
          'history': [
            {
              'id': work.id,
              'title': work.title,
              'creator': {
                'id': work.creator['id'],
                'name': work.creator['name'],
              },
              'type': work.type,
              if (_historyPlaybackPart(work) case final id?)
                'initialPlaybackAssetId': id,
              'pageCount': work.pageCount,
              'rating': work.rating,
              if (work.data['postedAt'] != null)
                'postedAt': work.data['postedAt'],
              if (work.declaredMangaCover case final cover?
                  when cover['id'] is String &&
                      (cover['id'] as String).isNotEmpty)
                'extensions': {'coverAssetId': cover['id']},
              'assets': [
                if (work.displayCover case final asset?)
                  {
                    'id': asset['id'],
                    'width': asset['width'],
                    'height': asset['height'],
                    if (asset['kind'] != null) 'kind': asset['kind'],
                    if (asset['mediaKind'] != null)
                      'mediaKind': asset['mediaKind'],
                    if (asset['mimeType'] != null)
                      'mimeType': asset['mimeType'],
                    if (asset['durationMs'] != null)
                      'durationMs': asset['durationMs'],
                  },
              ],
              'visitedAt': DateTime.now().toUtc().toIso8601String(),
            },
            ...jsonMaps(
              value['history'],
            ).where((item) => item['id'] != work.id),
          ].take(1000).toList(),
        };
      },
      current: current,
      recording: true,
    );
    if (accepted) await seen.mark(work.ref, true, current: current);
  }

  Future<void> block(String id, String kind, String value) {
    if (value.trim().isEmpty) throw const FormatException('请输入屏蔽内容');
    if (kind == 'tagPattern') validateTagPattern(value);
    return updateLocal(id, (state) {
      final rules = jsonMaps(state['blocked']);
      if (!rules.any(
        (rule) => rule['kind'] == kind && rule['value'] == value,
      )) {
        rules.add({'kind': kind, 'value': value});
      }
      return {...state, 'blocked': rules};
    });
  }

  List<Map<String, dynamic>> _blocked(String id) {
    final raw = readLocalPreference<String>(store.preferences, _localKey(id));
    final previous = _blocks[id];
    if (previous != null && previous.$1 == raw) return previous.$2;
    final rules = jsonMaps(jsonMap(jsonDecode(raw ?? '{}'))['blocked']);
    _blocks[id] = (raw, rules);
    return rules;
  }

  /// Invalidates projected source lists after a patch or a local filter
  /// change, including restored preferences that bypass normal mutations.
  Object workVisibilityKey(String id) => (_patchRevision, _blocked(id));

  bool creatorHidden(String id, String creator) => _blocked(
    id,
  ).any((rule) => rule['kind'] == 'creator' && rule['value'] == creator);
  bool hidden(SourceWork work) => _blocked(work.instanceId).any(
    (rule) => switch (rule['kind']) {
      'work' => rule['value'] == work.id,
      'creator' => rule['value'] == '${work.creator['id']}',
      'tag' => work.tags.contains(rule['value']),
      'tagPattern' => _matchesTags('${rule['value']}', work.tags),
      'ai' => work.isAiGenerated,
      _ => false,
    },
  );
  // A small regular-expression subset with bounded backtracking cost. Validate
  // persisted rules too: imported/older rules must never freeze the UI isolate.
  static void validateTagPattern(String pattern) {
    if (pattern.isEmpty || pattern.length > 100) {
      throw const FormatException('标签表达式需要 1–100 个字符');
    }
    var escaped = false, inClass = false, repetitions = 0;
    for (final rune in pattern.runes) {
      final char = String.fromCharCode(rune);
      if (escaped) {
        if (RegExp(r'[1-9]').hasMatch(char)) {
          throw const FormatException('标签表达式不支持反向引用');
        }
        escaped = false;
        continue;
      }
      if (char == r'\') {
        escaped = true;
        continue;
      }
      if (char == '[' && !inClass) {
        inClass = true;
        continue;
      }
      if (char == ']' && inClass) {
        inClass = false;
        continue;
      }
      if (inClass) continue;
      if ('(){}|'.contains(char)) {
        throw const FormatException('标签表达式不支持分组、分支和花括号');
      }
      if ('*+?'.contains(char) && ++repetitions > 1) {
        throw const FormatException('标签表达式最多使用一个量词（*、+ 或 ?）');
      }
    }
    RegExp(pattern);
  }

  bool _matchesTags(String pattern, List<String> tags) {
    try {
      validateTagPattern(pattern);
      final expression = RegExp(pattern);
      return tags.any(
        (tag) =>
            expression.hasMatch(tag.length > 200 ? tag.substring(0, 200) : tag),
      );
    } on FormatException {
      return false;
    }
  }

  bool commentHidden(String id, String comment, {String? authorId}) =>
      jsonMaps(_localPreferences(id)['blocked']).any(
        (rule) =>
            rule['kind'] == 'comment' && rule['value'] == comment ||
            authorId != null &&
                rule['kind'] == 'creator' &&
                rule['value'] == authorId,
      );
  Future<void> toggleSavedTag(String id, String tag) =>
      updateLocal(id, (state) {
        final tags = List<String>.from(state['savedTags'] as List? ?? []);
        if (!tags.remove(tag)) tags.insert(0, tag);
        return {...state, 'savedTags': tags.take(500).toList()};
      });
  String shareText(SourceWork work) =>
      '${display(work.instanceId)['shareTemplate']}'
          .replaceAll('{title}', work.title)
          .replaceAll('{url}', work.pageUrl ?? '')
          .replaceAll('{id}', work.id)
          .replaceAll('{creator}', '${work.creator['name'] ?? ''}')
          .replaceAll('{tags}', work.tags.join(' '));

  Future<void> _serialize(Future<void> Function() action) {
    return _writes.run(action);
  }
}
