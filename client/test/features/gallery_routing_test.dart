import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/gallery_library.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class NavigationRegistry extends FixtureRegistry {
  NavigationRegistry(super.store);
  @override
  Future<SourceWork> getWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
  }) async => SourceWork.fromJson(ref.instanceId, {
    'id': ref.id,
    'title': 'History work',
    'assets': [],
  });
}

void main() {
  testWidgets('source switcher has no heading and persists long-press order', (
    tester,
  ) async {
    final registry = await fixture();
    final container = ProviderContainer(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
    );
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    router.go('/sources/sample.one');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AppBar>(find.byType(AppBar).first).title, isNull);
    final switcher = find.byTooltip('切换来源');
    await tester.tap(switcher);
    await tester.pump();
    final loading = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(LinearProgressIndicator),
    );
    expect(loading, findsOneWidget);
    expect(tester.getSize(loading).height, lessThanOrEqualTo(6));
    await tester.pumpAndSettle();
    expect(find.text('切换来源'), findsNothing);
    final sheet = find.byType(ReorderableListView);
    final one = find.descendant(of: sheet, matching: find.text('账号一'));
    final two = find.descendant(of: sheet, matching: find.text('账号二'));
    final firstRow = find.ancestor(
      of: one,
      matching: find.byType(ReorderableDelayedDragStartListener),
    );
    final secondRow = find.ancestor(
      of: two,
      matching: find.byType(ReorderableDelayedDragStartListener),
    );
    final handle = find.descendant(
      of: secondRow,
      matching: find.byIcon(Icons.drag_handle),
    );
    final start = tester.getCenter(handle);
    final target = tester.getTopLeft(firstRow).dy + 5;
    final drag = await tester.startGesture(start);
    await tester.pump(kLongPressTimeout + kPressTimeout);
    await tester.pump();
    await drag.moveTo(Offset(start.dx, (start.dy + target) / 2));
    await tester.pump(kPressTimeout);
    await drag.moveTo(Offset(start.dx, target));
    await tester.pump(kPressTimeout);
    await drag.up();
    await tester.pumpAndSettle();
    expect(
      registry.store.switcherOrder(registry.store.instances).first.id,
      'sample.two',
    );
    expect(tester.getCenter(two).dy, lessThan(tester.getCenter(one).dy));
    expect(registry.store.instances.first.id, 'sample.one');
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(switcher);
    await tester.pumpAndSettle();
    expect(tester.getCenter(two).dy, lessThan(tester.getCenter(one).dy));
  });

  testWidgets(
    'destination navigation removes history and nested browse pages',
    (tester) async {
      final registry = NavigationRegistry((await fixture()).store);
      await registry.gallery.record(
        await registry.getWork(const WorkRef('sample.one', '9')),
      );
      final container = ProviderContainer(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(routerProvider);
      router.go('/sources/sample.one');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史与屏蔽'));
      await tester.pumpAndSettle();
      expect(find.byType(GalleryLibrary), findsOneWidget);
      await tester.tap(find.text('History work'));
      await tester.pumpAndSettle();
      expect(find.byType(SourceWorkDetail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.tap(find.byTooltip('切换来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('账号一').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('发现').last);
      await tester.pumpAndSettle();
      expect(find.byType(GalleryLibrary), findsNothing);
      expect(find.byType(SourceBrowser), findsOneWidget);
      expect(
        registry.store.find('sample.one').navigation['destination'],
        'discover',
      );
      router.push('/sources/sample.one/browse/related?id=9');
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(
        router.routeInformationProvider.value.uri.path,
        '/sources/sample.one',
      );
      expect(
        registry.store.find('sample.one').navigation['destination'],
        'discover',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
