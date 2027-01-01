import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/features/source_host/gallery_remote_action_box.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;

class _TestRegistry extends PreviewRegistry {
  _TestRegistry(super.store, super.file, {required this.desc, this.item});

  SourceDescription desc;
  final SourceWork? item;
  final pendingWork = <Completer<SourceWork>>[];
  bool delayWork = false;

  @override
  Future<SourceDescription> describe(SourceInstance instance) async => desc;

  @override
  SourceDescription? cachedDescription(String instanceId) => desc;

  @override
  Future<SourceWork> getWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
  }) async {
    calls.add('getWork:${ref.id}');
    if (delayWork) {
      final completer = Completer<SourceWork>();
      pendingWork.add(completer);
      return completer.future;
    }
    return item ?? work;
  }

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    if (operation == 'comments') {
      return {
        'comments': [
          {
            'id': 'c1',
            'text': 'Manga comment body',
            'postedAt': '2026-12-31',
            'author': {'id': 'r1', 'name': 'ReaderOne'},
          },
        ],
      };
    }
    return super.call(instanceId, operation, parameters);
  }
}

void main() {
  testWidgets(
    '360dp detail docks never overlap link dock and creator puts library dock bottom-right',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final desc = SourceDescription.fromJson({
        'operations': ['getWork', 'favorite'],
        'capabilities': ['getWork', 'favorite'],
      });
      final work = SourceWork.fromJson('sample.one', {
        'id': 'w1',
        'type': 'image',
        'title': 'Narrow detail',
        'pageUrl': 'https://example.invalid/w1',
        'assets': [
          {'id': 'p1', 'kind': 'image', 'width': 800, 'height': 600},
        ],
      });
      final registry = _TestRegistry(
        (await fixture()).store,
        File('test/fixtures/gallery_preview.png'),
        desc: desc,
        item: work,
      )..customWork = work;

      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          app(
            registry,
            SourceWorkDetail(work.ref, key: UniqueKey()),
            scale: scale,
          ),
        );
        await tester.pumpAndSettle();
        final linkDock = find.byKey(const ValueKey('detail-link-dock'));
        final libDock = find.byKey(const ValueKey('detail-library-dock'));
        final remoteBox = find.byKey(
          const ValueKey('detail-remote-action-box'),
        );
        expect(linkDock, findsOneWidget);
        expect(libDock, findsOneWidget);
        expect(remoteBox, findsOneWidget);
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(
          tester.getRect(linkDock).right,
          lessThanOrEqualTo(tester.getRect(libDock).left),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'manga detail shows comments sub-page clearing back button and hides docks on comments tab',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final desc = SourceDescription.fromJson({
        'operations': ['getWork', 'comments'],
        'commentFeed': {'readOnly': true},
        'actions': [
          {
            'id': 'comments',
            'page': true,
            'placement': 'body',
            'readOnly': true,
            'label': '评论',
          },
        ],
      });
      final manga = SourceWork.fromJson('sample.one', {
        'id': 'm1',
        'type': 'manga',
        'title': 'Commentable manga',
        'pageUrl': 'https://example.invalid/m1',
        'mediaComplete': false,
        'stats': {'replies': 3},
        'assets': [
          {'id': 'cover', 'kind': 'image', 'width': 600, 'height': 840},
        ],
        'extensions': {
          'chapters': [
            {'id': 'm1:1', 'title': 'Ch 1'},
          ],
        },
      });
      final registry = _TestRegistry(
        (await fixture()).store,
        File('test/fixtures/gallery_preview.png'),
        desc: desc,
        item: manga,
      )..customWork = manga;

      await tester.pumpWidget(app(registry, SourceWorkDetail(manga.ref)));
      await tester.pumpAndSettle();

      expect(find.byType(TabBar), findsNothing);
      expect(
        find.byKey(const ValueKey('detail-floating-back')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('detail-link-dock')), findsOneWidget);
      final libDock = find.byKey(const ValueKey('detail-library-dock'));
      expect(libDock, findsOneWidget);
      // Manga detail floating dock removes the Star button and uses clear
      // hollow library_add_outlined when unimported.
      expect(
        find.descendant(of: libDock, matching: find.byIcon(Icons.star_outline)),
        findsNothing,
      );
      expect(
        find.descendant(of: libDock, matching: find.byIcon(Icons.star_rounded)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: libDock,
          matching: find.byIcon(Icons.library_add_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('detail-remote-action-box')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('manga-section-tabs')), findsOneWidget);
      expect(find.text('章节 · 1'), findsOneWidget);
      expect(find.text('评论 3'), findsOneWidget);

      await tester.tap(find.text('评论 3'));
      await tester.pumpAndSettle();
      expect(find.byType(GalleryComments), findsOneWidget);
      expect(find.text('Manga comment body'), findsOneWidget);
      expect(find.byKey(const ValueKey('detail-link-dock')), findsNothing);
      expect(find.byKey(const ValueKey('detail-library-dock')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'GalleryRemoteActionBox collapses cleanly when no remote actions are allowed',
    (tester) async {
      final work = SourceWork.fromJson('sample.one', {
        'id': 'r1',
        'type': 'image',
        'title': 'Read only',
        'assets': const [],
      });
      final registry = _TestRegistry(
        (await fixture()).store,
        File('test/fixtures/gallery_preview.png'),
        desc: SourceDescription.fromJson({
          'operations': ['getWork'],
        }),
        item: work,
      );
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryRemoteActionBox(
              registry: registry,
              work: work,
              description: registry.desc,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('detail-remote-action-box')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '320dp wide bottom docks wrap without overlapping touch targets',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final work = SourceWork.fromJson('sample.one', {
        'id': 'w-narrow',
        'type': 'image',
        'title': 'Narrow docks',
        'pageUrl': 'https://example.invalid/w-narrow',
        'assets': [
          {'id': 'p1', 'kind': 'image', 'width': 800, 'height': 600},
        ],
      });
      final desc = SourceDescription.fromJson({
        'operations': ['getWork'],
      });
      final registry = _TestRegistry(
        (await fixture()).store,
        File('test/fixtures/gallery_preview.png'),
        desc: desc,
        item: work,
      )..customWork = work;

      await tester.pumpWidget(
        app(
          registry,
          SourceScaffold(
            title: null,
            immersive: true,
            immersiveBottomLeft: const SizedBox(
              key: ValueKey('detail-link-dock'),
              width: 156,
              height: 48,
            ),
            immersiveBottomRight: const SizedBox(
              key: ValueKey('detail-library-dock'),
              width: 156,
              height: 48,
            ),
            body: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final linkRect = tester.getRect(
        find.byKey(const ValueKey('detail-link-dock')),
      );
      final libRect = tester.getRect(
        find.byKey(const ValueKey('detail-library-dock')),
      );
      expect(linkRect.overlaps(libRect), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
