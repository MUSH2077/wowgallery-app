import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/creator_route_preview.dart';
import 'package:wowgallery/features/source_host/gallery_creator_header.dart';
import 'package:wowgallery/features/source_host/gallery_creator_pages.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_tab_bar_policy.dart';
import 'package:wowgallery/shared/widgets/wow_hierarchy_rails.dart';

void main() {
  test('CreatorRoutePreview captures detached fields and checks match', () {
    final resource = {'kind': 'http', 'locator': 'https://example.test/a.png'};
    final creator = {
      'id': '42',
      'displayName': 'Alice',
      'avatarUrl': 'https://example.test/a.png',
      'avatarResource': resource,
      'backgroundUrl': 'https://example.test/bg.png',
    };
    final preview = CreatorRoutePreview.capture(
      registry: null,
      ref: const CreatorRef('pixiv-1', '42'),
      creator: creator,
    );

    // Mutate source map to prove preview is detached.
    resource['locator'] = 'https://mutated.test/other.png';
    expect(preview.displayName, 'Alice');
    expect(preview.avatarUrl, 'https://example.test/a.png');
    expect(preview.avatarResource?['locator'], 'https://example.test/a.png');
    expect(preview.hasAvatar, isTrue);
    expect(preview.hasBackground, isTrue);
    expect(preview.matches(const CreatorRef('pixiv-1', '42')), isTrue);
    expect(preview.matches(const CreatorRef('pixiv-1', '99')), isFalse);
    expect(preview.matches(const CreatorRef('pixiv-2', '42')), isFalse);

    final scoped = CreatorRoutePreview(
      ref: const CreatorRef('pixiv-1', '42'),
      sessionContext: 'session-a',
      cachedAvatarFile: File('does-not-matter'),
    );
    expect(
      scoped.matches(
        const CreatorRef('pixiv-1', '42'),
        currentSessionContext: 'session-a',
      ),
      isTrue,
    );
    expect(
      scoped.matches(
        const CreatorRef('pixiv-1', '42'),
        currentSessionContext: 'session-b',
      ),
      isFalse,
    );
  });

  testWidgets('creatorAvatarDecodeWidth stays bounded well below 600', (
    tester,
  ) async {
    late int width;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 3.0),
          child: Builder(
            builder: (context) {
              width = creatorAvatarDecodeWidth(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(width, 240);
    expect(width, lessThan(600));
  });

  testWidgets(
    'CreatorAvatarHero shuttle uses pure shuttleChild inside transparent Material',
    (tester) async {
      final tag = creatorAvatarHeroTag('pixiv-1', '77');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    PageRouteBuilder<void>(
                      transitionDuration: const Duration(milliseconds: 240),
                      pageBuilder: (_, _, _) => Scaffold(
                        body: Center(
                          child: CreatorAvatarHero(
                            tag: tag,
                            shuttleChild: const ColoredBox(
                              key: ValueKey('pure-shuttle'),
                              color: Colors.green,
                            ),
                            child: Tooltip(
                              message: 'Avatar',
                              child: InkWell(
                                onTap: () {},
                                child: const SizedBox.square(dimension: 80),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: CreatorAvatarHero(
                  tag: tag,
                  shuttleChild: const ColoredBox(
                    key: ValueKey('pure-from-shuttle'),
                    color: Colors.blue,
                  ),
                  child: const SizedBox.square(dimension: 48),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(ElevatedButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final overlay = find.byType(Overlay);
      final pureShuttle = find.descendant(
        of: overlay,
        matching: find.byKey(const ValueKey('pure-shuttle')),
      );
      expect(pureShuttle, findsOneWidget);
      final shuttleMaterial = find
          .ancestor(of: pureShuttle, matching: find.byType(Material))
          .first;
      expect(
        find.descendant(of: shuttleMaterial, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(
        find.descendant(of: shuttleMaterial, matching: find.byType(Tooltip)),
        findsNothing,
      );
      final material = tester.widget<Material>(shuttleMaterial);
      expect(material.type, MaterialType.transparency);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'GalleryCreatorHeader keeps exact avatar Rect with and without backgroundUrl',
    (tester) async {
      late Directory dir;
      late SourceRegistry registry;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('header-rect-');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
        final secrets = <String, String>{};
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (k) async => secrets[k],
            write: (k, v) async => secrets[k] = v,
            delete: (k) async => secrets.remove(k),
          ),
        );
        registry = SourceRegistry(
          store,
          PluginPackages(
            dir,
            store.preferences,
            validate: (_) async {},
            bundled: const {},
          ),
          SourceHostBridge(
            store,
            platformCall: PlatformSourceBridge(store).call,
          ),
          PlatformSourceBridge(store),
          useHostPersistence: false,
        );
      });

      try {
        const creatorRef = CreatorRef('pixiv-1', '42');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GalleryCreatorHeader(registry, creatorRef, const {
                  'id': '42',
                  'name': 'Artist',
                  'avatarUrl': 'https://example.test/avatar.png',
                }),
              ),
            ),
          ),
        );
        await tester.pump();
        final rectWithoutCover = tester.getRect(find.byType(Hero));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GalleryCreatorHeader(registry, creatorRef, const {
                  'id': '42',
                  'name': 'Artist',
                  'avatarUrl': 'https://example.test/avatar.png',
                  'backgroundUrl': 'https://example.test/banner.png',
                }),
              ),
            ),
          ),
        );
        await tester.pump();
        final rectWithCover = tester.getRect(find.byType(Hero));

        expect(rectWithoutCover, equals(rectWithCover));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 31));
        await tester.runAsync(() async {
          await registry.closePlayback();
          await registry.disposeCache();
          const paths = MethodChannel('plugins.flutter.io/path_provider');
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(paths, null);
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      }
    },
  );

  testWidgets(
    'SourceCreator with preview renders unified GalleryCreatorPages shell on frame 0 without standalone LinearProgressIndicator',
    (tester) async {
      late Directory dir;
      late SourceRegistry registry;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('creator-shell-');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
        final secrets = <String, String>{};
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (k) async => secrets[k],
            write: (k, v) async => secrets[k] = v,
            delete: (k) async => secrets.remove(k),
          ),
        );
        await store.save(
          const SourceInstance(id: 'pixiv-1', pluginId: 'pixiv', name: 'Pixiv'),
        );
        registry = _StubCreatorRegistry(store, dir);
      });

      try {
        const ref = CreatorRef('pixiv-1', '42');
        final preview = CreatorRoutePreview.capture(
          registry: registry,
          ref: ref,
          creator: const {
            'id': '42',
            'displayName': 'Alice',
            'avatarUrl': 'https://example.test/avatar.png',
          },
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((_) async => registry),
            ],
            child: MaterialApp(home: SourceCreator(ref, preview: preview)),
          ),
        );

        expect(find.byType(GalleryCreatorPages), findsOneWidget);
        expect(find.byType(WowEditorialTabStrip), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.text('Alice'), findsOneWidget);
        final heroRect = tester.getRect(find.byType(Hero));
        expect(heroRect.left, closeTo(36, 1));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await registry.closePlayback();
          await registry.disposeCache();
          const paths = MethodChannel('plugins.flutter.io/path_provider');
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(paths, null);
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      }
    },
  );

  testWidgets(
    'GalleryCreatorPages keeps header State mounted across tab count changes (2 -> 4 -> 1 -> 0 -> 3)',
    (tester) async {
      const ref = CreatorRef('pixiv-1', '42');
      var mounts = 0;
      var disposes = 0;
      final header = _LifecycleProbeHeader(
        onMount: () => mounts++,
        onDispose: () => disposes++,
      );
      List<Map<String, dynamic>> makePages(int count) => [
        for (var i = 0; i < count; i++)
          {'id': 'p$i', 'operation': 'creatorWorks', 'label': '分页$i'},
      ];

      for (final count in [2, 4, 1, 0, 3]) {
        final pages = makePages(count);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GalleryCreatorPages(
                ref,
                key: const ValueKey('creator-pages-stable'),
                pages: pages,
                header: header,
                profile: const Text('Profile body'),
                pageBodies: [for (var i = 0; i < count; i++) Text('Body $i')],
              ),
            ),
          ),
        );
        await tester.pump();
      }

      expect(mounts, 1);
      expect(disposes, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'GalleryCreatorPages persists reorder, hide, and + restore via SourceTabBarStore',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await tester.runAsync(SharedPreferences.getInstance);
      final store = SourceTabBarStore(prefs!);
      const ref = CreatorRef('pixiv-1', '42');
      final pages = [
        {'id': 'works', 'operation': 'creatorWorks', 'label': '作品'},
        {'id': 'bookmarks', 'operation': 'creatorBookmarks', 'label': '收藏'},
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryCreatorPages(
              ref,
              pages: pages,
              tabBarStore: store,
              header: const SizedBox(height: 60, child: Text('Header')),
              profile: const Text('Profile body'),
              pageBodies: const [Text('Works body'), Text('Bookmarks body')],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Long-press enters edit mode on creator tabs.
      final g = await tester.startGesture(tester.getCenter(find.text('作品')));
      await tester.pump(const Duration(milliseconds: 650));
      await g.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('creator-tabs-done')), findsOneWidget);

      // Reorder '收藏' before '作品'.
      await tester.dragFrom(
        tester.getCenter(find.text('收藏')),
        tester.getCenter(find.text('作品')) - tester.getCenter(find.text('收藏')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        store
            .layoutFor('pixiv-1', SourceTabBarStore.creatorTabsScope)
            .order
            .first,
        'bookmarks',
      );

      // Hide 'profile' tab via red '×'.
      await tester.tap(find.byKey(const ValueKey('rail-delete:profile')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        store.layoutFor('pixiv-1', SourceTabBarStore.creatorTabsScope).hidden,
        contains('profile'),
      );

      // Exit edit mode; '+' remains visible with badge because a tab is hidden.
      await tester.tap(find.byKey(const ValueKey('creator-tabs-done')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('creator-tabs-add')), findsOneWidget);

      // Open manager sheet and restore 'profile'.
      await tester.tap(find.byKey(const ValueKey('creator-tabs-add')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('creator-tab-toggle:profile')),
      );
      await tester.pumpAndSettle();
      expect(
        store.layoutFor('pixiv-1', SourceTabBarStore.creatorTabsScope).hidden,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'SourceDescription.creatorPages keeps grouped stream parity between shell and settled creator data',
    () {
      final desc = SourceDescription.fromJson({
        'operations': ['creator', 'creatorWorks', 'creatorBookmarks'],
        'creatorIntegration': {
          'streams': [
            {
              'id': 'illust',
              'operation': 'creatorWorks',
              'label': '插画',
              'parameters': {'type': 'illust'},
            },
            {
              'id': 'manga',
              'operation': 'creatorWorks',
              'label': '漫画',
              'parameters': {'type': 'manga'},
            },
          ],
        },
      });
      final shellPages = desc.creatorPages(
        const <String, dynamic>{},
        works: '作品',
        bookmarks: '收藏',
      );
      final settledPages = desc.creatorPages(
        const {'id': '42', 'displayName': 'Alice'},
        works: '作品',
        bookmarks: '收藏',
      );
      expect(shellPages.length, 2);
      expect(settledPages.length, 2);
      expect(
        shellPages.map((p) => p['operation']).toList(),
        settledPages.map((p) => p['operation']).toList(),
      );
      expect(
        jsonMaps(shellPages.first['variants']).map((v) => v['label']).toList(),
        ['插画', '漫画'],
      );
    },
  );

  testWidgets(
    'GalleryCreatorHeader keeps same SourceImage State mounted when mediaActions arrives',
    (tester) async {
      late Directory dir;
      late SourceRegistry registry;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('header-reparent-');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
        final secrets = <String, String>{};
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (k) async => secrets[k],
            write: (k, v) async => secrets[k] = v,
            delete: (k) async => secrets.remove(k),
          ),
        );
        registry = SourceRegistry(
          store,
          PluginPackages(
            dir,
            store.preferences,
            validate: (_) async {},
            bundled: const {},
          ),
          SourceHostBridge(
            store,
            platformCall: PlatformSourceBridge(store).call,
          ),
          PlatformSourceBridge(store),
          useHostPersistence: false,
        );
      });

      try {
        const ref = CreatorRef('pixiv-1', '42');
        const headerKey = ValueKey('stable-header');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GalleryCreatorHeader(registry, ref, const {
                'id': '42',
                'name': 'Alice',
                'avatarUrl': 'https://example.test/avatar.png',
              }, key: headerKey),
            ),
          ),
        );
        await tester.pump();
        final beforeState = tester.state(find.byType(SourceImage));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GalleryCreatorHeader(registry, ref, const {
                'id': '42',
                'name': 'Alice',
                'avatarUrl': 'https://example.test/avatar.png',
                'mediaActions': {
                  'avatar': {'assetId': 'avatar-full', 'workId': '42'},
                },
              }, key: headerKey),
            ),
          ),
        );
        await tester.pump();
        final afterState = tester.state(find.byType(SourceImage));
        expect(identical(beforeState, afterState), isTrue);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 31));
        await tester.runAsync(() async {
          await registry.closePlayback();
          await registry.disposeCache();
          const paths = MethodChannel('plugins.flutter.io/path_provider');
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(paths, null);
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      }
    },
  );

  testWidgets(
    'SourceCreator without preview renders GalleryCreatorPages shell on frame 0 instead of bare spinner',
    (tester) async {
      late Directory dir;
      late SourceRegistry registry;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('creator-nopreview-');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
        final secrets = <String, String>{};
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (k) async => secrets[k],
            write: (k, v) async => secrets[k] = v,
            delete: (k) async => secrets.remove(k),
          ),
        );
        await store.save(
          const SourceInstance(id: 'pixiv-1', pluginId: 'pixiv', name: 'Pixiv'),
        );
        registry = _StubCreatorRegistry(store, dir);
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((_) async => registry),
            ],
            child: const MaterialApp(
              home: SourceCreator(CreatorRef('pixiv-1', '42')),
            ),
          ),
        );
        expect(find.byType(GalleryCreatorPages), findsOneWidget);
        expect(find.byType(WowEditorialTabStrip), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await registry.closePlayback();
          await registry.disposeCache();
          const paths = MethodChannel('plugins.flutter.io/path_provider');
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(paths, null);
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      }
    },
  );
}

class _LifecycleProbeHeader extends StatefulWidget {
  const _LifecycleProbeHeader({required this.onMount, required this.onDispose});
  final VoidCallback onMount;
  final VoidCallback onDispose;

  @override
  State<_LifecycleProbeHeader> createState() => _LifecycleProbeHeaderState();
}

class _LifecycleProbeHeaderState extends State<_LifecycleProbeHeader> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 80, child: Text('StableHeader'));
}

class _StubCreatorRegistry extends SourceRegistry {
  _StubCreatorRegistry(SourceStore store, Directory dir)
    : super(
        store,
        PluginPackages(
          dir,
          store.preferences,
          validate: (_) async {},
          bundled: const {},
        ),
        SourceHostBridge(store, platformCall: PlatformSourceBridge(store).call),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      );

  @override
  Future<SourceDescription> describe(SourceInstance instance) async =>
      SourceDescription.fromJson({
        'operations': ['creator', 'creatorWorks'],
      });

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'creator') {
      return {
        'id': '42',
        'displayName': 'Alice',
        'avatarUrl': 'https://example.test/avatar.png',
      };
    }
    return {'items': const <Map<String, dynamic>>[]};
  }
}
