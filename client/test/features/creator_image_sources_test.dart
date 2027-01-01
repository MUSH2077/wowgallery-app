import 'dart:io';
import 'dart:async';
import 'package:dio/dio.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/features/source_host/gallery_creator_header.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/source_capability_policy.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import '../support/wait_for_observable.dart';
import '../support/widget_library_database.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class ImageRegistry extends FixtureRegistry {
  ImageRegistry(super.store);
  final requestedMedia = <AssetRef>[];
  final mediaUrls = <String>[];
  Completer<Map<String, dynamic>>? delayed;
  File? mediaFile;
  Completer<File>? pendingAvatar;
  final profileTokens = <PluginCancellation?>[];
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    if (operation == 'describe') {
      return {
        'operations': ['creator'],
        'creatorIntegration': {'streams': []},
      };
    }
    if (operation == 'creator') {
      profileTokens.add(cancellation);
      if (parameters['id'] == 'beta' && delayed != null) {
        final pending = delayed!;
        delayed = null;
        return pending.future;
      }
      return profile('${parameters['id']}');
    }
    return {'items': [], 'cursor': null};
  }

  Map<String, dynamic> profile(String id) => {
    'id': id,
    'name': 'remote $id',
    'avatarUrl': 'https://example.test/$id-avatar.png',
    'backgroundUrl': 'https://example.test/$id-header.png',
    'mediaActions': {
      'avatar': {'assetId': 'avatar', 'workId': id},
      'background': {'assetId': 'background', 'workId': id},
    },
  };
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    requestedMedia.add(ref);
    mediaUrls.add('${hint?['locator']}');
    if (ref.id == 'avatar' && pendingAvatar != null) {
      final pending = pendingAvatar!;
      pendingAvatar = null;
      return pending.future;
    }
    if (mediaFile != null) return Future.value(mediaFile);
    return Future.error(const FileSystemException('test media unavailable'));
  }
}

Future<
  ({
    CreatorLibraryStore library,
    LibraryCreator creator,
    ImageRegistry registry,
    GoRouter router,
    WidgetLibraryDatabase? sqlite,
  })
