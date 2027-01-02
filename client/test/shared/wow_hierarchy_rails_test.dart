import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/shared/widgets/wow_hierarchy_rails.dart';
import 'package:wowgallery/shared/widgets/wow_motion_kit.dart';

import '../features/source_host_test.dart' show fixture;
import '../features/source_session_test.dart' as session;

void main() {
  group('WowEditorialTabStrip, WowIntegratedScopeHeader & WowSubScopeRail', () {
    testWidgets(
      'WowEditorialTabStrip supports tap, horizontal scrub, inline + and semantics',
      (tester) async {
        String selected = 'rec';
        var addTaps = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: WowEditorialTabStrip(
                  items: const [
                    WowScopeItem(id: 'rec', label: '推荐'),
                    WowScopeItem(id: 'discover', label: '发现'),
                    WowScopeItem(id: 'follow', label: '关注'),
                  ],
                  selectedId: selected,
                  onSelected: (id) => setState(() => selected = id),
                  onAdd: () => addTaps++,
                  addTooltip: '管理频道',
                  addButtonKey: const ValueKey('test-strip-add'),
                  addBadgeCount: 2,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final recSemantics = tester.getSemantics(find.text('推荐'));
        expect(recSemantics.flagsCollection.isSelected, Tristate.isTrue);

        await tester.tap(find.text('发现'));
        await tester.pumpAndSettle();
        expect(selected, 'discover');

        final start = tester.getCenter(find.text('推荐'));
        final end = tester.getCenter(find.text('关注'));
        await tester.dragFrom(start, Offset(end.dx - start.dx, 0));
        await tester.pumpAndSettle();
        expect(selected, 'follow');

        await tester.tap(find.byKey(const ValueKey('test-strip-add')));
        await tester.pumpAndSettle();
        expect(addTaps, 1);
        expect(find.text('2'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WowIntegratedScopeHeader places L1 + divider + L2 on ONE compact row for Pixiv',
      (tester) async {
        tester.view.physicalSize = const Size(412, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildDarkTheme(),
            home: Scaffold(
              body: WowIntegratedScopeHeader(
                primaryItems: const [
                  WowScopeItem(id: 'home', label: '推荐'),
                  WowScopeItem(id: 'discover', label: '发现'),
                ],
                selectedPrimaryId: 'home',
                onPrimarySelected: (_) {},
                secondaryItems: const [
                  WowScopeItem(id: 'illust', label: '插画推荐'),
                  WowScopeItem(id: 'manga', label: '漫画推荐'),
                  WowScopeItem(id: 'users', label: '推荐用户'),
                ],
                selectedSecondaryId: 'illust',
                onSecondarySelected: (_) {},
                onAdd: () {},
                addButtonKey: const ValueKey('integrated-add'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final l1Rect = tester.getRect(find.text('推荐'));
        final l2Rect = tester.getRect(find.text('插画推荐'));
        final addRect = tester.getRect(
          find.byKey(const ValueKey('integrated-add')),
        );
        // Same compact horizontal row!
        expect((l1Rect.center.dy - l2Rect.center.dy).abs(), lessThan(4.0));
        expect(l2Rect.left, greaterThan(l1Rect.right));
        expect(
          addRect.left,
          greaterThan(tester.getRect(find.text('推荐用户')).left),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WowIntegratedScopeHeader falls back cleanly to 2 rows for 6 L1 tabs and at 360dp 2x scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        for (final (theme, scale, count) in [
          (buildLightTheme(), 1.0, 6),
          (buildDarkTheme(), 2.0, 2),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: scale > 1.0,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: WowIntegratedScopeHeader(
                  primaryItems: [
                    for (var i = 0; i < count; i++)
                      WowScopeItem(id: 'p$i', label: '频道$i'),
                  ],
                  selectedPrimaryId: 'p0',
                  onPrimarySelected: (_) {},
                  secondaryItems: const [
                    WowScopeItem(id: 's0', label: '插画推荐'),
                    WowScopeItem(id: 's1', label: '漫画推荐'),
                  ],
                  selectedSecondaryId: 's0',
                  onSecondarySelected: (_) {},
                  onAdd: () {},
                  addButtonKey: const ValueKey('fallback-add'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l1Rect = tester.getRect(find.text('频道0'));
          final l2Rect = tester.getRect(find.text('插画推荐'));
          // Stacked on 2 rows.
          expect(l2Rect.top, greaterThanOrEqualTo(l1Rect.bottom - 2.0));
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('buildWowDetailTabBar renders without a divider line', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: DefaultTabController(
            length: 2,
            child: Scaffold(
              body: Column(
                children: [
                  Builder(
                    builder: (context) => buildWowDetailTabBar(
                      context,
                      tabs: const [
                        Tab(text: '作品'),
                        Tab(text: '评论 3'),
                      ],
                    ),
                  ),
                  const Expanded(
                    child: TabBarView(
                      children: [Text('Body'), Text('Comments')],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.widget<TabBar>(find.byType(TabBar));
      expect(bar.dividerHeight, 0);
      await tester.tap(find.text('评论 3'));
      await tester.pumpAndSettle();
      expect(find.text('Comments'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'WowSegmentedPillBar supports tap, scrub, inline + and zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        String selected = 'rec';
        var addTaps = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: WowSegmentedPillBar(
                  items: const [
                    WowScopeItem(id: 'rec', label: '推荐'),
                    WowScopeItem(id: 'discover', label: '发现'),
                    WowScopeItem(id: 'follow', label: '关注'),
                  ],
                  selectedId: selected,
                  onSelected: (id) => setState(() => selected = id),
                  onAdd: () => addTaps++,
                  addButtonKey: const ValueKey('pill-add'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final start = tester.getCenter(find.text('推荐'));
        final end = tester.getCenter(find.text('关注'));
        await tester.dragFrom(start, Offset(end.dx - start.dx, 0));
        await tester.pumpAndSettle();
        expect(selected, 'follow');
        await tester.tap(find.byKey(const ValueKey('pill-add')));
        await tester.pumpAndSettle();
        expect(addTaps, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WowSubScopeRail supports selection, trailing widget, + button and horizontal scrolling',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        String selected = 'illust';
        var addTaps = 0;
        var trailingTaps = 0;
        final items = [
          for (final (id, label) in const [
            ('illust', '插画推荐'),
            ('manga', '漫画推荐'),
            ('users', '推荐用户'),
            ('novel', '小说推荐'),
            ('ranking', '每日排行'),
            ('tags', '热门标签'),
          ])
            WowScopeItem(id: id, label: label),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildDarkTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: WowSubScopeRail(
                  items: items,
                  selectedId: selected,
                  onSelected: (id) => setState(() => selected = id),
                  onAdd: () => addTaps++,
                  addButtonKey: const ValueKey('test-l2-add'),
                  trailing: IconButton(
                    key: const ValueKey('test-l2-grid'),
                    icon: const Icon(Icons.grid_view_rounded),
                    onPressed: () => trailingTaps++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('漫画推荐'));
        await tester.pumpAndSettle();
        expect(selected, 'manga');

        await tester.tap(find.byKey(const ValueKey('test-l2-grid')));
        await tester.pumpAndSettle();
        expect(trailingTaps, 1);

        final scrollable = find.descendant(
          of: find.byType(WowSubScopeRail),
          matching: find.byType(Scrollable),
        );
        await tester.drag(scrollable, const Offset(-400, 0));
        await tester.pumpAndSettle();
        expect(find.text('热门标签'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('test-l2-add')));
        await tester.pumpAndSettle();
        expect(addTaps, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WowResultsTransition uses calm fade-only transition with no horizontal SlideTransition',
      (tester) async {
        var revision = 0;
        var direction = -1;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        revision++;
                        direction = -1;
                      }),
                      child: const Text('prev'),
                    ),
                    Expanded(
                      child: WowResultsTransition(
                        revision: revision,
                        direction: direction,
                        child: Text('View $revision'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('prev'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(
          find.descendant(
            of: find.byType(WowResultsTransition),
            matching: find.byType(SlideTransition),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(WowResultsTransition),
            matching: find.byType(FadeTransition),
          ),
          findsOneWidget,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WowIntegratedScopeHeader keeps primary strip compact when switching to destination without sub-entries',
      (tester) async {
        var hasSecondary = true;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Column(
                  children: [
                    WowIntegratedScopeHeader(
                      primaryItems: const [
                        WowScopeItem(id: 'home', label: '推荐'),
                        WowScopeItem(id: 'discover', label: '发现'),
                      ],
                      selectedPrimaryId: hasSecondary ? 'home' : 'discover',
                      onPrimarySelected: (id) =>
                          setState(() => hasSecondary = id == 'home'),
                      secondaryItems: hasSecondary
                          ? const [
                              WowScopeItem(id: 'illust', label: '插画推荐'),
                              WowScopeItem(id: 'manga', label: '漫画推荐'),
                            ]
                          : const [],
                      selectedSecondaryId: hasSecondary ? 'illust' : null,
                      onSecondarySelected: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<WowEditorialTabStrip>(find.byType(WowEditorialTabStrip))
              .compact,
          isTrue,
        );
        await tester.tap(find.text('发现'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<WowEditorialTabStrip>(find.byType(WowEditorialTabStrip))
              .compact,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'overflowing rail scrolls horizontally without scrubbing selection and editing disables scrub',
      (tester) async {
        var selected = 'item0';
        final items = [
          for (var i = 0; i < 12; i++)
            WowScopeItem(id: 'item$i', label: '分区标签 $i'),
        ];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: SizedBox(
                  width: 240,
                  child: WowEditorialTabStrip(
                    items: items,
                    selectedId: selected,
                    onSelected: (id) => setState(() => selected = id),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scroll = find.descendant(
          of: find.byType(WowEditorialTabStrip),
          matching: find.byType(Scrollable),
        );
        final beforeOffset = tester
            .state<ScrollableState>(scroll)
            .position
            .pixels;
        await tester.drag(scroll, const Offset(-160, 0));
        await tester.pumpAndSettle();
        final afterOffset = tester
            .state<ScrollableState>(scroll)
            .position
            .pixels;
        expect(afterOffset, greaterThan(beforeOffset));
        expect(selected, 'item0');

        // Editing mode disables horizontal drag scrubbing even when non-overflowing.
        var editSelected = 'a';
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: SizedBox(
                  width: 400,
                  child: WowEditorialTabStrip(
                    items: const [
                      WowScopeItem(id: 'a', label: '甲'),
                      WowScopeItem(id: 'b', label: '乙'),
                      WowScopeItem(id: 'c', label: '丙'),
                    ],
                    selectedId: editSelected,
                    editing: true,
                    onSelected: (id) => setState(() => editSelected = id),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.drag(find.text('甲'), const Offset(120, 0));
        await tester.pump(const Duration(milliseconds: 100));
        expect(editSelected, 'a');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SourceBrowser Integrated Editorial Ribbon integration', () {
    testWidgets(
      'switches L1 destinations via swipe, L2 entries via rail, and manages partitions with single +',
      (tester) async {
        final (registry, _) = await session.mount(tester);
        expect(find.byType(DropdownButton<String>), findsNothing);
        expect(
          find.byKey(const ValueKey('browse-destination-pill-bar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('browse-partitions-add')),
          findsOneWidget,
        );

        // Swipe left on content area switches L1 destination from 推荐 -> 发现.
        await tester.drag(
          find.byKey(const ValueKey('browse-content-swipe-area')),
          const Offset(-260, 0),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('browse-entry-rail')), findsOneWidget);
        expect(find.text('每日排行'), findsOneWidget);
        expect(find.text('热门标签'), findsOneWidget);

        // Switch L2 entry directly on WowSubScopeRail.
        await tester.tap(find.text('热门标签'));
        await tester.pumpAndSettle();
        expect(registry.reads.last.$3['entry'], 'tags');

        // Open unified '+' partition manager, disable 'tags', restore defaults.
        await tester.tap(find.byKey(const ValueKey('browse-partitions-add')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('partition-toggle:tags')));
        await tester.pumpAndSettle();
        expect(
          registry.capabilityPolicies.policyFor('sample.one').disabledEntries,
          contains('tags'),
        );

        await tester.tap(
          find.byKey(const ValueKey('partition-manager-restore')),
        );
        await tester.pumpAndSettle();
        expect(
          registry.capabilityPolicies.policyFor('sample.one').disabledEntries,
          isEmpty,
        );

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('热门标签'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'quick inline filter rail renders without ChoiceChip and collapses on scroll',
      (tester) async {
        final store = (await fixture()).store;
        final registry = _QuickFilterFixture(store);
        await _mountCustomFixture(tester, registry);

        final filterFinder = find.byKey(
          const ValueKey(('inline-filter-rail', 'restrict')),
        );
        expect(filterFinder, findsOneWidget);
        expect(find.byType(ChoiceChip), findsNothing);
        await tester.tap(find.text('私密'));
        await tester.pumpAndSettle();
        expect(registry.reads.last.$3['filters']['restrict'], 'private');

        final feedScroll = session.browserScroll(tester);
        await tester.drag(
          find.byWidget(feedScroll.widget),
          const Offset(0, -180),
        );
        await tester.pumpAndSettle();
        final collapsedOpacity = tester.widget<AnimatedOpacity>(
          find.ancestor(
            of: filterFinder,
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(collapsedOpacity.opacity, 0.0);

        await tester.drag(
          find.byWidget(feedScroll.widget),
          const Offset(0, 120),
        );
        await tester.pumpAndSettle();
        final revealedOpacity = tester.widget<AnimatedOpacity>(
          find.ancestor(
            of: filterFinder,
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(revealedOpacity.opacity, 1.0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Declarative direct-manipulation tab bar editing', () {
    testWidgets(
      'WowEditorialTabStrip enters edit mode on long-press, deletes with red x, enforces minVisibleItems, reorders via drag, and exits on done',
      (tester) async {
        final items = <WowScopeItem>[
          const WowScopeItem(id: 'a', label: '作品', removable: true),
          const WowScopeItem(id: 'b', label: '收藏', removable: true),
          const WowScopeItem(id: 'c', label: '资料', removable: true),
        ];
        String selected = 'a';

        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Center(
                  child: WowEditorialTabStrip(
                    items: items,
                    selectedId: selected,
                    onSelected: (id) => setState(() => selected = id),
                    onReorderItem: (oldIndex, newIndex) {
                      setState(() {
                        final moved = items.removeAt(oldIndex);
                        items.insert(newIndex, moved);
                      });
                    },
                    onRemoveItem: (id) {
                      setState(() {
                        items.removeWhere((e) => e.id == id);
                      });
                    },
                    doneLabel: '完成',
                    doneButtonKey: const ValueKey('strip-done'),
                    minVisibleItems: 1,
                    shatterOnRemove: false,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Long-press enters edit mode and shows red '×' delete badges + Done pill.
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('作品')),
        );
        await tester.pump(const Duration(milliseconds: 650));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('strip-done')), findsOneWidget);
        expect(find.byKey(const ValueKey('rail-delete:a')), findsOneWidget);
        expect(find.byKey(const ValueKey('rail-delete:b')), findsOneWidget);
        expect(find.byKey(const ValueKey('rail-delete:c')), findsOneWidget);

        // Drag 'c' (资料) onto 'a' (作品) to reorder.
        await tester.dragFrom(
          tester.getCenter(find.text('资料')),
          tester.getCenter(find.text('作品')) - tester.getCenter(find.text('资料')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(items.map((e) => e.id).toList(), ['c', 'a', 'b']);

        // Delete two items; last remaining item MUST lose its red '×' (zero lockout).
        await tester.tap(find.byKey(const ValueKey('rail-delete:c')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(const ValueKey('rail-delete:a')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(items.map((e) => e.id).toList(), ['b']);
        expect(find.byKey(const ValueKey('rail-delete:b')), findsNothing);

        // Tap Done exits edit mode.
        await tester.tap(find.byKey(const ValueKey('strip-done')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey('strip-done')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WowIntegratedScopeHeader expands secondary row in edit mode, isolates L1/L2 drag scopes, and honors reduced motion',
      (tester) async {
        final primary = <WowScopeItem>[
          const WowScopeItem(id: 'home', label: '推荐', removable: true),
          const WowScopeItem(id: 'disc', label: '发现', removable: true),
        ];
        final secondary = <WowScopeItem>[
          const WowScopeItem(id: 'illust', label: '插画', removable: true),
          const WowScopeItem(id: 'manga', label: '漫画', removable: true),
        ];
        var primaryReorders = 0;
        var secondaryReorders = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildDarkTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => WowIntegratedScopeHeader(
                  primaryItems: primary,
                  selectedPrimaryId: 'home',
                  onPrimarySelected: (_) {},
                  onPrimaryReorder: (o, n) => setState(() {
                    primaryReorders++;
                    final moved = primary.removeAt(o);
                    primary.insert(n, moved);
                  }),
                  onPrimaryRemove: (_) {},
                  secondaryItems: secondary,
                  selectedSecondaryId: 'illust',
                  onSecondarySelected: (_) {},
                  secondaryCollapsed: true,
                  onSecondaryReorder: (o, n) => setState(() {
                    secondaryReorders++;
                    final moved = secondary.removeAt(o);
                    secondary.insert(n, moved);
                  }),
                  onSecondaryRemove: (_) {},
                  doneLabel: '完成',
                  doneButtonKey: const ValueKey('header-done'),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Long-press L1 enters edit mode, expands collapsed L2, shows ONE Done button.
        await tester.longPress(find.text('推荐'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey('header-done')), findsOneWidget);
        expect(find.byKey(const ValueKey('rail-delete:home')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('rail-delete:illust')),
          findsOneWidget,
        );

        // Attempt to drag L1 item onto L2 item — MUST be rejected (isolated scope tokens).
        await tester.dragFrom(
          tester.getCenter(find.text('发现')),
          tester.getCenter(find.text('插画')) - tester.getCenter(find.text('发现')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(primaryReorders, 0);
        expect(secondaryReorders, 0);

        // Dragging within L2 succeeds.
        await tester.dragFrom(
          tester.getCenter(find.text('漫画')),
          tester.getCenter(find.text('插画')) - tester.getCenter(find.text('漫画')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(secondaryReorders, 1);
        expect(secondary.map((e) => e.id).toList(), ['manga', 'illust']);

        await tester.tap(find.byKey(const ValueKey('header-done')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey('header-done')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _QuickFilterFixture extends session.SessionFixture {
  _QuickFilterFixture(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> params, {
    PluginCancellation? cancellation,
  }) async {
    final res = await super.call(id, op, params, cancellation: cancellation);
    if (op == 'describe') {
      return {
        ...res,
        'browseSpecs': [
          {
            'entry': 'home',
            'filters': [
              {
                'key': 'restrict',
                'type': 'select',
                'label': '可见性',
                'default': 'all',
                'options': [
                  {'value': 'all', 'label': '全部'},
                  {'value': 'public', 'label': '公开'},
                  {'value': 'private', 'label': '私密'},
                ],
              },
            ],
          },
        ],
      };
    }
    return res;
  }
}

Future<void> _mountCustomFixture(
  WidgetTester tester,
  session.SessionFixture registry,
) async {
  await registry.store.save(
    registry.store.find('sample.one').copyWith(navigation: {}),
  );
  final container = ProviderContainer(
    overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
  );
  addTearDown(container.dispose);
  container.read(routerProvider).go('/sources/sample.one');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: container.read(routerProvider)),
    ),
  );
  await tester.pumpAndSettle();
}
