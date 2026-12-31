import 'dart:async';
import 'package:wowgallery/features/source_host/gallery_creator_pages.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/shared/widgets/wow_hierarchy_rails.dart';
import 'gallery_detail_interactions_test.dart' show DetailRegistry;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;

class CreatorRegistry extends DetailRegistry {
  CreatorRegistry(super.store, super.file);
  final reads = <Map<String, dynamic>>[];
  final pending = <String, Completer<Map<String, dynamic>>>{};
  bool failBookmarks = false;
  bool failIllust = false;
  bool minimal = false;
  bool textOnly = false;
  bool unplacedRelations = false;
  List<Map<String, dynamic>> accounts = [];
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'creator') {
      return {
        ...await super.call(id, op, args, cancellation: cancellation),
        'profileUrl': 'https://example.com/users/author',
        'totalFollowing': 9,
        'accounts': accounts,
        if (textOnly) ...{'avatarUrl': null, 'backgroundUrl': null},
        'profileFields': [
          {'label': '作者 ID', 'value': 'author'},
        ],
        if (!minimal)
          'pages': [
            {
              'operation': 'creatorWorks',
              'label': '作品',
              'variants': [
                {
                  'label': '插画',
                  'parameters': {'type': 'illust'},
                },
                {
                  'label': '漫画',
                  'parameters': {'type': 'manga'},
                },
              ],
            },
            {
              'operation': 'creatorBookmarks',
              'label': '收藏',
              'parameters': {'restrict': 'public'},
            },
            {
              'operation': 'followingCreators',
              'label': '关注用户',
              'placement': 'profile',
            },
            if (unplacedRelations) ...[
              {'operation': 'creatorFollowing', 'label': 'TA的关注'},
              {'operation': 'creatorFans', 'label': 'TA的粉丝'},
            ],
            {'operation': 'unsupported', 'label': '不支持的栏目'},
          ],
      };
    }
    if (op == 'creatorWorks' || op == 'creatorBookmarks') {
      reads.add({'op': op, ...args});
      if (op == 'creatorBookmarks' && failBookmarks) {
        throw const PluginExecutionException('收藏读取失败');
      }
      final kind = op == 'creatorBookmarks'
          ? 'bookmark'
          : '${args['type'] ?? 'illust'}';
      if (kind == 'illust' && failIllust) {
        throw const PluginExecutionException('插画读取失败');
      }
      if (pending.containsKey(kind)) return pending[kind]!.future;
      final batch = kind == 'manga' ? 60 : 20;
      final start = args['cursor'] == null ? 0 : batch;
      return {
        'items': [
          for (var i = start; i < start + batch; i++)
            {'id': '$kind-$i', 'title': '$kind-$i', 'assets': []},
        ],
        if (start == 0) 'cursor': {'page': 2},
      };
    }
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe' && !minimal) {
      result['operations'] = [
        ...result['operations'],
        'creatorBookmarks',
        'followingCreators',
        if (unplacedRelations) ...['creatorFollowing', 'creatorFans'],
      ];
      result['browseSpecs'] = [
        {
          'operation': 'creatorWorks',
          'filters': [
            {
              'key': 'type',
              'default': 'illust',
              'options': [
                {'value': 'illust', 'label': '插画'},
                {'value': 'manga', 'label': '漫画'},
              ],
            },
          ],
        },
      ];
    }
    return result;
  }
}

