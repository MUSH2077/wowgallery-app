import 'dart:async';
import 'dart:io';
import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/creator_library_actions.dart';
import 'package:wowgallery/features/source_host/gallery_download_actions.dart';
import 'package:wowgallery/features/source_host/host_library_actions.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/features/source_host/work_selection_overlay.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/library/library_activity.dart';
import 'package:wowgallery/library/library_providers.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/features/source_host/host_action_theme.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;
import 'gallery_post_feed_test.dart' show PostRegistry, post;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;

class CreatorRegistry extends FixtureRegistry {
  CreatorRegistry(super.store, this.library);
  final CreatorLibraryStore library;
  @override
  Future<CreatorLibraryStore> get creatorLibrary async => library;
}

void main() {
  testWidgets('post more menu preserves library marks and source colors', (
    tester,
  ) async {
    final registry = PostRegistry((await fixture()).store);
    registry.imageFile = File('test/fixtures/card_preview_two_frames.gif');
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(registry.disposeCache);
    final root = Directory.systemTemp.createTempSync('post-menu-style-');
    addTearDown(() => root.deleteSync(recursive: true));
    final library = LocalFavoriteStore(root);
    final creators = CreatorLibraryStore(root);
    await registry.gallery.setDisplay('sample.one', 'layout', 'post');
    for (final theme in [buildLightTheme(), buildDarkTheme()]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
            localFavoritesProvider.overrideWith((ref) async => library),
            creatorLibraryProvider.overrideWith((ref) async => creators),
            sourceBrandingProvider('sample.one').overrideWith(
              (ref) async => SourceBranding.fromJson({
                'color': '#ff0066ff',
                'light': {'foreground': '#ff0055cc', 'background': '#ffeeeeff'},
                'dark': {'foreground': '#ff99bbff', 'background': '#ff112244'},
              }),
            ),
          ],
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SourceWorkCard(registry, post('menu')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(await waitForDecodedImage(tester), isNull);
      await tester.tap(find.byTooltip('作品菜单'));
      await tester.pumpAndSettle();
      final import = find.text('作品入库');
      expect(import, findsOneWidget);
      final row = find.ancestor(of: import, matching: find.byType(Row)).first;
      final containers = tester.widgetList<AnimatedContainer>(
        find.descendant(of: row, matching: find.byType(AnimatedContainer)),
      );
      expect(
        containers.any((box) {
          final fg = box.foregroundDecoration;
          if (fg is! BoxDecoration) return false;
          final border = fg.border;
          return border is Border &&
              border.top.width == 1 &&
              border.left.width == 1 &&
              fg.borderRadius != null;
        }),
        isTrue,
      );
      final like = find
          .ancestor(of: find.text('like'), matching: find.byType(ListTile))
          .first;
      final icon = tester.widget<Icon>(
        find.descendant(of: like, matching: find.byType(Icon)),
      );
      expect(
        icon.color,
        theme.brightness == Brightness.light
            ? const Color(0xff0055cc)
            : const Color(0xff99bbff),
      );
      final download = find
          .ancestor(of: find.text('下载作品'), matching: find.byType(ListTile))
          .first;
      expect(
        find.descendant(of: download, matching: find.byType(HostActionIcon)),
        findsNothing,
      );
      Navigator.of(tester.element(import)).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
  testWidgets(
    'library states use host L3 accent with readable tint and solid fill',
    (tester) async {
      addTearDown(tester.view.reset);
      for (final theme in [buildLightTheme(), buildDarkTheme()]) {
        for (final size in [const Size(320, 800), const Size(800, 360)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          final brands = [0xff0066ff, 0xff000000, 0xffb45309];
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                for (var i = 0; i < brands.length; i++)
                  sourceBrandingProvider('source.$i').overrideWith(
                    (ref) async => SourceBranding.fromJson({
                      'color': '#${brands[i].toRadixString(16)}',
                    }),
                  ),
              ],
              child: MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: const TextScaler.linear(2),
                    ),
                    child: Wrap(
                      children: [
                        for (var i = 0; i < brands.length; i++)
                          for (final selected in [false, true])
                            HostActionTheme(
                              instanceId: 'source.$i',
                              mark: true,
                              selected: selected,
                              child: IconButton(
                                tooltip: '$i:$selected',
                                onPressed: () {},
                                icon: Icon(
                                  selected ? Icons.star : Icons.star_outline,
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final hostPrimary = hostActionAccentColor(theme);
          for (var i = 0; i < brands.length; i++) {
            for (final selected in [false, true]) {
              final button = find.byTooltip('$i:$selected');
              final element = tester.element(button);
              final style = Theme.of(element);
              final expected = selected
                  ? hostPrimary
                  : Color.alphaBlend(
                      hostPrimary.withValues(
                        alpha: theme.brightness == Brightness.light ? .09 : .16,
                      ),
                      theme.colorScheme.surfaceContainerHighest,
                    );
              expect(style.colorScheme.primary, expected);
              final foreground = style.colorScheme.onPrimary;
              final a = foreground.computeLuminance(),
                  b = expected.computeLuminance();
              expect(
                (a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05),
                greaterThanOrEqualTo(4.5),
              );
              expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
              expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
            }
          }
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'shared pending writes retain saved state, reject duplicates and recover from failure',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('library-state-');
      addTearDown(() => root.deleteSync(recursive: true));
      final registry = await fixture();
      Completer<void>? gate;
      var writes = 0;
      var fail = false;
      final store = LocalFavoriteStore(
        root,
        writeFile: (file, raw) async {
          writes++;
          await gate?.future;
          if (fail) throw const FileSystemException('disk full');
          await file.writeAsString(raw);
        },
      );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'saved',
        'title': '作品',
        'assets': [],
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  WorkLibraryActions(registry, work),
                  WorkLibraryActions(registry, work),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> drain() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
      }

      Future<void> finishWrite() async {
        final activity = ProviderScope.containerOf(
          tester.element(find.byType(WorkLibraryActions).first),
        ).read(libraryActivityProvider(registry));
        for (
          var i = 0;
          i < 20 && activity.busy(libraryWorkKey(work.ref));
          i++
        ) {
          await drain();
        }
        expect(activity.busy(libraryWorkKey(work.ref)), isFalse);
        await tester.pumpAndSettle();
      }

      List<bool> states() => tester
          .widgetList<HostActionTheme>(find.byType(HostActionTheme))
          .where((w) => w.mark)
          .map((w) => w.selected)
          .toList();
      gate = Completer<void>();
      await tester.tap(find.byTooltip('标星').first);
      await drain();
      expect(store.find(work.ref), isNull);
      expect(states(), [false, false, false, false]);
      expect(find.byType(HostActionProgress), findsNWidgets(2));
      expect(
        tester
            .widget<IconButton>(
              find
                  .byWidgetPredicate(
                    (widget) => widget is IconButton && widget.tooltip == '标星',
                  )
                  .last,
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('标星').last);
      await drain();
      expect(writes, 1);
      gate.complete();
      gate = null;
      await finishWrite();
      expect(states(), [true, true, true, true]);
      expect(store.find(work.ref)?.starred, isTrue);
      fail = true;
      await tester.tap(find.byTooltip('取消星标').first);
      await finishWrite();
      expect(states(), [true, true, true, true]);
      expect(store.find(work.ref)?.starred, isTrue);
      expect(find.byType(WowToast), findsOneWidget);
      fail = false;
      await tester.tap(find.byTooltip('取消星标').first);
      await finishWrite();
      expect(states(), [true, false, true, false]);
      expect(store.find(work.ref), isNotNull);
      await tester.runAsync(() => store.remove(work.ref));
      await tester.pumpAndSettle();
      expect(states(), [false, false, false, false]);
      await tester.runAsync(
        () =>
            store.add(work, registry.store.find('sample.one'), starred: false),
      );
      await tester.runAsync(() => store.createCategory('分类测试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('已入库').first);
      await tester.pumpAndSettle();
      gate = Completer<void>();
      final beforeCategory = writes;
      await tester.tap(find.text('分类测试'));
      await drain();
      final checkbox = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(checkbox.value, isFalse);
      expect(checkbox.onChanged, isNull);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull,
      );
      expect(find.byType(HostActionProgress), findsOneWidget);
      await tester.tap(find.text('分类测试'));
      await drain();
      expect(writes, beforeCategory + 1);
      gate.complete();
      gate = null;
      await finishWrite();
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      expect(registry.calls, isEmpty);
    },
  );

  testWidgets(
    'card and image menus reflect committed state; downloads stay ordinary',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('library-menus-');
      addTearDown(() => root.deleteSync(recursive: true));
      final registry = await fixture();
      final store = LocalFavoriteStore(root);
      final creators = CreatorLibraryStore(root);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'saved',
        'title': '作品',
        'creator': {'id': 'author', 'name': '同名作者'},
        'assets': [
          {'id': 'one'},
        ],
      });
      await tester.runAsync(
        () => store.add(work, registry.store.find('sample.one')),
      );
      await tester.runAsync(
        () => creators.addAccount(
          '宿主作者',
          CreatorAccount.fromJson({
            'id': 'account',
            'instanceId': 'sample.one',
            'creatorId': 'author',
            'url': '',
            'pluginId': 'sample',
            'name': '同名作者',
            'status': 'ready',
          }),
        ),
      );
      await registry.gallery.setDisplay('sample.one', 'layout', 'list');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            creatorLibraryProvider.overrideWith((ref) async => creators),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: WorkSelectionHost(
                registry: registry,
                scopeKey: 'library-actions-test',
                child: Column(
                  children: [
                    SourceWorkCard(
                      registry,
                      work,
                      imageOverride: const SizedBox(),
                    ),
                    Consumer(
                      builder: (context, ref, _) => TextButton(
                        onPressed: () => showGallerySaveMenu(
                          context,
                          ref,
                          registry,
                          work,
                          0,
                        ),
                        child: const Text('预览菜单'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(SourceWorkCard));
      await tester.pumpAndSettle();
      expect(find.byTooltip('已入库 · 查看作者'), findsOneWidget);
      expect(find.byTooltip('取消星标'), findsOneWidget);
      expect(
        tester
            .widgetList<HostActionTheme>(find.byType(HostActionTheme))
            .every((theme) => theme.mark),
        isTrue,
        reason:
            'Library actions keep their white stripe in compact preview menus',
      );
      expect(
        tester
            .widgetList<HostActionIcon>(find.byType(HostActionIcon))
            .where((icon) => icon.icon == Icons.star)
            .single
            .selected,
        isTrue,
      );
      expect(
        find.descendant(
          of: find.byTooltip('下载作品'),
          matching: find.byType(HostActionIcon),
        ),
        findsNothing,
      );
      await tester.runAsync(() => store.setStar(work.ref, false));
      await tester.pumpAndSettle();
      expect(find.byTooltip('标星'), findsOneWidget);
      final activity = ProviderScope.containerOf(
        tester.element(find.byType(SourceWorkCard)),
      ).read(libraryActivityProvider(registry));
      final pendingMenu = Completer<void>();
      final pending = activity.run(
        libraryWorkKey(work.ref),
        'star',
        () => pendingMenu.future,
      );
      await tester.pump();
      final starTile = find
          .ancestor(of: find.byTooltip('标星'), matching: find.byType(IconButton))
          .first;
      expect(tester.widget<IconButton>(starTile).onPressed, isNull);
      expect(find.byType(HostActionProgress), findsOneWidget);
      pendingMenu.complete();
      await pending;
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(starTile).onPressed, isNotNull);
      await tester.runAsync(() => store.setStar(work.ref, true));
      await tester.pumpAndSettle();
      expect(find.byTooltip('取消星标'), findsOneWidget);
      Navigator.of(tester.element(find.byTooltip('取消星标'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('预览菜单'));
      await tester.pumpAndSettle();
      expect(find.text('已入库 · 管理分类'), findsOneWidget);
      expect(find.text('取消星标'), findsOneWidget);
      expect(
        find.descendant(
          of: find
              .ancestor(of: find.text('保存当前页'), matching: find.byType(ListTile))
              .first,
          matching: find.byType(HostActionIcon),
        ),
        findsNothing,
      );
      await tester.runAsync(() => store.setStar(work.ref, false));
      await tester.pumpAndSettle();
      expect(find.text('标星'), findsOneWidget);
      expect(
        tester
            .widgetList<HostActionIcon>(find.byType(HostActionIcon))
            .where((icon) => icon.icon == Icons.star_outline)
            .single
            .selected,
        isFalse,
      );
    },
  );

  testWidgets(
    'author state uses full reference and saved button enters host author',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('author-state-');
      addTearDown(() => root.deleteSync(recursive: true));
      final registry = await fixture();
      final creators = CreatorLibraryStore(root);
      final id = await tester.runAsync(
        () => creators.addAccount(
          '宿主作者',
          CreatorAccount.fromJson({
            'id': 'account',
            'instanceId': 'sample.one',
            'creatorId': 'author',
            'url': '',
            'pluginId': 'sample',
            'name': '同名作者',
            'status': 'ready',
          }),
        ),
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => Scaffold(
              body: Column(
                children: [
                  AuthorLibraryButton(
                    registry,
                    CreatorRef('sample.one', 'author'),
                    const {'name': '同名作者'},
                  ),
                  AuthorLibraryButton(
                    registry,
                    CreatorRef('sample.two', 'author'),
                    const {'name': '同名作者'},
                  ),
                ],
              ),
            ),
          ),
          GoRoute(
            path: '/creator-library/:id',
            builder: (_, state) =>
                Scaffold(body: Text(state.pathParameters['id']!)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            creatorLibraryProvider.overrideWith((ref) async => creators),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已入库'), findsOneWidget);
      expect(find.text('作者入库'), findsOneWidget);
      final states = tester
          .widgetList<HostActionTheme>(find.byType(HostActionTheme))
          .map((w) => w.selected);
      expect(states, [true, false]);
      await tester.tap(find.text('已入库'));
      await tester.pumpAndSettle();
      expect(find.text(id!), findsOneWidget);
      expect(registry.calls, isEmpty);
    },
  );

  testWidgets(
    'new author releases write state before the opened page is closed',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('author-navigation-');
      addTearDown(() => root.deleteSync(recursive: true));
      final creators = CreatorLibraryStore(root);
      final registry = CreatorRegistry((await fixture()).store, creators);
      const creatorRef = CreatorRef('sample.one', 'new-author');
      const profile = {'id': 'new-author', 'name': '新作者'};
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => Scaffold(
              body: AuthorLibraryButton(registry, creatorRef, profile),
            ),
          ),
          GoRoute(
            path: '/creator-library/:id',
            builder: (_, __) => Scaffold(
              body: AuthorLibraryButton(registry, creatorRef, profile),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            creatorLibraryProvider.overrideWith((ref) async => creators),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final activity = ProviderScope.containerOf(
        tester.element(find.byType(AuthorLibraryButton)),
      ).read(libraryActivityProvider(registry));
      await tester.tap(find.text('作者入库'));
      for (
        var i = 0;
        i < 20 && activity.busy(libraryCreatorKey(creatorRef));
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(router.state.uri.path, startsWith('/creator-library/'));
      expect(creators.forRef(creatorRef), isNotNull);
      expect(activity.busy(libraryCreatorKey(creatorRef)), isFalse);
      expect(find.byType(HostActionProgress), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
        isNotNull,
      );
    },
  );

  test('busy scopes isolate work, creator and source identities', () async {
    final activity = LibraryActivity();
    addTearDown(activity.dispose);
    final gate = Completer<void>();
    final key = libraryWorkKey(WorkRef('one', '42'));
    final pending = activity.run(key, 'import', () => gate.future);
    expect(activity.busy(key), isTrue);
    expect(activity.busy(libraryWorkKey(WorkRef('two', '42'))), isFalse);
    expect(activity.busy(libraryCreatorKey(CreatorRef('one', '42'))), isFalse);
    var duplicate = false;
    await activity.run(key, 'star', () async {
      duplicate = true;
    });
    expect(duplicate, isFalse);
    gate.complete();
    await pending;
    expect(activity.busy(key), isFalse);
  });
}
