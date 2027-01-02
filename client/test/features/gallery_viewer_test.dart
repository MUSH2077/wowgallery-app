import 'package:wowgallery/shared/widgets/wow_containers.dart';
import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view_gallery.dart';
import 'package:photo_view/photo_view.dart';
import 'package:wowgallery/shared/widgets/cover_backdrop.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/plugins/reader_progress.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/features/source_host/gallery_continuous_reader.dart';
import 'package:wowgallery/features/source_host/gallery_reader_layout.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_fullscreen.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;
import '../support/native_image_frames.dart';

class ViewerRegistry extends FixtureRegistry {
  ViewerRegistry(super.store, this.file);
  final File file;
  final qualities = <String>[];
  final assets = <String>[];
  final mediaHints = <Map<String, dynamic>?>[];
  bool saver = false, descriptionFails = false;
  Completer<SourceDescription>? descriptionGate;
  Completer<File>? originalGate;
  late final cache = HostCacheManager(file.parent)
    ..register(file, CacheCategory.browsing);
  @override
  bool Function() get dataSaver =>
      () => saver;
  @override
  CacheLease retainMedia(File file) => cache.retain(file);
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) {
    if (descriptionFails) {
      throw const PluginExecutionException('Fixture', code: 'network');
    }
    return descriptionGate?.future ??
        super.descriptionFor(id, cancellation: cancellation);
  }

  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) async {
    qualities.add(ref.quality);
    assets.add(ref.id);
    mediaHints.add(hint);
    if (ref.quality == 'original' && originalGate != null) {
      return originalGate!.future;
    }
    return file;
  }
}

class _SharingViewerRegistry extends ViewerRegistry {
  _SharingViewerRegistry(super.store, super.file);
  @override
  Future<HostCacheManager> prepareCache() async => cache;
}

