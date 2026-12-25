import 'dart:async';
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
import 'package:wowgallery/shared/widgets/wow_components.dart';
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
    expect(
      tester.widget<AppBar>(find.byType(AppBar).first).title,
      isA<WowPillSearchTrigger>(),
    );
    final switcher = find.byTooltip('切换来源');
    await tester.tap(switcher);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source_orb_popover_panel')), findsOneWidget);
    expect(find.text('切换来源'), findsNothing);
    final one = find.byKey(const ValueKey('radial-orb:src:sample.one'));
    final two = find.byKey(const ValueKey('radial-orb:src:sample.two'));
    expect(one, findsOneWidget);
    expect(two, findsOneWidget);
    final oneInitial = tester.getCenter(one);
    final twoInitial = tester.getCenter(two);
    final drag = await tester.startGesture(twoInitial);
    await tester.pump(kLongPressTimeout + kPressTimeout);
    await tester.pump();
    await drag.moveTo(Offset.lerp(twoInitial, oneInitial, 0.5)!);
    await tester.pump(kPressTimeout);
    await drag.moveTo(oneInitial);
    await tester.pump(kPressTimeout);
    await drag.up();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('radial-edit-done')));
    await tester.pumpAndSettle();
    expect(
      registry.store.switcherOrder(registry.store.instances).first.id,
      'sample.two',
    );
    expect((tester.getCenter(two) - oneInitial).distance, lessThan(1));
    expect(registry.store.instances.first.id, 'sample.one');
    await tester.tap(find.byKey(const Key('floating_source_orb_hub')));
    await tester.pumpAndSettle();
    await tester.tap(switcher);
    await tester.pumpAndSettle();
    expect((tester.getCenter(two) - oneInitial).distance, lessThan(1));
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
      unawaited(router.push('/sources/sample.one/history'));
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
