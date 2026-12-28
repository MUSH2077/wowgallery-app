import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/features/source_host/gallery_work_preview.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/features/source_host/gallery_inline_video.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/video_player_controls.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart'
    show SourceWorkCard;
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_card_preview_test.dart'
    show CardRegistry, cardApp, openCard, closeCard;
import 'gallery_video_resume_test.dart' show ResumePlatform;
import 'source_host_test.dart' show fixture;

class ClipPlatform extends ResumePlatform {
  int creates = 0, plays = 0, pauses = 0, releases = 0;
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    creates++;
    return super.createWithOptions(options);
  }

  final gains = <double>[];
  final playingGains = <double>[];
  double gain = 1;
  Duration position = Duration.zero;
  Completer<void>? disposeGate;
  bool rejectNextVolume = false;
  @override
  Future<void> play(int id) async {
    plays++;
    playingGains.add(gain);
  }

  @override
  Future<void> pause(int id) async {
    pauses++;
  }

  @override
  Future<void> setVolume(int id, double value) async {
    if (rejectNextVolume) {
      rejectNextVolume = false;
      throw StateError('Unable to reconfigure the preview engine');
    }
    gains.add(value);
    gain = value;
  }

  @override
  Future<Duration> getPosition(int id) async => position;
  @override
  Future<void> dispose(int id) async {
    releases++;
    await disposeGate?.future;
  }
}

class ClipRegistry extends CardRegistry {
  ClipRegistry(super.store);
  final sessions = <PlaybackSession>[];
  final openedVariants = <String?>[];
  final cancels = <PluginCancellation>[];
  Completer<void>? gate;
  bool fail = false, nonSeekable = false, playbackSupported = true;
  int descriptionReads = 0;
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    descriptionReads++;
    return SourceDescription.fromJson({
      'operations': ['resolveMedia'],
      if (playbackSupported)
        'playback': {
          'containers': ['video/mp4'],
        },
    });
  }

  @override
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) async {
    // Mirror the registry-owned capability boundary, without a UI preflight.
    final description = await descriptionFor(
      ref.work.instanceId,
      cancellation: cancellation,
    );
    if (!description.playback.supported) {
      throw const PluginExecutionException(
        '此插件尚未声明视频播放能力',
        code: 'unsupported',
      );
    }
    cancels.add(cancellation!);
    await gate?.future;
    if (fail) {
      throw const PluginExecutionException(
        'synthetic failure',
        code: 'network',
      );
    }
    final session = await PlaybackSession.open(
      http: Dio(),
      resourceUri: Uri.parse('https://synthetic.invalid/video'),
      mimeType: 'video/mp4',
      headers: const {},
      authorize: () async {},
      isCurrent: () => !cancellation.isCancelled,
      checkUri: (_) {},
    );
    if (nonSeekable) session.seekable = false;
    sessions.add(session);
    openedVariants.add(variantId ?? ref.variantId);
    return session;
  }
}

class _CatalogClipRegistry extends ClipRegistry {
  _CatalogClipRegistry(super.store);

  final readyToPrepareDetail = Completer<void>();

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async => switch (operation) {
    'describe' => {
      'operations': ['getWork', 'comments', 'formatChoices', 'resolveMedia'],
      'playback': {
        'formatsOperation': 'formatChoices',
        'containers': ['application/dash+xml', 'video/mp4'],
      },
      'actions': [
        {
          'id': 'comments',
          'page': true,
          'placement': 'body',
          'readOnly': true,
          'workIdPrefix': 'video:',
        },
      ],
    },
    _ => super.call(id, operation, parameters, cancellation: cancellation),
  };

  @override
  Future<SourceDescription> descriptionForPlayback(
    SourceWork loadedDetail,
    AssetRef ref, {
    PluginCancellation? cancellation,
  }) async {
    await readyToPrepareDetail.future;
    return super.descriptionForPlayback(
      loadedDetail,
      ref,
      cancellation: cancellation,
    );
  }

  @override
  Future<SourceMediaCatalog> mediaCatalogForPlayback(
    SourceWork loadedDetail,
    AssetRef ref, {
    PluginCancellation? cancellation,
  }) async => SourceMediaCatalog.fromJson({
    'workId': ref.work.id,
    'assetId': ref.id,
    'hasAudio': false,
    'videoFormats': [
      for (final height in [720, 1080])
        {
          'id': 'owned-avc-$height',
          'kind': 'video',
          'mimeType': 'video/mp4',
          'codecs': 'avc1.42000a',
          'width': height * 16 ~/ 9,
          'height': height,
          'hdrType': 'sdr',
        },
    ],
    'audioFormats': <Object>[],
  }, ref: ref);

