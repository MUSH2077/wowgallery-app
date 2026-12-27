import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Maximum number of bottom navigation tabs allowed inside a source instance.
const int kMaxSourceBottomBarSlots = 5;

enum SourceBottomBarSlotKind {
  section('section'),
  destination('destination'),
  entry('entry');

  const SourceBottomBarSlotKind(this.wire);
  final String wire;

  static SourceBottomBarSlotKind? fromWire(Object? raw) {
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    return null;
  }
}

/// Declarative per-instance bottom bar tab slot.
@immutable
class SourceBottomBarSlot {
  const SourceBottomBarSlot({
    required this.id,
    required this.kind,
    required this.targetId,
    this.customLabel,
  });

  factory SourceBottomBarSlot.section(String section, {String? customLabel}) =>
      SourceBottomBarSlot(
        id: 'sec:$section',
        kind: SourceBottomBarSlotKind.section,
        targetId: section,
        customLabel: customLabel,
      );

  factory SourceBottomBarSlot.destination(
    String destinationId, {
    String? customLabel,
  }) => SourceBottomBarSlot(
    id: 'dst:$destinationId',
    kind: SourceBottomBarSlotKind.destination,
    targetId: destinationId,
    customLabel: customLabel,
  );

  factory SourceBottomBarSlot.entry(String entryId, {String? customLabel}) =>
      SourceBottomBarSlot(
        id: 'ent:$entryId',
        kind: SourceBottomBarSlotKind.entry,
        targetId: entryId,
        customLabel: customLabel,
      );

  static SourceBottomBarSlot? tryFromJson(Map<String, dynamic> json) {
    final kind = SourceBottomBarSlotKind.fromWire(json['kind']);
    final targetId = json['targetId'];
    final id = json['id'];
    if (kind == null || targetId is! String || targetId.isEmpty) return null;
    final safeId = id is String && id.isNotEmpty
        ? id
        : '${kind.wire}:$targetId';
    final rawLabel = json['customLabel'];
    final customLabel = rawLabel is String && rawLabel.trim().isNotEmpty
        ? rawLabel.trim()
        : null;
    return SourceBottomBarSlot(
      id: safeId,
      kind: kind,
      targetId: targetId,
      customLabel: customLabel,
    );
  }

  final String id;
  final SourceBottomBarSlotKind kind;
  final String targetId;
  final String? customLabel;

  bool get isSettings =>
      kind == SourceBottomBarSlotKind.section && targetId == 'settings';

  bool get isLocal =>
      kind == SourceBottomBarSlotKind.section && targetId == 'local';

  SourceBottomBarSlot copyWith({
    String? customLabel,
    bool clearCustomLabel = false,
  }) => SourceBottomBarSlot(
    id: id,
    kind: kind,
    targetId: targetId,
    customLabel: clearCustomLabel ? null : (customLabel ?? this.customLabel),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.wire,
    'targetId': targetId,
    if (customLabel != null) 'customLabel': customLabel,
  };

  @override
  bool operator ==(Object other) =>
      other is SourceBottomBarSlot &&
      id == other.id &&
      kind == other.kind &&
      targetId == other.targetId &&
      customLabel == other.customLabel;

  @override
  int get hashCode => Object.hash(id, kind, targetId, customLabel);
}

/// Per-instance declarative source bottom bar configuration.
@immutable
class SourceBottomBarConfig {
  const SourceBottomBarConfig({this.customized = false, this.slots = const []});

  factory SourceBottomBarConfig.fromJson(Map<String, dynamic> json) {
    final customized = json['customized'] == true;
    final seen = <String>{};
    final slots = <SourceBottomBarSlot>[];
    for (final raw in jsonMaps(json['slots'])) {
      final parsed = SourceBottomBarSlot.tryFromJson(raw);
      if (parsed != null &&
          seen.add(parsed.id) &&
          slots.length < kMaxSourceBottomBarSlots) {
        slots.add(parsed);
      }
    }
    return SourceBottomBarConfig(
      customized: customized,
      slots: List<SourceBottomBarSlot>.unmodifiable(slots),
    );
  }

  final bool customized;
  final List<SourceBottomBarSlot> slots;

  bool get isDefault => !customized;

  Map<String, dynamic> toJson() => {
    'customized': customized,
    'slots': [for (final slot in slots) slot.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is SourceBottomBarConfig &&
      customized == other.customized &&
      listEquals(slots, other.slots);

  @override
  int get hashCode => Object.hash(customized, Object.hashAll(slots));
}

/// Persisted store for per-instance declarative source bottom bar layouts.
class SourceBottomBarStore extends ChangeNotifier {
  SourceBottomBarStore(this.preferences) {
    _load();
  }

  static const storageKey = 'wowgallery_source_bottom_bar_v1';

  final SharedPreferences preferences;
  final Map<String, SourceBottomBarConfig> _configs = {};
  final Map<String, int> _revisions = {};
  int _globalVersion = 0;

  int get globalVersion => _globalVersion;

  int revision(String instanceId) => _revisions[instanceId] ?? 0;

  SourceBottomBarConfig configFor(String instanceId) =>
      _configs[instanceId] ?? const SourceBottomBarConfig();

  bool hasCustomLayout(String instanceId) => configFor(instanceId).customized;

  void _load() {
    final raw = preferences.getString(storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is Map) {
          final parsed = SourceBottomBarConfig.fromJson(jsonMap(entry.value));
          if (parsed.customized) {
            _configs[entry.key as String] = parsed;
          }
        }
      }
    } catch (_) {
      // Ignore corrupt payloads and fall back to smart defaults.
    }
  }

  Future<void> _persist() async {
    final payload = <String, dynamic>{
      for (final entry in _configs.entries)
        if (entry.value.customized) entry.key: entry.value.toJson(),
    };
    if (payload.isEmpty) {
      await preferences.remove(storageKey);
    } else {
      await preferences.setString(storageKey, jsonEncode(payload));
    }
  }

  Future<void> setConfig(String instanceId, SourceBottomBarConfig next) async {
    final normalized = next.customized
        ? SourceBottomBarConfig(
            customized: true,
            slots: next.slots.take(kMaxSourceBottomBarSlots).toList(),
          )
        : const SourceBottomBarConfig();
    if (configFor(instanceId) == normalized) return;
    if (!normalized.customized) {
      _configs.remove(instanceId);
    } else {
      _configs[instanceId] = normalized;
    }
    _revisions[instanceId] = revision(instanceId) + 1;
    _globalVersion++;
    await _persist();
    notifyListeners();
  }

  Future<void> reset(String instanceId) =>
      setConfig(instanceId, const SourceBottomBarConfig());

  Future<void> removeInstance(String instanceId) =>
      setConfig(instanceId, const SourceBottomBarConfig());
}
