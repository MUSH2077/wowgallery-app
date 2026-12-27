import 'package:wowgallery/plugins/source_registry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:io';
import 'dart:convert';

import 'dart:async';
import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'gallery_detail_loading_test.dart'
    show DetailLoadingRegistry, detailWork;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;

class HintRegistry extends DetailLoadingRegistry {
  HintRegistry(super.store, super.file);
  final hints = <Map<String, dynamic>?>[];
  final acceptedReads = <SourceWork>[];
  @override
  Future<File> mediaForWork(
    SourceWork work,
    AssetRef ref, {
    CancelToken? cancellation,
    bool fresh = false,
  }) {
    acceptedReads.add(work);
    return super.mediaForWork(
      work,
      ref,
      cancellation: cancellation,
      fresh: fresh,
    );
  }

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
    hints.add(hint);
    return Completer<File>().future;
  }
}

class ProgressiveRegistry extends DetailLoadingRegistry {
  ProgressiveRegistry(super.store, super.file);
  final hd = Completer<File>();
  final thumbnail = Completer<File>();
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
    if (ref.quality == 'thumbnail') return thumbnail.future;
    return hd.future;
  }
}

List<Map<String, Object?>> _imageWaitLayers(WidgetTester tester) {
  return [
    for (final layer in find.byType(SourceImage).evaluate())
      () {
        // A loading HD Image can contain the thumbnail as its placeholder.
        // Attribute pixels to the nearest SourceImage, not every ancestor.
        bool ownedByLayer(Element element) {
          Element? owner;
          element.visitAncestorElements((ancestor) {
            if (ancestor.widget is SourceImage) {
              owner = ancestor;
              return false;
            }
            return true;
          });
          return identical(owner, layer);
        }

        Iterable<Element> owned(Type type) => find
            .descendant(
              of: find.byWidget(layer.widget),
              matching: find.byType(type),
            )
            .evaluate()
            .where(ownedByLayer);

        return <String, Object?>{
          'quality': (layer.widget as SourceImage).ref.quality,
          'renderedDecoded': owned(RawImage)
              .where((element) => (element.widget as RawImage).image != null)
              .length,
          'images': [
            for (final element in owned(Image))
              () {
                final properties = {
                  for (final property
                      in tester
                          .state(find.byWidget(element.widget))
                          .toDiagnosticsNode()
                          .getProperties())
                    property.name: property.value,
                };
                final stream = properties['stream'];
                return {
                  'provider': (element.widget as Image).image.runtimeType
                      .toString(),
                  'frame': properties['frameNumber'],
                  'hasPixels': properties['pixels'] != null,
                  'listening': stream is ImageStream
                      ? stream.completer?.hasListeners
                      : null,
                };
              }(),
          ],
        };
      }(),
  ];
}

Future<String?> waitForDecodedImage(
  WidgetTester tester, {
  bool Function()? until,
}) async {
  final deadline = Stopwatch()..start();
  var pumps = 0;
  while (deadline.elapsed < const Duration(seconds: 2)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    pumps++;
    final decoded = find
        .byType(RawImage)
        .evaluate()
        .any((e) => (e.widget as RawImage).image != null);
    if (decoded && (until == null || until())) return null;
  }
  final cache = PaintingBinding.instance.imageCache;
  return 'Native image wait reached the unchanged 2s limit: '
      'elapsed=${deadline.elapsedMilliseconds}ms, pumps=$pumps, '
      'qualities=${tester.widgetList<SourceImage>(find.byType(SourceImage)).map((image) => image.ref.quality).toList()}, '
      'providers=${tester.widgetList<Image>(find.byType(Image)).map((image) => image.image.runtimeType).toList()}, '
      'decoded=${find.byType(RawImage).evaluate().where((element) => (element.widget as RawImage).image != null).length}, '
      'cachePending=${cache.pendingImageCount}, cacheLive=${cache.liveImageCount}, '
      'cacheKeepAlive=${cache.currentSize}, '
      'scheduledFrame=${tester.binding.hasScheduledFrame}, '
      'layers=${jsonEncode(_imageWaitLayers(tester))}';
}