  @override
  void checkMediaCatalogCurrent(SourceMediaCatalog catalog) {}

  @override
  Future<PlaybackSession> openSelectedPlayback(
    SourceMediaSelection selection, {
    bool automatic = false,
    PluginCancellation? cancellation,
  }) => openPlayback(selection.catalog.ref, cancellation: cancellation);
}

class _RouteClipRegistry extends ClipRegistry {
  _RouteClipRegistry(super.store, {required this.offerRoute});
  final bool offerRoute;
  final routeParts = <String?>[];
  int regularDetails = 0, liveCatalogs = 0;
  SourceWork? catalogDetail;
  String? catalogAsset;

  @override
  Future<({SourceWork work, SourceDescription? description})?>
  getWorkWithPlaybackDescription(
    WorkRef ref, {
    PluginCancellation? cancellation,
    String? initialPlaybackAssetId,
  }) async {
    routeParts.add(initialPlaybackAssetId);
    return offerRoute ? (work: complete!, description: null) : null;
  }

  @override
  Future<SourceWork> getWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
  }) async {
    regularDetails++;
    return complete!;
  }

  @override
  Future<SourceMediaCatalog> mediaCatalogForPlayback(
    SourceWork loadedDetail,
    AssetRef ref, {
    PluginCancellation? cancellation,
  }) async {
    catalogDetail = loadedDetail;
    catalogAsset = ref.id;
    throw const PluginExecutionException(
      'Synthetic format failure',
      code: 'network',
    );
  }

  @override
  Future<SourceMediaCatalog> mediaCatalog(
    AssetRef ref, {
    String? profileId,
    PluginCancellation? cancellation,
  }) async {
    liveCatalogs++;
    throw const PluginExecutionException(
      'Synthetic format failure',
      code: 'network',
    );
  }
}

SourceWork clipWork({
  bool loop = false,
  bool multi = false,
  bool multiVariant = false,
}) => SourceWork.fromJson('sample.one', {
  'id': 'clip',
  'title': 'Clip',
  'assets': [
    {
      'id': 'video',
      'mediaKind': loop ? 'animated_gif' : 'video',
      'mimeType': 'video/mp4',
      'loop': loop,
      'variants': [
        {
          'id': 'original',
          'mimeType': 'video/mp4',
          'purposes': ['playback'],
          'bitRate': 640000,
        },
        if (multiVariant)
          {
            'id': 'higher',
            'mimeType': 'video/mp4',
            'purposes': ['playback'],
            'bitRate': 2560000,
          },
      ],
    },
    if (multi) {'id': 'next', 'mimeType': 'image/png'},
  ],
});
Future<void> nativeTurn(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }
}

