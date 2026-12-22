import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/creator_messages.dart';
import 'package:wowgallery/library/creator_update_store.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/creator_updates.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'mixed_creator_browser_test.dart'
    show MemoryCreatorLibrary, MixedFixtureRegistry;
import 'source_host_test.dart' show fixture;

class _Library extends MemoryCreatorLibrary {
  bool trashed = false;
  @override
  LibraryCreator? find(String id) => items.where((c) => c.id == id).firstOrNull;
  @override
  bool isInRecycleBin(LibraryCreator creator) => trashed;
}

class _Registry extends MixedFixtureRegistry {
  _Registry(super.store);
  final requests = <String>[];
  String ids = 'AB';
  Completer<void>? pause;
  bool failFirst = false;
  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'operations': ['creatorWorks', 'creatorVideos', 'deleteWork'],
    'creatorIntegration': {
      'streams': [
        {
          'id': 'images',
          'operation': 'creatorWorks',
          'backgroundCheck': id == 'sample.one',
        },
        {
          'id': 'videos',
          'label': 'Video',
          'operation': 'creatorVideos',
          'mixedDefaultEnabled': false,
          'backgroundCheck': id == 'sample.one',
        },
        {'id': 'invalid', 'operation': 'deleteWork', 'backgroundCheck': true},
      ],
    },
  });
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    requests.add('$id/$op');
    await pause?.future;
    if (failFirst && id == 'sample.one') {
      throw const PluginExecutionException('failed', code: 'permission');
    }
    return {
      'items': [
        for (final key in ids.split(''))
          {'id': '$op$key', 'title': 'work-$op$key', 'assets': []},
      ],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Library library;
  late _Registry source;
  late HostDatabase db;
  late CreatorUpdateStore store;
  late CreatorUpdates service;
  var allowed = true;
  setUp(() async {
    db = HostDatabase(NativeDatabase.memory());
    store = CreatorUpdateStore(db);
    await store.initialize();
    library = _Library();
    source = _Registry((await fixture()).store);
    allowed = true;
    service = CreatorUpdates(
      source,
      library,
      store,
      platformFlag: (method) async => allowed,
    );
  });
  tearDown(() async {
    service.dispose();
    await db.close();
    library.dispose();
  });
  test('quiet hours cross midnight and can be disabled', () {
    final policy = ReminderPolicy.decode(const ReminderPolicy().encode());
    expect(policy.hours, 3);
    expect(policy.quiet(DateTime(2026, 12, 1, 23)), isTrue);
    expect(policy.quiet(DateTime(2026, 12, 2, 7, 59)), isTrue);
    expect(policy.quiet(DateTime(2026, 12, 2, 8)), isFalse);
    expect(
      const ReminderPolicy(start: 0, end: 0).quiet(DateTime(2026)),
      isFalse,
    );
  });
  test(
    'opt-in ignores mixed preferences, excludes legacy and unsafe commands, and isolates the selected stream',
    () async {
      final choices = await service.options({'host'});
      expect(choices.map((e) => e.entry.id), ['images', 'videos']);
      expect(source.requests, isEmpty);
      final video = choices.last.target;
      await store.setRules(choices.map((o) => o.target).toList(), {
        video.rule,
      }, () => true);
      service.rules = await store.rules();
      await service.checkDue();
      expect(source.requests, ['sample.one/creatorVideos']);
      expect(service.messages, isEmpty);
      await service.checkDue();
      expect(source.requests, hasLength(1));
      source.ids = 'CAB';
      await service.checkDue(force: {video.key});
      expect(service.messages.single.work.id, 'creatorVideosC');
      expect(service.messages.single.special, isTrue);
      expect(await store.pending(), isEmpty);
      allowed = false;
      await service.checkDue(force: {video.key});
      expect(source.requests, hasLength(2));
      library.trashed = true;
      await service.reconcile();
      expect(service.messages, isEmpty);
      expect(service.rules, isEmpty);
    },
  );
  test(
    'a failed instance does not block a foreground check of legacy streams',
    () async {
      source.failFirst = true;
      await service.checkDue(manual: true);
      expect(service.problems['sample.one'], 'permission');
      expect(
        source.requests.where((v) => v.startsWith('sample.two')),
        hasLength(2),
      );
      source.ids = 'CAB';
      await service.checkDue(manual: true);
      expect(service.unread, 2);
      expect(service.messages.every((item) => !item.special), isTrue);
      final old = service.messages;
      source.ids = 'DCAB';
      await service.checkDue(manual: true);
      await service.read(old);
      expect(service.unread, 2);
    },
  );
  test(
    'cancelling during an asynchronous response cannot advance the baseline',
    () async {
      final target = (await service.options(null)).first.target;
      source.pause = Completer<void>();
      final running = service.checkDue(manual: true);
      while (source.requests.isEmpty && service.busy) {
        await Future<void>.delayed(Duration.zero);
      }
      service.cancel();
      source.pause!.complete();
      await running;
      expect(await store.head(target), isNull);
    },
  );
  testWidgets('inbox preserves unread works during filter changes at 360 dp', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await service.checkDue(manual: true);
      source.ids = 'CAB';
      await service.checkDue(manual: true);
    });
    expect(service.unread, 4);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          creatorUpdatesProvider.overrideWith((ref) async => service),
          sourceRegistryProvider.overrideWith((ref) async => source),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(2),
            ),
            child: CreatorInboxList(service),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('work-'), findsWidgets);
    await tester.tap(find.byType(ChoiceChip).at(1));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.byType(ChoiceChip).at(1)).selected,
      isTrue,
    );
    expect(service.unread, 4);
    expect(tester.takeException(), isNull);
  });
}
