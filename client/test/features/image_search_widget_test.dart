import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/image_search/image_search_screen.dart';
import 'package:wowgallery/features/image_search/image_search_services_screen.dart';
import 'package:wowgallery/features/image_search/image_search_feedback.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/features/source_host/source_switcher.dart';
import 'package:wowgallery/l10n/app_localizations.dart';

import '../plugins/image_search_codec_test.dart' as pixels;
import '../plugins/image_search_controller_test.dart' as search;
import '../plugins/media_work_session_test.dart' as media;
import '../plugins/image_search_registry_test.dart'
    show pendingImageSearchEngine;

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 300; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
  }
  fail('The image search UI did not reach its expected state');
}

void closeFixtureAfterWidget(WidgetTester tester, search.Fixture fixture) {
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      fixture.registry.finishConsumers();
    }
    var settled = false;
    Object? failure;
    StackTrace? failureStack;
    final disposal = fixture.registry.disposeCache().then<void>(
      (_) {
        settled = true;
      },
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        settled = true;
      },
    );
    await until(tester, () => settled);
    await disposal;
    if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  });
}

Future<void> reach(WidgetTester tester, Finder target) async {
  final scrolls = find.byType(Scrollable);
  await until(tester, () => scrolls.evaluate().isNotEmpty);
  final scroll = scrolls.first;
  for (var attempt = 0; attempt < 40; attempt++) {
    await tester.pump();
    if (target.evaluate().isNotEmpty) {
      await tester.ensureVisible(target);
      await tester.pump();
      if (target.hitTestable().evaluate().isNotEmpty) return;
    }
    await tester.drag(scroll, const Offset(0, -180));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  expect(target.hitTestable(), findsOneWidget);
}

Future<void> reviewFirstService(WidgetTester tester) async {
  final service = find.byKey(const ValueKey('image-search-service-a'));
  await reach(tester, service);
  await tester.tap(service);
  await until(
    tester,
    () =>
        service.evaluate().isNotEmpty &&
        tester.widget<CheckboxListTile>(service).onChanged != null,
  );
  final review = find.byKey(const ValueKey('image-search-review'));
  await reach(tester, review);
  await tester.tap(review);
  await until(tester, () => review.evaluate().isEmpty);
  await reach(tester, find.byKey(const ValueKey('image-search-submit')));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    root = media.root = await Directory.systemTemp.createTemp('search-widget-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    await (await hostCacheManager).pruneAttribution();
  });
  tearDownAll(() async {
    if (!root.absolute.path.startsWith(Directory.systemTemp.absolute.path) ||
        !root.uri.pathSegments
            .where((p) => p.isNotEmpty)
            .last
            .startsWith('search-widget-')) {
      throw StateError('Unexpected test directory');
    }
    await root.delete(recursive: true);
  });

  for (final purpose in ImageSearchReviewPurpose.values) {
    testWidgets(
      'candidate validation is visibly separate from normal search: ${purpose.name}',
      (tester) async {
        final fixture = (await tester.runAsync(() async {
          final value = await search.fixture();
          pendingImageSearchEngine(value.registry);
          await (value.registry.platform as media.WorkPlatform).file
              .writeAsBytes(image.encodePng(pixels.quadrants()));
          return value;
        }))!;
        closeFixtureAfterWidget(tester, fixture);
        await tester.pumpWidget(
          MaterialApp(
            home: SourceImageSearchScreen(
              fixture.registry,
              fixture.work,
              page: 1,
              quality: 'original',
              purpose: purpose,
            ),
          ),
        );
        final row = find.byKey(const ValueKey('image-search-service-a'));
        await reach(tester, row);
        final validating =
            purpose == ImageSearchReviewPurpose.candidateValidation;
        expect(
          tester.widget<CheckboxListTile>(row).onChanged != null,
          validating,
        );
        expect(
          find.byKey(const ValueKey('image-search-candidate-validation')),
          validating ? findsOneWidget : findsNothing,
        );
        expect(fixture.registry.calls, isEmpty);
        if (validating) {
          await reviewFirstService(tester);
          expect(
            find.byKey(const ValueKey('image-search-submit')),
            findsOneWidget,
          );
          expect(fixture.registry.calls, isEmpty);
        }
      },
    );
  }

  testWidgets(
    'receiver configuration preserves another result after the list grows',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = (await tester.runAsync(() async {
        final value = await search.fixture();
        await (value.registry.platform as media.WorkPlatform).file.writeAsBytes(
          image.encodePng(pixels.quadrants()),
        );
        return value;
      }))!;
      closeFixtureAfterWidget(tester, fixture);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: SourceImageSearchScreen(
            fixture.registry,
            fixture.work,
            page: 1,
            quality: 'original',
          ),
        ),
      );
      for (final id in ['a', 'b']) {
        final row = find.byKey(ValueKey('image-search-service-$id'));
        await reach(tester, row);
        await tester.tap(row);
        await until(
          tester,
          () =>
              tester.widget<CheckboxListTile>(row).value == true &&
              tester.widget<CheckboxListTile>(row).onChanged != null,
        );
      }
      final review = find.byKey(const ValueKey('image-search-review'));
      await reach(tester, review);
      await tester.tap(review);
      await until(tester, () => review.evaluate().isEmpty);
      final send = find.byKey(const ValueKey('image-search-submit'));
      await reach(tester, send);
      await tester.tap(send);
      await until(tester, () => fixture.registry.calls.length == 2);
      final callA = fixture.registry.singleCall('a'),
          callB = fixture.registry.singleCall('b');
      await tester.runAsync(() async {
        final instance = fixture.registry.store.find('a');
        await fixture.registry.store.save(
          instance.copyWith(config: {...instance.config, 'changed': true}),
        );
      });
      await until(tester, () => callA.cancel.isCancelled);
      callA.done.complete(search.page(hit: false));
      final stateA = find.byKey(const ValueKey('image-search-status-a'));
      await reach(tester, stateA);
      await until(
        tester,
        () =>
            tester.widget<Text>(stateA).data ==
            ht('hImageSearchStatusinvalidated'),
      );
      final stateB = find.byKey(const ValueKey('image-search-status-b'));
      await reach(tester, stateB);
      expect(
        tester.widget<Text>(stateB).data,
        ht('hImageSearchStatussearching'),
      );
      expect(callB.cancel.isCancelled, isFalse);
      callB.done.complete(search.page(score: 71));
      final successB = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.key == const ValueKey('image-search-status-b') &&
            widget.data == ht('hImageSearchStatussuccess'),
      );
      await reach(tester, successB);
      expect(successB, findsOneWidget);
      expect(callB.cancel.isCancelled, isFalse);
      expect(find.textContaining('engine raw: 71'), findsOneWidget);
      expect(fixture.registry.calls, hasLength(2));
    },
  );

  testWidgets(
    'queued retry cancellation identifies state separately from its error and sends nothing',
    (tester) async {
      final fixture = (await tester.runAsync(() async {
        final value = await search.fixture(interval: 60000);
        await (value.registry.platform as media.WorkPlatform).file.writeAsBytes(
          image.encodePng(pixels.quadrants()),
        );
        return value;
      }))!;
      closeFixtureAfterWidget(tester, fixture);
      await tester.pumpWidget(
        MaterialApp(
          home: SourceImageSearchScreen(
            fixture.registry,
            fixture.work,
            page: 1,
            quality: 'original',
          ),
        ),
      );
      await reviewFirstService(tester);
      await tester.tap(find.byKey(const ValueKey('image-search-submit')));
      await until(tester, () => fixture.registry.calls.length == 1);
      fixture.registry.calls.single.done.complete(search.page(score: 71));
      await reach(tester, find.text(ht('hImageSearchStatussuccess')));
      final status = find.byKey(const ValueKey('image-search-status-a'));
      expect(status, findsOneWidget);
      final retry = find.widgetWithText(
        TextButton,
        ht('hImageSearchRetryExplicit'),
      );
      await reach(tester, retry);
      await tester.tap(retry.hitTestable());
      await until(
        tester,
        () =>
            tester.widget<Text>(status).data == ht('hImageSearchStatusqueued'),
      );
      final cancel = find.widgetWithText(TextButton, ht('hImageSearchCancel'));
      await reach(tester, cancel);
      await tester.tap(cancel.hitTestable());
      await until(
        tester,
        () =>
            tester.widget<Text>(status).data ==
            ht('hImageSearchStatuscancelled'),
      );
      expect(status, findsOneWidget);
      expect(find.text(ht('hImageSearchStatuscancelled')), findsNWidgets(2));
      expect(fixture.registry.calls, hasLength(1));
    },
  );

  testWidgets(
    'opening a result and returning retains the reviewed image and results',
    (tester) async {
      final fixture = (await tester.runAsync(() async {
        final value = await search.fixture();
        await (value.registry.platform as media.WorkPlatform).file.writeAsBytes(
          image.encodePng(pixels.quadrants()),
        );
        return value;
      }))!;
      closeFixtureAfterWidget(tester, fixture);
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SourceImageSearchScreen(
            fixture.registry,
            fixture.work,
            page: 1,
            quality: 'original',
            openExternal: (_) async {
              opened++;
              return true;
            },
          ),
        ),
      );
      await reviewFirstService(tester);
      await tester.tap(find.byKey(const ValueKey('image-search-submit')));
      await until(tester, () => fixture.registry.calls.length == 1);
      fixture.registry.calls.single.done.complete(search.page(score: 91));
      await until(
        tester,
        () => find.textContaining('engine raw: 91').evaluate().isNotEmpty,
      );
      final link = find.text('https://public.example/work/42');
      await reach(tester, link.first);
      await tester.tap(link.first);
      await until(tester, () => opened == 1);
      expect(opened, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.textContaining('engine raw: 91'), findsWidgets);
      expect(fixture.registry.calls, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('repeated resume cannot clear a later browser handoff', (
    tester,
  ) async {
    final fixture = (await tester.runAsync(() async {
      final value = await search.fixture();
      await (value.registry.platform as media.WorkPlatform).file.writeAsBytes(
        image.encodePng(pixels.quadrants()),
      );
      return value;
    }))!;
    closeFixtureAfterWidget(tester, fixture);
    final first = Completer<bool>(), second = Completer<bool>();
    addTearDown(() {
      if (!first.isCompleted) first.complete(true);
      if (!second.isCompleted) second.complete(true);
    });
    var opened = 0, checks = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SourceImageSearchScreen(
          fixture.registry,
          fixture.work,
          page: 1,
          quality: 'original',
          openExternal: (_) async {
            opened++;
            return true;
          },
        ),
      ),
    );
    await reviewFirstService(tester);
    await tester.tap(find.byKey(const ValueKey('image-search-submit')));
    await until(tester, () => fixture.registry.calls.length == 1);
    fixture.registry.calls.single.done.complete(search.page(score: 92));
    await until(
      tester,
      () => find.textContaining('engine raw: 92').evaluate().isNotEmpty,
    );
    final link = find.text('https://public.example/work/42').first;
    await reach(tester, link);
    await tester.tap(link);
    await until(tester, () => opened == 1);
    (fixture.registry.platform as media.WorkPlatform).permissionCheck = () {
      checks++;
      if (checks == 1) return first.future;
      if (checks == 2) return second.future;
      return Future.value(true);
    };
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await until(tester, () => checks == 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    first.complete(true);
    await until(tester, () {
      return link.evaluate().isNotEmpty;
    });
    for (var attempt = 0; attempt < 30 && opened < 2; attempt++) {
      await tester.tap(link);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(opened, 2);
    second.complete(true);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.textContaining('engine raw: 92'), findsWidgets);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'leaving the app during browser permission revalidation closes the input',
    (tester) async {
      final fixture = (await tester.runAsync(() async {
        final value = await search.fixture();
        await (value.registry.platform as media.WorkPlatform).file.writeAsBytes(
          image.encodePng(pixels.quadrants()),
        );
        return value;
      }))!;
      closeFixtureAfterWidget(tester, fixture);
      final permission = Completer<bool>();
      addTearDown(() {
        if (!permission.isCompleted) permission.complete(true);
      });
      var checking = false, opened = false;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SourceImageSearchScreen(
            fixture.registry,
            fixture.work,
            page: 1,
            quality: 'original',
            openExternal: (_) async {
              opened = true;
              return true;
            },
          ),
        ),
      );
      await reviewFirstService(tester);
      await tester.tap(find.byKey(const ValueKey('image-search-submit')));
      await until(tester, () => fixture.registry.calls.length == 1);
      fixture.registry.calls.single.done.complete(search.page(score: 93));
      await until(
        tester,
        () => find.textContaining('engine raw: 93').evaluate().isNotEmpty,
      );
      final link = find.text('https://public.example/work/42').first;
      await reach(tester, link);
      await tester.tap(link);
      await until(tester, () => opened);
      (fixture.registry.platform as media.WorkPlatform).permissionCheck = () {
        checking = true;
        return permission.future;
      };
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await until(tester, () => checking);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      permission.complete(true);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      expect(find.textContaining('engine raw: 93'), findsNothing);
      expect(fixture.registry.calls, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final locale in ['zh', 'en']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '$locale ${brightness.name} large-text review sends only after the explicit action and shows the raw result',
        (tester) async {
          final before = HostStrings.locale;
          HostStrings.locale = Locale(locale);
          addTearDown(() => HostStrings.locale = before);
          tester.view.physicalSize = const Size(320, 740);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final fixture = (await tester.runAsync(() async {
            final fixture = await search.fixture();
            await (fixture.registry.platform as media.WorkPlatform).file
                .writeAsBytes(image.encodePng(pixels.quadrants()));
            return fixture;
          }))!;
          closeFixtureAfterWidget(tester, fixture);
          await tester.pumpWidget(
            MaterialApp(
              locale: Locale(locale),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: ThemeData(brightness: brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: SourceImageSearchScreen(
                fixture.registry,
                fixture.work,
                page: 1,
                quality: 'original',
              ),
            ),
          );
          await reach(
            tester,
            find.byKey(const ValueKey('image-search-service-a')),
          );
          expect(find.text('One'), findsNothing);
          expect(
            find.byKey(const ValueKey('image-search-service-one')),
            findsNothing,
          );
          expect(fixture.registry.calls, isEmpty);
          await reviewFirstService(tester);
          expect(fixture.registry.calls, isEmpty);
          expect(find.textContaining('Service a'), findsWidgets);
          await reach(
            tester,
            find.byKey(const ValueKey('image-search-submit')),
          );
          await tester.tap(find.byKey(const ValueKey('image-search-submit')));
          await until(tester, () => fixture.registry.calls.length == 1);
          expect(fixture.registry.calls.single.id, 'a');
          fixture.registry.calls.single.done.complete(search.page(score: -7));
          await reach(tester, find.textContaining('engine raw: -7'));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets('an invalid unrelated package does not hide healthy services', (
    tester,
  ) async {
    final fixture = (await tester.runAsync(search.fixture))!;
    closeFixtureAfterWidget(tester, fixture);
    fixture.registry.packages.bundled['broken'] =
        fixture.registry.packages.bundled['engine']!;
    final before = HostStrings.locale;
    HostStrings.locale = const Locale('en');
    addTearDown(() => HostStrings.locale = before);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => fixture.registry),
        ],
        child: const MaterialApp(home: ImageSearchServicesScreen()),
      ),
    );
    await until(tester, () => find.text('Service a').evaluate().isNotEmpty);
    expect(find.text('Service a'), findsOneWidget);
    expect(find.text('Service b'), findsOneWidget);
    expect(find.text('broken'), findsOneWidget);
    expect(fixture.registry.calls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'double Back while a consumer settles leaves the viewer on the stack',
    (tester) async {
      final fixture = (await tester.runAsync(() async {
        final fixture = await search.fixture();
        await (fixture.registry.platform as media.WorkPlatform).file
            .writeAsBytes(image.encodePng(pixels.quadrants()));
        return fixture;
      }))!;
      closeFixtureAfterWidget(tester, fixture);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('root-marker')),
        ),
      );
      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('viewer-marker')),
        ),
      );
      await tester.pumpAndSettle();
      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => SourceImageSearchScreen(
            fixture.registry,
            fixture.work,
            page: 1,
            quality: 'original',
          ),
        ),
      );
      await reviewFirstService(tester);
      await reach(tester, find.byKey(const ValueKey('image-search-submit')));
      await tester.tap(find.byKey(const ValueKey('image-search-submit')));
      await until(tester, () => fixture.registry.calls.isNotEmpty);
      await tester.tap(find.byType(BackButton));
      await tester.tap(find.byType(BackButton));
      expect(find.text('viewer-marker'), findsNothing);
      fixture.registry.finishConsumers();
      await until(
        tester,
        () => find.text('viewer-marker').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text('viewer-marker'), findsOneWidget);
      expect(find.text('root-marker'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'service management returns through the same search and viewer routes',
    (tester) async {
      final fixture = (await tester.runAsync(() async {
        final value = await search.fixture();
        await (value.registry.platform as media.WorkPlatform).file.writeAsBytes(
          image.encodePng(pixels.quadrants()),
        );
        return value;
      }))!;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      key: const ValueKey('retained-viewer'),
                      body: Builder(
                        builder: (context) => TextButton(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => SourceImageSearchScreen(
                                fixture.registry,
                                fixture.work,
                                page: 1,
                                quality: 'original',
                              ),
                            ),
                          ),
                          child: const Text('open-search'),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('open-viewer'),
              ),
            ),
          ),
          GoRoute(
            path: '/image-search/services',
            builder: (_, __) => const ImageSearchServicesScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      closeFixtureAfterWidget(tester, fixture);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith(
              (ref) async => fixture.registry,
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('open-viewer'));
      await tester.pumpAndSettle();
      final marker = find.byKey(
        const ValueKey('retained-viewer'),
        skipOffstage: false,
      );
      final viewerState = tester.state(marker);
      await tester.tap(find.text('open-search'));
      await reviewFirstService(tester);
      final searchState = tester.state(find.byType(SourceImageSearchScreen));
      final manage = find.widgetWithText(TextButton, ht('hImageSearchManage'));
      await reach(tester, manage);
      await tester.tap(manage);
      await until(
        tester,
        () => find.byType(ImageSearchServicesScreen).evaluate().length == 1,
      );
      expect(find.text('One'), findsNothing);
      await tester.binding.handlePopRoute();
      await until(
        tester,
        () => find.byType(ImageSearchServicesScreen).evaluate().isEmpty,
      );
      expect(
        identical(
          tester.state(find.byType(SourceImageSearchScreen)),
          searchState,
        ),
        isTrue,
      );
      await tester.binding.handlePopRoute();
      await until(
        tester,
        () => find.byType(SourceImageSearchScreen).evaluate().isEmpty,
      );
      expect(identical(tester.state(marker), viewerState), isTrue);
      expect(find.text('open-search'), findsOneWidget);
      expect(fixture.registry.calls, isEmpty);
    },
  );

  testWidgets(
    'the source switcher retains a legacy content instance and excludes configured and unconfigured services',
    (tester) async {
      final fixture = (await tester.runAsync(search.fixture))!;
      final engine = fixture.registry.packages.bundled['engine']!;
      fixture.registry.packages.bundled['unconfigured-service'] = SourcePackage(
        PluginManifest.fromJson({
          ...engine.manifest.toJson(),
          'id': 'unconfigured-service',
          'name': 'Search only',
        }),
        engine.source,
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () => showSourceSwitcher(context, fixture.registry),
                child: const Text('open-switcher'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      closeFixtureAfterWidget(tester, fixture);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith(
              (ref) async => fixture.registry,
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('open-switcher'));
      await until(tester, () => find.text('One').evaluate().isNotEmpty);
      expect(find.text('One'), findsOneWidget);
      expect(find.text('Service a'), findsNothing);
      expect(find.text('Service b'), findsNothing);
      expect(find.text('Service c'), findsNothing);
      expect(find.text('Search only'), findsNothing);
      expect((fixture.registry.platform as media.WorkPlatform).reads, 0);
      expect(fixture.registry.calls, isEmpty);
      await tester.binding.handlePopRoute();
      await until(tester, () => find.byType(BottomSheet).evaluate().isEmpty);
      expect(find.text('open-switcher'), findsOneWidget);
      expect((fixture.registry.platform as media.WorkPlatform).reads, 0);
      expect(fixture.registry.calls, isEmpty);
    },
  );
  for (final locale in ['en', 'zh']) {
    for (final kind in ['valid', 'unknown-key', 'missing-argument']) {
      testWidgets(
        '$locale service error $kind never displays raw response content',
        (tester) async {
          final before = HostStrings.locale;
          HostStrings.locale = Locale(locale);
          addTearDown(() => HostStrings.locale = before);
          final catalog = PluginLocalization.fromJson({
            'defaultLocale': 'en',
            'locales': {
              'en': {'friendly': 'Friendly {hint}'},
              'zh-Hans': {'friendly': '服务提示：{hint}'},
            },
          });
          final error = PluginExecutionException(
            'RAW_DO_NOT_SHOW',
            code: 'content',
            messageKey: kind == 'unknown-key' ? 'missing' : 'friendly',
            messageArgs: kind == 'missing-argument' ? {} : {'hint': 'detail'},
            localization: catalog,
            pluginId: 'engine',
          );
          await tester.pumpWidget(
            MaterialApp(home: Scaffold(body: ImageSearchFailure(error))),
          );
          final expected = kind == 'valid'
              ? locale == 'en'
                    ? 'Friendly detail'
                    : '服务提示：detail'
              : locale == 'en'
              ? 'The service response could not be read. Check its settings and retry explicitly.'
              : '无法读取服务响应，请检查服务设置并手动重试。';
          expect(find.text(expected), findsOneWidget);
          expect(find.textContaining('RAW_DO_NOT_SHOW'), findsNothing);
        },
      );
    }
  }

  for (final failure in ['disabled', 'missing-package']) {
    testWidgets(
      'a selected service can be unchecked after $failure without sending',
      (tester) async {
        final fixture = (await tester.runAsync(() async {
          final fixture = await search.fixture();
          await (fixture.registry.platform as media.WorkPlatform).file
              .writeAsBytes(image.encodePng(pixels.quadrants()));
          return fixture;
        }))!;
        closeFixtureAfterWidget(tester, fixture);
        await tester.pumpWidget(
          MaterialApp(
            home: SourceImageSearchScreen(
              fixture.registry,
              fixture.work,
              page: 1,
              quality: 'original',
            ),
          ),
        );
        await reviewFirstService(tester);
        expect(fixture.registry.calls, isEmpty);
        await tester.runAsync(() async {
          // Observe native input reads as well as uploads across cancellation.
          if (failure == 'disabled') {
            await fixture.registry.store.save(
              fixture.registry.store.find('a').copyWith(enabled: false),
            );
          } else {
            fixture.registry.packages.bundled.remove('engine');
            await fixture.registry.store.save(
              fixture.registry.store
                  .find('b')
                  .copyWith(name: 'Updated service b'),
            );
          }
        });
        await tester.pump();
        final row = find.byKey(const ValueKey('image-search-service-a'));
        await reach(tester, row);
        expect(tester.widget<CheckboxListTile>(row).onChanged, isNotNull);
        final reads = (fixture.registry.platform as media.WorkPlatform).reads;
        await tester.tap(row);
        await until(
          tester,
          () => find
              .byKey(const ValueKey('image-search-submit'))
              .evaluate()
              .isEmpty,
        );
        expect(fixture.registry.calls, isEmpty);
        expect((fixture.registry.platform as media.WorkPlatform).reads, reads);
      },
    );
  }
}
