import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'package:wowgallery/library/host_database.dart';
import 'work_associations.dart';

enum AssociationCorrection { separate, unrelated }

class AssociationCorrectionsSnapshot {
  AssociationCorrectionsSnapshot._(Map<String, dynamic> pairs)
    : separatePairs = Set.unmodifiable(
        pairs.keys.where((key) => jsonMap(pairs[key])['display'] == 'separate'),
      ),
      unrelatedPairs = Set.unmodifiable(
        pairs.keys.where(
          (key) => jsonMap(pairs[key])['display'] == 'unrelated',
        ),
      );
  final Set<String> separatePairs, unrelatedPairs;
}

/// Explicit user corrections are durable host data, not an evictable feature
/// cache. Every edit reads the latest document under the existing domain lock.
class WorkAssociationCorrections {
  WorkAssociationCorrections(this._database);
  final HostDatabase _database;
  static const scope = 'work_association_corrections.v1';

  Map<String, dynamic> _read() {
    final raw = _database.read(scope);
    if (raw == null) return {'version': 1, 'pairs': <String, dynamic>{}};
    if (raw is! Map || raw['version'] != 1 || raw['pairs'] is! Map) {
      throw const FormatException('Unsupported association corrections');
    }
    return jsonMap(raw);
  }

  AssociationCorrectionsSnapshot snapshot() =>
      AssociationCorrectionsSnapshot._(jsonMap(_read()['pairs']));

  /// Null reverses just this pair's display correction. Feature cleanup, source
  /// switching and automatic association never call this method.
  Future<void> set(
    WorkRef left,
    WorkRef right,
    AssociationCorrection? correction,
  ) => _database.exclusive(() async {
    if (left.instanceId.isEmpty ||
        left.id.isEmpty ||
        right.instanceId.isEmpty ||
        right.id.isEmpty ||
        associationWorkKey(left) == associationWorkKey(right)) {
      throw ArgumentError('Two distinct complete work references are required');
    }
    final document = _read();
    final pairs = jsonMap(document['pairs']);
    final key = associationWorkPairKey(left, right);
    if (pairs.containsKey(key) && pairs[key] is! Map) {
      throw const FormatException('Unsupported association pair correction');
    }
    final entry = jsonMap(pairs[key]);
    if (entry['display'] == correction?.name) return;
    if (correction == null) {
      entry.remove('display');
    } else {
      entry['display'] = correction.name;
    }
    if (entry.isEmpty) {
      pairs.remove(key);
    } else {
      pairs[key] = entry;
    }
    document['pairs'] = pairs;
    await _database.write(scope, document);
  });
}
