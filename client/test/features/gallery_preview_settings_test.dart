import 'package:wowgallery/plugins/gallery_preferences.dart';
import 'package:wowgallery/features/source_host/gallery_card_fields.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/browsing_experience_editor.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_library.dart';
import 'package:wowgallery/features/image_search/image_search_screen.dart';
import 'package:wowgallery/core/host_strings.dart';
import '../support/native_image_frames.dart';
import 'package:wowgallery/features/source_host/gallery_download_actions.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class PreviewRegistry extends FixtureRegistry {
  PreviewRegistry(super.store, this.file);
  SourceDescription? cardDescription;
  @override
  SourceDescription? cachedDescription(String id) =>
      cardDescription ?? super.cachedDescription(id);
  final File file;
  final requests = <AssetRef>[];
  Completer<File>? original;
  bool singleQuality = false;
  List<String>? declaredQualities;
  bool reservedGroupField = false;
  bool permissionAuth = false;
  SourceWork? customWork;
  final pendingPages = <String, Completer<File>>{};
  SourceWork get work =>
      customWork ??
      SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': '作品标题',
        'isFavorite': false,
        'creator': {'id': 'author', 'name': '很长很长的作者名称'},
        'assets': [
          for (final id in ['one', 'two']) {'id': id, 'width': 1, 'height': 1},
        ],
      });
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    requests.add(ref);
    if (pendingPages.containsKey(ref.id)) return pendingPages[ref.id]!.future;
    return ref.quality == 'original' && original != null
        ? original!.future
        : Future.value(file);
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'getWork') return work.data;
    if (op == 'related') return {'items': []};
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe') {
      if (permissionAuth) {
        result['auth'] = {'kind': 'permission', 'label': '访问授权'};
      }
      result['mediaQualities'] =
          declaredQualities ??
          (singleQuality ? ['original'] : ['medium', 'large', 'original']);
      result['operations'] = ['getWork', 'related', 'favorite'];
      result['actions'] = [
        {'id': 'related', 'label': '相关作品', 'page': true},
      ];
      result['settings'] = [
        {
          'key': 'private',
          'label': '默认私密',
          'type': 'boolean',
          'group': 'content',
        },
        {'key': 'token', 'label': '凭据', 'secret': true, 'group': 'account'},
        {'key': 'address', 'label': '连接地址', 'group': 'connection'},
        if (reservedGroupField)
          {'key': 'custom', 'label': '第三方字段', 'group': 'display'},
      ];
    }
    return result;
  }
}

class _UnavailableEditorRegistry extends PreviewRegistry {
  _UnavailableEditorRegistry(super.store, super.file);
  bool readerAccountRequested = false;
  SourceDescription? retainedDescription;

  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    return retainedDescription ??
        await super.descriptionFor(id, cancellation: cancellation);
  }

  @override
  Future<SourcePackage> package(String id) async {
    if (retainedDescription == null) return await super.package(id);
    throw const PluginExecutionException(
      'Synthetic unavailable editor package',
      code: 'disabled',
    );
  }

  @override
  Future<String?> readerAccount(
    String id,
    SourceDescription description,
  ) async {
    readerAccountRequested = true;
    return super.readerAccount(id, description);
  }
}

class _DeferredViewerDescription extends PreviewRegistry {
  _DeferredViewerDescription(super.store, super.file);
  final description = Completer<SourceDescription>();
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) => description.future;
}

Widget app(
  SourceRegistry registry,
  Widget child, {
  double scale = 1,
  GoRouter? router,
}) => ProviderScope(
  overrides: [
    sourceRegistryProvider.overrideWith((ref) async => registry),
    sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
    sourceBrandingProvider('sample.one').overrideWith(
      (ref) async => SourceBranding.fromJson({
        'color': '#0066FF',
        'light': {'foreground': '#1447E6', 'background': '#DBEAFE'},
      }),
    ),
  ],
  child: router == null
      ? MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: child,
        )
      : MaterialApp.router(routerConfig: router),
);

