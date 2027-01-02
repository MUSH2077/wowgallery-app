import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Declarative per-scope tab/pagination bar customization (order + hidden IDs).
@immutable
class SourceTabBarLayout {
  const SourceTabBarLayout({this.order = const [], this.hidden = const {}});

  factory SourceTabBarLayout.fromJson(Map<String, dynamic> json) {
    final seenOrder = <String>{};
    final order = <String>[];
    final rawOrder = json['order'];
    if (rawOrder is List) {
      for (final item in rawOrder) {
        if (item is String && item.isNotEmpty && seenOrder.add(item)) {
          order.add(item);
        }
      }
    }
    final hidden = <String>{};
    final rawHidden = json['hidden'];
    if (rawHidden is List) {
      for (final item in rawHidden) {
        if (item is String && item.isNotEmpty) {
          hidden.add(item);
        }
      }
    }
    return SourceTabBarLayout(
      order: List<String>.unmodifiable(order),
      hidden: Set<String>.unmodifiable(hidden),
    );
  }

  final List<String> order;
  final Set<String> hidden;

  bool get isDefault => order.isEmpty && hidden.isEmpty;

  SourceTabBarLayout copyWith({List<String>? order, Set<String>? hidden}) =>
      SourceTabBarLayout(
        order: order == null ? this.order : List<String>.unmodifiable(order),
        hidden: hidden == null ? this.hidden : Set<String>.unmodifiable(hidden),
      );

  Map<String, dynamic> toJson() => {
    if (order.isNotEmpty) 'order': order,
    if (hidden.isNotEmpty) 'hidden': hidden.toList()..sort(),
  };

  /// Reconciles [available] items against this layout while guaranteeing:
  /// - Newly declared plugin items appear automatically in declaration order.
  /// - Stale IDs no longer in [available] are ignored safely.
  /// - Zero-lockout: [visible] keeps at least `min(minVisible, available.length)`.
  ({List<T> visible, List<T> hidden}) resolve<T>(
    List<T> available,
    String Function(T) idOf, {
    int minVisible = 1,
  }) {
    if (available.isEmpty) {
      return (visible: const [], hidden: const []);
    }
    final byId = <String, T>{};
    final declarationOrder = <String>[];
    for (final item in available) {
      final id = idOf(item);
      if (!byId.containsKey(id)) {
        byId[id] = item;
        declarationOrder.add(id);
      }
    }

    final orderedIds = <String>[];
    final placed = <String>{};
    for (final id in order) {
      if (byId.containsKey(id) && placed.add(id)) {
        orderedIds.add(id);
      }
    }
    for (final id in declarationOrder) {
      if (placed.add(id)) {
        orderedIds.add(id);
      }
    }

    final visible = <T>[];
    final hiddenList = <T>[];
    for (final id in orderedIds) {
      final item = byId[id] as T;
      if (hidden.contains(id)) {
        hiddenList.add(item);
      } else {
        visible.add(item);
      }
    }

    final requiredVisible = math.min(
      math.max(0, minVisible),
      orderedIds.length,
    );
    while (visible.length < requiredVisible && hiddenList.isNotEmpty) {
      visible.add(hiddenList.removeAt(0));
    }

    return (
      visible: List<T>.unmodifiable(visible),
      hidden: List<T>.unmodifiable(hiddenList),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SourceTabBarLayout &&
      listEquals(order, other.order) &&
      setEquals(hidden, other.hidden);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(order), Object.hashAllUnordered(hidden));
}

/// Persisted store for declarative tab/pagination bar layouts keyed by
/// `(instanceId, scope)`.
class SourceTabBarStore extends ChangeNotifier {
  SourceTabBarStore(this.preferences) {
    _load();
  }

  static const storageKey = 'wowgallery_source_tab_bar_v1';

  static String browseDestinationsScope(String section) =>
      'browse:dest:$section';
  static String browseEntriesScope(String destinationId) =>
      'browse:entry:$destinationId';
  static const String localTabsScope = 'local:tabs';
  static const String creatorTabsScope = 'creator:tabs';
  static String creatorVariantsScope(String operation) =>
      'creator:variants:$operation';

  final SharedPreferences preferences;
  final Map<String, Map<String, SourceTabBarLayout>> _layouts = {};
  final Map<String, int> _revisions = {};
  int _globalVersion = 0;

  int get globalVersion => _globalVersion;

  int revision(String instanceId) => _revisions[instanceId] ?? 0;

  SourceTabBarLayout layoutFor(String instanceId, String scope) =>
      _layouts[instanceId]?[scope] ?? const SourceTabBarLayout();

