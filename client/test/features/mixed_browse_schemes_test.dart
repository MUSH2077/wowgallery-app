import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/mixed_browse_scheme.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/features/source_host/mixed_browse_schemes.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/mixed_creator_browser.dart';
import 'mixed_creator_browser_test.dart'
    show MixedFixtureRegistry, MemoryCreatorLibrary;
import 'source_host_test.dart' show fixture;

class SchemeTestLibrary extends MemoryCreatorLibrary {
  @override
  Future<void> saveMixedScheme(
    MixedBrowseScheme scheme, {
    List<MixedAccountSnapshot> expectedAccounts = const [],
  }) => setSetting(MixedBrowseScheme.settingsKey, [
    for (final raw in jsonMaps(values[MixedBrowseScheme.settingsKey]))
      if (raw['id'] != scheme.id) raw,
    scheme.toJson(),
  ]);
  @override
  Future<void> saveMixedDefaultDraft(
    MixedBrowseScheme scheme, {
    required Map<String, bool> authorChanges,
    required Map<String, bool> accountChanges,
    required Set<String> streamChanges,
    List<MixedAccountSnapshot> expectedAccounts = const [],
  }) => setSetting(
    'mixed/defaultDraft',
    mergeMixedDefaultDraft(
      jsonMap(values['mixed/defaultDraft'] ?? values['mixed/all']),
      scheme,
      authorChanges: authorChanges,
      accountChanges: accountChanges,
      streamChanges: streamChanges,
    ),
  );
  @override
  Future<void> deleteMixedScheme(String id) => setSetting(
    MixedBrowseScheme.settingsKey,
    jsonMaps(
      values[MixedBrowseScheme.settingsKey],
    ).where((v) => v['id'] != id).toList(),
  );
}

class GrowingSchemeLibrary extends SchemeTestLibrary {
  bool grew = false;
  void grow() {
    grew = true;
    notifyListeners();
  }

  @override
  List<LibraryCreator> get items => [
    LibraryCreator.fromJson({
      ...super.items.first.toJson(),
      'accounts': [
        ...super.items.first.accounts.map((a) => a.toJson()),
        if (grew)
          {
            'id': 'new-account',
            'instanceId': 'sample.one',
            'creatorId': '9',
            'name': 'New account',
          },
      ],
    }),
    if (grew)
      LibraryCreator.fromJson({
        'id': 'new-author',
        'name': 'New author',
        'accounts': [
          {
            'id': 'new-author-account',
            'instanceId': 'sample.two',
            'creatorId': '10',
            'name': 'New author account',
          },
        ],
      }),
  ];
}

class SchemePagesRegistry extends MixedFixtureRegistry {
  SchemePagesRegistry(super.store);
  final requests = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>>? delayed;
  PluginCancellation? delayedToken;
  int epoch = 0;
  bool metadataUnavailable = false;
  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    if (id == 'sample.two' && metadataUnavailable) {
      throw const PluginExecutionException('Metadata unavailable');
    }
    return super.localSpecification(id, cancellation: cancellation);
  }

  @override
  int accountVersion(String id) => epoch;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> p, {
    PluginCancellation? cancellation,
  }) {
    if (op != 'creatorWorks') {
      return super.call(id, op, p, cancellation: cancellation);
    }
    requests.add({'source': id, ...p});
    if (id == 'sample.one' && delayed != null) {
      delayedToken = cancellation;
      return delayed!.future;
    }
    final page = p['cursor'] ?? 'first';
    return Future.value({
      'items': [
        for (var i = 0; i < 18; i++)
          {
            'id': '$page-$i',
            'title': '$id $page $i',
            'assets': [
              {'id': '0', 'width': 400, 'height': 600},
            ],
          },
      ],
      'cursor': '$id/next/$page',
    });
  }
}

class SlowDeleteLibrary extends SchemeTestLibrary {
  final deletion = Completer<void>();
  @override
  Future<void> deleteMixedScheme(String id) async {
    await deletion.future;
    await super.deleteMixedScheme(id);
  }
}