void main() {
  for (final (mode, offerRoute) in [
    ('playback', true),
    ('playback', false),
    ('cover', true),
  ]) {
    testWidgets(
      'partial preview resolves route video once ($mode, $offerRoute)',
      (tester) async {
        final registry = _RouteClipRegistry(
          (await fixture()).store,
          offerRoute: offerRoute,
        );
        addTearDown(registry.disposeCache);
        await registry.gallery.setDisplay(
          'sample.one',
          'videoPreviewMode',
          mode,
        );
        final work = SourceWork.fromJson('sample.one', {
          'id': 'clip',
          'type': 'video',
          'initialPlaybackAssetId': '1234',
          'mediaComplete': false,
          'assets': [
            {'id': 'cover', 'mediaKind': 'video'},
          ],
        });
        final loaded = registry.complete = SourceWork.fromJson('sample.one', {
          'id': work.id,
          'assets': [
            {'id': '1234', 'mediaKind': 'video', 'formatCatalog': true},
          ],
        });
        final session = GalleryWorkPreviewSession(registry, work);
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: GalleryWorkPreview(session))),
        );
        await tester.pump();
        await tester.pump();

        final playsPreview = mode == 'playback';
        expect(registry.routeParts, playsPreview ? ['1234'] : isEmpty);
        expect(registry.regularDetails, playsPreview && offerRoute ? 0 : 1);
        expect(registry.catalogDetail, playsPreview ? same(loaded) : isNull);
        expect(registry.catalogAsset, playsPreview ? '1234' : isNull);
        expect(registry.liveCatalogs, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final size in [const Size(320, 480), const Size(640, 160)]) {
    for (final incomplete in [false, true]) {
      testWidgets(
        'panoramic preview resizes for later video with usable controls at $size incomplete=$incomplete',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          final registry = ClipRegistry((await fixture()).store);
          addTearDown(registry.disposeCache);
          final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
          VideoPlayerPlatform.instance = platform;
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await nativeTurn(tester);
            VideoPlayerPlatform.instance = old;
          });
          await registry.gallery.setDisplay('sample.one', 'showTitle', false);
          await registry.gallery.setDisplay('sample.one', 'showCreator', false);
          await registry.gallery.setDisplay(
            'sample.one',
            'showSourceBadge',
            false,
          );
          final assets = [
            {
              'id': 'panorama',
              'width': 1000,
              'height': 100,
              'mimeType': 'image/png',
            },
            {...clipWork().assets.single, 'width': 1280, 'height': 720},
          ];
          final work = SourceWork.fromJson('sample.one', {
            'id': 'panoramic',
            'pageCount': 2,
            'assets': incomplete ? assets.take(1).toList() : assets,
          });
          if (incomplete) {
            registry.pendingDetail = Completer<Map<String, dynamic>>();
          }
          await cardApp(tester, registry, work);
          await openCard(tester);
          if (!incomplete) {
            final frame = tester.getSize(
              find.byKey(const Key('card-preview-media')),
            );
            expect(frame.width, lessThanOrEqualTo(size.width));
            expect(frame.height, greaterThan(0));
          }
          if (incomplete) {
            registry.pendingDetail!.complete({...work.data, 'assets': assets});
            await tester.pump();
            await tester.pump();
          }
          await tester.fling(
            find.byType(PageView),
            Offset(-size.width * .55, 0),
            800,
          );
          await tester.pumpAndSettle();
          await nativeTurn(tester);
          expect(tester.takeException(), isNull);
          expect(platform.plays, 1);
          final frame = tester.getSize(
            find.byKey(const Key('card-preview-media')),
          );
          final media = SourceMediaItem.fromJson(assets.last);
          expect(frame.width, lessThanOrEqualTo(size.width));
          expect(frame.height, lessThanOrEqualTo(size.height));
          expect(media.kind, SourceMediaKind.video);
          expect(find.byTooltip('重播预览'), findsNothing);
          expect(tester.takeException(), isNull);
          await closeCard(tester);
          await nativeTurn(tester);
          expect(registry.sessions.single.isClosed, isTrue);
          expect(platform.releases, 1);
        },
      );
    }
  }
  testWidgets('tapping a playing preview opens details after video release', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = ClipRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await nativeTurn(tester);
      VideoPlayerPlatform.instance = old;
    });
    var opened = 0;
    await cardApp(
      tester,
      registry,
      clipWork(),
      open: () {
        expect(registry.sessions.single.isClosed, isTrue);
        expect(platform.releases, 1);
        opened++;
      },
    );
    await tester.longPress(find.byType(SourceWorkCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(registry.sessions, isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    await nativeTurn(tester);
    expect(platform.plays, 1);
    expect(find.byTooltip('重播预览'), findsNothing);

    // The deck paints the video under IgnorePointer. Its viewport handles taps.
    final viewport = find
        .descendant(
          of: find.byKey(const Key('card-preview')),
          matching: find.byType(PageView),
        )
        .hitTestable();
    final media = tester.getRect(find.byKey(const Key('card-preview-media')));
    expect(media.contains(tester.getCenter(viewport)), isTrue);
    await tester.tap(viewport);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await nativeTurn(tester);
    expect(opened, 1);
    expect(find.byKey(const Key('card-preview')), findsNothing);
  });

  testWidgets('an incoming detail keeps its preview loan until visible', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final registry = _CatalogClipRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(registry.disposeCache);
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    GalleryVideoHandoff? handoff;
    addTearDown(() async {
      handoff?.close();
      await tester.pumpWidget(const SizedBox.shrink());
      await nativeTurn(tester);
      VideoPlayerPlatform.instance = old;
    });
    final navigation = GlobalKey<NavigatorState>();
    final clip = clipWork();
    final work = SourceWork.fromJson(clip.instanceId, {
      ...clip.data,
      'id': 'video:clip',
      'type': 'video',
      'assets': [
        {
          ...clip.assets.single,
          'formatCatalog': true,
          'width': 160,
          'height': 90,
        },
      ],
    });
    registry.complete = work;
    await cardApp(
      tester,
      registry,
      work,
      navigator: navigation,
      navigate: (data) {
        final loan = handoff = data.videoHandoff;
        expect(loan?.fromPreview, isTrue);
        navigation.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => ValueListenableBuilder(
              valueListenable: visible,
              builder: (_, visible, child) => Transform.translate(
                offset: visible ? Offset.zero : const Offset(1000, 0),
                child: child,
              ),
              child: SourceWorkDetail(
                work.ref,
                preview: data.preview,
                transition: data.transition,
                initialAssetId: data.initialAssetId,
                videoHandoff: loan,
              ),
            ),
          ),
        );
      },
    );
    await openCard(tester);
    await nativeTurn(tester);
    expect(platform.creates, 1);
    expect(registry.sessions, hasLength(1));
    await tester.tapAt(tester.getCenter(find.byType(PageView)));
    await tester.pump();
    await nativeTurn(tester);
    await tester.pump(const Duration(milliseconds: 350));
    await nativeTurn(tester);
    expect(find.byType(GalleryInlineVideo), findsOneWidget);
    expect(find.byType(VideoPlayerControls), findsNothing);
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await nativeTurn(tester);
    expect(
      tester.widget<GalleryVideo>(find.byType(GalleryVideo)).active,
      isTrue,
    );
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await nativeTurn(tester);
    expect(
      tester.widget<GalleryVideo>(find.byType(GalleryVideo)).active,
      isFalse,
    );
    registry.readyToPrepareDetail.complete();
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await nativeTurn(tester);
    expect(find.byType(VideoPlayerControls), findsOneWidget);
    expect(platform.creates, 1);
    expect(platform.releases, 0);
    expect(registry.sessions.single.isClosed, isFalse);
    expect(platform.plays, 2);
    final controls = tester.widget<VideoPlayerControls>(
      find.byType(VideoPlayerControls),
    );
    expect(controls.player.value?.isPlaying, isTrue);
    expect(controls.qualityLabel, '720p');
    await tester.pump(const Duration(milliseconds: 160));
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await nativeTurn(tester);
    expect(
      tester.widget<GalleryVideo>(find.byType(GalleryVideo)).active,
      isFalse,
    );
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await nativeTurn(tester);
    expect(
      tester.widget<GalleryVideo>(find.byType(GalleryVideo)).active,
      isFalse,
    );
    navigation.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await nativeTurn(tester);
    expect(platform.releases, 1);
    expect(registry.sessions.single.isClosed, isTrue);
    handoff?.close();
  });

  testWidgets('pending video cover keeps the resolved preview frame', (
    tester,
  ) async {
    final registry = ClipRegistry((await fixture()).store)
      ..pendingDetail = Completer<Map<String, dynamic>>();
    addTearDown(registry.disposeCache);
    await registry.gallery.setDisplay(
      'sample.one',
      'videoPreviewMode',
      'cover',
    );
    final work = clipWork();
    final complete = {
      ...work.data,
      'assets': [
        {...work.assets.single, 'width': 1280, 'height': 720},
      ],
    };
    final pending = SourceWork.fromJson('sample.one', {
      ...complete,
      'mediaComplete': false,
    });
    await cardApp(tester, registry, pending);
    await openCard(tester);
    final bounds = find.byKey(const Key('card-preview'));
    final before = tester.getRect(bounds);
    registry.pendingDetail!.complete(complete);
    await tester.pumpAndSettle();
    expect(tester.getRect(bounds), before);
    await closeCard(tester);
  });

  for (final reuse in [true, false]) {
    testWidgets('file preview starts detail playback (reused=$reuse)', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final work = clipWork(multiVariant: true);
      final registry = ClipRegistry((await fixture()).store)..complete = work;
      addTearDown(registry.disposeCache);
      final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await nativeTurn(tester);
        VideoPlayerPlatform.instance = old;
      });
      final navigation = GlobalKey<NavigatorState>();
      await cardApp(
        tester,
        registry,
        work,
        navigator: navigation,
        navigate: (data) {
          expect(data.videoHandoff?.fromPreview, isTrue);
          navigation.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => SourceWorkDetail(
                work.ref,
                preview: data.preview,
                transition: data.transition,
                initialAssetId: data.initialAssetId,
                videoHandoff: data.videoHandoff,
              ),
            ),
          );
        },
      );
      await openCard(tester);
      await nativeTurn(tester);
      expect(registry.openedVariants, ['original']);
      expect(platform.plays, 1);
      platform.rejectNextVolume = !reuse;
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await nativeTurn(tester);
      await nativeTurn(tester);
      final controls = tester.widget<VideoPlayerControls>(
        find.byType(VideoPlayerControls),
      );
      expect(
        controls.player.value?.isPlaying,
        isTrue,
        reason:
            'variant=${controls.player.variantId}, opened=${registry.openedVariants}, '
            'play=${platform.plays}, created=${platform.creates}, '
            'loading=${controls.player.loading}, failure=${controls.player.error}',
      );
      expect(platform.plays, 2);
      expect(platform.creates, reuse ? 1 : 2);
      expect(registry.openedVariants, ['original', if (!reuse) 'higher']);
      expect(controls.player.variantId, reuse ? 'original' : 'higher');
      navigation.currentState!.pop();
      await tester.pumpAndSettle();
      await nativeTurn(tester);
      expect(registry.sessions.every((session) => session.isClosed), isTrue);
    });
  }

  for (final supported in [true, false]) {
    testWidgets(
      'preview delegates one live capability check to playback supported=$supported',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final registry = ClipRegistry((await fixture()).store)
          ..playbackSupported = supported;
        addTearDown(registry.disposeCache);
        final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
        VideoPlayerPlatform.instance = platform;
        final session = GalleryWorkPreviewSession(registry, clipWork());
        addTearDown(() async {
          unawaited(session.close());
          await tester.pumpWidget(const SizedBox.shrink());
          await nativeTurn(tester);
          VideoPlayerPlatform.instance = old;
        });
        // Mount the preview directly: action-menu declarations are an independent
        // parallel read and must not be counted as playback preparation.
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: GalleryWorkPreview(session))),
        );
        await nativeTurn(tester);
        expect(registry.descriptionReads, 1);
        expect(platform.creates, supported ? 1 : 0);
        expect(platform.plays, supported ? 1 : 0);
        expect(registry.sessions.length, supported ? 1 : 0);
        if (!supported) {
          expect(find.textContaining('此插件尚未声明视频播放能力'), findsOneWidget);
        }
        var closed = false;
        unawaited(session.close().then((_) => closed = true));
        await tester.pumpWidget(const SizedBox.shrink());
        await nativeTurn(tester);
        expect(
          closed,
          isTrue,
          reason: 'Preview close must finish after native teardown',
        );
        expect(platform.releases, supported ? 1 : 0);
        expect(registry.sessions.every((s) => s.isClosed), isTrue);
      },
    );
  }

  for (final kind in ['video', 'mp4-gif']) {
    testWidgets(
      '$kind card uses silent bounded controller and close releases actual session without progress',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final registry = ClipRegistry((await fixture()).store);
        addTearDown(registry.disposeCache);
        final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
        VideoPlayerPlatform.instance = platform;
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await nativeTurn(tester);
          VideoPlayerPlatform.instance = old;
        });
        final before = registry.store.preferences
            .getKeys()
            .where((k) => k.contains('video'))
            .toSet();
        await cardApp(tester, registry, clipWork(loop: kind == 'mp4-gif'));
        expect(registry.sessions, isEmpty);
        expect(platform.plays, 0);
        await openCard(tester);
        await nativeTurn(tester);
        expect(platform.plays, 1);
        expect(platform.playingGains.every((v) => v == 0), isTrue);
        expect(registry.sessions.length, 1);
        await closeCard(tester);
        await nativeTurn(tester);
        expect(registry.cancels.single.isCancelled, isTrue);
        expect(registry.sessions.single.isClosed, isTrue);
        expect(platform.releases, 1);
        expect(
          registry.store.preferences
              .getKeys()
              .where((k) => k.contains('video'))
              .toSet(),
          before,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  for (final action in ['close', 'page', 'background']) {
    testWidgets(
      'video $action while open is pending closes late transport without creating player',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final registry = ClipRegistry((await fixture()).store)
          ..gate = Completer<void>();
        addTearDown(registry.disposeCache);
        final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
        VideoPlayerPlatform.instance = platform;
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await nativeTurn(tester);
          VideoPlayerPlatform.instance = old;
        });
        await cardApp(tester, registry, clipWork(multi: true));
        await openCard(tester);
        expect(registry.cancels.length, 1);
        if (action == 'close') await closeCard(tester);
        if (action == 'page') {
          await tester.drag(find.byType(PageView), const Offset(-400, 0));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
        }
        if (action == 'background') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
        }
        expect(registry.cancels.single.isCancelled, isTrue);
        registry.gate!.complete();
        await nativeTurn(tester);
        expect(registry.sessions.single.isClosed, isTrue);
        expect(platform.plays, 0);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await nativeTurn(tester);
      },
    );
  }
  testWidgets(
    'video error retains actions and explicit retry opens one new session',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = ClipRegistry((await fixture()).store)..fail = true;
      addTearDown(registry.disposeCache);
      final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() async {
        if (platform.disposeGate != null &&
            !platform.disposeGate!.isCompleted) {
          platform.disposeGate!.complete();
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await nativeTurn(tester);
        VideoPlayerPlatform.instance = old;
      });
      await cardApp(tester, registry, clipWork());
      await openCard(tester);
      await nativeTurn(tester);
      expect(find.byTooltip('作品入库'), findsOneWidget);
      expect(platform.plays, 0);
      registry.fail = false;
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('card-preview')),
          matching: find.text('重试'),
        ),
      );
      await nativeTurn(tester);
      expect(registry.cancels.length, 2);
      expect(platform.plays, 1);
      await closeCard(tester);
      await nativeTurn(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'regression nonseekable clip replay reopens from zero instead of continuing at five',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = ClipRegistry((await fixture()).store)
        ..nonSeekable = true;
      addTearDown(registry.disposeCache);
      final old = VideoPlayerPlatform.instance, platform = ClipPlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await nativeTurn(tester);
        VideoPlayerPlatform.instance = old;
      });
      await cardApp(tester, registry, clipWork());
      await openCard(tester);
      await nativeTurn(tester);
      platform.position = const Duration(seconds: 5);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      await nativeTurn(tester);
      expect(registry.sessions.length, 2);
      expect(registry.sessions.first.isClosed, isTrue);
      expect(find.byTooltip('重播预览'), findsNothing);
      await closeCard(tester);
      await nativeTurn(tester);
    },
  );
  for (final trigger in [
    'repeated-close',
    'open',
    'page-then-open',
    'detail-while-releasing',
  ]) {
    testWidgets(
      'regression $trigger coordinates pending native release with navigation',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final registry = ClipRegistry((await fixture()).store);
        addTearDown(registry.disposeCache);
        final old = VideoPlayerPlatform.instance,
            platform = ClipPlatform()..disposeGate = Completer<void>();
        VideoPlayerPlatform.instance = platform;
        addTearDown(() async {
          if (!platform.disposeGate!.isCompleted) {
            platform.disposeGate!.complete();
          }
          await tester.pumpWidget(const SizedBox.shrink());
          await nativeTurn(tester);
          VideoPlayerPlatform.instance = old;
        });
        var opened = 0;
        final insideGallery = trigger == 'detail-while-releasing';
        await cardApp(
          tester,
          registry,
          clipWork(multi: true),
          open: insideGallery ? null : () => opened++,
          navigate: insideGallery
              ? (data) {
                  expect(data.videoHandoff, isNull);
                  expect(registry.sessions.single.isClosed, isFalse);
                  data.transition?.dispose();
                  opened++;
                }
              : null,
        );
        await openCard(tester);
        await nativeTurn(tester);
        if (trigger == 'repeated-close') {
          final session = tester
              .widget<GalleryWorkPreview>(find.byType(GalleryWorkPreview))
              .session;
          var a = false, b = false;
          unawaited(session.close().then((_) => a = true));
          unawaited(session.close().then((_) => b = true));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          expect(a, isFalse);
          expect(b, isFalse);
          platform.disposeGate!.complete();
          await nativeTurn(tester);
          expect(a, isTrue);
          expect(b, isTrue);
        } else {
          if (trigger == 'page-then-open' || insideGallery) {
            await tester.fling(
              find.byType(PageView),
              const Offset(-300, 0),
              850,
            );
            await tester.pumpAndSettle();
            expect(find.text('2 / 2 P'), findsOneWidget);
          }
          await tester.tap(find.byKey(const Key('card-preview-open')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await nativeTurn(tester);
          expect(
            opened,
            insideGallery ? 1 : 0,
            reason: 'Only an external open callback must wait for release',
          );
          platform.disposeGate!.complete();
          await nativeTurn(tester);
          expect(opened, 1);
        }
        expect(registry.sessions.single.isClosed, isTrue);
      },
    );
  }
}
