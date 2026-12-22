import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/source_download_screen.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import '../test/features/gallery_viewer_test.dart' show ViewerRegistry;
import '../test/features/source_host_test.dart' show FixtureRegistry, fixture;
import '../test/features/source_session_test.dart' as session;
import '../test/plugins/source_download_commit_test.dart' as commits;
import '../test/plugins/source_downloads_test.dart' as downloads;
import '../test/plugins/video_save_test.dart' as videos;
import '../test/support/native_image_frames.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Only synthetic preferences, references and in-memory library databases.
  FixtureRegistry.isolateDeviceLibrary = true;
  setUp(() => HostStrings.locale = const Locale('zh'));
  group('download commit fault injection', commits.main);
  group('existing download regressions', downloads.main);
  group('video commit regressions', videos.main);

  testWidgets('download queue, browsing and settings retain navigation', (
    tester,
  ) async {
    final registry = session.SessionFixture((await fixture()).store);
    await registry.store.save(
      registry.store.find('sample.one').copyWith(navigation: {}),
    );
    final store = commits.ControlledDownloadStore(registry.store.preferences);
    final queue = downloads.PausedQueue(registry, store);
    addTearDown(queue.dispose);
    final container = ProviderContainer(
      overrides: [
        sourceRegistryProvider.overrideWith((ref) async => registry),
        sourceDownloadsProvider.overrideWith((ref) async => queue),
        sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
      ],
    );
    addTearDown(container.dispose);
    final router = container.read(routerProvider)..go('/sources/sample.one');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('home Work 0 v0'), findsOneWidget);
    await session.nextPage(tester);
    final offset = session.browserScroll(tester).position.pixels;
    final reads = registry.reads.length;
    router.push('/sources/sample.one/settings');
    await tester.pumpAndSettle();
    expect(find.byType(SourceSettings), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(session.browserScroll(tester).position.pixels, offset);
    expect(registry.reads.length, reads);

    router.go('/downloads');
    await tester.pumpAndSettle();
    expect(find.byType(SourceDownloadScreen), findsOneWidget);
    final gate = commits.SaveGate(fail: true);
    store.gates.add(gate);
    final adding = queue.enqueue(
      commits.imageWork('device'),
      assetIds: {'page-1'},
    );
    final failed = expectLater(adding, throwsStateError);
    await gate.started.future;
    await tester.pumpAndSettle();
    expect(find.text('sample_device_2.png'), findsOneWidget);
    gate.release.complete();
    await failed;
    await tester.pumpAndSettle();
    expect(find.text('sample_device_2.png'), findsNothing);
    await queue.enqueue(commits.imageWork('device'), assetIds: {'page-1'});
    await tester.pumpAndSettle();
    expect(find.text('sample_device_2.png'), findsOneWidget);
    await queue.action(queue.value.single.id, 'cancel');
    await tester.pumpAndSettle();
    expect(queue.value.single.status, 'cancelled');
    expect(store.load().single.status, 'cancelled');

    router.go('/settings');
    await tester.pumpAndSettle();
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      4,
    );
    await tester.tap(find.widgetWithText(NavigationDestination, '图库'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('shared image viewer pages and returns after queue changes', (
    tester,
  ) async {
    final directory = await Directory.systemTemp.createTemp(
      'download-commit-media-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/synthetic.png',
    ).writeAsBytes(img.encodePng(img.Image(width: 40, height: 80)));
    final registry = ViewerRegistry((await fixture()).store, file);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'synthetic-viewer',
      'assets': [
        for (var i = 0; i < 3; i++)
          {'id': 'p$i', 'mimeType': 'image/png', 'width': 40, 'height': 80},
      ],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SourceMediaViewer(registry, work, 0),
                  ),
                ),
                child: const Text('Open synthetic image'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open synthetic image'));
    await settleNativeImageFrames(tester, file);
    expect(find.byType(PhotoViewGallery), findsOneWidget);
    tester
        .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
        .pageController!
        .jumpToPage(2);
    await settleNativeImageFrames(tester, file);
    expect(registry.assets, contains('p2'));
    Navigator.of(tester.element(find.byType(PhotoViewGallery))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Open synthetic image'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    binding.reportData = {'suite': 'download-commit', 'completed': true};
  });
}
