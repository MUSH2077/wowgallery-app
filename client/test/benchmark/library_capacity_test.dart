import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import '../../benchmark/library_capacity.dart';

void main() {
  test(
    'capacity fixture is deterministic and separates duplicate source IDs',
    () {
      final a = capacityFixture(10), b = capacityFixture(10);
      expect(jsonEncode(a), jsonEncode(b));
      final items = (a['library'] as Map)['items'] as List;
      expect(items, hasLength(10));
      expect(items[0]['ref']['id'], items[1]['ref']['id']);
      expect(
        items[0]['ref']['instanceId'],
        isNot(items[1]['ref']['instanceId']),
      );
      expect(() => capacityFixture(11), throwsArgumentError);
      expect(jsonEncode(a), isNot(contains('https://')));
    },
  );
  test('capacity loop verifies file durability and source isolation', () async {
    final checkpoints = <Map<String, dynamic>>[];
    final result = await measureLibraryCapacity(
      works: 40,
      repeats: 3,
      checkpoint: checkpoints.add,
    );
    expect(result['integrityVerified'], true);
    expect(result['fileBackedBackgroundSqlite'], true);
    expect(result['forcedGc'], false);
    expect(
      result['integrityChecks'],
      contains('reopened-creator-binding-replacement'),
    );
    expect(
      (result['measurements'] as List).where(
        (v) => v['operation'] == 'bind-creator-account',
      ),
      hasLength(3),
    );
    expect(result['fixture']['jsonBytes'], greaterThan(0));
    expect(
      checkpoints.where((v) => v['event'] == 'begin').length,
      checkpoints.where((v) => v['event'] == 'complete').length,
    );
    expect(
      (result['measurements'] as List).every((v) => v['elapsedMicros'] >= 0),
      true,
    );
  });
}
