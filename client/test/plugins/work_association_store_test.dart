import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import '../support/isolated/plugins/work_association_store.dart';
import '../support/isolated/plugins/work_associations.dart';

class _FailingDatabase extends HostDatabase {
  _FailingDatabase() : super(NativeDatabase.memory());
  bool fail = false;
  @override
  Future<void> write(
    String scope,
    dynamic value, {
    void Function()? beforeCommit,
  }) {
    if (fail) throw const FileSystemException('Synthetic write failure');
    return super.write(scope, value, beforeCommit: beforeCommit);
  }
}

void main() {
  const a = WorkRef('one', 'same');
  const b = WorkRef('two', 'same');
  const c = WorkRef('three', 'same');

  test(
    'concurrent pair edits preserve both corrections and undo only its pair',
    () async {
      final database = HostDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.load();
      final store = WorkAssociationCorrections(database);
      await Future.wait([
        store.set(a, b, AssociationCorrection.separate),
        store.set(b, c, AssociationCorrection.unrelated),
      ]);
      final snapshot = store.snapshot();
      expect(snapshot.separatePairs, {associationWorkPairKey(a, b)});
      expect(snapshot.unrelatedPairs, {associationWorkPairKey(b, c)});
      await store.set(b, a, null);
      expect(store.snapshot().separatePairs, isEmpty);
      expect(store.snapshot().unrelatedPairs, snapshot.unrelatedPairs);
      expect(snapshot.separatePairs, isNotEmpty);
      expect(() => snapshot.separatePairs.clear(), throwsUnsupportedError);
    },
  );

  test(
    'corrections survive database reopening independently of a feature cache',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'association-corrections-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/host.sqlite');
      var database = HostDatabase(NativeDatabase(file));
      await database.load();
      await WorkAssociationCorrections(
        database,
      ).set(a, b, AssociationCorrection.unrelated);
      await database.close();
      database = HostDatabase(NativeDatabase(file));
      addTearDown(database.close);
      await database.load();
      expect(WorkAssociationCorrections(database).snapshot().unrelatedPairs, {
        associationWorkPairKey(a, b),
      });
    },
  );

  test(
    'a failed edit leaves committed corrections intact and can be retried',
    () async {
      final database = _FailingDatabase();
      addTearDown(database.close);
      await database.load();
      final store = WorkAssociationCorrections(database);
      await store.set(a, b, AssociationCorrection.separate);
      database.fail = true;
      await expectLater(
        store.set(a, b, AssociationCorrection.unrelated),
        throwsA(isA<FileSystemException>()),
      );
      expect(store.snapshot().separatePairs, {associationWorkPairKey(a, b)});
      expect(store.snapshot().unrelatedPairs, isEmpty);
      database.fail = false;
      await store.set(a, b, AssociationCorrection.unrelated);
      expect(store.snapshot().separatePairs, isEmpty);
      expect(store.snapshot().unrelatedPairs, {associationWorkPairKey(a, b)});
    },
  );

  test('future document versions are preserved rather than replaced', () async {
    final database = HostDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.load();
    final future = {
      'version': 2,
      'pairs': {'unknown': 'future data'},
    };
    await database.write(WorkAssociationCorrections.scope, future);
    final store = WorkAssociationCorrections(database);
    expect(store.snapshot, throwsFormatException);
    await expectLater(
      store.set(a, b, AssociationCorrection.separate),
      throwsFormatException,
    );
    expect(database.read(WorkAssociationCorrections.scope), future);
  });

  test('opaque pair data is preserved by edits and undo', () async {
    final database = HostDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.load();
    final pair = associationWorkPairKey(a, b);
    final document = {
      'version': 1,
      'pairs': {
        pair: ['future representation'],
      },
    };
    await database.write(WorkAssociationCorrections.scope, document);
    final store = WorkAssociationCorrections(database);
    for (final correction in [AssociationCorrection.separate, null]) {
      await expectLater(store.set(a, b, correction), throwsFormatException);
      expect(database.read(WorkAssociationCorrections.scope), document);
    }
    await store.set(b, c, AssociationCorrection.separate);
    expect(
      (database.read(WorkAssociationCorrections.scope) as Map)['pairs'][pair],
      ['future representation'],
    );
  });

  test(
    'editing one pair retains unknown fields and unrelated entries',
    () async {
      final database = HostDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.load();
      final pair = associationWorkPairKey(a, b);
      await database.write(WorkAssociationCorrections.scope, {
        'version': 1,
        'future': true,
        'pairs': {
          pair: {'display': 'separate', 'future': 'keep'},
          'other': {'future': 42},
        },
      });
      final store = WorkAssociationCorrections(database);
      await store.set(a, b, null);
      expect(database.read(WorkAssociationCorrections.scope), {
        'version': 1,
        'future': true,
        'pairs': {
          pair: {'future': 'keep'},
          'other': {'future': 42},
        },
      });
      await expectLater(
        store.set(a, a, AssociationCorrection.separate),
        throwsArgumentError,
      );
    },
  );
}
