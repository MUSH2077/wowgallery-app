import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../library/host_database.dart';

/// Local positive knowledge, independent of the bounded recent-history list.
/// Explicit false rows prevent old history from resurrecting an undone mark.
class SeenWorks extends ChangeNotifier {
  SeenWorks(this.database, this.history);
  final Future<HostDatabase?> Function() database;
  final Iterable<String> Function(String instance) history;
  final _transient =
      <String, bool>{}; // Explicit non-persistent test registries.
  String key(WorkRef ref) => jsonEncode(ref.toJson());

  Future<Map<String, bool>> states(Iterable<WorkRef> refs) async {
    final requested = {for (final ref in refs) key(ref): ref};
    if (requested.isEmpty) return {};
    final db = await database();
    Future<Map<String, bool>> read() async {
      final result = {for (final key in requested.keys) key: false};
      if (db == null) {
        final byInstance = <String, Set<String>>{};
        for (final entry in requested.entries) {
          final ref = entry.value;
          result[entry.key] = byInstance
              .putIfAbsent(
                ref.instanceId,
                () => history(ref.instanceId).toSet(),
              )
              .contains(ref.id);
        }
        for (final id in requested.keys) {
          if (_transient.containsKey(id)) result[id] = _transient[id]!;
        }
      } else {
        final byInstance = <String, List<String>>{};
        for (final ref in requested.values) {
          byInstance.putIfAbsent(ref.instanceId, () => []).add(ref.id);
        }
        // Query only requested history IDs through the existing (scope,id) key.
        // No history snapshots/titles are copied onto the UI isolate per page.
        for (final entry in byInstance.entries) {
          for (var offset = 0; offset < entry.value.length; offset += 200) {
            final table = db.hostHistory;
            final rows =
                await (db.selectOnly(table)
                      ..addColumns([table.id])
                      ..where(
                        table.scope.equals('history:browse:${entry.key}') &
                            table.id.isIn(entry.value.skip(offset).take(200)),
                      ))
                    .get();
            for (final row in rows) {
              result[key(WorkRef(entry.key, row.read(table.id)!))] = true;
            }
          }
        }
        final keys = requested.keys.toList();
        // Bound SQLite parameter count and avoid loading the entire seen table.
        for (var offset = 0; offset < keys.length; offset += 200) {
          final rows = await (db.select(
            db.hostSeen,
          )..where((t) => t.ref.isIn(keys.skip(offset).take(200)))).get();
          for (final row in rows) {
            result[row.ref] = row.seen;
          }
        }
      }
      return result;
    }

    return db == null ? read() : db.exclusive(read);
  }

  WorkRef? _changedRef;

  /// The committed single-work change during synchronous notification.
  /// A clear, restore or other bulk change requires a full read.
  WorkRef? get changedRef => _changedRef;

  Future<void> mark(WorkRef ref, bool value, {bool Function()? current}) async {
    final db = await database();
    Future<void> commit() async {
      if (current?.call() == false) return;
      if (db == null) {
        _transient[key(ref)] = value;
      } else {
        await db
            .into(db.hostSeen)
            .insertOnConflictUpdate(
              HostSeenCompanion.insert(
                ref: key(ref),
                instanceId: ref.instanceId,
                seen: value,
                updatedAt: DateTime.now().toUtc(),
              ),
            );
      }
      _changedRef = ref;
      try {
        notifyListeners();
      } finally {
        _changedRef = null;
      }
    }

    if (db == null) {
      await commit();
    } else {
      await db.exclusive(commit);
    }
  }

  Future<void> clear(String instance) async {
    final db = await database();
    Future<void> commit() async {
      if (db == null) {
        _transient.removeWhere(
          (k, _) => jsonMap(jsonDecode(k))['instanceId'] == instance,
        );
      } else {
        await (db.delete(
          db.hostSeen,
        )..where((t) => t.instanceId.equals(instance))).go();
      }
      notifyListeners();
    }

    if (db == null) {
      await commit();
    } else {
      await db.exclusive(commit);
    }
  }
}
