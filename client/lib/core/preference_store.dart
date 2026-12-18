import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_write_queue.dart';

final _commits = Expando<_PreferenceCommits>();

class _PreferenceCommits {
  final queue = LocalWriteQueue();
  final unconfirmed = <String, Object?>{};
}

/// Reads the last confirmed value when both a write and cache recovery failed.
T? readLocalPreference<T>(SharedPreferences preferences, String key) {
  final state = _commits[preferences];
  final value = state != null && state.unconfirmed.containsKey(key)
      ? state.unconfirmed[key]
      : preferences.get(key);
  return value as T?;
}

class PreferenceCommitFailure extends StateError {
  PreferenceCommitFailure(this.cause, this.recoveryError) : super('设置保存失败，请重试');
  final Object cause;
  final Object? recoveryError;
}

/// SQL or an authoritative document has committed; retry the remaining save.
/// Never undo it with a stale snapshot from before the failed preference write.
class PartialLocalSaveFailure extends StateError {
  PartialLocalSaveFailure(this.cause) : super('部分本地数据已保存，其他设置保存失败，请重试');
  final Object cause;
}

/// Serialize recovery with subsequent writes: reload must never erase a newer
/// successful commit. A failed recovery retains the prior confirmed read value.
/// Confirmed-read consumers may skip global cache recovery to protect raw
/// preference writers that do not participate in this queue.
Future<void> commitLocalPreference(
  SharedPreferences preferences,
  String key,
  Object? value, {
  bool reloadOnFailure = true,
}) {
  final state = _commits[preferences] ??= _PreferenceCommits();
  return state.queue.run(() async {
    final previous = readLocalPreference<Object>(preferences, key);
    state.unconfirmed[key] = previous;
    try {
      final written = switch (value) {
        null => await preferences.remove(key),
        bool() => await preferences.setBool(key, value),
        int() => await preferences.setInt(key, value),
        String() => await preferences.setString(key, value),
        List<String>() => await preferences.setStringList(key, value),
        _ => throw ArgumentError.value(value),
      };
      if (!written) throw StateError('设置保存失败，请重试');
      state.unconfirmed.remove(key);
    } catch (error) {
      Object? recoveryError;
      if (reloadOnFailure) {
        try {
          await preferences.reload();
          state.unconfirmed.clear();
        } catch (error) {
          recoveryError = error;
          state.unconfirmed[key] = previous;
        }
      }
      throw PreferenceCommitFailure(error, recoveryError);
    }
  });
}

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError(
    'SharedPreferences must be overridden during bootstrap.',
  );
});
