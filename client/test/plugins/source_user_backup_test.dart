import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';
import 'package:wowgallery/features/source_host/source_user_backup_settings.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_user_backup.dart';

import '../features/source_host_test.dart' show FixtureRegistry, fixture;

class _QueuedBackupDatabase extends HostDatabase {
  _QueuedBackupDatabase() : super(NativeDatabase.memory());

  Completer<void>? holdQueue;
  bool released = false;

  @override
  Future<T> exclusive<T>(Future<T> Function() operation) {
    final wait = holdQueue;
    if (wait == null) return super.exclusive(operation);
    return wait.future.then((_) {
      released = true;
      return operation();
    });
  }
}

class _HoldOtherWrite extends QueryInterceptor {
  static const scope = 'fixture-other-write';

  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (args.contains(scope)) {
      entered.complete();
      await release.future;
    }
    return super.runInsert(executor, statement, args);
  }
}

class _AdmittedBackupDatabase extends HostDatabase {
  _AdmittedBackupDatabase(_HoldOtherWrite gate)
    : super(NativeDatabase.memory().interceptWith(gate));

  bool admitImmediately = false;
  bool admitted = false;

  @override
  Future<T> exclusive<T>(Future<T> Function() operation) {
    if (!admitImmediately) return super.exclusive(operation);
    // The earlier test covers a blocked domain queue. This test holds a SQL
    // write while explicitly allowing the backup through the domain queue.
    admitted = true;
    return operation();
  }
}

class _BackupRegistry extends FixtureRegistry {
  _BackupRegistry(super.store, this.database, {this.description});

  final SourceDescription? description;

  final HostDatabase database;
  String account = 'account-a';
  bool fail = false;
  bool subscriptionsOnly = false;
  bool verificationRequired = false;
  bool networkUnavailable = false;
  bool hasSecondGroup = false;
  Completer<void>? gate, entered;
  PluginCancellation? pageCancellation;
  final reads = <String>[];
  final readStarts = <Duration>[];
  final readGroupIds = <Object?>[];
  final _clock = Stopwatch()..start();

  @override
  Future<HostDatabase> get hostDatabase async => database;

  @override
  String browseSessionContext(String id) =>
      '${super.browseSessionContext(id)}:$account';

  @override
  Future<String?> knownInteractionAccount(String id, String credential) async =>
      credential == 'userId' ? account : null;

  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async => description ?? _fixtureDescription();

  @override
  Future<SourceDescription> localPluginSpecification(
    String pluginId, {
    PluginCancellation? cancellation,
  }) async => description ?? _fixtureDescription();

  SourceDescription _fixtureDescription() => SourceDescription.fromJson(
    subscriptionsOnly
        ? {
            'operations': ['subscriptions', 'subscriptionAction'],
            'entries': [
              {'id': 'subscriptions', 'label': 'Subscriptions'},
            ],
            'navigation': {
              'destinations': [
                {
                  'id': 'personal',
                  'label': 'Personal',
                  'section': 'personal',
                  'entries': ['subscriptions'],
                },
              ],
            },
          }
        : {
            'operations': ['browse', 'followingUsers', 'favorite'],
            'entries': [
              {'id': 'favorites', 'label': 'Favorites'},
              {
                'id': 'followingUsers',
                'label': 'Followed',
                'operation': 'followingUsers',
              },
              {'id': 'own', 'label': 'Own', 'operation': 'favorite'},
            ],
            'navigation': {
              'destinations': [
                {
                  'id': 'personal',
                  'label': 'Personal',
                  'section': 'personal',
                  'entries': ['favorites', 'followingUsers', 'own'],
                },
              ],
            },
          },
  );

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    reads.add('$operation:${parameters['cursor']}');
    readStarts.add(_clock.elapsed);
    if (networkUnavailable) {
      throw const PluginExecutionException(
        'Source unavailable',
        code: 'network',
      );
    }
    if (operation == 'subscriptions') {
      return {
        'records': [
          {'id': '11', 'name': 'Server subscription', 'authToken': 'private'},
        ],
      };
    }
    if (operation == 'followingUsers') {
      return {
        'creators': [
          {'id': '7', 'name': 'Artist'},
        ],
      };
    }
    if (operation == 'followingGroups') {
      return {
        'collections': [
          {'id': 'group:1', 'browseOperation': 'followingGroupMembers'},
          if (hasSecondGroup)
            {
              'id': 'group:2',
              'name': 'Other group',
              'browseOperation': 'followingGroupMembers',
            },
        ],
      };
    }
    if (operation == 'followingGroupMembers') {
      readGroupIds.add(parameters['id']);
      return {
        'creators': [
          {'id': '7', 'name': 'Artist'},
        ],
      };
    }
    if (parameters['cursor'] == 'next') {
      pageCancellation = cancellation;
      entered?.complete();
      await gate?.future;
      if (verificationRequired) {
        throw const PluginExecutionException(
          'Verification required',
          code: 'verification_required',
        );
      }
      if (fail) throw StateError('Temporary failure');
      return {
        'items': [
          {'id': '2', 'title': 'Second'},
        ],
      };
    }
    return {
      'items': [
        {
          'id': '1',
          'title': 'First',
          'cookie': 'private',
          'token': 'private',
          'pageUrl': 'https://example.test/?token=private',
        },
      ],
      'cursor': 'next',
    };
  }
}

