import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/mixed_creator_browser.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/features/source_host/gallery_creator_pages.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_post_card.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/mixed_creator_preferences.dart';
import 'package:wowgallery/plugins/mixed_browse_scheme.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;

class MixedFixtureRegistry extends FixtureRegistry {
  MixedFixtureRegistry(super.store);
  int pages = 0;
  @override
  Future<SourceDescription> localPluginSpecification(
    String pluginId, {
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    return SourceDescription.fromJson({
      'operations': ['creatorWorks'],
    });
  }

  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) => specification(id, cancellation: cancellation);
  @override
  Future<SourceDescription> specification(
    String instanceId, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'operations': ['creatorWorks'],
  });
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'describe') {
      return {
        'operations': ['creatorWorks'],
      };
    }
    if (op != 'creatorWorks') {
      return super.call(id, op, parameters, cancellation: cancellation);
    }
    pages++;
    return {
      'items': [
        {
          'id': 'image',
          'title': '作品标题',
          'creator': {'id': '7', 'name': '画师'},
          'assets': [
            {'id': '0', 'width': 500, 'height': 900},
          ],
        },
      ],
    };
  }

  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) async => throw const FormatException('fixture image unavailable');
}

class RetryStatusRegistry extends MixedFixtureRegistry {
  RetryStatusRegistry(super.store);
  int attempts = 0;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (op == 'creatorWorks' && ++attempts == 1) {
      return Future.error(const FormatException('stream offline'));
    }
    return super.call(id, op, parameters, cancellation: cancellation);
  }
}

class MemoryCreatorLibrary extends CreatorLibraryStore {
  MemoryCreatorLibrary() : super(Directory.systemTemp);
  final values = <String, dynamic>{};
  @override
  Future<void> setMixedMembers(
    String scope,
    String creatorId,
    List<CreatorAccount> accounts,
    bool selected, {
    bool? authorSelected,
    List<CreatorAccount> eligibleAccounts = const [],
  }) => setSetting(
    scope,
    MixedCreatorSelection(
      jsonMap(values[scope]),
      all: scope == 'mixed/all',
    ).changeMembers(
      creatorId: creatorId,
      accountIds: accounts.map((a) => a.id),
      selected: selected,
      authorSelected: authorSelected,
      eligibleAccountIds: eligibleAccounts.map((a) => a.id),
      allAuthors: items.map((c) => c.id),
      allAccounts: items.expand((c) => c.accounts).map((a) => a.id),
    ),
  );
  @override
  Map<String, dynamic> get settings => values;
  @override
  List<LibraryCreator> get items => [
    LibraryCreator.fromJson({
      'id': 'host',
      'name': '混合作者',
      'accounts': [
        for (final id in ['sample.one', 'sample.two'])
          {
            'id': id,
            'instanceId': id,
            'creatorId': '7',
            'name': '画师',
            'status': 'ready',
          },
      ],
    }),
  ];
  @override
  Future<void> setSetting(String key, dynamic value) async {
    values[key] = value;
    notifyListeners();
  }

  @override
  Future<void> setScopedSetting(String scope, String key, dynamic value) async {
    values[scope] = {...jsonMap(values[scope]), key: value};
    notifyListeners();
  }
}

class ViewerWorkReadRegistry extends MixedFixtureRegistry {
  ViewerWorkReadRegistry(super.store);
  int reads = 0;

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) {
    if (op == 'getWork') reads++;
    return super.call(id, op, args, cancellation: cancellation);
  }
}

class DeniedRegistry extends MultiEntryRegistry {
  DeniedRegistry(super.store);
  bool denied = false;
  @override
  PluginExecutionException? accountAccessFailure(String id) =>
      denied && id == 'sample.one'
      ? const PluginExecutionException('Sign in', code: 'auth')
      : null;
  @override
  int accountVersion(String id) => denied && id == 'sample.one' ? 1 : 0;
}

