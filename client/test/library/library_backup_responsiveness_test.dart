import 'dart:async';
import 'dart:collection';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_backup.dart';

class _BatchTurns extends QueryInterceptor {
  bool observe = false, eventBetweenBatches = false, _eventTurn = false;
  int batches = 0;
  Timer? pulse;

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) async {
    await super.runBatched(executor, statements);
    if (!observe) return;
    if (batches++ == 0) {
      pulse = Timer(Duration.zero, () => _eventTurn = true);
    } else if (_eventTurn) {
      eventBetweenBatches = true;
    }
  }
}

class _ObservedDatabase extends HostDatabase {
  _ObservedDatabase() : this._(_BatchTurns());
  _ObservedDatabase._(this.turns)
    : super(NativeDatabase.memory().interceptWith(turns));
  final _BatchTurns turns;
  bool observeWrites = false;
  bool writeAllowedEventTurn = false;

  @override
  Future<void> writeAll(
    Map<String, dynamic> changes, {
    void Function()? beforeCommit,
  }) async {
    var eventTurn = false;
    final timer = observeWrites
        ? Timer(Duration.zero, () => eventTurn = true)
        : null;
    try {
      await super.writeAll(changes, beforeCommit: beforeCommit);
      if (observeWrites) writeAllowedEventTurn = eventTurn;
    } finally {
      timer?.cancel();
    }
  }
}

typedef BackupCaseRegistrar =
    void Function(String name, Future<void> Function() body);

void main() {
  registerBackupResponsivenessTests();
}

/// Host discovery keeps package:test's fixture lifecycle. A native registrar
/// receives the same complete lifecycle inside its binding-tracked callback.
/// Only cleanup error types are exposed; original errors keep their stacks.
Map<String, String> registerBackupResponsivenessTests({
  BackupCaseRegistrar? registerCase,
}) {
  const count = 10000;
  late _ObservedDatabase db;
  late LibraryBackup backup;
  late Map<String, dynamic> incoming;

  Future<void> prepareCase() async {
    db = _ObservedDatabase();
    await db.load();
    backup = LibraryBackup(db);
    incoming = {
      'format': LibraryBackup.format,
      'version': 1,
      'creators': [
        for (var i = 0; i < count; i++)
          {
            'id': 'creator-$i',
            'name': 'Author $i',
            'accounts': [
              {
                'id': 'account-$i',
                'instanceId': 'fixture.one',
                'creatorId': '$i',
              },
            ],
          },
      ],
      'library': {'items': [], 'categories': {}},
    };
  }

  Future<void> cleanUpCase() async {
    db.turns.pulse?.cancel();
    await db.close();
  }

  final cleanupFailureTypes = <String, String>{};
  if (registerCase == null) {
    setUp(prepareCase);
    tearDown(cleanUpCase);
  }

  void register(String name, Future<void> Function() body) {
    final nativeRegistrar = registerCase;
    if (nativeRegistrar == null) {
      test(name, body);
      return;
    }
    nativeRegistrar(name, () async {
      Object? firstError;
      StackTrace firstStack = StackTrace.empty;
      try {
        await prepareCase();
        await body();
      } on Object catch (error, stack) {
        firstError = error;
        firstStack = stack;
      }
      try {
        await cleanUpCase();
      } on Object catch (error, stack) {
        cleanupFailureTypes[name] = error.runtimeType.toString();
        if (firstError == null) {
          firstError = error;
          firstStack = stack;
        }
      }
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStack);
      }
    });
  }

  register(
    '10K preview permits event work before returning its plan',
    () async {
      var eventTurn = false;
      Timer.run(() => eventTurn = true);
      final preview = await backup.preview(incoming, {'fixture.one'});
      expect(preview.creators, count);
      expect(preview.overlaps, 0);
      expect(eventTurn, isTrue);
      expect(db.read('creators'), isNull);
    },
  );

  register('10K restore permits event work during the actual write', () async {
    db.observeWrites = true;
    db.turns.observe = true;
    await backup.restore(incoming);
    expect(db.writeAllowedEventTurn, isTrue);
    expect(db.turns.eventBetweenBatches, isTrue);
    final restored = db.read('creators')['items'] as List;
    expect(restored, hasLength(count));
    expect(restored.last['accounts'].single['creatorId'], '${count - 1}');
  });

  register(
    'late 10K batch failure rolls back SQL and cache atomically',
    () async {
      await db.write('creators', {
        'futureRoot': {'keep': true},
        'items': [
          {
            'id': 'local',
            'name': 'Local',
            'accounts': [],
            'futureField': [7],
          },
        ],
      });
      final before = await db.snapshot();
      await db.customStatement('''
      CREATE TRIGGER fail_late_backup BEFORE INSERT ON host_creator_accounts
      WHEN NEW.account_id = 'account-9999'
      BEGIN SELECT RAISE(ABORT, 'fixture late account failure'); END
    ''');
      var committed = false;
      await expectLater(
        backup.restore(incoming, onCommitted: () async => committed = true),
        throwsA(
          predicate((e) => '$e'.contains('fixture late account failure')),
        ),
      );
      expect(committed, isFalse);
      expect(await db.snapshot(), before);
      expect(db.read('creators'), before['creators']);
      expect((await db.select(db.hostCreators).get()).single.id, 'local');
      expect(await db.select(db.hostAccounts).get(), isEmpty);
      expect(await db.select(db.hostCreatorAccounts).get(), isEmpty);
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      await db.customStatement('DROP TRIGGER fail_late_backup');
      await backup.restore(incoming);
      expect(db.read('creators')['items'], hasLength(count + 1));
      expect(db.read('creators')['futureRoot'], {'keep': true});
    },
  );

  register(
    'large queued writes freeze inputs and retain their order',
    () async {
      final value = <String, dynamic>{
        'opaque': {
          'padding': 'x' * (300 * 1024),
          'nested': ['original'],
        },
      };
      final first = db.writeAll(value);
      (value['opaque']['nested'] as List)[0] = 'mutated';
      await first;
      expect(db.read('opaque')['nested'], ['original']);
      final second = db.writeAll(value);
      final third = db.writeAll({
        'opaque': {
          'padding': 'y' * (300 * 1024),
          'nested': ['last'],
        },
      });
      (value['opaque']['nested'] as List)[0] = 'mutated again';
      await Future.wait([second, third]);
      expect(db.read('opaque')['nested'], ['last']);
      final row = await (db.select(
        db.hostDocuments,
      )..where((row) => row.scope.equals('opaque'))).getSingle();
      expect(row.payload, contains('last'));
      expect(row.payload, isNot(contains('mutated')));
    },
  );

  register(
    'source preview is checked again after background computation',
    () async {
      var current = true;
      final restoring = backup.restore(
        incoming,
        isPreviewCurrent: () => current,
      );
      Timer.run(() => current = false);
      await expectLater(restoring, throwsA(isA<LibraryBackupPreviewChanged>()));
      expect(db.read('creators'), isNull);
      expect(await db.select(db.hostCreators).get(), isEmpty);
    },
  );
  return UnmodifiableMapView(cleanupFailureTypes);
}