void main({Future<void> Function(WidgetTester, String)? capture}) {
  late Directory directory;
  late ViewerRegistry registry;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('wowgallery-viewer-');
    final file = await File(
      '${directory.path}/image.png',
    ).writeAsBytes(img.encodePng(img.Image(width: 40, height: 80)));
    registry = ViewerRegistry((await fixture()).store, file);
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  testWidgets(
    'comment images start at the selected attachment and keep its resource hint',
    (tester) async {
      registry.saver = true;
      final attachments = [
        for (var index = 0; index < 2; index++)
          {
            'id': 'picture-$index',
            'mimeType': 'image/png',
            'thumbnailResource': {
              'kind': 'http',
              'locator': 'https://example.com/$index.png',
              'mimeType': 'image/png',
            },
          },
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => openCommentImageViewer(
                    context,
                    registry,
                    const WorkRef('sample.one', 'reply'),
                    attachments,
                    1,
                  ),
                  child: const Text('Open attachments'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open attachments'));
      await tester.pump();
      await tester.runAsync(() async {
        await tester.pump(const Duration(milliseconds: 300));
      });
      await tester.pump();
      final viewer = find.byType(SourceMediaViewer);
      expect(tester.widget<SourceMediaViewer>(viewer).initial, 1);
      expect(registry.assets, ['picture-1']);
      expect(registry.qualities, ['thumbnail']);
      expect(registry.mediaHints.single, attachments[1]['thumbnailResource']);
      expect(find.byType(PhotoViewGallery), findsOneWidget);
      Navigator.of(tester.element(viewer)).pop();
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(find.text('Open attachments'), findsOneWidget);
    },
  );

  Future<void> open(
    WidgetTester tester, {
    int initial = 0,
    int height = 800,
    int imageWidth = 400,
    double width = 400,
    double viewportHeight = 600,
    double textScale = 1,
    Brightness brightness = Brightness.light,
    int pageCount = 3,
    bool resume = false,
    bool dimensions = true,
    bool whiteImage = false,
    bool settle = true,
    List<Object?>? altTexts,
    bool mixedMedia = false,
    bool jpeg = false,
    bool revealControls = true,
    String workType = 'illust',
    SourceDownloadQueue? queue,
  }) async {
    tester.view.physicalSize = Size(width, viewportHeight);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'work',
      'type': workType,
      'assets': [
        for (var i = 0; i < pageCount; i++)
          {
            'id': '$i',
            if (mixedMedia && i == pageCount - 1) 'mimeType': 'video/mp4',
            if (altTexts != null && i < altTexts.length) 'altText': altTexts[i],
            if (dimensions) 'width': imageWidth,
            if (dimensions) 'height': height,
          },
      ],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
          if (queue != null)
            sourceDownloadsProvider.overrideWith((ref) async => queue),
        ],
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => SourceScaffold(
              title: 'detail',
              immersive: true,
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SourceMediaViewer(
                      registry,
                      work,
                      initial,
                      resume: resume,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() {
      final pixels = img.Image(width: imageWidth * 2, height: height * 2);
      if (whiteImage) {
        for (var y = 0; y < pixels.height; y++) {
          for (var x = 0; x < pixels.width; x++) {
            pixels.setPixelRgb(x, y, 255, 255, 255);
          }
        }
      }
      return registry.file.writeAsBytes(
        jpeg ? img.encodeJpg(pixels) : img.encodePng(pixels),
      );
    });
    await tester.runAsync(
      () => precacheImage(
        FileImage(registry.file),
        tester.element(find.text('open')),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    if (settle) await settleNativeImageFrames(tester, registry.file);
    if (revealControls) {
      await tester.tapAt(Offset(width / 2, 300));
      // Allow double-tap disambiguation (300ms) + floating pill slide-in (200ms).
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('paged manga restores the visible page as well as the counter', (
    tester,
  ) async {
    final progress = ReaderProgressStore(registry.store.preferences);
    await progress.save(
      'sample.one',
      'anonymous',
      'work',
      const ReaderPosition('1', 1, 0),
    );
    await open(tester, workType: 'manga', resume: true);
    final pager = tester.widget<PageView>(
      find.descendant(
        of: find.byType(PhotoViewGallery),
        matching: find.byType(PageView),
      ),
    );
    expect(pager.controller!.page, 1);
    expect(find.text('2/3'), findsOneWidget);
    pager.controller!.jumpToPage(2);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(progress.read('sample.one', 'anonymous', 'work')?.index, 2);
  });

  for (final jpeg in [false, true]) {
    testWidgets(
      'viewer shares extensionless ${jpeg ? 'JPEG' : 'PNG'} with the actual image MIME',
      (tester) async {
        final file = File('${directory.path}/source-media-no-extension');
        registry = _SharingViewerRegistry(registry.store, file);
        const channel = MethodChannel('dev.fluttercommunity.plus/share');
        final calls = <MethodCall>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return '';
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await open(
          tester,
          initial: 1,
          jpeg: jpeg,
          revealControls: false,
          viewportHeight: 420,
        );
        await tester.longPress(find.byType(PhotoViewGallery));
        await tester.pumpAndSettle();
        final share = find.text(ht('hShareCurrentImage202'));
        expect(share, findsOneWidget);
        // The grouped sheet scrolls on short screens and Android insets.
        await tester.ensureVisible(share);
        await tester.pumpAndSettle();
        expect(share.hitTestable(), findsOneWidget);
        await tester.tap(share.hitTestable());
        for (var i = 0; i < 30 && calls.isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(calls, hasLength(1));
        final args = calls.single.arguments as Map;
        expect(calls.single.method, 'share');
        expect(args['paths'], [file.path]);
        expect(args['mimeTypes'], [jpeg ? 'image/jpeg' : 'image/png']);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'embedded image search quick sheet replaces web helper and preserves current page',
    (tester) async {
      await registry.store.save(
        registry.store
            .find('sample.one')
            .copyWith(
              config: {
                'bookmarkAfterDownload': true,
                'followCreatorAfterDownload': true,
              },
            ),
      );
      await open(tester, initial: 1);
      final mediaBefore = List.of(registry.assets);
      expect(find.byTooltip(ht('hWebSearchTitle')), findsNothing);
      final searchButton = find.byKey(
        const ValueKey('viewer_embedded_image_search'),
      );
      expect(searchButton, findsOneWidget);
      await tester.tap(searchButton);
      await tester.pumpAndSettle();
      expect(find.text('内嵌搜图引擎 · 第 2 页'), findsOneWidget);
      expect(find.text('尚未安装内嵌搜图引擎'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('web-search-save-current')),
        findsNothing,
      );
      expect(registry.calls, isNot(contains('favorite')));
      expect(registry.calls, isNot(contains('follow')));
      expect(registry.assets, mediaBefore);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
            .pageController!
            .page,
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ALT shows the current image original text and copies it', (
    tester,
  ) async {
    const description = '  Author text\n作者原文 <not markup>  ';
    final semantics = tester.ensureSemantics();
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    try {
      await open(tester, altTexts: [description]);
      expect(find.semantics.byLabel('图片描述（ALT）'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
    final requests = registry.qualities.length;
    await tester.tap(find.text('ALT'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, description), findsOneWidget);
    await tester.tap(find.text('复制描述'));
    await tester.pump();
    expect(copied, [description]);
    expect(registry.qualities.length, requests);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ALT follows paging and ignores a late previous-quality load', (
    tester,
  ) async {
    await registry.gallery.setDisplay(
      'sample.one',
      'fullscreenQuality',
      'large',
    );
    await open(tester, altTexts: ['first', 'second', '  ']);
    registry.originalGate = Completer<File>();
    await registry.gallery.setDisplay(
      'sample.one',
      'fullscreenQuality',
      'original',
    );
    await tester.pump();
    expect(registry.qualities.last, 'original');
    final gallery = tester.widget<PhotoViewGallery>(
      find.byType(PhotoViewGallery),
    );
    gallery.pageController!.jumpToPage(1);
    await settleNativeImageFrames(tester, registry.file);
    registry.originalGate!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
    await tester.tap(find.text('ALT'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, 'second'), findsOneWidget);
    expect(find.widgetWithText(SelectableText, 'first'), findsNothing);
    Navigator.of(tester.element(find.byType(SelectableText))).pop();
    await tester.pumpAndSettle();
    tester
        .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
        .pageController!
        .jumpToPage(2);
    await settleNativeImageFrames(tester, registry.file);
    expect(find.text('ALT'), findsNothing);
  });

  testWidgets(
    'ALT omits missing or invalid values and long text scrolls at large scale',
    (tester) async {
      final description = List.generate(100, (i) => '原文第 $i 行').join('\n');
      await open(
        tester,
        initial: 2,
        width: 320,
        textScale: 2,
        altTexts: [null, 42, description],
      );
      await tester.tap(find.text('ALT'));
      await tester.pumpAndSettle();
      final scroll = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(scroll, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(
              find
                  .descendant(of: scroll, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .pixels,
        greaterThan(0),
      );
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byType(SelectableText))).pop();
      await tester.pumpAndSettle();
      for (final index in [0, 1]) {
        tester
            .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
            .pageController!
            .jumpToPage(index);
        await settleNativeImageFrames(tester, registry.file);
        expect(find.text('ALT'), findsNothing);
      }
    },
  );

  testWidgets('account changes dismiss the ALT description with the viewer', (
    tester,
  ) async {
    await open(tester, altTexts: ['private description']);
    await tester.tap(find.text('ALT'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(SelectableText, 'private description'),
      findsOneWidget,
    );
    await registry.invalidateAccount('sample.one');
    await settleNativeImageFrames(tester, registry.file);
    expect(find.byType(SourceMediaViewer), findsNothing);
    expect(
      find.widgetWithText(SelectableText, 'private description'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mixed media account invalidation dismisses ALT and blocks new copies',
    (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester, mixedMedia: true, altTexts: ['mixed image ALT']);
      final work = tester
          .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
          .work;
      expect(staticImageWork(work), isFalse);
      await tester.tap(find.text('ALT'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(SelectableText, 'mixed image ALT'),
        findsOneWidget,
      );
      await tester.tap(find.text('复制描述'));
      await tester.pump();
      expect(copied, ['mixed image ALT']);
      final copy = tester
          .widget<TextButton>(find.widgetWithText(TextButton, '复制描述'))
          .onPressed!;
      final selectable = find.byType(SelectableText);
      final editable = tester.state<EditableTextState>(
        find.descendant(of: selectable, matching: find.byType(EditableText)),
      );
      editable.selectAll(SelectionChangedCause.toolbar);
      await tester.pump();
      final menu =
          tester.widget<SelectableText>(selectable).contextMenuBuilder!(
                tester.element(selectable),
                editable,
              )
              as AdaptiveTextSelectionToolbar;
      final selectionCopy = menu.buttonItems!
          .firstWhere((item) => item.type == ContextMenuButtonType.copy)
          .onPressed!;
      selectionCopy();
      await tester.pump();
      expect(copied, ['mixed image ALT', 'mixed image ALT']);
      editable.selectAll(SelectionChangedCause.toolbar);
      await tester.pump();
      await registry.invalidateAccount('sample.one');
      // A queued callback must not copy old content before the dismissal frame.
      copy();
      selectionCopy();
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(find.byType(SelectableText), findsNothing);
      expect(find.text('复制描述'), findsNothing);
      expect(copied, ['mixed image ALT', 'mixed image ALT']);
      expect(
        ReaderProgressStore(
          registry.store.preferences,
        ).read('sample.one', 'anonymous', 'work'),
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing viewer releases every decoded image handle', (
    tester,
  ) async {
    final outstanding = <ui.Image>{};
    var created = 0;
    final previousCreate = ui.Image.onCreate;
    final previousDispose = ui.Image.onDispose;
    ui.Image.onCreate = (image) {
      previousCreate?.call(image);
      if (image.width == 800 && image.height == 1600) {
        outstanding.add(image);
        created++;
      }
    };
    ui.Image.onDispose = (image) {
      outstanding.remove(image);
      previousDispose?.call(image);
    };
    addTearDown(() {
      ui.Image.onCreate = previousCreate;
      ui.Image.onDispose = previousDispose;
      for (final image in outstanding) {
        image.dispose();
      }
    });
    await open(tester);
    expect(created, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
    await settleNativeImageFrames(tester, registry.file);
    expect(
      outstanding,
      isEmpty,
      reason: 'Closing and evicting must release images without forcing GC',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'closing viewer restores immersive page system icons in $brightness',
      (tester) async {
        final styles = <Map<dynamic, dynamic>>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'SystemChrome.setSystemUIOverlayStyle') {
              styles.add(call.arguments as Map<dynamic, dynamic>);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await open(tester, brightness: brightness, textScale: 2);
        expect(styles.last['statusBarIconBrightness'], 'Brightness.light');
        await tester.tap(find.byTooltip('关闭查看器'));
        await settleNativeImageFrames(tester, registry.file);
        final expected = brightness == Brightness.light
            ? 'Brightness.dark'
            : 'Brightness.light';
        expect(styles.last['statusBarIconBrightness'], expected);
        expect(styles.last['systemNavigationBarIconBrightness'], expected);
      },
    );

    testWidgets('black viewer keeps system icons readable in $brightness', (
      tester,
    ) async {
      await open(tester, brightness: brightness, textScale: 2);
      final overlay = find.descendant(
        of: find.byType(SourceMediaViewer),
        matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      expect(overlay, findsOneWidget);
      final style = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(overlay)
          .value;
      expect(style.statusBarIconBrightness, Brightness.light);
      expect(style.systemNavigationBarIconBrightness, Brightness.light);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'save pages uses the thumbnail capsule and preserves the viewer on cancel',
    (tester) async {
      await open(tester);
      await tester.longPressAt(const Offset(160, 260));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('hSelectPagesToSave565')));
      await tester.pumpAndSettle();
      final capsule = find.byKey(const ValueKey('save-pages-capsule'));
      expect(capsule, findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      final second = find.byKey(const ValueKey(('save-page', 1)));
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(second).selected, isTrue);
      await tester.tap(capsule);
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('hSelectionDeselectRecord')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('hSelectionContinueMultiSelect')));
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(second).selected, isTrue);
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey(('save-page', 0))))
            .selected,
        isFalse,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(CloseButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(capsule, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow viewer keeps floating controls and long-press save/share menu reachable at large text',
    (tester) async {
      await open(tester, width: 320, textScale: 2);
      expect(find.byTooltip('切换来源'), findsNothing);
      expect(find.byTooltip('关闭查看器'), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget);
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      expect(find.byTooltip('保存当前页'), findsNothing);
      expect(find.byTooltip('分享当前图片'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.longPressAt(const Offset(160, 260));
      await tester.pumpAndSettle();
      expect(find.text('保存当前页'), findsOneWidget);
      expect(find.text('分享当前图片'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'viewer hides chrome by default, gives images full canvas, and toggles floating overlay on tap without fullscreen button',
    (tester) async {
      await open(tester, initial: 1, revealControls: false);
      final viewerSize = tester.getSize(find.byType(SourceMediaViewer));
      // Image spans full viewport immediately with UI hidden by default.
      expect(tester.getSize(find.byType(PhotoViewGallery)), viewerSize);
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsNothing);
      expect(find.byTooltip('切换来源'), findsNothing);
      expect(find.byTooltip('关闭查看器'), findsNothing);
      expect(find.text('2/3'), findsNothing);
      expect(find.byIcon(Icons.fullscreen), findsNothing);

      // Tapping image reveals floating overlay without shrinking the canvas.
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getSize(find.byType(PhotoViewGallery)), viewerSize);
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsOneWidget);
      expect(find.byTooltip('切换来源'), findsNothing);
      expect(find.byTooltip('关闭查看器'), findsOneWidget);
      expect(find.text('2/3'), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      expect(find.byTooltip('保存当前页'), findsNothing);
      expect(find.byTooltip('分享当前图片'), findsNothing);
      expect(find.byTooltip('复制图片'), findsNothing);

      // Tapping image again hides the floating overlay cleanly.
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsNothing);
      expect(find.byTooltip('切换来源'), findsNothing);
      expect(find.byTooltip('关闭查看器'), findsNothing);
      expect(find.text('2/3'), findsNothing);

      // Swiping to next page keeps controls hidden.
      await tester.dragFrom(const Offset(350, 300), const Offset(-300, 0));
      await settleNativeImageFrames(tester, registry.file);
      expect(
        tester
            .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
            .pageController!
            .page,
        2,
      );
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsNothing);

      // Tapping reveals updated page counter 3/3.
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('3/3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'continuous height fit keeps its nonzero anchor when toggling floating overlay',
    (tester) async {
      registry.saver = true;
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      await registry.gallery.setDisplay('sample.one', 'readerFit', 'height');
      await open(
        tester,
        initial: 4,
        pageCount: 8,
        revealControls: false,
        workType: 'manga',
      );
      final reader = tester.widget<GalleryContinuousReader>(
        find.byType(GalleryContinuousReader),
      );
      reader.controller.jump(ReaderAnchor(4, .25));
      await settleNativeImageFrames(tester, registry.file);
      final before = reader.controller.anchor;
      expect(before.index, 4);
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsOneWidget);
      expect(reader.controller.anchor.index, before.index);
      expect(reader.controller.anchor.fraction, closeTo(before.fraction, .01));
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsNothing);
      expect(reader.controller.anchor.index, before.index);
      expect(reader.controller.anchor.fraction, closeTo(before.fraction, .01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('horizontal paging and quality changes retain the current page', (
    tester,
  ) async {
    await open(tester, initial: 1);
    expect(find.text('2/3'), findsOneWidget);
    await tester.dragFrom(const Offset(350, 300), const Offset(-300, 0));
    await settleNativeImageFrames(tester, registry.file);
    expect(find.text('3/3'), findsOneWidget);
    await registry.gallery.setDisplay(
      'sample.one',
      'fullscreenQuality',
      'large',
    );
    await settleNativeImageFrames(tester, registry.file);
    expect(find.text('3/3'), findsOneWidget);
    expect(registry.qualities.last, 'large');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'legacy vertical preference still opens one image with horizontal paging',
    (tester) async {
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenLayout',
        'vertical',
      );
      await open(tester);
      await tester.dragFrom(const Offset(350, 300), const Offset(-300, 0));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('2/3'), findsOneWidget);
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenLayout',
        'horizontal',
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('2/3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'panning a zoomed image does not close despite an old vertical preference',
    (tester) async {
      await registry.gallery.setDisplay(
        'sample.one',
        'fullscreenLayout',
        'vertical',
      );
      await open(tester, height: 200);
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(200, 300));
      await settleNativeImageFrames(tester, registry.file);
      await tester.dragFrom(const Offset(200, 300), const Offset(0, 180));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'two finger movement does not close viewer; base downward swipe does',
    (tester) async {
      await open(tester);
      final one = await tester.startGesture(const Offset(140, 200), pointer: 1);
      final two = await tester.startGesture(const Offset(260, 200), pointer: 2);
      await one.moveBy(const Offset(0, 180));
      await two.moveBy(const Offset(0, 180));
      await one.up();
      await two.up();
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      // A new initial-scale viewer gives a deterministic base-scale close check.
      await tester.tap(find.byTooltip('关闭查看器'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.tap(find.text('open'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.dragFrom(const Offset(200, 200), const Offset(0, 180));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'reader fit uses real dimensions; continuous eligibility excludes mixed and animated media',
    () {
      expect(
        readerImageScale(const Size(400, 2000), const Size(400, 600), 'width'),
        1,
      );
      expect(
        readerImageScale(const Size(400, 2000), const Size(400, 600), 'height'),
        .3,
      );
      expect(
        readerImageScale(const Size(400, 2000), const Size(400, 600), 'screen'),
        .3,
      );
      expect(
        staticImageWork(
          SourceWork.fromJson('one', {
            'id': 'x',
            'assets': [
              {'id': 'a'},
              {'id': 'b', 'mimeType': 'image/gif'},
            ],
          }),
        ),
        false,
      );
      expect(
        staticImageWork(
          SourceWork.fromJson('one', {
            'id': 'x',
            'assets': [
              {'id': 'a'},
              {'id': 'b', 'mimeType': 'video/mp4'},
            ],
          }),
        ),
        false,
      );
    },
  );
  testWidgets(
    'RTL preserves original order, vertical paging does not dismiss, settings keep selected asset',
    (tester) async {
      await registry.gallery.setDisplay('sample.one', 'readerMode', 'rtl');
      await open(tester, initial: 1, workType: 'manga');
      expect(
        tester.widget<PhotoViewGallery>(find.byType(PhotoViewGallery)).reverse,
        true,
      );
      await tester.dragFrom(const Offset(50, 300), const Offset(300, 0));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('3/3'), findsOneWidget);
      final requests = registry.qualities.length;
      await registry.gallery.setDisplay('sample.one', 'readerMode', 'vertical');
      await registry.gallery.setDisplay('sample.one', 'readerFit', 'width');
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('3/3'), findsOneWidget);
      expect(
        tester
            .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
            .scrollDirection,
        Axis.vertical,
      );
      expect(registry.qualities.length, requests);
      await tester.dragFrom(const Offset(200, 220), const Offset(0, 320));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'page jump validates range and page-number visibility does not hide navigation',
    (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('跳转页码'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.enterText(find.byType(TextFormField), '99');
      await tester.tap(find.widgetWithText(TextButton, '跳转页码'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(
        find.byWidgetPredicate((w) => w is WowFormSheet && w.title == '跳转页码'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextFormField), '3');
      await tester.tap(find.widgetWithText(TextButton, '跳转页码'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('3/3'), findsOneWidget);
      await registry.gallery.setDisplay(
        'sample.one',
        'readerPageNumber',
        false,
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('3/3'), findsNothing);
      expect(find.byTooltip('跳转页码'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('a fit-width long image pans without invoking downward close', (
    tester,
  ) async {
    await registry.gallery.setDisplay('sample.one', 'readerFit', 'width');
    await open(tester, height: 1800, workType: 'manga');
    await tester.dragFrom(const Offset(200, 200), const Offset(0, 180));
    await settleNativeImageFrames(tester, registry.file);
    expect(find.byType(SourceMediaViewer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    '100-page continuous reader loads visible assets under data saver, jumps, leases files and resumes',
    (tester) async {
      registry.saver = true;
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      await registry.gallery.setDisplay('sample.one', 'readerFit', 'width');
      final progress = ReaderProgressStore(registry.store.preferences);
      await progress.save(
        'sample.one',
        'anonymous',
        'work',
        const ReaderPosition('73', 73, .25),
      );
      await open(tester, pageCount: 100, resume: true, workType: 'manga');
      expect(find.text('74/100'), findsOneWidget);
      expect(registry.assets.toSet(), {'73'});
      final cleared = await tester.runAsync(
        () => registry.cache.clear({CacheCategory.browsing}),
      );
      expect(cleared!.skipped, 1);
      expect(await tester.runAsync(() => registry.file.exists()), true);
      await tester.drag(
        find.byKey(const ValueKey('continuousReaderList')),
        const Offset(0, -500),
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(
        registry.assets.every(
          (id) => int.parse(id) >= 73 && int.parse(id) <= 75,
        ),
        true,
      );
      await tester.tap(find.byTooltip('跳转页码'));
      await settleNativeImageFrames(tester, registry.file);
      await tester.enterText(find.byType(TextFormField), '100');
      await tester.tap(find.widgetWithText(TextButton, '跳转页码'));
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      }
      final reader = tester.widget<GalleryContinuousReader>(
        find.byType(GalleryContinuousReader),
      );
      expect(reader.controller.anchor.index, 99);
      expect(registry.assets.last, '99');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('100/100'), findsOneWidget);
      expect(registry.assets.last, '99');
      await tester.tap(find.byTooltip('关闭查看器'));
      await settleNativeImageFrames(tester, registry.file);
      expect(progress.read('sample.one', 'anonymous', 'work')!.assetId, '99');
      await tester.tap(find.text('open'));
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      }
      await settleNativeImageFrames(tester, registry.file);
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('100/100'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'specific asset overrides saved progress and height fit uses actual viewport',
    (tester) async {
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      await registry.gallery.setDisplay('sample.one', 'readerFit', 'height');
      await ReaderProgressStore(registry.store.preferences).save(
        'sample.one',
        'anonymous',
        'work',
        const ReaderPosition('0', 0, 0),
      );
      await open(tester, initial: 2, height: 200, workType: 'manga');
      expect(find.text('3/3'), findsOneWidget);
      final viewport = tester.getSize(find.byType(GalleryContinuousReader));
      final photo = tester.widget<PhotoView>(find.byType(PhotoView).last);
      expect(photo.initialScale, closeTo(viewport.height / 400, .001));
      expect((photo.initialScale as double), greaterThan(viewport.width / 800));
      final controller = photo.controller!;
      Future<void> doubleTap() async {
        await tester.tapAt(const Offset(200, 200));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(const Offset(200, 200));
        await settleNativeImageFrames(tester, registry.file);
      }

      await doubleTap();
      expect(
        controller.scale,
        closeTo((photo.initialScale as double) * 2, .001),
      );
      await doubleTap();
      expect(controller.scale, closeTo(photo.initialScale as double, .001));
      await registry.gallery.setDisplay('sample.one', 'readerDoubleTap', false);
      await settleNativeImageFrames(tester, registry.file);
      await doubleTap();
      expect(controller.scale, closeTo(photo.initialScale as double, .001));
      await registry.gallery.setDisplay('sample.one', 'readerMode', 'rtl');
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('3/3'), findsOneWidget);
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      await settleNativeImageFrames(tester, registry.file);
      expect(find.text('3/3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'account invalidation closes reader and its open modal without resurrecting progress',
    (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('跳转页码'));
      await settleNativeImageFrames(tester, registry.file);
      expect(
        find.byWidgetPredicate((w) => w is WowFormSheet && w.title == '跳转页码'),
        findsOneWidget,
      );
      await registry.invalidateAccount('sample.one');
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w is WowFormSheet && w.title == '跳转页码'),
        findsNothing,
      );
      expect(
        ReaderProgressStore(
          registry.store.preferences,
        ).read('sample.one', 'anonymous', 'work'),
        null,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'initialization account changes exit; description failure at nonzero epoch remains viewable',
    (tester) async {
      registry.descriptionGate = Completer<SourceDescription>();
      await open(tester, settle: false);
      await registry.invalidateAccount('sample.one');
      registry.descriptionGate!.complete(SourceDescription.fromJson({}));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsNothing);
      registry.descriptionGate = null;
      registry.descriptionFails = true;
      await tester.tap(find.text('open'));
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(find.byType(PhotoViewGallery), findsOneWidget);
      expect(registry.assets, isNotEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'missing dimensions are decoded without losing selected continuous page',
    (tester) async {
      registry.saver = true;
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      await registry.gallery.setDisplay('sample.one', 'readerFit', 'width');
      await open(
        tester,
        initial: 12,
        pageCount: 100,
        dimensions: false,
        workType: 'manga',
      );
      expect(find.text('13/100'), findsOneWidget);
      final reader = tester.widget<GalleryContinuousReader>(
        find.byType(GalleryContinuousReader),
      );
      expect(reader.sizes[12], const Size(800, 1600));
      expect(reader.controller.anchor.index, 12);
      expect(
        registry.assets.every(
          (id) => int.parse(id) >= 12 && int.parse(id) <= 13,
        ),
        true,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'non-manga multi-image works ignore manga reading mode, fit, tap zones and progress',
    (tester) async {
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      await registry.gallery.setDisplay('sample.one', 'readerFit', 'width');
      await registry.gallery.setDisplay('sample.one', 'readerTapZones', true);
      final progress = ReaderProgressStore(registry.store.preferences);
      await progress.save(
        'sample.one',
        'anonymous',
        'work',
        const ReaderPosition('2', 2, 0),
      );
      await open(
        tester,
        initial: 0,
        pageCount: 3,
        resume: true,
        revealControls: false,
        workType: 'illust',
      );
      // Must stay paged LTR, not continuous, and ignore saved manga progress.
      expect(find.byType(GalleryContinuousReader), findsNothing);
      expect(find.byType(PhotoViewGallery), findsOneWidget);
      expect(
        tester.widget<PhotoViewGallery>(find.byType(PhotoViewGallery)).reverse,
        false,
      );
      // Tapping right edge toggles floating controls instead of flipping page.
      await tester.tapAt(const Offset(360, 300));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('viewer_floating_toolbar')), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget);
      // Reading settings button is restricted to manga works and hidden for illustrations.
      expect(
        find.byKey(const ValueKey('viewer_manga_reading_settings')),
        findsNothing,
      );
      expect(find.byIcon(Icons.tune), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'manga sheet applies conditional settings in place and restores inheritance',
    (tester) async {
      await open(tester, workType: 'manga', width: 360, viewportHeight: 720);
      Finder byKey(String id) => find.byKey(ValueKey(id));
      Future<void> choose(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await choose(byKey('viewer_manga_reading_settings'));
      await choose(byKey('reader-mode-continuous'));
      expect(byKey('manga-option:readerAnimateTurn'), findsNothing);
      await choose(byKey('manga-option:readerPageGap-16'));
      expect(
        tester
            .widget<GalleryContinuousReader>(
              find.byType(GalleryContinuousReader),
            )
            .gap,
        16,
      );
      await choose(byKey('reader-reset-readerPageGap'));
      expect(
        registry.gallery.displayOverrides('sample.one'),
        isNot(contains('readerPageGap')),
      );
      await choose(byKey('reader-mode-rtl'));
      await choose(byKey('manga-option:readerAnimateTurn'));
      await choose(find.text(ht('hReaderInputTab')));
      expect(byKey('manga-option:readerEdgeWidth-38'), findsNothing);
      await choose(byKey('manga-option:readerTapZones'));
      await choose(byKey('manga-option:readerEdgeWidth-38'));
      await choose(byKey('manga-option:readerVolumeKeys'));
      await choose(byKey('manga-option:readerInvertVolume'));
      await choose(find.text(ht('hReaderDisplayTab')));
      await choose(byKey('manga-option:readerPageNumber'));
      await choose(find.byIcon(Icons.close).last);
      final prefs = registry.gallery.display('sample.one');
      expect(prefs['readerMode'], 'rtl');
      expect(prefs['readerPageGap'], '0');
      expect(prefs['readerEdgeWidth'], '38');
      expect(prefs['readerAnimateTurn'], false);
      expect(prefs['readerPageNumber'], false);
      expect(prefs['readerInvertVolume'], true);
      expect(find.byType(GalleryContinuousReader), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wider edges and inverted keys turn pages without interpolation',
    (tester) async {
      for (final entry in const <String, dynamic>{
        'readerTapZones': true,
        'readerEdgeWidth': '38',
        'readerVolumeKeys': true,
        'readerInvertVolume': true,
        'readerAnimateTurn': false,
      }.entries) {
        await registry.gallery.setDisplay('sample.one', entry.key, entry.value);
      }
      await open(tester, workType: 'manga', revealControls: false);
      // 65% of the screen is outside the default edge zone.
      await tester.tapAt(const Offset(260, 300));
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      double? page() =>
          tester.widget<PageView>(find.byType(PageView)).controller!.page;
      expect(page(), 1);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        viewerPlatformChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('volumeKey', 'up'),
        ),
        (_) {},
      );
      await tester.pump();
      expect(page(), 2);
      await settleNativeImageFrames(tester, registry.file);
    },
  );

  for (final vertical in [false, true]) {
    testWidgets(
      'every swipe pages on a fractional viewport (vertical $vertical)',
      (tester) async {
        // At Pixel resolution, the decoded image can be wider than the
        // viewport by a rounding error even at its initial fit scale.
        const short = 960 / 2.25;
        const long = 2142 / 2.25;
        expect(short / 1280 * 1280, greaterThan(short));
        if (vertical) {
          await registry.gallery.setDisplay(
            'sample.one',
            'readerMode',
            'vertical',
          );
        }
        await open(
          tester,
          workType: 'manga',
          width: vertical ? long : short,
          viewportHeight: vertical ? short : long,
          imageWidth: vertical ? 480 : 640,
          height: vertical ? 640 : 480,
          revealControls: false,
        );
        for (final target in [1, 2, 1, 0]) {
          final pages = tester
              .widget<PageView>(find.byType(PageView))
              .controller!;
          final direction = target > pages.page! ? -1.0 : 1.0;
          final start = direction < 0 ? 350.0 : 74.0;
          await tester.timedDragFrom(
            vertical ? Offset(450, start) : Offset(start, 450),
            vertical ? Offset(0, direction * 280) : Offset(direction * 280, 0),
            const Duration(milliseconds: 320),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 850));
          await settleNativeImageFrames(tester, registry.file);
          expect(pages.page, closeTo(target, 0.01));
        }
      },
    );
  }

  testWidgets('manga works support edge tap zones and respect RTL direction', (
    tester,
  ) async {
    await registry.gallery.setDisplay('sample.one', 'readerMode', 'ltr');
    await registry.gallery.setDisplay('sample.one', 'readerTapZones', true);
    await open(
      tester,
      initial: 0,
      pageCount: 3,
      revealControls: false,
      workType: 'manga',
    );
    // Right edge advances to page 2 in LTR without revealing toolbar.
    await tester.tapAt(const Offset(360, 300));
    await tester.pump(const Duration(milliseconds: 350));
    await settleNativeImageFrames(tester, registry.file);
    expect(find.byKey(const Key('viewer_floating_toolbar')), findsNothing);
    // Center tap reveals toolbar and confirms page 2/3 and manga reading settings.
    await tester.tapAt(const Offset(200, 300));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('viewer_floating_toolbar')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('viewer_manga_reading_settings')),
      findsOneWidget,
    );
    expect(find.text('2/3'), findsOneWidget);
    // Left edge returns to page 1/3 in LTR.
    await tester.tapAt(const Offset(40, 300));
    await tester.pump(const Duration(milliseconds: 350));
    await settleNativeImageFrames(tester, registry.file);
    expect(find.text('1/3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'manga paged viewer omits CoverBackdrop, enables gaplessPlayback and keeps PageController on same-page resume',
    (tester) async {
      await registry.gallery.setDisplay('sample.one', 'readerMode', 'ltr');
      final progress = ReaderProgressStore(registry.store.preferences);
      await progress.save(
        'sample.one',
        'anonymous',
        'work',
        const ReaderPosition('0', 0, 0),
      );
      await open(
        tester,
        initial: 0,
        pageCount: 3,
        resume: true,
        revealControls: false,
        workType: 'manga',
      );
      expect(find.byType(CoverBackdrop), findsNothing);
      final gallery = tester.widget<PhotoViewGallery>(
        find.byType(PhotoViewGallery),
      );
      expect(gallery.gaplessPlayback, isTrue);
      expect(gallery.pageController?.initialPage, 0);
      final beforeController = gallery.pageController;
      // Trigger another rebuild / frame to ensure controller identity stays stable.
      await settleNativeImageFrames(tester, registry.file);
      expect(
        identical(
          tester
              .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
              .pageController,
          beforeController,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'continuous manga reader enables gaplessPlayback and respects dataSaver scroll cache extent',
    (tester) async {
      await registry.gallery.setDisplay(
        'sample.one',
        'readerMode',
        'continuous',
      );
      registry.saver = false;
      await open(
        tester,
        initial: 0,
        pageCount: 5,
        revealControls: false,
        workType: 'manga',
      );
      expect(find.byType(CoverBackdrop), findsNothing);
      expect(
        tester
            .widget<PhotoView>(
              find.descendant(
                of: find.byType(GalleryContinuousImage).first,
                matching: find.byType(PhotoView),
              ),
            )
            .gaplessPlayback,
        isTrue,
      );
      final normalList = tester.widget<ListView>(
        find.byKey(const ValueKey('continuousReaderList')),
      );
      expect(
        normalList.scrollCacheExtent,
        const ScrollCacheExtent.viewport(0.75),
      );

      // Re-open with dataSaver enabled -> scroll cache extent drops to 0px.
      await tester.pumpWidget(const SizedBox());
      await settleNativeImageFrames(tester, registry.file);
      registry.saver = true;
      await open(
        tester,
        initial: 0,
        pageCount: 5,
        revealControls: false,
        workType: 'manga',
      );
      final saverList = tester.widget<ListView>(
        find.byKey(const ValueKey('continuousReaderList')),
      );
      expect(saverList.scrollCacheExtent, const ScrollCacheExtent.pixels(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manga resume jumps in place without replacing attached PageController',
    (tester) async {
      await registry.gallery.setDisplay('sample.one', 'readerMode', 'ltr');
      final progress = ReaderProgressStore(registry.store.preferences);
      await progress.save(
        'sample.one',
        'anonymous',
        'work',
        const ReaderPosition('2', 2, 0),
      );
      await open(
        tester,
        initial: 0,
        pageCount: 5,
        resume: true,
        revealControls: false,
        workType: 'manga',
      );
      final gallery = tester.widget<PhotoViewGallery>(
        find.byType(PhotoViewGallery),
      );
      expect(gallery.pageController?.page?.round(), 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manga paged viewer preloads two pages ahead when dataSaver is off',
    (tester) async {
      await registry.gallery.setDisplay('sample.one', 'readerMode', 'ltr');
      registry.saver = false;
      registry.assets.clear();
      await open(
        tester,
        initial: 0,
        pageCount: 6,
        revealControls: false,
        workType: 'manga',
      );
      expect(registry.assets.toSet(), containsAll(['0', '1', '2']));
      expect(tester.takeException(), isNull);
    },
  );
}
