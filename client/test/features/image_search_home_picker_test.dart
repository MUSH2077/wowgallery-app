import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/features/image_search/image_search_home_screen.dart';
import 'package:wowgallery/features/image_search/image_search_screen.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';

import '../plugins/image_search_controller_test.dart' as search;
import '../plugins/media_work_session_test.dart' as media;
import 'image_search_widget_test.dart' show until, closeFixtureAfterWidget;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    root = media.root = await Directory.systemTemp.createTemp('home-picker-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    await (await hostCacheManager).pruneAttribution();
  });
  tearDownAll(() async {
    if (root.parent.absolute.path != Directory.systemTemp.absolute.path ||
        !root.path
            .split(Platform.pathSeparator)
            .last
            .startsWith('home-picker-')) {
      throw StateError('Unowned home picker fixture');
    }
    await root.delete(recursive: true);
  });

  Future<
    ({search.Fixture fixture, File chosen, GlobalKey<NavigatorState> navigator})
  >
  pausedChoice(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final fixture = (await tester.runAsync(search.fixture))!;
    closeFixtureAfterWidget(tester, fixture);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.scheduleForcedFrame();
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(sourcePlatformChannel, null);
    });
    final chosen = (await tester.runAsync(() async {
      final cache = await fixture.registry.prepareCache();
      return File(
        '${cache.temporary.path}/wowgallery-work-${'a' * 32}.image',
      ).writeAsBytes(media.png);
    }))!;
    final entered = Completer<void>();
    final reply = Completer<Map<String, Object>>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(sourcePlatformChannel, (call) {
          expect(call.method, 'chooseImageSearchInput');
          entered.complete();
          return reply.future;
        });
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: ImageSearchHomePage(fixture.registry),
      ),
    );
    final pick = find.byKey(const ValueKey('image-search-pick'));
    await until(tester, () => pick.evaluate().isNotEmpty);
    await tester.tap(pick);
    await until(tester, () => entered.isCompleted);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(WidgetsBinding.instance.lifecycleState, AppLifecycleState.paused);
    await tester.runAsync(() async {
      reply.complete({
        'path': chosen.path,
        'mimeType': 'image/png',
        'bytes': media.png.length,
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    // Settle the host's filesystem admission while the chooser's Android
    // lifecycle is still paused, rather than resuming before those awaits.
    for (var frame = 0; frame < 20; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byType(SourceImageSearchScreen), findsNothing);
    expect(await tester.runAsync(chosen.exists), isTrue);
    return (fixture: fixture, chosen: chosen, navigator: navigator);
  }

  testWidgets('selected system image waits for foreground before navigation', (
    tester,
  ) async {
    final choice = await pausedChoice(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await until(
      tester,
      () => find.byType(SourceImageSearchScreen).evaluate().length == 1,
    );
    expect(choice.fixture.registry.calls, isEmpty);
  });

  for (final finish in ['dispose', 'cover', 'expire']) {
    testWidgets(
      '$finish releases a returned system image without late navigation',
      (tester) async {
        final choice = await pausedChoice(tester);
        if (finish == 'dispose') {
          await tester.pumpWidget(const SizedBox.shrink());
        } else if (finish == 'cover') {
          unawaited(
            choice.navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => const Scaffold(body: Text('another-page')),
              ),
            ),
          );
          await tester.pump();
        } else {
          await tester.pump(const Duration(seconds: 31));
        }
        // Paused bindings need a forced frame to apply the requested route
        // removal before publishing the foreground event under test.
        tester.binding.scheduleForcedFrame();
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        if (finish == 'cover') {
          await until(
            tester,
            () => find.text('another-page').evaluate().isNotEmpty,
          );
        }
        var released = false;
        for (var frame = 0; frame < 50 && !released; frame++) {
          await tester.pump(const Duration(milliseconds: 10));
          released = await tester.runAsync(choice.chosen.exists) == false;
          if (!released) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
        }
        expect(released, isTrue);
        expect(find.byType(SourceImageSearchScreen), findsNothing);
        expect(choice.fixture.registry.calls, isEmpty);
      },
    );
  }
}
