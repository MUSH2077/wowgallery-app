import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/shared/widgets/wow_navigation_bar.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/features/source_host/primary_navigation_view.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';
import 'primary_navigation_test.dart' show mountPager;

void registerBottomBarDesignTests() {
  testWidgets(
    'bottom navigation shares slot pitch and lowers its pixel baseline',
    (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1200, 2200);
      tester.view.viewPadding = const FakeViewPadding(bottom: 30);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Future<(double, double)> geometry(int count) async {
        await tester.pumpWidget(
          MaterialApp(
            home: WowNavigationScaffold(
              body: const SizedBox.expand(),
              items: [
                for (var i = 0; i < count; i++)
                  WowNavItem(icon: Icons.circle_outlined, label: 'Tab $i'),
              ],
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              floating: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final pitch =
            tester.getCenter(find.text('Tab 1')).dx -
            tester.getCenter(find.text('Tab 0')).dx;
        final bottom = tester.getRect(find.byType(NavigationBar)).bottom;
        return (pitch, bottom);
      }

      final host = await geometry(5);
      final plugin = await geometry(4);
      expect(host.$1, closeTo(plugin.$1, .01));
      expect(host.$2, closeTo(plugin.$2, .01));
      expect(2200 / 3 - host.$2, closeTo(19, .01));
    },
  );

  for (final floating in [true, false]) {
    testWidgets(
      'a user scroll hides and reveals the bar without a layout jump (floating=$floating)',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: WowNavigationScaffold(
              items: const [
                WowNavItem(icon: Icons.explore, label: 'Browse'),
                WowNavItem(icon: Icons.person_outline, label: 'Local'),
              ],
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              floating: floating,
              body: ListView.builder(
                itemExtent: 56,
                itemCount: 80,
                itemBuilder: (_, index) => Text('Media $index'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final list = find.byType(ListView);
        final viewport = tester.getRect(list);
        final nav = find.byType(WowNavigationBar);
        expect(
          find.descendant(of: nav, matching: find.byType(BackdropFilter)),
          findsNothing,
        );
        await tester.drag(list, const Offset(0, -180));
        await tester.pumpAndSettle();
        expect(tester.widget<WowNavigationBar>(nav).hidden, isTrue);
        expect(tester.getRect(list), viewport);
        await tester.drag(list, const Offset(0, 80));
        await tester.pumpAndSettle();
        expect(tester.widget<WowNavigationBar>(nav).hidden, isFalse);
        expect(tester.getRect(list), viewport);
      },
    );
  }
}

void main() {
  registerBottomBarDesignTests();
  testWidgets('a distant tab settles without replacing the live pager', (
    tester,
  ) async {
    await mountPager(tester, <int>[]);
    final viewport = find.byType(PrimaryNavigationViewport);
    final controller = tester
        .widget<PrimaryNavigationViewport>(viewport)
        .controller;
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 4'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PrimaryNavigationViewport>(viewport).controller,
      same(controller),
    );
  });
  testWidgets('reversed cross-tab motion retains the visited target state', (
    tester,
  ) async {
    final opened = <int>[];
    await mountPager(tester, opened, horizontal: true);
    final body = tester.getRect(find.byType(Scaffold).first);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    await tester.dragFrom(
      Offset(body.left + 45, body.top + 330),
      Offset(body.width * .8, 0),
    );
    await tester.pumpAndSettle();
    for (final index in [4, 0, 4, 0]) {
      await tester.tap(
        find.widgetWithText(NavigationDestination, 'Tab $index'),
      );
      await tester.pumpAndSettle();
    }
    expect(opened, [0, 4]);
  });
  testWidgets(
    'cross-tab visits retain each page state without mounting middle pages',
    (tester) async {
      final opened = <int>[];
      await mountPager(tester, opened);
      for (final index in [4, 0, 4, 0]) {
        await tester.tap(
          find.widgetWithText(NavigationDestination, 'Tab $index'),
        );
        await tester.pumpAndSettle();
      }
      expect(opened, [0, 4]);
    },
  );
  testWidgets('cross-tab reparenting does not rerun unchanged root factories', (
    tester,
  ) async {
    final factories = List.filled(5, 0);
    await tester.pumpWidget(
      MaterialApp(
        home: PrimaryNavigationShell(
          selected: '0',
          onSelected: (_) {},
          destinations: [
            for (var i = 0; i < 5; i++)
              PrimaryDestination(
                id: '$i',
                label: 'Tab $i',
                icon: Icons.circle_outlined,
                builder: (_) {
                  factories[i]++;
                  return const SizedBox.expand();
                },
              ),
          ],
        ),
      ),
    );
    for (final index in [4, 0]) {
      await tester.tap(
        find.widgetWithText(NavigationDestination, 'Tab $index'),
      );
      await tester.pumpAndSettle();
    }
    final before = [...factories];
    for (final index in [4, 0]) {
      await tester.tap(
        find.widgetWithText(NavigationDestination, 'Tab $index'),
      );
      await tester.pumpAndSettle();
    }
    expect(
      factories,
      before,
      reason: 'Only activity/position changed, not root inputs',
    );
  });

  testWidgets('retained root content is not rebuilt by unrelated tab motion', (
    tester,
  ) async {
    final builds = List.filled(5, 0);
    await tester.pumpWidget(
      MaterialApp(
        home: PrimaryNavigationShell(
          selected: '0',
          onSelected: (_) {},
          destinations: [
            for (var i = 0; i < 5; i++)
              PrimaryDestination(
                id: '$i',
                label: 'Tab $i',
                icon: Icons.circle_outlined,
                builder: (_) => _BuildProbe(() => builds[i]++),
              ),
          ],
        ),
      ),
    );
    for (var i = 1; i < 5; i++) {
      await tester.tap(find.widgetWithText(NavigationDestination, 'Tab $i'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 0'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    final before = builds[3];
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 1'));
    await tester.pumpAndSettle();
    expect(
      builds[3],
      before,
      reason: 'Unchanged retained page must not rebuild',
    );
  });

  testWidgets('narrow large-text navigation keeps labels on one aligned line', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: PrimaryNavigationShell(
          selected: 'Home',
          onSelected: (_) {},
          destinations: [
            for (final label in [
              'Home',
              'Library',
              'Creator',
              'Download',
              'Settings',
            ])
              PrimaryDestination(
                id: label,
                label: label,
                icon: Icons.circle_outlined,
                builder: (_) => const SizedBox.expand(),
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final labels = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.byType(RichText),
    );
    for (final element in labels.evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      final text = paragraph.text.toPlainText();
      if (text.isEmpty) continue;
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
      );
      expect(
        boxes.map((box) => box.top).toSet().length,
        lessThanOrEqualTo(1),
        reason: text,
      );
    }
    await tester.longPress(
      find.widgetWithText(NavigationDestination, 'Download'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Download'), findsNWidgets(2));
  });

  testWidgets('large settings labels get the full row width', (tester) async {
    var opened = false;
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SettingsMenuTile(
              title: 'Appearance and theme',
              subtitle: 'System, light, dark and dynamic colors',
              icon: Icons.palette_outlined,
              onTap: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.text('Appearance and theme')).width,
      greaterThanOrEqualTo(280),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Appearance and theme'));
    expect(opened, isTrue);
  });
}

class _BuildProbe extends StatelessWidget {
  const _BuildProbe(this.onBuild);
  final VoidCallback onBuild;
  @override
  Widget build(BuildContext context) {
    onBuild();
    return const SizedBox.expand();
  }
}