MixedBrowseScheme named(String id, String source) => MixedBrowseScheme(
  id: id,
  name: id,
  members: [
    MixedBrowseMember(
      creatorId: 'host',
      accountId: source,
      instanceId: source,
      remoteId: '7',
      name: id,
      streams: ['works'],
    ),
  ],
);
Future<void> mountSchemes(
  WidgetTester tester,
  SchemePagesRegistry registry,
  SchemeTestLibrary library,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
      child: MaterialApp(
        home: Scaffold(body: MixedBrowseSchemes(registry, library)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> switchScheme(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const ValueKey('mixed-scheme-switch')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
}

void main() {
  for (final saved in [false, true]) {
    testWidgets(
      'unavailable metadata preserves ${saved ? 'explicit' : 'implicit'} default streams',
      (tester) async {
        final library = SchemeTestLibrary();
        if (saved) {
          await library.setSetting('mixed/all', {
            'memberStreams': [
              named('one', 'sample.two').members.single.toJson(),
            ],
          });
        }
        final registry = SchemePagesRegistry((await fixture()).store);
        await mountSchemes(tester, registry, library);
        final reads = registry.requests.length;
        registry.metadataUnavailable = true;
        await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('mixed-scheme-details:default')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
        await tester.pumpAndSettle();
        final overrides = jsonMaps(
          jsonMap(library.settings['mixed/defaultDraft'])['memberStreams'],
        ).where((m) => m['instanceId'] == 'sample.two').toList();
        if (saved) {
          expect(overrides.single['streams'], ['works']);
        } else {
          expect(overrides, isEmpty);
        }
        expect(registry.requests.length, reads);
      },
    );
  }
  testWidgets(
    'default editing never excludes authors or accounts added after opening',
    (tester) async {
      final library = GrowingSchemeLibrary();
      final registry = SchemePagesRegistry((await fixture()).store);
      await mountSchemes(tester, registry, library);
      final reads = registry.requests.length;
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mixed-scheme-details:default')),
      );
      await tester.pumpAndSettle();
      library.grow();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
      await tester.pumpAndSettle();
      final settings = jsonMap(library.settings['mixed/defaultDraft']);
      expect(settings['excludedAuthors'], isEmpty);
      expect(settings['excludedAccounts'], isEmpty);
      expect(registry.requests.length, reads);
    },
  );
  testWidgets(
    'default and named cards open details; default changes and search stay local',
    (tester) async {
      final library = SchemeTestLibrary();
      await library.saveMixedScheme(named('Landscape', 'sample.one'));
      final registry = SchemePagesRegistry((await fixture()).store);
      await mountSchemes(tester, registry, library);
      final reads = registry.requests.length;
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mixed-scheme-details:default')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mixed-scheme-name')), findsNothing);
      final member = find.byKey(
        ValueKey('mixed-member:${mixedMemberKey('host', 'sample.two')}'),
      );
      await tester.tap(find.byKey(const ValueKey('mixed-author-expand:host')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(member);
      await tester.pumpAndSettle();
      await tester.tap(member);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
      await tester.pumpAndSettle();
      expect(
        jsonMap(library.settings['mixed/defaultDraft'])['excludedAccounts'],
        ['sample.two'],
      );
      expect(registry.requests.length, reads);
      await tester.tap(
        find.byKey(const ValueKey('mixed-scheme-details:default')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-author-expand:host')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(member);
      expect(tester.widget<CheckboxListTile>(member).value, false);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mixed-scheme-details:Landscape')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mixed-scheme-name')),
        'Unsaved',
      );
      final search = find.byKey(const ValueKey('mixed-participant-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, 'no matching author');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mixed-scheme-author:host')),
        findsNothing,
      );
      expect(registry.requests.length, reads);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(library.mixedSchemes.single.name, 'Landscape');
      expect(registry.requests.length, reads);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        jsonMap(library.settings['mixed/all'])['excludedAccounts'],
        isNull,
      );
      expect(registry.requests.length, reads);
      await library.setScopedSetting('mixed/all', 'onlyUnseen', true);
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-run:default')));
      await tester.pumpAndSettle();
      expect(jsonMap(library.settings['mixed/all'])['excludedAccounts'], [
        'sample.two',
      ]);
      expect(jsonMap(library.settings['mixed/all'])['onlyUnseen'], true);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'four visited schemes retain deep pages and position without reloading A',
    (tester) async {
      final library = SchemeTestLibrary();
      for (final id in ['A', 'B', 'C', 'D']) {
        await library.saveMixedScheme(named(id, 'sample.one'));
      }
      await library.setSetting('mixed/activeScheme', 'A');
      final registry = SchemePagesRegistry((await fixture()).store);
      await mountSchemes(tester, registry, library);
      await tester
          .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
          .loadMore!();
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent * .7);
      await tester.pumpAndSettle();
      final before = scroll.offset;
      expect(before, greaterThan(500));
      for (final id in ['B', 'C', 'D']) {
        await switchScheme(tester, id);
      }
      final reads = registry.requests.length;
      await switchScheme(tester, 'A');
      expect(registry.requests.length, reads);
      expect(
        tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .offset,
        closeTo(before, .1),
      );
      await tester
          .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
          .loadMore!();
      await tester.pumpAndSettle();
      expect(
        registry.requests.last['cursor'],
        'sample.one/next/sample.one/next/first',
      );
    },
  );

  testWidgets(
    'a slow deletion committed after leaving management removes its active session',
    (tester) async {
      final library = SlowDeleteLibrary();
      await library.saveMixedScheme(named('A', 'sample.one'));
      await library.setSetting('mixed/activeScheme', 'A');
      final registry = SchemePagesRegistry((await fixture()).store);
      await mountSchemes(tester, registry, library);
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-delete:A')));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MixedCreatorBrowser>(find.byType(MixedCreatorBrowser))
            .scheme!
            .id,
        'A',
      );
      library.deletion.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MixedCreatorBrowser>(find.byType(MixedCreatorBrowser))
            .scheme,
        isNull,
      );
      expect(
        find.byKey(const ValueKey('mixed-session:A'), skipOffstage: false),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an initially filtered source can be selected with local declarations and no content reads',
    (tester) async {
      final library = SchemeTestLibrary();
      await library.setScopedSetting('mixed/all', 'excludedAccounts', [
        'sample.two',
      ]);
      final registry = SchemePagesRegistry((await fixture()).store);
      await mountSchemes(tester, registry, library);
      final reads = registry.requests.length;
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-create')));
      await tester.pumpAndSettle();
      final member = find.byKey(
        ValueKey('mixed-member:${mixedMemberKey('host', 'sample.two')}'),
      );
      await tester.tap(find.byKey(const ValueKey('mixed-author-expand:host')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(member);
      await tester.pumpAndSettle();
      await tester.tap(member);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
      await tester.pumpAndSettle();
      expect(library.mixedSchemes.single.members.map((m) => m.instanceId), [
        'sample.one',
        'sample.two',
      ]);
      expect(library.mixedSchemes.single.members.last.streams, ['works']);
      expect(registry.requests.length, reads);
    },
  );
  testWidgets(
    'A to B to A keeps independent cursors, results and scroll positions',
    (tester) async {
      final library = SchemeTestLibrary();
      await library.saveMixedScheme(named('Landscape', 'sample.one'));
      await library.saveMixedScheme(named('Portrait', 'sample.two'));
      await library.setSetting('mixed/activeScheme', 'Landscape');
      final registry = SchemePagesRegistry((await fixture()).store);
      await mountSchemes(tester, registry, library);
      final aScroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      aScroll.jumpTo(600);
      await tester.pumpAndSettle();
      expect(registry.requests, hasLength(1));
      await switchScheme(tester, 'Portrait');
      expect(registry.requests, hasLength(2));
      final bScroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      expect(bScroll.offset, 0);
      bScroll.jumpTo(300);
      await tester.pumpAndSettle();
      await switchScheme(tester, 'Landscape');
      expect(registry.requests, hasLength(2));
      expect(
        tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .offset,
        closeTo(600, .1),
      );
      await tester
          .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
          .loadMore!();
      await tester.pumpAndSettle();
      expect(registry.requests.last, {
        'source': 'sample.one',
        'id': '7',
        'cursor': 'sample.one/next/first',
      });
      await switchScheme(tester, 'Portrait');
      expect(
        tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .offset,
        closeTo(300, .1),
      );
      expect(find.textContaining('sample.one first'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late A responses cannot enter B, and an inactive old account is discarded before reuse',
    (tester) async {
      final library = SchemeTestLibrary();
      await library.saveMixedScheme(named('A', 'sample.one'));
      await library.saveMixedScheme(named('B', 'sample.two'));
      await library.setSetting('mixed/activeScheme', 'A');
      final registry = SchemePagesRegistry((await fixture()).store)
        ..delayed = Completer();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Scaffold(body: MixedBrowseSchemes(registry, library)),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump();
      }
      // A has a deliberately outstanding network response, so settle only the
      // finite dropdown transition rather than waiting for its loading indicator.
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-switch')));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('B').last);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(registry.delayedToken!.isCancelled, true);
      registry.delayed!.complete({
        'items': [
          {
            'id': 'late',
            'title': 'STALE A',
            'assets': [
              {'id': '0'},
            ],
          },
        ],
      });
      registry.delayed = null;
      await tester.pumpAndSettle();
      expect(find.text('STALE A'), findsNothing);
      registry.epoch++;
      await library.setSetting('unrelated', true);
      await tester.pumpAndSettle();
      await switchScheme(tester, 'A');
      expect(find.text('STALE A'), findsNothing);
      expect(registry.requests.last.containsKey('cursor'), false);
      expect(registry.requests.last['source'], 'sample.one');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'creating, editing, copying and deleting schemes never runs their contents',
    (tester) async {
      final library = SchemeTestLibrary();
      final registry = MixedFixtureRegistry((await fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Scaffold(body: MixedBrowseSchemes(registry, library)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pages = registry.pages;
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-manage')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mixed-scheme-name')),
        'Landscape',
      );
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
      await tester.pumpAndSettle();
      expect(library.mixedSchemes.single.name, 'Landscape');
      expect(library.mixedSchemes.single.members, hasLength(2));
      expect(library.mixedSchemes.single.members.first.streams, ['works']);
      expect(registry.pages, pages);
      final id = library.mixedSchemes.single.id;
      await tester.tap(find.byKey(ValueKey('mixed-scheme-copy:$id')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mixed-scheme-name')),
        'Portrait',
      );
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
      await tester.pumpAndSettle();
      expect(library.mixedSchemes, hasLength(2));
      await tester.tap(find.byKey(ValueKey('mixed-scheme-delete:$id')));
      await tester.pumpAndSettle();
      expect(library.mixedSchemes.single.name, 'Portrait');
      expect(library.items.single.name, '混合作者');
      expect(registry.pages, pages);
    },
  );
}