void main() {
  testWidgets(
    'detail passes the accepted work separately from gallery presentation',
    (tester) async {
      final registry = HintRegistry((await fixture()).store, File('unused'));
      final accepted = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': 'Accepted',
        'assets': [
          {'id': 'one', 'mimeType': 'image/png'},
        ],
      });
      await tester.pumpWidget(app(registry, SourceWorkDetail(accepted.ref)));
      await tester.pump();
      await tester.pump();
      registry.pending.single.complete(accepted);
      await tester.pump();
      await tester.pump();
      expect(identical(registry.gallery.present(accepted), accepted), false);
      final image = tester.widget<SourceImage>(find.byType(SourceImage).first);
      expect(image.acceptedWork, same(accepted));
      expect(registry.acceptedReads.single, same(accepted));
      expect(image.ref.work.id, accepted.id);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'decoded thumbnail survives confirmation through HD resolve and decode',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'route-preview-test',
      );
      final image = File('${directory.path}/thumbnail.png');
      image.writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
        ),
      );
      final registry = ProgressiveRegistry((await fixture()).store, image);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': 'Known',
        'assets': [
          {'id': 'one', 'width': 1, 'height': 1},
        ],
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext('sample.one'),
      )!;
      registry.thumbnail.complete(image);
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      final sourceRawImage = find.descendant(
        of: find.byType(SourceImage),
        matching: find.byType(RawImage),
      );
      final thumbnailWait = await waitForDecodedImage(
        tester,
        until: () => tester
            .widgetList<RawImage>(sourceRawImage)
            .any((w) => w.image != null),
      );
      final thumbnailState = tester.state(find.byType(SourceImage));
      expect(sourceRawImage, findsOneWidget, reason: thumbnailWait);
      expect(
        tester.widget<RawImage>(sourceRawImage).image,
        isNotNull,
        reason: thumbnailWait,
      );
      registry.pending.single.complete(work);
      await tester.pump();
      // Same thumbnail element/state is reparented, with its decoded image and lease.
      final thumbnailFinder = find.byWidgetPredicate(
        (w) => w is SourceImage && w.ref.quality == 'thumbnail',
      );
      expect(tester.state(thumbnailFinder), same(thumbnailState));
      expect(
        tester
            .widget<RawImage>(
              find.descendant(
                of: thumbnailFinder,
                matching: find.byType(RawImage),
              ),
            )
            .image,
        isNotNull,
      );
      expect(registry.hd.isCompleted, false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.state(thumbnailFinder), same(thumbnailState));
      registry.hd.complete(image);
      final hdWait = await waitForDecodedImage(
        tester,
        until: () =>
            thumbnailFinder.evaluate().isEmpty &&
            tester
                .widgetList<RawImage>(sourceRawImage)
                .any((w) => w.image != null),
      );
      expect(thumbnailFinder, findsNothing, reason: hdWait);
      expect(
        tester.widget<RawImage>(sourceRawImage).image,
        isNotNull,
        reason: hdWait,
      );
      await tester.pumpWidget(const SizedBox());
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      directory.deleteSync(recursive: true);
    },
  );
  testWidgets(
    'media permission failure clears preview while getWork is pending',
    (tester) async {
      final registry = ProgressiveRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': 'Private preview',
        'assets': [
          {'id': 'one', 'width': 1, 'height': 1},
        ],
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext('sample.one'),
      )!;
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      await tester.pump();
      await tester.pump();
      // The shared detail layout preserves the natural cover above information.
      await tester.scrollUntilVisible(
        find.text('Private preview'),
        200,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('detail-readonly-preview')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Private preview'), findsWidgets);
      registry.thumbnail.completeError(
        const PluginExecutionException('Denied', code: 'permission'),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('Private preview'), findsNothing);
      expect(
        find.byKey(const ValueKey('detail-readonly-preview')),
        findsNothing,
      );
      expect(registry.pending.single.isCompleted, false);
      registry.pending.single.complete(detailWork('Fresh'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'image preview uses protected thumbnail path and an immutable snapshot',
    (tester) async {
      final registry = HintRegistry((await fixture()).store, File('unused'));
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': 'Known',
        'isFavorite': true,
        'assets': [
          {
            'id': 'one',
            'width': 1,
            'height': 1,
            'thumbnailResource': {
              'kind': 'http',
              'locator': 'https://example.invalid/synthetic.png',
            },
          },
        ],
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext('sample.one'),
      )!;
      work.data['title'] = 'Mutated';
      work.assets.first['thumbnailResource'] = {
        'kind': 'http',
        'locator': 'https://example.invalid/mutated.png',
      };
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      await tester.pump();
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('Known'),
        200,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('detail-readonly-preview')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Known'), findsWidgets);
      expect(find.text('Mutated'), findsNothing);
      final image = tester.widget<SourceImage>(find.byType(SourceImage));
      expect(image.ref.quality, 'thumbnail');
      expect(registry.requests.single.quality, 'thumbnail');
      expect(registry.hints.single, {
        'kind': 'http',
        'locator': 'https://example.invalid/synthetic.png',
      });
      expect(find.byIcon(Icons.favorite), findsNothing);
      registry.pending.single.completeError(
        const PluginExecutionException('Denied', code: 'permission'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Known'), findsNothing);
      expect(find.byType(SourceFailure), findsOneWidget);
      expect(registry.gallery.local('sample.one')['history'] ?? [], isEmpty);
    },
  );
  test(
    'configuration/package invalidation and foreign registry reject preview',
    () async {
      final registry = DetailLoadingRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = detailWork('Known');
      final origin = registry.browseSessionContext('sample.one');
      final preview = GalleryDetailPreview.capture(registry, work, origin)!;
      final foreign = DetailLoadingRegistry(registry.store, File('unused'));
      expect(preview.resolve(foreign, work.ref), isNull);
      final instance = registry.store.find('sample.one');
      await registry.store.save(
        instance.copyWith(config: {...instance.config, 'mode': 'changed'}),
      );
      expect(preview.resolve(registry, work.ref), isNull);
      expect(GalleryDetailPreview.capture(registry, work, origin), isNull);
      final fresh = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext('sample.one'),
      )!;
      await registry.packages.setEnabled(instance.pluginId, false);
      expect(fresh.resolve(registry, work.ref), isNull);
    },
  );
  testWidgets(
    'accepted session context reaches card route extra without changing refs sequence',
    (tester) async {
      final registry = DetailLoadingRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final session = SourceSessionController(registry, 'sample.one');
      final accepted = await session.load('home', 'browse', {
        'entry': 'home',
      }, refreshOn: {});
      expect(
        accepted.previewContext,
        registry.browseSessionContext('sample.one'),
      );
      GalleryDetailRouteData? received;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: CustomScrollView(
                slivers: [
                  SourceWorkSliver(
                    registry,
                    'sample.one',
                    jsonMaps(accepted.data['items']),
                    previewContext: accepted.previewContext,
                  ),
                ],
              ),
            ),
          ),
          GoRoute(
            path: '/sources/:instance/works/:id',
            builder: (context, state) {
              received = state.extra as GalleryDetailRouteData;
              return SourceWorkDetail(
                WorkRef(
                  state.pathParameters['instance']!,
                  state.pathParameters['id']!,
                ),
                sequence: received!.sequence,
                preview: received!.preview,
              );
            },
          ),
        ],
      );
      await tester.pumpWidget(app(registry, const SizedBox(), router: router));
      await tester.pumpAndSettle();
      await tester.tap(find.text('home Work 0'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(received, isNotNull);
      expect(received!.sequence, isA<GalleryWorkSequence>());
      expect(received!.preview, isNotNull);
      expect(
        find.byKey(const ValueKey('detail-readonly-preview')),
        findsOneWidget,
      );
      expect(registry.pending, hasLength(1));
      registry.pending.single.complete(detailWork('Fresh'));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('home Work 0'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('detail-readonly-preview')),
        findsOneWidget,
      );
      registry.pending.last.complete(detailWork('Fresh again'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      router.dispose();
    },
  );

  testWidgets(
    'warm card paints its video poster on the first frame without a flight',
    (tester) async {
      final registry = DetailLoadingRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'clip',
        'title': 'Pending clip',
        'type': 'video',
        'assets': [
          {'id': 'poster', 'mediaKind': 'video', 'width': 640, 'height': 360},
        ],
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext(work.instanceId),
      )!;
      final open = ValueNotifier(false);
      addTearDown(open.dispose);
      await tester.pumpWidget(
        app(
          registry,
          Consumer(
            builder: (context, ref, _) {
              ref.watch(sourceRegistryProvider);
              return ValueListenableBuilder<bool>(
                valueListenable: open,
                builder: (_, visible, _) => visible
                    ? SourceWorkDetail(work.ref, preview: preview)
                    : const SizedBox(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      open.value = true;
      await tester.pump();
      expect(
        find.byKey(const ValueKey('detail-readonly-preview')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('detail-link-dock')), findsNothing);
      await tester.pump();
      expect(registry.pending, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'readonly preview appears before fresh work without actions or history',
    (tester) async {
      final registry = DetailLoadingRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = detailWork('Preview title');
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext('sample.one'),
      )!;
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      await tester.pump();
      await tester.pump();
      expect(registry.pending, hasLength(1));
      expect(find.text('Preview title'), findsWidgets);
      expect(find.byType(RelatedWorks), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(registry.gallery.local('sample.one')['history'] ?? [], isEmpty);
      registry.pending.single.complete(detailWork('Fresh title'));
      await tester.pumpAndSettle();
      expect(find.text('Preview title'), findsNothing);
      expect(find.text('Fresh title'), findsWidgets);
      expect(
        (registry.gallery.local('sample.one')['history'] as List)
            .single['title'],
        'Fresh title',
      );
      expect(
        (await registry.gallery.seen.states([work.ref])).values.single,
        true,
      );
    },
  );
  testWidgets(
    'account invalidation removes preview and retry cannot revive it',
    (tester) async {
      final registry = DetailLoadingRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = detailWork('Old preview');
      final origin = registry.browseSessionContext('sample.one');
      final preview = GalleryDetailPreview.capture(registry, work, origin)!;
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Old preview'), findsWidgets);
      await registry.invalidateAccount('sample.one');
      await tester.pumpAndSettle();
      expect(find.text('Old preview'), findsNothing);
      expect(GalleryDetailPreview.capture(registry, work, origin), isNull);
      tester.widget<SourceFailure>(find.byType(SourceFailure)).retry!();
      await tester.pump();
      await tester.pump();
      expect(find.text('Old preview'), findsNothing);
      for (final p in registry.pending) {
        p.complete(detailWork('Fresh'));
      }
      await tester.pumpAndSettle();
    },
  );
  testWidgets('different work reference cannot use preview', (tester) async {
    final registry = DetailLoadingRegistry(
      (await fixture()).store,
      File('unused'),
    );
    final work = detailWork('Wrong preview');
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext('sample.one'),
    )!;
    await tester.pumpWidget(
      app(
        registry,
        SourceWorkDetail(
          const WorkRef('sample.one', 'other'),
          preview: preview,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Wrong preview'), findsNothing);
    registry.pending.single.complete(detailWork('Fresh'));
    await tester.pumpWidget(const SizedBox());
  });
}