void main() {
  testWidgets(
    'profile-only creators have one scrolling header and no tab strip',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GalleryCreatorPages(
              CreatorRef('sample.one', 'artist'),
              pages: [],
              header: Text('Name'),
              profile: Text('Bio'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Bio'), findsOneWidget);
    },
  );
  late CreatorRegistry registry;
  setUp(() async {
    registry = CreatorRegistry((await fixture()).store, File('unused-preview'));
  });
  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    await tester.pumpWidget(
      app(
        registry,
        const SourceCreator(CreatorRef('sample.one', 'author')),
        scale: scale,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('text only creator keeps actions below the floating controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    registry
      ..textOnly = true
      ..accounts = [
        {
          'instanceId': 'sample.two',
          'sourceId': 'sample',
          'id': 'second',
          'name': 'Mapped',
        },
        {
          'instanceId': 'sample.two',
          'sourceId': 'sample',
          'id': 'second',
          'name': 'Duplicate',
        },
        {
          'instanceId': 'sample.two',
          'sourceId': 'other',
          'id': 'third',
          'name': 'Mismatch',
        },
      ];
    await open(tester, scale: 2);
    final orb = find.byKey(const ValueKey('creator-site-orb'));
    expect(
      tester.getRect(orb).overlaps(tester.getRect(find.text('作者').first)),
      isFalse,
    );
    await tester.tap(orb);
    await tester.pumpAndSettle();
    expect(find.text('Mapped'), findsOneWidget);
    expect(find.text('Duplicate'), findsNothing);
    expect(find.text('Mismatch'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creator tabs retain cover and place deposit beside follow', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byKey(const ValueKey('creator-site-orb')), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.bySemanticsLabel('作者头图'), findsOneWidget);
    expect(find.byTooltip('切换来源'), findsOneWidget);
    expect(find.text('不支持的栏目'), findsNothing);
    final follow = tester.getRect(find.widgetWithText(FilledButton, '关注'));
    final deposit = tester.getRect(find.widgetWithText(FilledButton, '作者入库'));
    expect(deposit.right, lessThan(follow.left));
    expect(deposit.top, closeTo(follow.top, 1));
    expect(find.byKey(const ValueKey('creator-header-bio')), findsOneWidget);
    expect(find.text('作者 ID'), findsNothing);
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    expect(find.text('作者资料'), findsWidgets);
    expect(find.text('作者 ID'), findsOneWidget);
    expect(find.text('关注用户'), findsOneWidget);
    expect(find.text('加入作者库 / 混合作者页'), findsNothing);
    expect(registry.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile omits only the current source account shortcut', (
    tester,
  ) async {
    registry.accounts = [
      {
        'sourceId': 'sample',
        'id': 'author',
        'lookupKey': 'alias',
        'name': '重复账号',
      },
      {'sourceId': 'sample', 'id': 'another', 'name': '同站其他账号'},
      {'sourceId': 'other', 'id': 'author', 'name': '异站同ID账号'},
      {
        'instanceId': 'sample.two',
        'sourceId': 'sample',
        'id': 'author',
        'name': '另一实例账号',
      },
    ];
    await open(tester);
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    final orb = find.byKey(const ValueKey('creator-site-orb'));
    expect(tester.getSize(orb), const Size.square(48));
    await tester.tap(orb);
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    Finder choice(String text) =>
        find.descendant(of: sheet, matching: find.text(text));
    expect(choice('同站其他账号'), findsOneWidget);
    expect(choice('另一实例账号'), findsOneWidget);
    expect(choice('重复账号'), findsNothing);
    expect(choice('异站同ID账号'), findsNothing);
    Navigator.pop(tester.element(sheet));
    await tester.pumpAndSettle();
    expect(find.text('重复账号'), findsNothing);
    expect(find.text('同站其他账号'), findsOneWidget);
    expect(find.text('异站同ID账号'), findsOneWidget);
    expect(find.text('另一实例账号'), findsOneWidget);
    expect(find.text('作者资料'), findsWidgets);
  });

  testWidgets(
    'tabs swipe with separate public bookmark requests and cached works',
    (tester) async {
      await open(tester);
      final workReads = registry.reads
          .where((r) => r['op'] == 'creatorWorks')
          .length;
      await tester.tap(find.text('收藏').first);
      await tester.pumpAndSettle();
      expect(registry.reads.last, containsPair('op', 'creatorBookmarks'));
      expect(registry.reads.last, containsPair('id', 'author'));
      expect(registry.reads.last, containsPair('restrict', 'public'));
      expect(find.text('bookmark-0'), findsOneWidget);
      await tester.drag(find.byType(TabBarView), const Offset(650, 0));
      await tester.pumpAndSettle();
      expect(find.text('illust-0'), findsOneWidget);
      expect(
        registry.reads.where((r) => r['op'] == 'creatorWorks').length,
        workReads,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'work types cancel late responses and preserve creator page parameters',
    (tester) async {
      registry.pending['illust'] = Completer<Map<String, dynamic>>();
      await tester.pumpWidget(
        app(registry, const SourceCreator(CreatorRef('sample.one', 'author'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(find.text('漫画'));
      await tester.pumpAndSettle();
      expect(registry.reads.last, containsPair('type', 'manga'));
      expect(registry.reads.last, containsPair('id', 'author'));
      registry.pending['illust']!.complete({
        'items': [
          {'id': 'late', 'title': '迟到的插画'},
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('迟到的插画'), findsNothing);
      expect(find.text('manga-0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a failed tab keeps creator navigation reachable and supports retry',
    (tester) async {
      registry.failBookmarks = true;
      await open(tester);
      await tester.tap(find.text('收藏').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('收藏读取失败'), findsOneWidget);
      expect(find.bySemanticsLabel('作者头图'), findsOneWidget);
      expect(find.byTooltip('切换来源'), findsOneWidget);
      registry.failBookmarks = false;
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('bookmark-0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'nested work list paginates and restores its offset after tab switch',
    (tester) async {
      await open(tester);
      final list = find.byType(CustomScrollView).first;
      await tester.drag(list, const Offset(0, -3000));
      await tester.pumpAndSettle();
      await tester.drag(list, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(registry.reads.any((r) => r['cursor'] != null), isTrue);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      final offset = position.pixels;
      await tester.tap(find.text('收藏').first);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -800),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('作品').first);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(offset, 1));
      expect(find.byTooltip('切换来源'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'work variants have separate pagination snapshots and positions',
    (tester) async {
      await open(tester);
      // Uses declarative WowSubScopeRail without duplicate ChoiceChips.
      expect(find.byType(ChoiceChip), findsNothing);
      final variantRail = tester.widget<WowSubScopeRail>(
        find.byType(WowSubScopeRail),
      );
      expect(variantRail.items.map((e) => e.label), ['插画', '漫画']);
      expect(find.text('漫画'), findsOneWidget);
      expect(find.text('插画'), findsOneWidget);
      final list = find.byType(CustomScrollView).first;
      await tester.drag(list, const Offset(0, -3000));
      await tester.pumpAndSettle();
      await tester.drag(list, const Offset(0, -3000));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      final originalOffset = position.pixels;
      final workPages = registry.reads
          .where((r) => r['type'] == 'illust')
          .length;
      variantRail.onSelected('1');
      await tester.pumpAndSettle();
      final mangaPosition = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      expect(mangaPosition.pixels, 0);
      expect(registry.reads.where((r) => r['type'] == 'manga'), hasLength(1));
      final saved = jsonMap(
        registry.store.find('sample.one').navigation['pages'],
      );
      final illustSnapshot = jsonMap(
        saved.entries.singleWhere((e) => e.key.contains('illust')).value,
      );
      expect(illustSnapshot['loadedPages'], 2);
      expect(illustSnapshot['offset'], closeTo(originalOffset, 1));
      variantRail.onSelected('0');
      await tester.pumpAndSettle();
      expect(
        registry.reads.where((r) => r['type'] == 'illust').length,
        workPages,
      );
      final restored = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      expect(
        restored.pixels,
        closeTo(originalOffset.clamp(0, restored.maxScrollExtent), 1),
      );
      expect(originalOffset, greaterThan(0));
      variantRail.onSelected('1');
      await tester.pumpAndSettle();
      final snapshots = jsonMap(
        registry.store.find('sample.one').navigation['pages'],
      );
      expect(snapshots.keys.any((key) => key.contains('manga')), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed illustrations still allow a direct switch to manga', (
    tester,
  ) async {
    registry.failIllust = true;
    await open(tester);
    expect(find.textContaining('插画读取失败'), findsOneWidget);
    await tester.tap(find.text('漫画'));
    await tester.pumpAndSettle();
    expect(registry.reads.last, containsPair('type', 'manga'));
    expect(find.text('manga-0'), findsOneWidget);
    expect(find.textContaining('插画读取失败'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing capabilities and narrow large text degrade normally', (
    tester,
  ) async {
    registry.minimal = true;
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await open(tester, scale: 2);
    expect(find.text('收藏'), findsNothing);
    expect(find.byType(Tab), findsNWidgets(2));
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    expect(find.text('作者资料'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plugin settings no longer offer the browse shortcut', (
    tester,
  ) async {
    await tester.pumpWidget(app(registry, const SourceSettings('sample.one')));
    await tester.pumpAndSettle();
    expect(find.text('浏览此来源'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('列表与卡片'),
      200,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('列表与卡片'), findsOneWidget);
    expect(find.byTooltip('切换来源'), findsOneWidget);
  });

  testWidgets('unplaced creator following and fans move to the profile tab', (
    tester,
  ) async {
    registry.unplacedRelations = true;
    await open(tester);
    expect(
      find.descendant(of: find.byType(TabBar), matching: find.text('TA的关注')),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byType(TabBar), matching: find.text('TA的粉丝')),
      findsNothing,
    );
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    expect(find.text('TA的关注'), findsOneWidget);
    expect(find.text('TA的粉丝'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