void main() {
  Directory? directory;
  late PreviewRegistry registry;
  setUp(() async {
    directory = null;
    // The host uses an immutable fixture so asynchronous codec reads do not
    // race deletion. Device test bundles do not include the test directory.
    var image = File('test/fixtures/gallery_preview.png');
    if (!await image.exists()) {
      final temporary = directory = await Directory.systemTemp.createTemp(
        'gallery-preview-test-',
      );
      image = File('${temporary.path}/preview.png');
      await image.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
        ),
      );
    }
    registry = PreviewRegistry((await fixture()).store, image);
  });
  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await directory?.delete(recursive: true);
  });

  test(
    'browse hints never override personal choices or change media policy',
    () async {
      const id = 'sample.one';
      final desc = registry.cardDescription = SourceDescription.fromJson({
        'presentation': {
          'browse': {
            'layoutPreset': 'editorial_masonry',
            'layoutConfig': {
              'layout': 'image',
              'columns': 2,
              'columnsLandscape': 4,
              'showTitle': false,
              'showDurationBadge': false,
              'spacingDp': 4,
              'tileRadius': 9000,
              'restrictedMask': true,
              'previewQuality': 'original',
              'longPressSaveDirect': true,
              'showTime': false,
            },
          },
          'work.card': {
            'blocks': [
              {
                'id': 'published',
                'type': 'date',
                'dataKey': 'postedAt',
                'defaultVisible': true,
              },
            ],
          },
        },
      });
      final field = galleryCardFields(desc).single;
      final gallery = registry.gallery;
      final first = gallery.display(id);
      expect(first['layout'], 'image');
      expect(first['columnsPortrait'], 2);
      expect(first['columnsLandscape'], 4);
      expect(first['spacingDp'], 4);
      expect(first['showTitle'], isFalse);
      expect(first['showVideoDuration'], isFalse);
      expect(galleryCardFieldVisible(field, first), isFalse);
      for (final key in [
        'tileRadius',
        'previewQuality',
        'restrictedMask',
        'longPressSaveDirect',
      ]) {
        expect(first[key], GalleryPreferences.defaults[key]);
      }
      await gallery.changeDefaults({
        'layout': 'list',
        'densityPortrait': 'compact',
        'showTitle': true,
        'showTime': true,
      });
      expect(gallery.display(id)['layout'], 'list');
      expect(gallery.display(id)['columnsPortrait'], 0);
      expect(gallery.display(id)['columnsLandscape'], 4);
      expect(gallery.display(id)['showTitle'], isTrue);
      expect(galleryCardFieldVisible(field, gallery.display(id)), isTrue);
      await gallery.changeDisplay(id, {
        'layout': 'grid',
        'showTitle': false,
        'showTime': false,
      });
      expect(gallery.display(id)['layout'], 'grid');
      expect(gallery.display(id)['showTitle'], isFalse);
      expect(galleryCardFieldVisible(field, gallery.display(id)), isFalse);
      await gallery.editCardComponent(id, 'field.published', true);
      expect(galleryCardFieldVisible(field, gallery.display(id)), isTrue);
      await gallery.setDisplay(id, 'showTime', false);
      expect(galleryCardFieldVisible(field, gallery.display(id)), isFalse);
    },
  );

  testWidgets(
    'declared video fields and duration persist from the canvas to the real card',
    (tester) async {
      final desc = registry.cardDescription = SourceDescription.fromJson({
        'playback': {'detailPresentation': 'video'},
        'presentation': {
          'work.card': {
            'blocks': [
              for (final (id, key, label) in [
                ('plays', 'stats.views', '播放量'),
                ('published', 'postedAt', '发布时间'),
                ('danmaku', 'stats.danmaku', '弹幕数'),
                ('likes', 'stats.likes', '点赞数'),
              ])
                {
                  'id': id,
                  'type': key == 'postedAt' ? 'date' : 'statistics',
                  'dataKey': key,
                  'label': label,
                  'defaultVisible': id != 'likes',
                },
            ],
          },
        },
      });
      const id = 'sample.one';
      final work = SourceWork.fromJson(id, {
        'id': 'clip',
        'type': 'video',
        'postedAt': '2025-01-03T12:00:00Z',
        'stats': {'views': 321, 'danmaku': 42, 'likes': 120},
        'assets': [
          {'id': 'part', 'mediaKind': 'video', 'durationMs': 103000},
        ],
      });
      await tester.pumpWidget(
        app(
          registry,
          CardCanvasEditorScreen(
            registry: registry,
            instanceId: id,
            description: desc,
            sampleIndex: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String value) => find.byKey(ValueKey(value));
      for (final name in [
        'field.plays',
        'field.published',
        'field.danmaku',
        'showVideoDuration',
      ]) {
        expect(key('canvas-el:$name'), findsOneWidget);
      }
      expect(key('canvas-el:showTime'), findsNothing);
      final palette = find.descendant(
        of: key('card-canvas-palette'),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        key('canvas-palette:field.likes'),
        160,
        scrollable: palette,
      );
      await tester.pumpAndSettle();
      expect(key('canvas-palette:field.likes').hitTestable(), findsOneWidget);
      await tester.tap(key('canvas-palette:field.likes'));
      await tester.pumpAndSettle();
      expect(key('canvas-el:field.likes'), findsOneWidget);
      await tester.ensureVisible(key('canvas-palette:field.plays'));
      await tester.pumpAndSettle();
      await tester.tap(key('canvas-palette:field.plays'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Remove').evaluate().isNotEmpty
            ? find.text('Remove')
            : find.text('确认移除'),
      );
      await tester.pumpAndSettle();
      expect(key('canvas-el:field.plays'), findsNothing);
      await registry.gallery.editCardComponent(
        id,
        'showVideoDuration',
        true,
        slot: CardSnapSlot.topLeft,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: key('canvas-slot:topLeft'),
          matching: key('canvas-el:showVideoDuration'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(width: 190, child: SourceWorkCard(registry, work)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('card-component:field.plays'), findsNothing);
      expect(find.text('321'), findsNothing);
      expect(key('card-component:field.likes'), findsOneWidget);
      expect(key('card-component:field.danmaku'), findsOneWidget);
      expect(key('card-component:field.published'), findsOneWidget);
      expect(
        find.descendant(
          of: key('card-slot:topLeft'),
          matching: find.text('1:43'),
        ),
        findsOneWidget,
      );
      await registry.gallery.editCardComponent(
        id,
        'field.danmaku',
        true,
        slot: CardSnapSlot.topRight,
      );
      for (final layout in ['grid', 'image', 'list', 'post', 'masonry']) {
        await registry.gallery.setDisplay(id, 'layout', layout);
        await tester.pumpAndSettle();
        expect(find.text('1:43'), findsOneWidget, reason: layout);
        expect(
          find.descendant(
            of: key('card-slot:topLeft'),
            matching: find.text('1:43'),
          ),
          findsOneWidget,
          reason: layout,
        );
        expect(
          find.descendant(
            of: key('card-slot:topRight'),
            matching: key('card-component:field.danmaku'),
          ),
          findsOneWidget,
          reason: layout,
        );
        expect(key('card-component:field.plays'), findsNothing, reason: layout);
        expect(tester.takeException(), isNull, reason: layout);
      }
      await registry.gallery.editCardComponent(id, 'showVideoDuration', false);
      await tester.pumpAndSettle();
      expect(find.text('1:43'), findsNothing);
      expect(registry.gallery.defaultDisplay['cardSlots'], isEmpty);
      await registry.gallery.resetDisplayKeys(id, {
        'cardSlots',
        'cardFields',
        'showVideoDuration',
      });
      await tester.pumpAndSettle();
      expect(find.text('321'), findsOneWidget);
      expect(key('card-component:field.likes'), findsNothing);
      expect(
        find.descendant(
          of: key('card-slot:bottomRight'),
          matching: find.text('1:43'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mixed timeline respects source and feed duration switches without a second footer',
    (tester) async {
      const id = 'sample.one';
      registry.cardDescription = SourceDescription.fromJson({
        'presentation': {
          'work.card': {
            'blocks': [
              {
                'id': 'published',
                'type': 'date',
                'dataKey': 'postedAt',
                'defaultVisible': true,
              },
            ],
          },
        },
      });
      final clip = SourceWork.fromJson(id, {
        'id': 'video',
        'type': 'video',
        'postedAt': '2026-03-18T04:04:00Z',
        'assets': [
          {'id': 'a', 'mediaKind': 'video', 'durationMs': 103000},
        ],
      });
      for (final (source, feed, visible) in [
        (true, true, true),
        (false, true, false),
        (true, false, false),
      ]) {
        await registry.gallery.setDisplay(id, 'showVideoDuration', source);
        await tester.pumpWidget(
          app(
            registry,
            Scaffold(
              body: CustomScrollView(
                slivers: [
                  SourceWorkSliver.mixed(
                    registry,
                    [clip],
                    imageBuilder: (_, _) =>
                        const ColoredBox(color: Colors.grey),
                    displayOverride: {
                      ...registry.gallery.defaultDisplay,
                      'layout': 'timeline',
                      'showMediaBadges': feed,
                    },
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('1:43'), visible ? findsOneWidget : findsNothing);
        expect(
          find.byKey(const ValueKey('card-component:field.published')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('default video card shows only one duration badge', (
    tester,
  ) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'branded-video',
      'assets': [
        {'id': 'part', 'mediaKind': 'video', 'durationMs': 103000},
      ],
    });
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: SizedBox(width: 280, child: SourceWorkCard(registry, work)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('video-card-duration-overlay')),
      findsOneWidget,
    );
    expect(find.text('1:43'), findsOneWidget);
    expect(find.byType(SourceMediaBadge), findsNothing);
    expect(find.byIcon(Icons.play_circle_outline), findsNothing);
  });

  testWidgets('video history recovers a cover from a compact stored asset', (
    tester,
  ) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'video:visited',
      'type': 'video',
      'title': 'Watched video',
      'assets': [
        {
          'id': 'part',
          'kind': 'http',
          'mediaKind': 'video',
          'thumbnailUrl': 'https://sample.example/cover.png',
          'width': 2,
          'height': 2,
        },
      ],
    });
    registry.customWork = work;
    await registry.gallery.record(work);
    final saved = jsonMaps(registry.gallery.local('sample.one')['history']);
    expect(jsonMaps(saved.single['assets']).single, {
      'id': 'part',
      'width': 2,
      'height': 2,
      'kind': 'http',
      'mediaKind': 'video',
    });

    final cover = find.descendant(
      of: find.byType(GalleryUnsupportedMedia),
      matching: find.byType(RawImage),
    );
    bool decoded() =>
        tester.widgetList<RawImage>(cover).any((image) => image.image != null);
    try {
      await tester.pumpWidget(
        app(registry, GalleryLibrary(registry, 'sample.one')),
      );
      final wait = Stopwatch()..start();
      while (!decoded() && wait.elapsed < const Duration(seconds: 2)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(decoded(), isTrue);
      expect(registry.requests.map((request) => request.quality).toSet(), {
        'thumbnail',
      });
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'image search waits for reader readiness and opens the current page',
    (tester) async {
      final reading = _DeferredViewerDescription(registry.store, registry.file);
      reading.packages.bundled['search-engine'] = SourcePackage(
        PluginManifest.fromJson({
          'id': 'search-engine',
          'name': 'Embedded Search',
          'version': '1.0.0',
          'sdkMajor': 1,
          'sdk': {'min': '1.22.0', 'maxExclusive': '2.0.0'},
          'entry': 'main.dart',
          'publisher': 'fixture',
          'role': 'imageSearch',
          'domains': ['search.example'],
          'permissions': ['http', 'upload'],
          'requiredHostCapabilities': [
            'imageSearch.service',
            'imageUpload.scoped',
            'imageSearch.providerMetadata',
          ],
          'imageSearchProvider': {
            'category': 'artwork',
            'delivery': 'structured',
            'status': 'verified',
            'verifiedAt': '2026-01-01',
            'website': 'https://search.example/',
          },
        }),
        "Future<dynamic> sourcePlugin(Map r) async => {'operations':['imageSearch']};",
      );
      await reading.store.save(
        const SourceInstance(
          id: 'search.one',
          pluginId: 'search-engine',
          name: '内嵌搜图',
          role: SourcePluginRole.imageSearch,
          enabled: true,
        ),
      );
      final description = await registry.descriptionFor('sample.one');
      addTearDown(() {
        if (!reading.description.isCompleted) {
          reading.description.complete(description);
        }
      });
      await tester.pumpWidget(app(reading, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(reading.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(reading, SourceMediaViewer(reading, reading.work, 1)),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      final search = find.ancestor(
        of: find.byTooltip(ht('hImageSearchTitle')),
        matching: find.byType(IconButton),
      );
      expect(search, findsOneWidget);
      expect(tester.widget<IconButton>(search).onPressed, isNull);
      reading.description.complete(description);
      await settleNativeImageFrames(tester, reading.file);
      expect(tester.widget<IconButton>(search).onPressed, isNotNull);
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.text('内嵌搜图引擎 · 第 2 页'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-search-engine-search.one')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('quick-image-search-go')));
      await tester.pumpAndSettle();
      final screen = tester.widget<SourceImageSearchScreen>(
        find.byType(SourceImageSearchScreen),
      );
      expect(screen.page, 1);
      expect(screen.work?.id, reading.work.id);
      expect(screen.initialEngineIds, ['search.one']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'missing editor package preserves declared HD and reader initialization',
    (tester) async {
      final reading = _UnavailableEditorRegistry(registry.store, registry.file);
      final description = await reading.descriptionFor('sample.one');
      // Reading metadata was accepted before optional editor discovery failed.
      reading.retainedDescription = description;
      expect(description.mediaQualities, ['medium', 'large', 'original']);
      await expectLater(
        reading.package(reading.store.find('sample.one').pluginId),
        throwsA(
          isA<PluginExecutionException>().having(
            (error) => error.code,
            'unavailable editor package',
            'disabled',
          ),
        ),
      );
      await tester.pumpWidget(app(reading, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(reading.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(reading, SourceMediaViewer(reading, reading.work, 1)),
      );
      await settleNativeImageFrames(tester, reading.file);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(reading.readerAccountRequested, isTrue);
      expect(find.byTooltip('查看高清原图'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tester.tap(find.byTooltip('查看高清原图'));
      await settleNativeImageFrames(tester, reading.file);
      expect(reading.requests.last.quality, 'original');
      expect(find.byTooltip('原图 · 点击返回高清预览'), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'post images open the ordinary viewer and return to the original body',
    (tester) async {
      registry.customWork = SourceWork.fromJson('sample.one', {
        ...registry.work.data,
        'contentKind': 'post',
        'description': 'Post body',
      });
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('阅读方式'), findsNothing);
      await tester.tap(find.byType(SourceImage).first);
      await tester.pump(const Duration(milliseconds: 400));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(find.text('阅读方式'), findsNothing);
      expect(find.text('漫画阅读'), findsNothing);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('关闭查看器'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(find.text('阅读方式'), findsNothing);
      await tester.scrollUntilVisible(
        find.textContaining('Post body', findRichText: true),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Post body', findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HD changes only the viewer, keeps page and preview during failure then retries',
    (tester) async {
      registry.original = Completer<File>();
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 1)),
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(registry.requests.where((r) => r.quality == 'original'), isEmpty);
      final before = registry.store.find('sample.one').navigation;
      await tester.tap(find.byTooltip('查看高清原图'));
      await tester.pump();
      expect(find.byTooltip('正在加载原图'), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      expect(registry.requests.last.quality, 'original');
      registry.original!.completeError(
        const FileSystemException('fixture original unavailable'),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byTooltip('重试所选画质'), findsOneWidget);
      expect(find.textContaining('所选画质加载失败'), findsOneWidget);
      ScaffoldMessenger.of(
        tester.element(find.byType(SourceMediaViewer)),
      ).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      registry.original = null;
      await tester.tap(find.byTooltip('重试所选画质'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byTooltip('原图 · 点击返回高清预览'), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
      final requestsBeforeToggle = registry.requests.length;
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('2/2'), findsNothing);
      expect(
        tester
            .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
            .pageController!
            .page,
        1,
      );
      expect(registry.requests.length, requestsBeforeToggle);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('2/2'), findsOneWidget);
      expect(registry.store.find('sample.one').navigation, before);
      await tester.tap(find.byTooltip('原图 · 点击返回高清预览'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byTooltip('查看高清原图'), findsOneWidget);
      expect(registry.store.find('sample.one').navigation, before);
      await tester.longPress(find.byType(Image).first);
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('保存图片 · 第 2 页'), findsNothing);
      expect(find.text('取消'), findsNothing);
      expect(find.text('选择页面保存'), findsOneWidget);
      expect(find.text('保存全部页面'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settleNativeImageFrames(tester, registry.file);
    },
  );

  testWidgets(
    'late original response cannot replace a newly selected default',
    (tester) async {
      registry.original = Completer<File>();
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 1)),
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('查看高清原图'));
      await tester.pump();
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenQuality',
        'medium',
      );
      await settleNativeImageFrames(tester, registry.file);
      registry.original!.complete(registry.file);
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byTooltip('查看高清原图'), findsOneWidget);
      expect(find.byIcon(Icons.hd_outlined), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
      expect(registry.requests.last.quality, 'medium');
    },
  );

  testWidgets('single-quality media never offers a fake HD switch', (
    tester,
  ) async {
    registry.singleQuality = true;
    await tester.pumpWidget(app(registry, const Scaffold()));
    await tester.runAsync(
      () => precacheImage(
        FileImage(registry.file),
        tester.element(find.byType(Scaffold)),
      ),
    );
    await tester.pumpWidget(
      app(registry, SourceMediaViewer(registry, registry.work, 0)),
    );
    await settleNativeImageFrames(tester, registry.file);
    expect(find.byTooltip('查看高清原图'), findsNothing);
    expect(find.byIcon(Icons.hd), findsNothing);
    expect(registry.requests.every((r) => r.quality == 'original'), isTrue);
  });

  testWidgets(
    'legacy quality defaults and declared single medium remain usable',
    (tester) async {
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenQuality',
        'large',
      );
      registry.declaredQualities = [];
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 0)),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(registry.requests.every((r) => r.quality == 'large'), isTrue);
      expect(find.byTooltip('查看高清原图'), findsNothing);
      await tester.pumpWidget(app(registry, const Scaffold()));
      registry.requests.clear();
      registry.declaredQualities = ['medium'];
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 0)),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(registry.requests.every((r) => r.quality == 'medium'), isTrue);
      expect(find.byTooltip('查看高清原图'), findsNothing);
    },
  );

  const wideCoverPng =
      'iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAEklEQVR4nGOUSznBAANMDEgAAB6UAU7PUFzsAAAAAElFTkSuQmCC';

  testWidgets(
    'unknown thumbnail dimensions do not allocate a full-size image',
    (tester) async {
      await tester.runAsync(
        () => registry.file.writeAsBytes(base64Decode(wideCoverPng)),
      );
      registry.customWork = SourceWork.fromJson('sample.one', {
        'id': 'unknown-dimensions',
        'assets': [
          {'id': 'one'},
        ],
      });
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          ResizeImage.resizeIfNeeded(600, null, FileImage(registry.file)),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                child: SourceArtwork(
                  registry,
                  registry.work,
                  quality: 'thumbnail',
                ),
              ),
            ),
          ),
        ),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(tester.getSize(find.byType(SourceArtwork)), const Size(200, 100));
      expect(
        PaintingBinding.instance.imageCache.containsKey(
          FileImage(registry.file),
        ),
        false,
      );
      expect(registry.requests.map((ref) => ref.quality), ['thumbnail']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'reentering masonry reserves the measured cover on its first frame',
    (tester) async {
      await tester.runAsync(
        () => registry.file.writeAsBytes(base64Decode(wideCoverPng)),
      );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'missing-size',
        'assets': [
          {'id': 'cover'},
        ],
      });
      Widget view() => app(
        registry,
        Scaffold(
          body: Align(
            child: SizedBox(
              width: 200,
              child: SourceArtwork(registry, work, quality: 'thumbnail'),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view());
      await settleNativeImageFrames(tester, registry.file);
      expect(tester.getSize(find.byType(SourceArtwork)).height, 100);
      await tester.pumpWidget(const SizedBox.shrink());
      final blocked = registry.pendingPages['cover'] = Completer<File>();
      await tester.pumpWidget(view());
      expect(tester.getSize(find.byType(SourceArtwork)).height, 100);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      registry.gallery.invalidate('sample.one');
      await tester.pumpWidget(view());
      expect(tester.getSize(find.byType(SourceArtwork)).height, 200);
      await tester.pumpWidget(const SizedBox.shrink());
      blocked.complete(registry.file);
    },
  );

  testWidgets(
    'a restored video without URLs asks for a thumbnail in a wide slot',
    (tester) async {
      final blocked = registry.pendingPages['cover'] = Completer<File>();
      final work = SourceWork.fromJson('sample.one', {
        'id': 'restored',
        'type': 'video',
        'assets': [
          {'id': 'cover', 'mediaKind': 'video'},
        ],
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: ThumbnailRecoveryScope(
              request: (_) {},
              pending: (_) => true,
              lookup: (_, _) async => null,
              child: Align(
                child: SizedBox(
                  width: 240,
                  child: SourceArtwork(registry, work, quality: 'medium'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(SourceArtwork)).height,
        closeTo(135, .01),
      );
      expect(registry.requests.single.quality, 'thumbnail');
      expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      blocked.complete(registry.file);
    },
  );

  testWidgets('card measures the selected cover without fetching a thumbnail', (
    tester,
  ) async {
    await tester.runAsync(
      () => registry.file.writeAsBytes(base64Decode(wideCoverPng)),
    );
    registry.customWork = SourceWork.fromJson('sample.one', {
      'id': 'unknown-dimensions',
      'assets': [
        {'id': 'one'},
      ],
    });
    await tester.pumpWidget(app(registry, const Scaffold()));
    await tester.runAsync(
      () => precacheImage(
        FileImage(registry.file),
        tester.element(find.byType(Scaffold)),
      ),
    );
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              child: SourceArtwork(registry, registry.work, quality: 'large'),
            ),
          ),
        ),
      ),
    );
    await settleNativeImageFrames(tester, registry.file);
    final size = tester.getSize(find.byType(SourceArtwork));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(registry.requests.map((ref) => ref.quality), ['large']);
    expect(size, const Size(200, 100));
  });

  testWidgets(
    'detail uses decoded proportions and preview always opens one clicked image',
    (tester) async {
      await tester.runAsync(
        () => registry.file.writeAsBytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAEklEQVR4nGOUSznBAANMDEgAAB6UAU7PUFzsAAAAAElFTkSuQmCC',
          ),
        ),
      );
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                child: SourceImage(
                  registry: registry,
                  ref: AssetRef(registry.work.ref, 'one', quality: 'large'),
                  asset: const {'width': 1, 'height': 1},
                  naturalSize: true,
                ),
              ),
            ),
          ),
        ),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(tester.getSize(find.byType(SourceImage)), const Size(200, 100));
      expect(registry.requests.length, 1);
      await tester.pumpWidget(app(registry, const Scaffold()));
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenLayout',
        'vertical',
      );
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 0)),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(ListView), findsNothing);
      expect(find.byType(PhotoViewGallery), findsOneWidget);
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 1)),
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('2/2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cached media retains a later clicked page despite an old vertical preference',
    (tester) async {
      registry.customWork = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [
          for (var i = 0; i < 5; i++) {'id': '$i', 'width': 1, 'height': 2},
        ],
      });
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenLayout',
        'vertical',
      );
      await tester.pumpWidget(
        app(registry, SourceMediaViewer(registry, registry.work, 2)),
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('3/5'), findsOneWidget);
      final gallery = tester.widget<PhotoViewGallery>(
        find.byType(PhotoViewGallery),
      );
      expect(gallery.pageController!.page, 2);
      expect(find.byType(ListView), findsNothing);
    },
  );

  testWidgets('late adjacent media cannot move the clicked page', (
    tester,
  ) async {
    registry.customWork = SourceWork.fromJson('sample.one', {
      'id': 'work',
      'assets': [
        for (var i = 0; i < 5; i++) {'id': '$i', 'width': 1, 'height': 2},
      ],
    });
    registry.pendingPages['0'] = Completer<File>();
    registry.pendingPages['1'] = Completer<File>();
    await tester.pumpWidget(app(registry, const Scaffold()));
    await tester.runAsync(
      () => precacheImage(
        FileImage(registry.file),
        tester.element(find.byType(Scaffold)),
      ),
    );
    await registry.gallery.setDisplay(
      'sample.one',
      'fullscreenLayout',
      'vertical',
    );
    await tester.pumpWidget(
      app(registry, SourceMediaViewer(registry, registry.work, 2)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(registry.requests.any((r) => r.id == '0'), isFalse);
    expect(registry.requests.any((r) => r.id == '1'), isTrue);
    registry.pendingPages['1']!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
    await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('3/5'), findsOneWidget);
    final gallery = tester.widget<PhotoViewGallery>(
      find.byType(PhotoViewGallery),
    );
    expect(gallery.pageController!.page, 2);
  });

  testWidgets(
    'unknown plugin groups cannot hide fields in host display pages',
    (tester) async {
      registry.reservedGroupField = true;
      await tester.pumpWidget(
        app(registry, const SourceSettings('sample.one')),
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.scrollUntilVisible(
        find.text('其他站点设置'),
        150,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('其他站点设置')),
        alignment: .3,
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tap(find.text('其他站点设置'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.enterText(find.byType(TextField), 'kept');
      await tester.tap(find.text('保存配置'));
      await settleNativeImageFrames(tester, registry.file);
      expect(registry.store.find('sample.one').config['custom'], 'kept');
    },
  );

  testWidgets('device permission settings do not imply a missing account', (
    tester,
  ) async {
    registry.permissionAuth = true;
    await tester.pumpWidget(app(registry, const SourceSettings('sample.one')));
    await settleNativeImageFrames(tester, registry.file);
    expect(find.text('设备访问授权'), findsOneWidget);
    expect(find.text('未登录'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('source-settings:account-header')),
    );
    await settleNativeImageFrames(tester, registry.file);
    expect(find.text('访问授权'), findsOneWidget);
    expect(find.text('退出当前账号'), findsNothing);
    expect(find.text('账号仅用于当前来源实例'), findsNothing);
  });

  testWidgets('multi-page saving is scrollable on landscape and large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () =>
                  showGallerySaveMenu(context, ref, registry, registry.work, 1),
              child: const Text('打开保存菜单'),
            ),
          ),
        ),
        scale: 1.6,
      ),
    );
    await tester.tap(find.text('打开保存菜单'));
    await settleNativeImageFrames(tester, registry.file);
    await tester.ensureVisible(find.text('保存全部页面'));
    expect(find.text('保存全部页面').hitTestable(), findsOneWidget);
    expect(find.text('保存图片 · 第 2 页'), findsNothing);
    expect(find.text('取消'), findsNothing);
    await tester.binding.handlePopRoute();
    await settleNativeImageFrames(tester, registry.file);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'detail removes redundant buttons and navigation strip, image long press keeps saving reachable',
    (tester) async {
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(registry.file),
          tester.element(find.byType(Scaffold)),
        ),
      );
      final sequence = GalleryWorkSequence('sample.one', [
        registry.work.ref,
        const WorkRef('sample.one', 'next'),
      ]);
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref, sequence: sequence)),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byTooltip('上一篇作品'), findsNothing);
      expect(find.textContaining('左右滑动切换'), findsNothing);
      expect(find.widgetWithText(TextButton, '相关作品'), findsNothing);
      expect(find.widgetWithText(FilledButton, '下载'), findsNothing);
      await tester.longPress(find.byType(SourceImage).first);
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('保存当前页'), findsOneWidget);
      expect(find.text('选择页面保存'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await settleNativeImageFrames(tester, registry.file);
    },
  );

  testWidgets(
    'source badge stays at the right edge and aligns with creator text',
    (tester) async {
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(
              width: 220,
              child: SourceWorkCard(registry, registry.work),
            ),
          ),
          scale: 1.5,
        ),
      );
      await settleNativeImageFrames(tester, registry.file);
      final badge = find.byType(SourceBrandBadge);
      final creator = find.text('很长很长的作者名称');
      final card = tester.getRect(find.byType(SourceWorkCard));
      expect(tester.getRect(badge).right, closeTo(card.right - 8, .1));
      expect(
        tester.getTopLeft(find.text('账号一')).dy,
        closeTo(tester.getTopLeft(creator).dy, .1),
      );
      expect(
        tester.getTopLeft(badge).dx,
        greaterThan(tester.getTopLeft(creator).dx),
      );
      expect(
        (tester.getTopLeft(badge).dy - tester.getTopLeft(creator).dy).abs(),
        lessThan(10),
      );
      final text = tester.widget<Text>(find.text('账号一'));
      expect(text.style!.color, const Color(0xff1447e6));
      await registry.gallery.setDisplay('sample.one', 'showCreator', false);
      await settleNativeImageFrames(tester, registry.file);
      expect(creator, findsNothing);
      expect(badge, findsOneWidget);
      expect(tester.getRect(badge).right, closeTo(card.right - 8, .1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'plugin settings groups save only their own fields and shared displays stay instance scoped',
    (tester) async {
      final verticalScrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      );
      final current = registry.store.find('sample.one');
      await registry.store.save(
        current.copyWith(config: {'address': 'original-address'}),
      );
      await tester.pumpWidget(
        app(registry, const SourceSettings('sample.one')),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('凭据'), findsNothing);
      await tester.tap(find.text('内容与操作'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.tap(find.byType(SwitchListTile));
      await tester.tap(find.text('保存配置'));
      await settleNativeImageFrames(tester, registry.file);
      expect(registry.store.find('sample.one').config, {
        'address': 'original-address',
        'private': true,
      });
      await tester.pageBack();
      await settleNativeImageFrames(tester, registry.file);
      await tester.scrollUntilVisible(
        find.text('列表与卡片'),
        150,
        scrollable: verticalScrollable,
      );
      await tester.tap(find.text('列表与卡片'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.tap(find.byKey(const ValueKey('feed-layout:grid')));
      await settleNativeImageFrames(tester, registry.file);
      expect(registry.gallery.display('sample.one')['layout'], 'grid');
      expect(registry.gallery.display('sample.two')['layout'], 'masonry');
      expect(find.text('图片密度'), findsNothing);
    },
  );

  testWidgets(
    'host settings expose working subpages and preserve download preferences',
    (tester) async {
      final verticalScrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      );
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(path: '/settings', builder: (_, __) => const HostSettings()),
          GoRoute(
            path: '/sources/:instance/settings',
            builder: (_, state) =>
                SourceSettings(state.pathParameters['instance']!),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        app(registry, const HostSettings(), router: router),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('外观与主题'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('备份与恢复'),
        120,
        scrollable: verticalScrollable,
      );
      expect(find.text('备份与恢复'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('下载与存储'),
        -120,
        scrollable: verticalScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('下载与存储')),
        alignment: .5,
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tap(find.text('下载与存储'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('同时下载数量'), findsOneWidget);
      await tester.tap(find.text('仅在非计费网络下载'));
      await settleNativeImageFrames(tester, registry.file);
      expect(
        registry.store.preferences.getBool('wowgallery_download_wifi_only'),
        true,
      );
      await tester.pageBack();
      await settleNativeImageFrames(tester, registry.file);
      await tester.scrollUntilVisible(
        find.text('浏览与阅读'),
        -120,
        scrollable: verticalScrollable,
      );
      await settleNativeImageFrames(tester, registry.file);
      await tester.tap(find.text('浏览与阅读'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('图片浏览'), findsOneWidget);
      expect(find.text('视频浏览'), findsOneWidget);
      expect(find.text('漫画浏览'), findsOneWidget);
      expect(find.text('列表与卡片'), findsOneWidget);
      await tester.tap(find.text('图片浏览'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.scrollUntilVisible(
        find.text('全屏默认画质'),
        150,
        scrollable: verticalScrollable,
      );
      expect(find.text('全屏默认画质'), findsOneWidget);
    },
  );

  test('GalleryPreferences validates cardSlotDirections strictly', () {
    expect(
      GalleryPreferences.validate({
        'cardSlotDirections': {
          'topLeft': 'vertical',
          'bottomRight': 'horizontal',
        },
      }),
      {
        'cardSlotDirections': {
          'topLeft': 'vertical',
          'bottomRight': 'horizontal',
        },
      },
    );
    expect(
      () => GalleryPreferences.validate({
        'cardSlotDirections': {'invalidSlot': 'vertical'},
      }),
      throwsFormatException,
    );
    expect(
      () => GalleryPreferences.validate({
        'cardSlotDirections': {'topLeft': 'diagonal'},
      }),
      throwsFormatException,
    );
  });

  testWidgets(
    'canvas editor toggles corner stacking direction between horizontal and vertical',
    (tester) async {
      const id = 'sample.one';
      await registry.gallery.editCardComponent(
        id,
        'showVideoViews',
        true,
        slot: CardSnapSlot.bottomLeft,
      );
      await registry.gallery.editCardComponent(
        id,
        'showVideoDanmaku',
        true,
        slot: CardSnapSlot.bottomLeft,
      );
      final desc = SourceDescription.fromJson(const {
        'operations': ['browse'],
        'playback': {'detailPresentation': 'video'},
      });
      await tester.pumpWidget(
        app(
          registry,
          CardCanvasEditorScreen(
            registry: registry,
            instanceId: id,
            description: desc,
            sampleIndex: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('canvas-slot-dir:bottomLeft'));
      final bottomLeftSlot = find.byKey(
        const ValueKey('canvas-slot:bottomLeft'),
      );
      expect(toggle, findsOneWidget);
      expect(
        find.descendant(of: bottomLeftSlot, matching: find.byType(Row)),
        findsWidgets,
      );
      final hA = tester.getCenter(
        find.byKey(const ValueKey('canvas-el:showVideoViews')),
      );
      final hB = tester.getCenter(
        find.byKey(const ValueKey('canvas-el:showVideoDanmaku')),
      );
      expect((hA.dy - hB.dy).abs(), lessThan(1.0));
      expect((hA.dx - hB.dx).abs(), greaterThan(10.0));

      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        cardSlotDirection(
          registry.gallery.display(id),
          CardSnapSlot.bottomLeft,
        ),
        CardSlotDirection.vertical,
      );
      expect(
        find.descendant(of: bottomLeftSlot, matching: find.byType(Column)),
        findsOneWidget,
      );
      final vA = tester.getCenter(
        find.byKey(const ValueKey('canvas-el:showVideoViews')),
      );
      final vB = tester.getCenter(
        find.byKey(const ValueKey('canvas-el:showVideoDanmaku')),
      );
      expect((vA.dy - vB.dy).abs(), greaterThan(10.0));

      // Verify GalleryCardView.withOverlays renders Column for vertical and Row for horizontal.
      final work = SourceWork.fromJson(id, {
        'id': 'dir-video',
        'type': 'video',
        'stats': {'views': 321, 'danmaku': 42},
        'assets': [
          {'id': 'part', 'mediaKind': 'video', 'durationMs': 103000},
        ],
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(width: 220, child: SourceWorkCard(registry, work)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('card-slot:bottomLeft')),
        findsOneWidget,
      );
      expect(
        tester.widget(find.byKey(const ValueKey('card-slot:bottomLeft'))),
        isA<Column>(),
      );

      await registry.gallery.setCardSlotDirection(
        id,
        CardSnapSlot.bottomLeft,
        CardSlotDirection.horizontal,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget(find.byKey(const ValueKey('card-slot:bottomLeft'))),
        isA<Row>(),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
