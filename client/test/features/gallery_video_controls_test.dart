import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class VideoFixture extends FixtureRegistry {
  VideoFixture(super.store);
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'playback': {
      'containers': ['video/mp4'],
    },
  });
}

class PreviewFixture extends VideoFixture {
  PreviewFixture(super.store);
  final opened = <AssetRef>[];
  @override
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) async {
    opened.add(ref);
    throw const PluginExecutionException('Preview fixture network failure');
  }
}

void main() {
  testWidgets('inactive neighboring video does not resolve until selected', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = PreviewFixture((await fixture()).store);
    final asset = <String, dynamic>{
      'id': 'v',
      'mediaKind': 'video',
      'mimeType': 'video/mp4',
      'variants': [
        {
          'id': '4k',
          'mimeType': 'video/mp4',
          'purposes': ['playback'],
        },
      ],
    };
    final work = SourceWork.fromJson('sample.one', {
      'id': 'w',
      'assets': [asset],
    });
    Widget view(bool active) => MaterialApp(
      home: Scaffold(body: GalleryVideo(registry, work, asset, active: active)),
    );
    await tester.pumpWidget(view(false));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(registry.opened, isEmpty);
    await tester.pumpWidget(view(true));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(registry.opened, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  testWidgets('foreground return prepares a preview opened while inactive', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final registry = PreviewFixture((await fixture()).store);
    final asset = <String, dynamic>{
      'id': 'v',
      'mediaKind': 'video',
      'mimeType': 'video/mp4',
      'variants': [
        {
          'id': '4k',
          'mimeType': 'video/mp4',
          'purposes': ['playback'],
        },
      ],
    };
    final work = SourceWork.fromJson('sample.one', {
      'id': 'w',
      'assets': [asset],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GalleryVideo(registry, work, asset, active: true)),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(registry.opened, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(registry.opened, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  testWidgets('active preview resolves selected video before play is tapped', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = PreviewFixture((await fixture()).store);
    final asset = <String, dynamic>{
      'id': 'v',
      'mediaKind': 'video',
      'mimeType': 'video/mp4',
      'variants': [
        {
          'id': '4k',
          'mimeType': 'video/mp4',
          'purposes': ['playback'],
          'bitRate': 25128000,
        },
      ],
    };
    final work = SourceWork.fromJson('sample.one', {
      'id': 'w',
      'assets': [asset],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GalleryVideo(registry, work, asset, active: true)),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(registry.opened, hasLength(1));
    expect(registry.opened.single.variantId, '4k');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  testWidgets(
    'video swiping is confined to the picture and options stay usable',
    (tester) async {
      final registry = VideoFixture((await fixture()).store);
      final asset = <String, dynamic>{
        'id': 'v',
        'mediaKind': 'video',
        'mimeType': 'video/mp4',
        'variants': [
          {
            'id': 'original',
            'mimeType': 'video/mp4',
            'purposes': ['playback'],
          },
        ],
      };
      final work = SourceWork.fromJson('sample.one', {
        'id': 'w',
        'assets': [asset],
      });
      final swipes = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryVideo(
              registry,
              work,
              asset,
              active: true,
              onHorizontalSwipe: swipes.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      await tester.dragFrom(const Offset(450, 250), const Offset(-180, 0));
      await tester.pump();
      expect(swipes, [1]);
      await tester.drag(find.byTooltip('播放选项'), const Offset(-180, 0));
      await tester.pump();
      expect(swipes, [1]);
      await tester.tap(find.byTooltip('倍速'));
      await tester.pumpAndSettle();
      expect(find.text('2.0 倍'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('video viewer has one top action bar and no work arrow buttons', (
    tester,
  ) async {
    final registry = VideoFixture((await fixture()).store);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'v',
      'assets': [
        {
          'id': '0',
          'mediaKind': 'video',
          'mimeType': 'video/mp4',
          'variants': [
            {
              'id': 'original',
              'mimeType': 'video/mp4',
              'purposes': ['playback'],
            },
          ],
        },
      ],
    });
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: SourceMediaViewer(
            registry,
            work,
            0,
            sequence: GalleryWorkSequence.mixed([work.ref]),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(find.byTooltip('上一个作品'), findsNothing);
    expect(find.byTooltip('下一个作品'), findsNothing);
    expect(find.byTooltip('关闭查看器'), findsOneWidget);
    expect(find.byTooltip('播放选项'), findsOneWidget);
    expect(find.byTooltip('开启声音'), findsOneWidget);
    expect(
      tester.getCenter(find.byTooltip('播放选项')).dy,
      tester.getCenter(find.byTooltip('关闭查看器')).dy,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  testWidgets(
    'light-theme black video controls remain white and fit large text',
    (tester) async {
      final registry = VideoFixture((await fixture()).store);
      final asset = <String, dynamic>{
        'id': 'v',
        'mediaKind': 'video',
        'mimeType': 'video/mp4',
        'variants': [
          {
            'id': 'original',
            'mimeType': 'video/mp4',
            'purposes': ['playback'],
          },
        ],
      };
      final work = SourceWork.fromJson('sample.one', {
        'id': 'w',
        'assets': [asset],
      });
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            backgroundColor: Colors.black,
            body: GalleryVideo(registry, work, asset, active: true),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('倍速'));
      await tester.pumpAndSettle();
      expect(find.text('1.0 倍'), findsOneWidget);
      final context = tester.element(find.text('1.0 倍'));
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(
        DefaultTextStyle.of(context).style.color!.computeLuminance(),
        greaterThan(.7),
      );
      final textSize = tester.getSize(find.text('1.0 倍'));
      expect(textSize.width, greaterThan(56));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