>
openLinkedCreator(
  WidgetTester tester, {
  bool useSqlite = false,
  bool useSiteProfile = false,
  int accounts = 2,
  Completer<Map<String, dynamic>>? delayed,
  ThemeData? theme,
  double scale = 1,
  File? mediaFile,
  Future<void> Function(File, String)? writeFile,
  String? accountUrl,
}) async {
  final directory = Directory.systemTemp.createTempSync('linked-images-');
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await directory.delete(recursive: true);
    });
  });
  final registry = ImageRegistry((await fixture()).store)
    ..delayed = delayed
    ..mediaFile = mediaFile;
  final sqlite = useSqlite ? WidgetLibraryDatabase(directory) : null;
  await sqlite?.open(tester, registry.store);
  final library = CreatorLibraryStore(
    directory,
    writeFile: writeFile,
    database: sqlite?.database,
  );
  final creator = (await tester.runAsync(() async {
    final creator = await library.add('Local creator');
    for (var i = 0; i < accounts; i++) {
      await library.bind(
        creator.id,
        CreatorAccount.fromJson({
          'id': i == 0 ? 'one' : 'two',
          'instanceId': i == 0 ? 'sample.one' : 'sample.two',
          'creatorId': i == 0 ? 'alpha' : 'beta',
          'name': i == 0 ? 'Alpha account' : 'Beta account',
          if (accountUrl != null && i == 0) 'url': accountUrl,
        }),
      );
    }
    return library.find(creator.id)!;
  }))!;
  final router = GoRouter(
    initialLocation: '/creator-library/${creator.id}',
    routes: [
      GoRoute(
        path: '/creator-library/:id',
        builder: (context, state) =>
            MixedCreatorScreen(state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/sources/:instance/creators/:id',
        builder: (context, state) => useSiteProfile
            ? SourceCreator(
                CreatorRef(
                  state.pathParameters['instance']!,
                  state.pathParameters['id']!,
                ),
              )
            : Scaffold(
                appBar: AppBar(title: const Text('Site creator')),
                body: Text(state.uri.toString()),
              ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sourceRegistryProvider.overrideWith((ref) async => registry),
        creatorLibraryProvider.overrideWith((ref) async => library),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (
    library: library,
    creator: creator,
    registry: registry,
    router: router,
    sqlite: sqlite,
  );
}

void main() {
  setUp(() => HostStrings.locale = const Locale('zh'));

  testWidgets(
    'delete icon only removes its link and undo restores it without navigation',
    (tester) async {
      final app = await openLinkedCreator(tester);
      await tester.runAsync(
        () => app.library.update(app.creator.id, {
          'checkedAt': DateTime.now().toIso8601String(),
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('站点'));
      await tester.pumpAndSettle();
      final remove = find.byTooltip('删除关联：Alpha account');
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      expect(tester.getSize(remove).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(remove);
      for (
        var i = 0;
        i < 50 && app.library.find(app.creator.id)!.accounts.length > 1;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(app.library.find(app.creator.id)!.accounts.map((a) => a.id), [
        'two',
      ]);
      expect(app.router.state.uri.path, '/creator-library/${app.creator.id}');
      expect(find.text('撤销'), findsNothing);
      await tester.runAsync(() => app.library.undo());
      await tester.pump();
      expect(app.library.find(app.creator.id)!.accounts.map((a) => a.id), [
        'one',
        'two',
      ]);
      expect(find.text('移除关联'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'site URL launches the original page without opening the creator route',
    (tester) async {
      final launched = <Map<dynamic, dynamic>>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'launch') launched.add(call.arguments as Map);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      const url = 'https://example.test/users/alpha#';
      const normalizedUrl = 'https://example.test/users/alpha';
      final app = await openLinkedCreator(tester, accountUrl: url);
      await tester.runAsync(() async {
        await app.library.update(app.creator.id, {
          'checkedAt': DateTime.now().toIso8601String(),
        });
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text('站点'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(normalizedUrl));
      await tester.pumpAndSettle();
      await tester.tap(find.text(normalizedUrl));
      await tester.pumpAndSettle();
      expect(launched, hasLength(1));
      expect(launched.single['url'], normalizedUrl);
      expect(launched.single['useWebView'], isFalse);
      expect(app.router.state.uri.path, '/creator-library/${app.creator.id}');
    },
  );

  testWidgets(
    'site card rechecks a disabled source before navigating and remains editable',
    (tester) async {
      final app = await openLinkedCreator(tester);
      await tester.runAsync(
        () => app.library.update(app.creator.id, {
          'checkedAt': DateTime.now().toIso8601String(),
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('站点'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alpha account'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => app.registry.store.save(
          app.registry.store.find('sample.one').copyWith(enabled: false),
        ),
      );
      // Tap before the frame scheduled by the source change rebuilds the card.
      await tester.tap(find.text('Alpha account'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.path, '/creator-library/${app.creator.id}');
      await tester.longPress(find.text('Alpha account'));
      await tester.pumpAndSettle();
      expect(find.text('编辑站点绑定'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'site cards tap to browse and hold to edit without extra buttons',
    (tester) async {
      final app = await openLinkedCreator(tester);
      await tester.runAsync(
        () => app.library.update(app.creator.id, {
          'checkedAt': DateTime.now().toIso8601String(),
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('站点'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alpha account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alpha account'));
      await tester.pumpAndSettle();
      expect(find.text('/sources/sample.one/creators/alpha'), findsOneWidget);
      app.router.pop();
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Alpha account'));
      await tester.pumpAndSettle();
      expect(find.text('编辑站点绑定'), findsOneWidget);
      expect(app.router.state.uri.path, '/creator-library/${app.creator.id}');
      expect(app.library.find(app.creator.id)!.accounts, hasLength(2));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      for (final label in ['编辑绑定', '站点作者页', '原网页']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.byTooltip('作者菜单'), findsNothing);
    },
  );

  testWidgets('site orb stays scoped when changing accounts and capabilities', (
    tester,
  ) async {
    final app = await openLinkedCreator(tester, useSiteProfile: true);
    await tester.runAsync(() async {
      final other = await app.library.add('Someone else');
      await app.library.bind(
        other.id,
        CreatorAccount.fromJson({
          'id': 'unrelated',
          'instanceId': 'sample.two',
          'creatorId': 'gamma',
          'name': 'Other creator',
        }),
      );
    });
    final orb = find.byKey(const ValueKey('creator-site-orb'));
    await tester.tap(orb);
    await tester.pumpAndSettle();
    expect(find.text('Other creator'), findsNothing);
    await tester.tap(find.text('Alpha account'));
    await tester.pumpAndSettle();
    expect(app.router.state.uri.path, '/sources/sample.one/creators/alpha');
    final back = find.byKey(const ValueKey('detail-floating-back'));
    expect(tester.getRect(back).top, tester.getRect(orb).top);
    expect(
      tester.getRect(find.byType(GalleryCreatorHeader)).top,
      lessThan(tester.getRect(back).bottom),
    );
    await tester.tap(orb);
    await tester.pumpAndSettle();
    expect(find.text('Alpha account'), findsNothing);
    expect(find.text('Other creator'), findsNothing);
    await tester.tap(find.text('Beta account'));
    await tester.pumpAndSettle();
    expect(app.router.state.uri.path, '/sources/sample.two/creators/beta');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(app.router.state.uri.path, '/sources/sample.one/creators/alpha');
    await tester.runAsync(
      () => app.registry.capabilityPolicies.setPolicy(
        'sample.two',
        const SourceCapabilityPolicy(disabledDomains: {'creator_profile'}),
      ),
    );
    await tester.pumpAndSettle();
    expect(orb, findsNothing);
    expect(back.hitTestable(), findsOneWidget);
  });

  testWidgets('account and image source sheets show bound accounts only', (
    tester,
  ) async {
    final app = await openLinkedCreator(tester);
    await tester.runAsync(
      () => app.library.bind(
        app.creator.id,
        CreatorAccount.fromJson({
          'id': 'public',
          'name': 'Public website',
          'url': 'https://example.test/profile',
        }),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('creator-site-orb')));
    await tester.pumpAndSettle();
    expect(find.text('Alpha account'), findsOneWidget);
    expect(find.text('Beta account'), findsOneWidget);
    expect(find.text('Public website'), findsNothing);
    app.router.pop();
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头像')));
    await tester.pumpAndSettle();
    expect(find.text('Public website'), findsNothing);
    expect(app.library.find(app.creator.id)!.accounts, hasLength(3));
  });

  testWidgets('creator tabs collapse between the fixed round controls', (
    tester,
  ) async {
    await openLinkedCreator(tester, accounts: 1);
    Rect tabBounds() {
      final tabs = find.descendant(
        of: find.byType(TabBar),
        matching: find.byType(Tab),
      );
      return tester
          .getRect(tabs.first)
          .expandToInclude(tester.getRect(tabs.last));
    }

    expect(tabBounds().center.dx, closeTo(400, 1));
    final switcher = find.byKey(const ValueKey('creator-site-orb'));
    final source = find.byTooltip('切换来源');
    final initial = tester.getRect(switcher);
    expect(initial.size, const Size.square(48));
    expect(initial.right, 788);
    expect(
      tester.getTopLeft(find.byType(GalleryCreatorHeader)).dy,
      lessThan(initial.bottom),
    );
    expect(tester.getSize(switcher).height, greaterThanOrEqualTo(48));
    expect(tester.getRect(source).overlaps(tester.getRect(switcher)), isFalse);
    await tester.drag(find.byType(NestedScrollView), const Offset(0, -520));
    await tester.pumpAndSettle();
    expect(tabBounds().center.dx, closeTo(400, 1));
    expect(tester.getRect(switcher), initial);
    expect(tabBounds().overlaps(initial), isFalse);
    expect(tabBounds().top, lessThan(initial.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('same URL in a new image context rejects the old media result', (
    tester,
  ) async {
    final registry = ImageRegistry((await fixture()).store);
    final pending = Completer<File>();
    registry.pendingAvatar = pending;
    final currentResults = <Object?>[];
    Widget page(String requestContext, ValueChanged<Object?> onResult) =>
        MaterialApp(
          home: Scaffold(
            body: GalleryCreatorHeader(
              registry,
              CreatorRef('sample.one', 'alpha'),
              const {},
              avatarImage: GalleryCreatorImage(
                CreatorRef('sample.one', 'alpha'),
                const {'avatarUrl': 'https://example.test/same.png'},
                requestContext: requestContext,
              ),
              onAvatarLongPress: () {},
              onAvatarImageResult: onResult,
            ),
          ),
        );
    await tester.pumpWidget(page('old-session', (_) {}));
    await tester.pump();
    await tester.pumpWidget(page('new-session', currentResults.add));
    await tester.pump();
    pending.completeError(const FileSystemException('obsolete request'));
    await tester.pumpAndSettle();
    expect(currentResults, hasLength(1));
    final failure = currentResults.single as SourceImageFailure;
    expect(
      (failure.cause as FileSystemException).message,
      'test media unavailable',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a media URL without a viewing action only offers source selection',
    (tester) async {
      final registry = ImageRegistry((await fixture()).store);
      var selections = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryCreatorHeader(
              registry,
              CreatorRef('sample.one', 'alpha'),
              const {'avatarUrl': 'https://example.test/avatar.png'},
              onAvatarLongPress: () => selections++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<Tooltip>(find.byType(Tooltip))
            .any((tooltip) => tooltip.message?.contains('查看和保存') == true),
        isFalse,
      );
      await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头像')));
      await tester.pumpAndSettle();
      expect(selections, 1);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^作者头像')));
      await tester.pumpAndSettle();
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final useSqlite in [false, true]) {
    testWidgets('header selection keeps the avatar source and primary account'
        "${useSqlite ? ' after SQLite reopen' : ''}", (tester) async {
      final setup = await openLinkedCreator(tester, useSqlite: useSqlite);
      await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头图')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta account'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => waitForObservable(
          tester,
          () => setup.library.find(setup.creator.id)?.headerAccountId == 'two',
          reason:
              'The creator header source was not saved for the second account',
        ),
      );
      await tester.pumpAndSettle();
      void checkSelection(CreatorLibraryStore library) {
        final creator = library.find(setup.creator.id)!;
        expect(creator.headerAccountId, 'two');
        expect(creator.avatarAccountId, isNull);
        expect(creator.primaryAccount, 'one');
      }

      checkSelection(setup.library);
      final images = tester.widgetList<SourceImage>(find.byType(SourceImage));
      expect(
        images
            .singleWhere((image) => image.ref.id == 'background')
            .ref
            .work
            .instanceId,
        'sample.two',
      );
      expect(
        images
            .singleWhere((image) => image.ref.id == 'avatar')
            .ref
            .work
            .instanceId,
        'sample.one',
      );
      if (setup.sqlite case final sqlite?) {
        await tester.pumpWidget(const SizedBox());
        setup.library.dispose();
        await tester.runAsync(() async {
          await sqlite.reopen();
          final restored = CreatorLibraryStore(
            sqlite.directory,
            database: sqlite.database,
          );
          try {
            await restored.load();
            checkSelection(restored);
          } finally {
            restored.dispose();
          }
        });
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('the last image choice wins while an earlier save is blocked', (
    tester,
  ) async {
    var block = false;
    final blocked = Completer<void>(), release = Completer<void>();
    final setup = await openLinkedCreator(
      tester,
      writeFile: (file, raw) async {
        if (block) {
          block = false;
          blocked.complete();
          await release.future;
        }
        await file.writeAsString(raw, flush: true);
      },
    );
    final changes = <String?>[];
    setup.library.addListener(
      () => changes.add(setup.library.find(setup.creator.id)?.avatarAccountId),
    );
    block = true;
    await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头像')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta account'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 30 && !blocked.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(blocked.isCompleted, isTrue);
    await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头像')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    release.complete();
    for (
      var i = 0;
      i < 60 && !(changes.contains('two') && changes.last == null);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pumpAndSettle();
    }
    expect(changes, ['two', null]);
    expect(setup.library.find(setup.creator.id)!.avatarAccountId, isNull);
    expect(tester.takeException(), isNull);
  });

  for (final decode in [false, true]) {
    testWidgets(
      'avatar ${decode ? 'decode' : 'read'} failure shows its reason in the image and picker',
      (tester) async {
        File? file;
        if (decode) {
          final directory = Directory.systemTemp.createTempSync('bad-avatar-');
          addTearDown(() => directory.deleteSync(recursive: true));
          file = File('${directory.path}/invalid.png');
          await tester.runAsync(() => file!.writeAsBytes([1, 2, 3, 4]));
        }
        await openLinkedCreator(tester, mediaFile: file);
        for (var i = 0; i < 30 && find.text('失败').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text('失败'), findsOneWidget);
        final image = find.bySemanticsLabel(RegExp(r'^作者头像'));
        expect(image, findsOneWidget);
        await tester.longPress(image);
        await tester.pumpAndSettle();
        final tile = tester.widget<ListTile>(
          find.ancestor(
            of: find.text('Alpha account'),
            matching: find.byType(ListTile),
          ),
        );
        expect((tile.subtitle as Text).data, isNot(contains('图片可用')));
        expect(
          (tile.subtitle as Text).data,
          contains(decode ? '图片解码失败' : '图片读取失败'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'single account opens its creator route and returning retains the profile tab',
    (tester) async {
      final setup = await openLinkedCreator(tester, accounts: 1);
      await tester.tap(find.text('资料'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('creator-site-orb')));
      await tester.pumpAndSettle();
      final account = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Alpha account'),
      );
      expect(account, findsOneWidget);
      await tester.tap(account);
      await tester.pumpAndSettle();
      expect(setup.router.state.uri.path, '/sources/sample.one/creators/alpha');
      setup.router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('creator-site-orb')), findsOneWidget);
      expect(find.text('本地修改记录'), findsOneWidget);
      expect(find.text('Creator site accounts'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'avatar selection is independent and viewing uses the selected source',
    (tester) async {
      final setup = await openLinkedCreator(tester);
      final height = tester.getSize(find.byType(GalleryCreatorHeader)).height;
      await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头像')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta account'));
      await tester.pumpAndSettle();
      // File operations complete outside fake time, then resume in widget-test microtasks.
      for (
        var i = 0;
        i < 30 &&
            setup.library.find(setup.creator.id)!.avatarAccountId != 'two';
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
      final selected = setup.library.find(setup.creator.id)!;
      expect(selected.avatarAccountId, 'two');
      expect(selected.headerAccountId, isNull);
      expect(selected.primaryAccount, 'one');
      final images = tester.widgetList<SourceImage>(find.byType(SourceImage));
      expect(
        images
            .singleWhere((image) => image.ref.id == 'avatar')
            .ref
            .work
            .instanceId,
        'sample.two',
      );
      expect(
        images
            .singleWhere((image) => image.ref.id == 'background')
            .ref
            .work
            .instanceId,
        'sample.one',
      );
      expect(tester.getSize(find.byType(GalleryCreatorHeader)).height, height);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^作者头像')));
      await tester.pumpAndSettle();
      final viewer = tester.widget<SourceMediaViewer>(
        find.byType(SourceMediaViewer),
      );
      expect(viewer.work.instanceId, 'sample.two');
      expect(viewer.work.id, 'beta');
      expect(viewer.work.assets.single['id'], 'avatar');
      expect(viewer.applyBookmark, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an open panel removes a stopped source without losing its image preference',
    (tester) async {
      final setup = await openLinkedCreator(tester);
      await tester.runAsync(
        () => setup.library.setImageAccount(
          setup.creator.id,
          CreatorImageKind.avatar,
          'two',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('creator-site-orb')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => setup.registry.store.save(
          setup.registry.store.find('sample.two').copyWith(enabled: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Beta account'), findsNothing);
      expect(find.text('Alpha account'), findsOneWidget);
      expect(setup.library.find(setup.creator.id)!.avatarAccountId, 'two');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late cancelled profiles cannot replace the current image', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    final setup = await openLinkedCreator(tester, delayed: pending);
    await tester.runAsync(() => setup.registry.invalidateAccount('sample.two'));
    await tester.pump();
    pending.complete({
      ...setup.registry.profile('beta'),
      'avatarUrl': 'https://example.test/obsolete.png',
    });
    await tester.pumpAndSettle();
    expect(
      setup.registry.profileTokens.any((token) => token?.isCancelled == true),
      isTrue,
    );
    expect(
      setup.registry.mediaUrls,
      isNot(contains('https://example.test/obsolete.png')),
    );
    final avatar = tester
        .widgetList<SourceImage>(find.byType(SourceImage))
        .singleWhere((image) => image.ref.id == 'avatar');
    expect(avatar.ref.work.instanceId, 'sample.one');
    expect(tester.takeException(), isNull);
  });

  for (final english in [false, true]) {
    testWidgets(
      'creator controls fit narrow large text in ${english ? 'English dark' : 'Chinese light'}',
      (tester) async {
        HostStrings.locale = Locale(english ? 'en' : 'zh');
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final app = await openLinkedCreator(
          tester,
          theme: english ? buildDarkTheme() : buildLightTheme(),
          scale: 2,
          accountUrl:
              'https://example.test/users/a-long-public-creator-account-name#',
        );
        await tester.runAsync(
          () => app.library.update(app.creator.id, {
            'checkedAt': DateTime.now().toIso8601String(),
          }),
        );
        final switcher = find.byKey(const ValueKey('creator-site-orb'));
        expect(tester.getSize(switcher), const Size.square(48));
        expect(tester.getSize(switcher).height, greaterThanOrEqualTo(48));
        await tester.drag(
          find.byType(NestedScrollView),
          const Offset(0, -1000),
        );
        await tester.pumpAndSettle();
        final tabs = find.byType(TabBar);
        final works = find.descendant(
          of: tabs,
          matching: find.text(english ? 'Work' : '作品'),
        );
        expect(works.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(works).overlaps(tester.getRect(switcher)),
          isFalse,
        );
        final profile = find.descendant(
          of: tabs,
          matching: find.text(english ? 'Profile' : '资料'),
        );
        await tester.ensureVisible(profile);
        await tester.pumpAndSettle();
        await tester.tap(profile);
        await tester.pumpAndSettle();
        expect(DefaultTabController.of(tester.element(tabs)).index, 2);
        await tester.tap(find.byKey(const ValueKey('creator-site-orb')));
        await tester.pumpAndSettle();
        expect(
          find.text(english ? 'Creator site accounts' : '作者站点账号'),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        final sites = find.descendant(
          of: tabs,
          matching: find.text(english ? 'Site' : '站点'),
        );
        await tester.ensureVisible(sites);
        await tester.pumpAndSettle();
        await tester.tap(sites);
        await tester.pumpAndSettle();
        final link = find.text(
          'https://example.test/users/a-long-public-creator-account-name',
        );
        await tester.ensureVisible(link);
        await tester.pumpAndSettle();
        expect(tester.getSize(link).width, lessThan(320));
        final delete = find.byTooltip(
          english ? 'Delete link for Alpha account' : '删除关联：Alpha account',
        );
        await tester.ensureVisible(delete);
        await tester.pumpAndSettle();
        expect(tester.getSize(delete).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(delete).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unmapped creator has no empty switcher', (tester) async {
    final directory = Directory.systemTemp.createTempSync('creator-switcher-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final library = CreatorLibraryStore(directory);
    final creator = (await tester.runAsync(
      () => library.add('Local creator'),
    ))!;
    final registry = await fixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
          creatorLibraryProvider.overrideWith((ref) async => library),
        ],
        child: MaterialApp(home: MixedCreatorScreen(creator.id)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('creator-site-orb')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing creator images keep selectable placeholders', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'creator-placeholder-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final library = CreatorLibraryStore(directory);
    final creator = (await tester.runAsync(() => library.add('No images')))!;
    final registry = await fixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
          creatorLibraryProvider.overrideWith((ref) async => library),
        ],
        child: MaterialApp(home: MixedCreatorScreen(creator.id)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(GalleryCreatorHeader), findsOneWidget);
    final height = tester.getSize(find.byType(GalleryCreatorHeader)).height;
    await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头像')));
    await tester.pumpAndSettle();
    expect(find.text('选择头像来源'), findsOneWidget);
    await tester.tap(find.text('恢复默认'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(GalleryCreatorHeader)).height, height);
    await tester.longPress(find.bySemanticsLabel(RegExp(r'^作者头图')));
    await tester.pumpAndSettle();
    expect(find.text('选择头图来源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