  void _load() {
    final raw = preferences.getString(storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final instanceEntry in decoded.entries) {
        final instanceId = instanceEntry.key;
        final scopesRaw = instanceEntry.value;
        if (instanceId is! String || scopesRaw is! Map) continue;
        final scopes = <String, SourceTabBarLayout>{};
        for (final scopeEntry in scopesRaw.entries) {
          final scopeKey = scopeEntry.key;
          if (scopeKey is! String || scopeEntry.value is! Map) continue;
          final parsed = SourceTabBarLayout.fromJson(jsonMap(scopeEntry.value));
          if (!parsed.isDefault) {
            scopes[scopeKey] = parsed;
          }
        }
        if (scopes.isNotEmpty) {
          _layouts[instanceId] = scopes;
        }
      }
    } catch (_) {
      // Ignore corrupt payloads and fall back to declaration defaults.
    }
  }

  Future<void> _persist() async {
    final payload = <String, dynamic>{};
    for (final instanceEntry in _layouts.entries) {
      final scopesPayload = <String, dynamic>{};
      for (final scopeEntry in instanceEntry.value.entries) {
        if (!scopeEntry.value.isDefault) {
          scopesPayload[scopeEntry.key] = scopeEntry.value.toJson();
        }
      }
      if (scopesPayload.isNotEmpty) {
        payload[instanceEntry.key] = scopesPayload;
      }
    }
    if (payload.isEmpty) {
      await preferences.remove(storageKey);
    } else {
      await preferences.setString(storageKey, jsonEncode(payload));
    }
  }

  Future<void> setLayout(
    String instanceId,
    String scope,
    SourceTabBarLayout next,
  ) async {
    final current = layoutFor(instanceId, scope);
    if (current == next) return;
    if (next.isDefault) {
      final scopes = _layouts[instanceId];
      if (scopes != null) {
        scopes.remove(scope);
        if (scopes.isEmpty) {
          _layouts.remove(instanceId);
        }
      }
    } else {
      _layouts.putIfAbsent(instanceId, () => {})[scope] = next;
    }
    _revisions[instanceId] = revision(instanceId) + 1;
    _globalVersion++;
    await _persist();
    notifyListeners();
  }

  /// Reorders [currentVisibleIds] from [oldIndex] to [newIndex] while
  /// preserving any hidden or previously ordered IDs not currently shown.
  Future<void> reorder(
    String instanceId,
    String scope,
    List<String> currentVisibleIds,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex < 0 ||
        oldIndex >= currentVisibleIds.length ||
        newIndex < 0 ||
        newIndex >= currentVisibleIds.length ||
        oldIndex == newIndex) {
      return;
    }
    final nextVisible = [...currentVisibleIds];
    final moved = nextVisible.removeAt(oldIndex);
    nextVisible.insert(newIndex, moved);

    final current = layoutFor(instanceId, scope);
    final nextVisibleSet = nextVisible.toSet();
    final preservedTail = <String>[
      for (final id in current.order)
        if (!nextVisibleSet.contains(id)) id,
    ];
    await setLayout(
      instanceId,
      scope,
      current.copyWith(order: [...nextVisible, ...preservedTail]),
    );
  }

  /// Hides [itemId] in [scope] unless hiding it would leave fewer than
  /// [minVisible] items visible among [allIds]. Returns `true` if hidden.
  Future<bool> hide(
    String instanceId,
    String scope,
    String itemId, {
    required List<String> allIds,
    int minVisible = 1,
  }) async {
    final current = layoutFor(instanceId, scope);
    final resolved = current.resolve(
      allIds,
      (id) => id,
      minVisible: minVisible,
    );
    if (resolved.visible.length <= minVisible &&
        resolved.visible.contains(itemId)) {
      return false;
    }
    if (current.hidden.contains(itemId)) return false;
    final nextHidden = {...current.hidden, itemId};
    await setLayout(instanceId, scope, current.copyWith(hidden: nextHidden));
    return true;
  }

  Future<void> restore(String instanceId, String scope, String itemId) async {
    final current = layoutFor(instanceId, scope);
    if (!current.hidden.contains(itemId)) return;
    final nextHidden = {...current.hidden}..remove(itemId);
    await setLayout(instanceId, scope, current.copyWith(hidden: nextHidden));
  }

  Future<void> resetScope(String instanceId, String scope) =>
      setLayout(instanceId, scope, const SourceTabBarLayout());

  Future<void> removeInstance(String instanceId) async {
    if (!_layouts.containsKey(instanceId)) return;
    _layouts.remove(instanceId);
    _revisions[instanceId] = revision(instanceId) + 1;
    _globalVersion++;
    await _persist();
    notifyListeners();
  }
}
