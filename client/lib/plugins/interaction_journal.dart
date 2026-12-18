import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import '../core/local_write_queue.dart';

final _journals = Expando<Map<String, _JournalKey>>();

class _JournalKey {
  _JournalKey(this.confirmed);
  final queue = LocalWriteQueue();
  int revision = 0;
  String? confirmed;
}

/// Private pending-operation metadata, declared public form fields and hashes.
/// Never stores comment bodies, credentials or media addresses; excluded from export.
class InteractionJournal {
  InteractionJournal(this.preferences);
  final SharedPreferences preferences;
  _JournalKey _state(String key) => (_journals[preferences] ??= {})[key] ??=
      _JournalKey(preferences.getString(key));

  String key(String instance, String account, String operation, String id) =>
      'wowgallery_pending_interaction_v1:${jsonEncode([instance, account, operation, id])}';
  Map<String, dynamic>? read(String key) {
    final value = _state(key).confirmed;
    return value == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(value) as Map);
  }

  Future<String?> _readPersisted(String key) async {
    // This app retains the legacy default prefix. Read only the journal key,
    // without publishing a mutable global SharedPreferences cache snapshot.
    final nativeKey = 'flutter.$key';
    final values = await SharedPreferencesStorePlatform.instance
        .getAllWithParameters(
          GetAllParameters(
            filter: PreferencesFilter(
              prefix: 'flutter.',
              allowList: {nativeKey},
            ),
          ),
        );
    final value = values[nativeKey];
    if (value != null && value is! String) {
      throw StateError('待核对记录格式已变化');
    }
    return value as String?;
  }

  Future<void> _persist(String key, _JournalKey state, String? value) async {
    final saved = value == null
        ? await preferences.remove(key)
        : await preferences.setString(key, value);
    if (!saved) throw StateError('操作状态保存失败，请重试');
    // Keep pending writes guarded even if the acknowledgement read fails.
    if (value != null) state.confirmed = value;
    final persisted = await _readPersisted(key);
    if (persisted != value) {
      // A missing acknowledgement read cannot make an unknown write resendable.
      // A replacement is authoritative and must also remain protected.
      state.confirmed = persisted ?? value ?? state.confirmed;
      throw StateError('待核对记录已变化，请重新加载');
    }
    state.confirmed = value;
  }

  Future<void> save(String key, Map<String, dynamic> value) {
    final encoded = jsonEncode(value);
    final state = _state(key);
    state.revision++;
    return state.queue.run(() => _persist(key, state, encoded));
  }

  Future<void> clear(String key) {
    final state = _state(key);
    state.revision++;
    return state.queue.run(() => _persist(key, state, null));
  }

  /// Compare in the actual removal queue, shared by journal objects using the
  /// same preferences. This does not provide cross-process compare-and-swap.
  Future<bool> clearIfMatches(
    String key,
    Map<String, dynamic> expected, {
    required void Function() checkCurrent,
  }) => replaceIfMatches(key, expected, null, checkCurrent: checkCurrent);

  /// Replace only the inspected private record; null represents absence.
  /// Purely local disposition may omit a live request context, but must still
  /// prove ownership through the exact expected record inside this queue.
  Future<bool> replaceIfMatches(
    String key,
    Map<String, dynamic>? expected,
    Map<String, dynamic>? replacement, {
    void Function()? checkCurrent,
  }) {
    final encoded = expected == null ? null : jsonEncode(expected);
    final next = replacement == null ? null : jsonEncode(replacement);
    final state = _state(key);
    state.revision++;
    final revision = state.revision;
    return state.queue.run(() async {
      checkCurrent?.call();
      if (state.confirmed != encoded) return false;
      await _persist(key, state, next);
      checkCurrent?.call();
      return state.revision == revision;
    });
  }

  /// Explicit recovery reads use a fresh native exact-key snapshot. A global
  /// preferences reload never silently replaces this journal's confirmed view.
  Future<void> refresh(String key, {required void Function() checkCurrent}) {
    final state = _state(key);
    return state.queue.run(() async {
      checkCurrent();
      final revision = state.revision;
      final value = await _readPersisted(key);
      checkCurrent();
      if (revision != state.revision) throw StateError('待核对记录已变化，请重新加载');
      state.confirmed = value;
    });
  }
}