void main() {
  test(
    'renamed personal lists retain scope and reject write collisions',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      SourceDescription spec({required bool write}) =>
          SourceDescription.fromJson({
            'operations': [
              'followingGroups',
              'followingGroupMembers',
              'favorite',
              'browse',
            ],
            'entries': [
              {
                'id': 'circles',
                'label': 'My circles',
                'operation': 'followingGroups',
                'backup': {'category': 'followingGroups'},
              },
              {
                'id': 'other',
                'operation': 'favorite',
                'backup': {'category': 'favorites'},
              },
              {
                'id': 'unrelated',
                'operation': 'followingGroups',
                'backup': {'category': 'likes'},
              },
              {
                'id': 'local',
                'operation': 'browse',
                'backup': {'category': 'favorites'},
              },
              {
                'id': 'favorites',
                'backup': {'enabled': false},
              },
            ],
            'navigation': {
              'destinations': [
                {
                  'id': 'me',
                  'label': 'Me',
                  'section': 'personal',
                  'entries': ['circles', 'other', 'unrelated', 'favorites'],
                },
                {
                  'id': 'home',
                  'label': 'Home',
                  'section': 'personal',
                  'scope': 'local',
                  'entries': ['local'],
                },
              ],
            },
            if (write)
              'actions': [
                {
                  'id': 'unsafe',
                  'operation': 'followingGroupMembers',
                  'confirmedWrite': true,
                },
              ],
          });
      for (final write in [false, true]) {
        final registry = _BackupRegistry(
          (await fixture()).store,
          db,
          description: spec(write: write),
        );
        final backup = SourceUserBackup(registry);
        addTearDown(backup.dispose);
        const id = 'sample.one';
        final options = await backup.options(id);
        expect(registry.reads, isEmpty);
        expect(options.categories.single.id, 'circles');
        expect(options.categories.single.hasCollections, !write);
        if (!write) {
          final groups = await backup.collections(
            id,
            'circles',
            context: options.context,
            cancellation: PluginCancellation(),
          );
          expect(groups.single.id, 'group:1');
        }
      }
    },
  );

  testWidgets('sets the frequency on the source backup settings page', (
    tester,
  ) async {
    const id = 'sample.one';
    final registry = (await tester.runAsync(() async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      return _BackupRegistry((await fixture()).store, db);
    }))!;
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(body: SourceUserBackupSettings(registry, id)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final menu = find.byType(SettingsChoiceTile<SourceBackupFrequency>);
    expect(
      tester.widget<SettingsChoiceTile<SourceBackupFrequency>>(menu).value,
      SourceBackupFrequency.everyThirtyDays,
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('每周').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SettingsChoiceTile<SourceBackupFrequency>>(menu).value,
      SourceBackupFrequency.weekly,
    );
    final restarted = SourceUserBackup(registry);
    addTearDown(restarted.dispose);
    expect(restarted.frequency(id), SourceBackupFrequency.weekly);
    await tester.tap(find.text('备份范围'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('backup-category:favorites')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect((await restarted.options(id)).selection, {'followingUsers': null});
    expect(registry.reads, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test(
    'stops requests on verification and waits for a manual retry across restarts',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db);
      var now = DateTime.utc(2026, 12, 3);
      final backup = SourceUserBackup(registry, now: () => now);
      addTearDown(backup.dispose);
      const id = 'sample.one';
      await backup.setEnabled(id, true);
      await backup.refresh(id);
      expect(
        registry.readStarts[1] - registry.readStarts[0],
        greaterThanOrEqualTo(const Duration(seconds: 1)),
      );
      final before = await backup.snapshot(id);

      registry.reads.clear();
      registry.verificationRequired = true;
      now = now.add(const Duration(days: 30));
      await backup.refresh(id, ifDue: true);
      expect(registry.reads, ['browse:null', 'browse:next']);
      expect(await backup.snapshot(id), before);

      final restarted = SourceUserBackup(registry, now: () => now);
      addTearDown(restarted.dispose);
      expect(restarted.requiresVerification(id), isTrue);
      registry.reads.clear();
      now = now.add(const Duration(days: 7));
      await restarted.setEnabled(id, false);
      await restarted.setEnabled(id, true);
      await restarted.refresh(id, ifDue: true);
      expect(registry.reads, isEmpty);
      expect(await restarted.snapshot(id), before);

      registry.verificationRequired = false;
      await restarted.refresh(id);
      expect(restarted.requiresVerification(id), isFalse);
      expect(
        (await restarted.snapshot(id))?['createdAt'],
        now.toIso8601String(),
      );
    },
  );
  test('honors a persisted per-source backup frequency', () async {
    final db = HostDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.load();
    final registry = _BackupRegistry((await fixture()).store, db);
    var now = DateTime.utc(2026, 12, 3);
    final backup = SourceUserBackup(registry, now: () => now);
    addTearDown(backup.dispose);
    const id = 'sample.one';
    expect(backup.enabled(id), isFalse);
    expect(backup.frequency(id), SourceBackupFrequency.everyThirtyDays);
    await backup.setEnabled(id, true);
    await backup.setFrequency(id, SourceBackupFrequency.weekly);
    await backup.refresh(id, ifDue: true);

    final restarted = SourceUserBackup(registry, now: () => now);
    addTearDown(restarted.dispose);
    expect(restarted.frequency(id), SourceBackupFrequency.weekly);
    expect(
      restarted.frequency('sample.two'),
      SourceBackupFrequency.everyThirtyDays,
    );
    now = now.add(const Duration(days: 6));
    await restarted.refresh(id, ifDue: true);
    expect(registry.reads, hasLength(3));

    now = now.add(const Duration(days: 1));
    await restarted.refresh(id, ifDue: true);
    expect(registry.reads, hasLength(6));
    expect((await restarted.snapshot(id))?['createdAt'], now.toIso8601String());
  });

  test(
    'backs up a server account with subscriptions and no browse permission',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db)
        ..subscriptionsOnly = true;
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      const id = 'sample.one';
      await backup.setEnabled(id, true);
      await backup.refresh(id);

      final snapshot = (await backup.snapshot(id))!;
      expect(registry.reads, ['subscriptions:null']);
      expect(
        jsonMap(jsonMap(snapshot['lists'])['subscriptions'])['collections'],
        [
          {'id': '11', 'name': 'Server subscription'},
        ],
      );
      expect(jsonEncode(snapshot), isNot(contains('private')));
    },
  );
  test(
    'backs up declared read lists and preserves the last snapshot on failure',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db);
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      const id = 'sample.one';
      await backup.refresh(id);
      expect(registry.reads, isEmpty);
      await backup.setEnabled(id, true);
      await backup.refresh(id);
      final first = await backup.snapshot(id);
      expect(registry.reads, [
        'browse:null',
        'browse:next',
        'followingUsers:null',
      ]);
      expect(jsonMap(jsonMap(first!['lists'])['favorites'])['items'], [
        {'id': '1', 'title': 'First'},
        {'id': '2', 'title': 'Second'},
      ]);
      expect(jsonEncode(first), isNot(contains('private')));
      expect(await backup.snapshot('sample.two'), isNull);
      await backup.refresh(id, ifDue: true);
      expect(registry.reads, hasLength(3));
      registry.fail = true;
      await backup.refresh(id);
      expect(backup.failed(id), isTrue);
      expect(backup.lastFailure(id), (
        stage: 'browse:favorites',
        code: 'other',
      ));
      expect(await backup.snapshot(id), first);
      registry.account = 'account-b';
      expect(await backup.snapshot(id), isNull);
    },
  );

  test(
    'backs up declared follows and group members from the activity tab',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry(
        (await fixture()).store,
        db,
        description: SourceDescription.fromJson({
          'operations': [
            'followingUsers',
            'followingGroups',
            'followingGroupMembers',
          ],
          'entries': [
            {'id': 'followingUsers', 'operation': 'followingUsers'},
            {'id': 'followingGroups', 'operation': 'followingGroups'},
          ],
          'navigation': {
            'destinations': [
              {
                'id': 'activity',
                'label': 'Activity',
                'section': 'activity',
                'entries': ['followingUsers', 'followingGroups'],
              },
            ],
          },
          'presentation': {
            'account.backup': {
              'blocks': [
                {
                  'id': 'followingUsers',
                  'type': 'list',
                  'operation': 'followingUsers',
                },
                {
                  'id': 'followingGroups',
                  'type': 'list',
                  'operation': 'followingGroups',
                },
              ],
            },
          },
        }),
      );
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      const id = 'sample.one';
      await backup.setEnabled(id, true);
      await backup.refresh(id);
      expect(registry.reads, [
        'followingUsers:null',
        'followingGroups:null',
        'followingGroupMembers:null',
      ]);
      final lists = jsonMap((await backup.snapshot(id))?['lists']);
      expect(jsonMap(lists['followingUsers'])['creators'], [
        {'id': '7', 'name': 'Artist'},
      ]);
      final group = jsonMaps(
        jsonMap(lists['followingGroups'])['collections'],
      ).single;
      expect(group['id'], 'group:1');
      expect(jsonMap(group['contents'])['creators'], [
        {'id': '7', 'name': 'Artist'},
      ]);
    },
  );

  test(
    'backs up only selected groups and keeps the last snapshot offline',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry(
        (await fixture()).store,
        db,
        description: SourceDescription.fromJson({
          'operations': [
            'followingUsers',
            'followingGroups',
            'followingGroupMembers',
          ],
          'presentation': {
            'account.backup': {
              'blocks': [
                {
                  'id': 'followingUsers',
                  'type': 'list',
                  'operation': 'followingUsers',
                },
                {
                  'id': 'followingGroups',
                  'type': 'list',
                  'operation': 'followingGroups',
                },
              ],
            },
          },
        }),
      )..hasSecondGroup = true;
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      const id = 'sample.one';
      final options = await backup.options(id);
      expect(registry.reads, isEmpty);
      expect(options.categories.map((option) => option.id), [
        'followingUsers',
        'followingGroups',
      ]);
      expect(options.selection, isNull);
      final catalog = await backup.collections(
        id,
        'followingGroups',
        context: options.context,
        cancellation: PluginCancellation(),
      );
      expect(catalog.map((group) => group.id), ['group:1', 'group:2']);
      expect(registry.reads, ['followingGroups:null']);
      await backup.setSelection(id, {
        'followingGroups': {'group:2'},
      }, context: options.context);
      await backup.setEnabled(id, true);
      registry.reads.clear();
      await backup.refresh(id);
      final saved = jsonEncode(await backup.snapshot(id));
      expect(registry.reads, [
        'followingGroups:null',
        'followingGroupMembers:null',
      ]);
      expect(registry.readGroupIds, ['group:2']);
      final snapshot = jsonMap(jsonDecode(saved));
      final lists = jsonMap(snapshot['lists']);
      expect(lists.keys, ['followingGroups']);
      final group = jsonMaps(
        jsonMap(lists['followingGroups'])['collections'],
      ).single;
      expect(group['id'], 'group:2');
      expect(jsonMap(group['contents'])['creators'], [
        {'id': '7', 'name': 'Artist'},
      ]);
      expect(snapshot['backupScope'], {
        'followingGroups': ['group:2'],
      });

      registry.networkUnavailable = true;
      await backup.refresh(id);
      expect(backup.lastFailure(id)?.code, 'network');
      final readsBeforeExport = registry.reads.length;
      expect(jsonEncode(await backup.snapshot(id)), saved);
      expect(registry.reads, hasLength(readsBeforeExport));

      registry.account = 'account-b';
      expect(await backup.snapshot(id), isNull);
      expect((await backup.options(id)).selection, isNull);
    },
  );

  test(
    'account switch before the final page cannot commit the old read',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db)
        ..gate = Completer<void>()
        ..entered = Completer<void>();
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      const id = 'sample.one';
      await backup.setEnabled(id, true);
      final pending = backup.refresh(id);
      await registry.entered!.future;
      registry.account = 'account-b';
      registry.gate!.complete();
      await pending;
      expect(await backup.snapshot(id), isNull);
      registry.account = 'account-a';
      expect(await backup.snapshot(id), isNull);
    },
  );
  testWidgets('a stalled second page leaves the previous snapshot intact', (
    tester,
  ) async {
    const id = 'sample.one';
    final (backup, registry, previous) = (await tester.runAsync(() async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db);
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      await backup.setEnabled(id, true);
      await backup.refresh(id);
      return (backup, registry, (await backup.snapshot(id))!);
    }))!;

    registry.reads.clear();
    final gate = registry.gate = Completer<void>();
    final reached = registry.entered = Completer<void>();
    final pending = backup.refresh(id);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    try {
      expect(registry.reads, ['browse:null', 'browse:next']);
      expect(reached.isCompleted, isTrue);
      await tester.pump(const Duration(seconds: 45));
      expect(backup.running(id), isFalse);
      expect(backup.lastFailure(id), (
        stage: 'browse:favorites',
        code: 'timeout',
      ));
      expect(
        registry.pageCancellation?.reason,
        PluginCancellationReason.timeout,
      );
    } finally {
      if (backup.running(id)) registry.account = 'cleanup';
      gate.complete();
      await tester.pump();
      await pending;
    }
    expect(registry.reads, ['browse:null', 'browse:next']);
    expect(await tester.runAsync(() => backup.snapshot(id)), previous);
  });

  testWidgets('a timed-out storage wait cannot publish after the queue opens', (
    tester,
  ) async {
    const id = 'sample.one';
    final (backup, db, previous) = (await tester.runAsync(() async {
      final db = _QueuedBackupDatabase();
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db);
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      await backup.setEnabled(id, true);
      await backup.refresh(id);
      return (backup, db, (await backup.snapshot(id))!);
    }))!;
    final unblock = db.holdQueue = Completer<void>();
    final pending = backup.refresh(id);
    try {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(backup.progress(id), (
        phase: SourceUserBackupPhase.waitingToSave,
        completedPages: 3,
      ));
      await tester.pump(const Duration(seconds: 45));
      expect(backup.running(id), isFalse);
      expect(backup.lastFailure(id), (stage: 'storage', code: 'timeout'));
    } finally {
      unblock.complete();
      await tester.pump();
    }
    expect(db.released, isTrue);
    await pending;
    expect(await tester.runAsync(() => backup.snapshot(id)), previous);
  });

  testWidgets('reports pages during backup and cancels without a failure', (
    tester,
  ) async {
    const id = 'sample.one';
    final (backup, registry) = (await tester.runAsync(() async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      final registry = _BackupRegistry((await fixture()).store, db)
        ..gate = Completer<void>();
      final backup = SourceUserBackup(registry);
      addTearDown(backup.dispose);
      await backup.setEnabled(id, true);
      return (backup, registry);
    }))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceUserBackupProvider(registry).overrideWithValue(backup),
        ],
        child: MaterialApp(
          home: Scaffold(body: SourceUserBackupSettings(registry, id)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('立即备份'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('正在读取收藏'), findsOneWidget);
    expect(find.text('已读取 1 页'), findsOneWidget);
    await tester.tap(find.byTooltip('取消备份'));
    await tester.pump();
    expect(registry.pageCancellation?.isCancelled, isTrue);
    expect(backup.running(id), isFalse);
    expect(backup.lastFailure(id), isNull);
    expect(find.text('正在读取收藏'), findsNothing);
    registry.gate!.complete();
    await tester.pump();
    expect(registry.reads, ['browse:null', 'browse:next']);
    expect(await tester.runAsync(() => backup.snapshot(id)), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a timed-out backup cannot publish after a prior SQL write completes',
    (tester) async {
      const id = 'sample.one';
      final (backup, db, gate, prior, blocker) = (await tester.runAsync(
        () async {
          final gate = _HoldOtherWrite();
          final db = _AdmittedBackupDatabase(gate);
          addTearDown(db.close);
          await db.load();
          final registry = _BackupRegistry((await fixture()).store, db);
          var now = DateTime.utc(2026, 12, 3);
          final backup = SourceUserBackup(registry, now: () => now);
          addTearDown(backup.dispose);
          await backup.setEnabled(id, true);
          await backup.refresh(id);
          final prior = (await backup.snapshot(id))!;
          now = now.add(const Duration(days: 1));
          final blocker = db.write(_HoldOtherWrite.scope, 'unrelated data');
          await gate.entered.future;
          db.admitImmediately = true;
          return (backup, db, gate, prior, blocker);
        },
      ))!;
      final pending = backup.refresh(id);
      try {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(db.admitted, isTrue);
        expect(backup.progress(id)?.phase, SourceUserBackupPhase.waitingToSave);
        await tester.pump(const Duration(seconds: 45));
        expect(backup.running(id), isFalse);
        expect(backup.lastFailure(id), (stage: 'storage', code: 'timeout'));
      } finally {
        await tester.runAsync(() async {
          gate.release.complete();
          await blocker;
        });
        await tester.pump();
      }
      await pending;
      expect(await tester.runAsync(() => backup.snapshot(id)), prior);
      expect(db.read(_HoldOtherWrite.scope), 'unrelated data');
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );
}