class MultiEntryRegistry extends MixedFixtureRegistry {
  MultiEntryRegistry(super.store);
  final requests = <Map<String, dynamic>>[];
  bool empty = false;
  final manga = Completer<Map<String, dynamic>>();
  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'operations': ['creatorWorks'],
    'creatorIntegration': {
      'streams': [
        for (final type in ['illust', 'manga'])
          {
            'id': type,
            'parameters': {'type': type},
          },
      ],
    },
  });
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) => specification(id);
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
    if (!empty && p['type'] == 'manga') return manga.future;
    return Future.value({
      'items': empty
          ? []
          : [
              {
                'id': 'illust',
                'title': 'first illustration',
                'assets': [
                  {'id': '0'},
                ],
              },
            ],
      'cursor': 'next',
    });
  }
}

class RefreshMixedRegistry extends MixedFixtureRegistry {
  RefreshMixedRegistry(super.store);
  final refresh = Completer<Map<String, dynamic>>();
  bool refreshing = false;
  final requests = <Map<String, dynamic>>[];

  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'operations': ['creatorWorks'],
    'creatorIntegration': {
      'streams': [
        {
          'id': 'works',
          'operation': 'creatorWorks',
          'timestampKind': 'published',
        },
      ],
    },
  });

  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) => specification(id, cancellation: cancellation);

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
    requests.add(p);
    if (refreshing) return refresh.future;
    return Future.value({
      'items': [
        for (var i = 0; i < 25; i++)
          {
            'id': '$i',
            'title': 'saved $i',
            'assets': [
              {'id': '0'},
            ],
          },
      ],
    });
  }
}

class PreparingMixedRegistry extends MixedFixtureRegistry {
  PreparingMixedRegistry(super.store);
  final slow = Completer<SourceDescription>();
  final preparations = <String, int>{};
  bool fail = false;
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) {
    preparations[id] = (preparations[id] ?? 0) + 1;
    if (id == 'sample.one') {
      if (fail) {
        return Future.error(const FormatException('metadata unavailable'));
      }
      return slow.future;
    }
    return specification(id);
  }
}

class ChangingPreviewRegistry extends MixedFixtureRegistry {
  ChangingPreviewRegistry(super.store, this.file);
  final File file;
  final next = Completer<File>();
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) => ref.work.id == 'next' ? next.future : Future.value(file);
}

class DuplicateAccountLibrary extends MemoryCreatorLibrary {
  @override
  List<LibraryCreator> get items => [
    LibraryCreator.fromJson({
      'id': 'host',
      'name': 'mixed',
      'accounts': [
        for (final id in ['one', 'duplicate', 'two'])
          {
            'id': id,
            'instanceId': id == 'two' ? 'sample.two' : 'sample.one',
            'creatorId': id,
            'status': 'ready',
          },
      ],
    }),
  ];
}

class PublicLinkLibrary extends MemoryCreatorLibrary {
  @override
  List<LibraryCreator> get items => [
    LibraryCreator.fromJson({
      ...super.items.single.toJson(),
      'accounts': [
        ...super.items.single.accounts.map((a) => a.toJson()),
        {
          'id': 'public',
          'name': 'Public website',
          'url': 'https://example.test/profile',
        },
        {
          'id': 'inactive',
          'instanceId': 'missing',
          'creatorId': '7',
          'name': 'Inactive bound',
        },
      ],
    }),
  ];
}

class ManyCreatorLibrary extends MemoryCreatorLibrary {
  ManyCreatorLibrary(this.count);
  final int count;
  @override
  List<LibraryCreator> get items => List.generate(
    count,
    (i) => LibraryCreator.fromJson({
      'id': 'author$i',
      'name': 'Author $i',
      'accounts': [
        {
          'id': 'account$i',
          'instanceId': 'sample.one',
          'creatorId': '$i',
          'name': 'Account $i',
        },
      ],
    }),
  );
}

Future<void> pumpMixed(
  WidgetTester tester,
  MixedFixtureRegistry registry,
  CreatorLibraryStore library,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
      child: MaterialApp(
        home: Scaffold(body: MixedCreatorBrowser(registry, library)),
      ),
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

void main() {
  testWidgets(
    'a site denial ends its queue even when invalidation rebuilds the browser',
    (tester) async {
      final registry = DeniedRegistry((await fixture()).store)..empty = true;
      await pumpMixed(tester, registry, ManyCreatorLibrary(25));
      await tester.pumpAndSettle();
      registry.requests.clear();
      registry.denied = true;
      registry.gallery.invalidate('sample.one');
      await tester.pumpAndSettle();
      expect(registry.requests, isEmpty);
      expect(find.textContaining('25/25'), findsOneWidget);
      expect(find.textContaining('读取失败'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mixed-feed-details')));
      await tester.pumpAndSettle();
      expect(find.text('需要核对登录或访问权限'), findsOneWidget);
      expect(find.textContaining('Account 0'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(registry.requests, isEmpty);
      registry.denied = false;
      registry.gallery.invalidate('sample.one');
      await tester.pumpAndSettle();
      expect(registry.requests, hasLength(50));
    },
  );
  testWidgets(
    'default mixed automatically covers all selected first pages without history',
    (tester) async {
      final registry = MultiEntryRegistry((await fixture()).store)
        ..empty = true;
      await pumpMixed(tester, registry, ManyCreatorLibrary(25));
      await tester.pumpAndSettle();
      expect(registry.requests, hasLength(50));
      expect(registry.requests.map((p) => p['id']).toSet(), hasLength(25));
      expect(registry.requests.every((p) => !p.containsKey('cursor')), true);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'default mixed includes creators omitted from a legacy fixed selection',
    (tester) async {
      final registry = MultiEntryRegistry((await fixture()).store)
        ..empty = true;
      final library = MemoryCreatorLibrary();
      library.values['mixed/all'] = {
        'authors': ['previous-author'],
        'accounts': ['previous-account'],
      };
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      expect(registry.requests, hasLength(4));
      expect(registry.requests.map((p) => p['source']).toSet(), {
        'sample.one',
        'sample.two',
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a named session only reads saved members and streams, and inactive sessions do not request',
    (tester) async {
      final registry = MultiEntryRegistry((await fixture()).store)
        ..empty = true;
      final library = MemoryCreatorLibrary();
      final scheme = MixedBrowseScheme(
        id: 'landscape',
        name: 'Landscape',
        members: [
          MixedBrowseMember(
            creatorId: 'host',
            accountId: 'sample.one',
            instanceId: 'sample.one',
            remoteId: '7',
            name: 'Artist',
            streams: ['illust'],
          ),
        ],
      );
      Future<void> show(bool active) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: MixedCreatorBrowser(
                  registry,
                  library,
                  scheme: scheme,
                  enabled: active,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(false);
      expect(registry.requests, isEmpty);
      await show(true);
      expect(registry.requests, hasLength(1));
      expect(registry.requests.single, {
        'source': 'sample.one',
        'id': '7',
        'type': 'illust',
      });
      await show(false);
      await show(true);
      expect(registry.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'host post layout persists without changing source layouts or reloading mixed streams',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      final pages = registry.pages;
      await registry.gallery.setHostDisplay('mixed/all', 'layout', 'post');
      await tester.pumpAndSettle();
      expect(find.byType(GalleryPostCard), findsWidgets);
      expect(registry.pages, pages);
      expect(registry.gallery.display('sample.one')['layout'], 'masonry');
      await tester.pumpWidget(const SizedBox());
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      expect(registry.gallery.hostDisplay('mixed/all')['layout'], 'post');
      expect(find.byType(GalleryPostCard), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'author balanced sorting saves its scope and restores without extra reads',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      final reads = registry.pages;
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('排序'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('作者均衡'));
      await tester.tap(find.text('作者均衡').last);
      await tester.pumpAndSettle();
      expect(jsonMap(library.settings['mixed/all'])['sort'], 'balanced');
      expect(registry.pages, reads);
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      final restoredReads = registry.pages;
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('排序'));
      await tester.pumpAndSettle();
      expect(find.text('作者均衡'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(
              find.ancestor(
                of: find.text('作者均衡'),
                matching: find.byType(ListTile),
              ),
            )
            .selected,
        true,
      );
      expect(registry.pages, restoredReads);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mixed status expands only the chosen library author and keeps the feed unchanged',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store);
      await pumpMixed(tester, registry, ManyCreatorLibrary(4));
      await tester.pumpAndSettle();
      final reads = registry.pages;
      await tester.tap(find.byKey(const ValueKey('mixed-feed-details')));
      await tester.pumpAndSettle();
      final first = find.byKey(
        const PageStorageKey('mixed-status-author:author0'),
      );
      final second = find.byKey(
        const PageStorageKey('mixed-status-author:author1'),
      );
      expect(find.textContaining('Account 0'), findsNothing);
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Account 0'), findsOneWidget);
      expect(find.textContaining('Account 1'), findsNothing);
      await tester.tap(second);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Author 0'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Account 0'), findsNothing);
      expect(find.textContaining('Account 1'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(registry.pages, reads);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mixed status keeps its expanded author when a failed stream is retried',
    (tester) async {
      final registry = RetryStatusRegistry((await fixture()).store);
      await pumpMixed(tester, registry, ManyCreatorLibrary(1));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mixed-feed-details')));
      await tester.pumpAndSettle();
      final author = find.byKey(
        const PageStorageKey('mixed-status-author:author0'),
      );
      expect(
        find.descendant(of: author, matching: find.textContaining('读取失败')),
        findsOneWidget,
      );
      await tester.tap(find.text('Author 0'));
      await tester.pumpAndSettle();
      final retry = find.descendant(of: author, matching: find.text('重试'));
      expect(registry.attempts, 1);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(registry.attempts, 2);
      expect(retry, findsNothing);
      expect(find.textContaining('Account 0'), findsOneWidget);
    },
  );

  testWidgets('mixed status lists bound accounts without public link notices', (
    tester,
  ) async {
    final registry = MixedFixtureRegistry((await fixture()).store);
    final library = PublicLinkLibrary();
    await pumpMixed(tester, registry, library);
    await tester.pumpAndSettle();
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('Inactive bound'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('mixed-feed-details')));
    await tester.pumpAndSettle();
    final author = find.byKey(const PageStorageKey('mixed-status-author:host'));
    expect(author, findsOneWidget);
    expect(find.text('Inactive bound'), findsNothing);
    final reads = registry.pages;
    await tester.tap(author);
    await tester.pumpAndSettle();
    expect(registry.pages, reads);
    expect(find.text('Public website'), findsNothing);
    expect(find.text('Inactive bound'), findsOneWidget);
    expect(find.textContaining('公开链接待关联'), findsNothing);
    expect(library.items.single.accounts, hasLength(4));
  });

  testWidgets(
    'a delayed refresh preserves another tab scroll and resets only on works return',
    (tester) async {
      final registry = RefreshMixedRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: GalleryCreatorPages(
                const CreatorRef('', 'host'),
                pages: const [
                  {'id': 'works', 'label': 'Works'},
                  {'id': 'sites', 'label': 'Sites'},
                ],
                header: const SizedBox(height: 180),
                profile: const Text('Profile'),
                pageBodies: [
                  MixedCreatorBrowser(
                    registry,
                    library,
                    creatorId: 'host',
                    nested: true,
                  ),
                  Builder(
                    builder: (context) => CustomScrollView(
                      slivers: [
                        SliverOverlapInjector(
                          handle:
                              NestedScrollView.sliverOverlapAbsorberHandleFor(
                                context,
                              ),
                        ),
                        SliverList.builder(
                          itemCount: 40,
                          itemBuilder: (_, i) =>
                              ListTile(title: Text('site row $i')),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      registry.refreshing = true;
      await tester.drag(find.text('saved 2').first, const Offset(0, -450));
      await tester.pumpAndSettle();
      final fresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pump();
      await tester.tap(find.text('Sites'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.drag(find.text('site row 2'), const Offset(0, -450));
      await tester.pump(const Duration(milliseconds: 500));
      final nested = tester.state<NestedScrollViewState>(
        find.byType(NestedScrollView),
      );
      final before = nested.outerController.offset;
      expect(before, greaterThan(0));
      registry.refresh.complete({
        'items': [
          {
            'id': 'fresh',
            'title': 'fresh',
            'postedAt': '2026-12-10',
            'assets': [
              {'id': '0'},
            ],
          },
        ],
        'cursor': null,
      });
      await tester.pumpAndSettle();
      await fresh;
      expect(nested.outerController.offset, closeTo(before, 1));
      await tester.tap(find.text('Works'));
      await tester.pumpAndSettle();
      expect(nested.outerController.offset, 0);
      expect(find.text('fresh'), findsNWidgets(2));
      expect(registry.requests, hasLength(4));
      expect(registry.requests.every((p) => !p.containsKey('cursor')), true);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'all entry first pages are requested and empty pages do not auto-read history',
    (tester) async {
      final registry = MultiEntryRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      await pumpMixed(tester, registry, library);
      // Less than a viewport is ready while the manga stream is pending.
      // The reader can explicitly publish a partial first screen.
      expect(find.text('first illustration'), findsNothing);
      await tester.tap(find.text('显示已有作品'));
      await tester.pump();
      expect(find.text('first illustration'), findsNWidgets(2));
      expect(registry.requests, hasLength(4));
      expect(registry.requests.every((p) => !p.containsKey('cursor')), true);
      expect(find.byTooltip('浏览选项'), findsOneWidget);
      registry.manga.complete({
        'items': [
          {
            'id': 'manga',
            'title': 'first manga',
            'assets': [
              {'id': '0'},
            ],
          },
        ],
        'cursor': 'next',
      });
      await tester.pumpAndSettle();
      expect(find.text('first manga'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      final emptyRegistry = MultiEntryRegistry((await fixture()).store)
        ..empty = true;
      await pumpMixed(tester, emptyRegistry, MemoryCreatorLibrary());
      await tester.pumpAndSettle();
      expect(emptyRegistry.requests, hasLength(4));
      expect(
        emptyRegistry.requests.every((p) => !p.containsKey('cursor')),
        true,
      );
    },
  );
  testWidgets(
    'retained account links for removed sources do not crash author options',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: MixedCreatorBrowser(registry, library, creatorId: 'host'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await registry.store.preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          for (final source in registry.store.instances)
            if (source.id != 'sample.one') source.toJson(),
        ]),
      );
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('此作者的混合展示'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'excluded sources skip account preparation and creator overrides also apply at home',
    (tester) async {
      final registry = PreparingMixedRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      for (final id in ['sample.one', 'sample.two']) {
        await library.setScopedSetting(mixedSourceScope(id), 'enabled', false);
      }
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      expect(registry.preparations, isEmpty);
      expect(registry.pages, 0);
      await library.setScopedSetting(mixedAuthorScope('host'), 'sources', {
        'sample.two': {'enabled': true},
      });
      await tester.pumpAndSettle();
      expect(find.text('作品标题'), findsOneWidget);
      expect(registry.preparations, {'sample.two': 1});
      expect(registry.pages, 1);
    },
  );
  testWidgets(
    'a changed work never displays the previous work preview while loading',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('mixed-preview-');
      addTearDown(() => root.deleteSync(recursive: true));
      final file = File('${root.path}/image.png')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
          ),
        );
      final registry = ChangingPreviewRegistry((await fixture()).store, file);
      Widget screen(String id) => MaterialApp(
        home: Scaffold(
          body: SourceImage(
            registry: registry,
            ref: AssetRef(WorkRef('sample.one', id), '0', quality: 'thumbnail'),
          ),
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(screen('old'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      await tester.pumpWidget(screen('next'));
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      registry.next.complete(file);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'a ready instance publishes while another instance is preparing',
    (tester) async {
      final registry = PreparingMixedRegistry((await fixture()).store);
      await pumpMixed(tester, registry, MemoryCreatorLibrary());
      expect(registry.pages, 1);
      expect(find.text('作品标题'), findsOneWidget);
      registry.slow.complete(await registry.specification('sample.one'));
      await tester.pumpAndSettle();
      expect(registry.pages, 2);
    },
  );
  testWidgets('failed preparation is shared by accounts in the same instance', (
    tester,
  ) async {
    final registry = PreparingMixedRegistry((await fixture()).store)
      ..fail = true;
    await pumpMixed(tester, registry, DuplicateAccountLibrary());
    await tester.pumpAndSettle();
    expect(registry.preparations['sample.one'], 1);
    expect(registry.pages, 1);
    expect(find.text('作品标题'), findsOneWidget);
  });
  testWidgets(
    'media edge swipes keep the current work and make no adjacent request',
    (tester) async {
      for (final kind in ['ugoira', 'audio', 'image']) {
        final registry = ViewerWorkReadRegistry((await fixture()).store);
        final current = SourceWork.fromJson('sample.one', {
          'id': 'current',
          if (kind == 'ugoira') 'animation': {'frames': []},
          'assets': [
            {'id': '0', 'mediaKind': kind},
          ],
        });
        final next = WorkRef('sample.two', 'next');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(
              home: SourceMediaViewer(
                registry,
                current,
                0,
                key: UniqueKey(),
                sequence: GalleryWorkSequence.mixed([current.ref, next]),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.drag(
          find.byType(SourceMediaViewer),
          const Offset(-180, 0),
        );
        await tester.pump();
        expect(registry.reads, 0, reason: kind);
        expect(
          tester
              .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
              .work
              .ref
              .toJson(),
          current.ref.toJson(),
          reason: kind,
        );
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  test(
    'mixed sequences keep identical work IDs from different instances',
    () async {
      final first = WorkRef('first', '42'),
          second = WorkRef('second', '42'),
          third = WorkRef('third', '42');
      final sequence = GalleryWorkSequence.mixed([
        first,
        second,
      ], loadMore: () async => [second, third]);
      expect((await sequence.move(first, 1))!.instanceId, 'second');
      expect((await sequence.move(second, 1))!.instanceId, 'third');
      expect(sequence.refs.length, 3);
    },
  );
  testWidgets(
    'mixed tab waits for selection and display settings never reload its pages',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store),
          library = MemoryCreatorLibrary();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: DefaultTabController(
              length: 2,
              child: Scaffold(
                appBar: AppBar(
                  bottom: const TabBar(
                    tabs: [
                      Tab(text: '作者库'),
                      Tab(text: '混合图片'),
                    ],
                  ),
                ),
                body: TabBarView(
                  children: [
                    const Center(child: Text('records')),
                    MixedCreatorBrowser(registry, library, activeTab: 1),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.pages, 0);
      await tester.tap(find.text('混合图片'));
      await tester.pumpAndSettle();
      expect(registry.pages, 2);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('显示'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('display-setting:layout')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('规则网格'));
      await tester.pumpAndSettle();
      expect(registry.pages, 2);
      expect(registry.gallery.hostDisplay('mixed/all')['layout'], 'grid');
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in [const Size(320, 640), const Size(740, 360)]) {
        tester.view.physicalSize = size;
        for (final layout in ['masonry', 'grid', 'image', 'list']) {
          await registry.gallery.setHostDisplay('mixed/all', 'layout', layout);
          await registry.gallery.setHostDisplay(
            'mixed/all',
            'showTitle',
            false,
          );
          await registry.gallery.setHostDisplay(
            'mixed/all',
            'showCreator',
            false,
          );
          await registry.gallery.setHostDisplay(
            'mixed/all',
            'showBadges',
            false,
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '$layout at $size with large text',
          );
          expect(registry.pages, 2);
        }
      }
    },
  );
}
