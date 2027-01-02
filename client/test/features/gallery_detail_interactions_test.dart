import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/gallery_detail_info.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/features/source_host/gallery_interactions.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/features/source_host/gallery_actions.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart'
    show SourceImage, SourceWorkCard;
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/features/source_host/external_entity_actions.dart';
import 'package:wowgallery/features/source_host/host_action_theme.dart';
import 'package:wowgallery/features/source_host/creator_library_actions.dart';
import '../support/native_image_frames.dart';
import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;

Finder get _verticalScroll => find.byWidgetPredicate(
  (widget) =>
      widget is Scrollable &&
      axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
);

Finder get _detailFavorite => find.descendant(
  of: find.byKey(const ValueKey('detail-remote-action-box')),
  matching: find.byIcon(Icons.favorite_border),
);

Finder get _detailInfoScroll =>
    find.descendant(of: find.byType(TabBarView), matching: _verticalScroll);

class SlowDraftPreferences extends InMemorySharedPreferencesStore {
  SlowDraftPreferences() : super.empty();
  Completer<void>? gate;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key.contains('wowgallery_gallery_local_v1')) await gate?.future;
    return super.setValue(type, key, value);
  }
}

class DetailRegistry extends PreviewRegistry {
  DetailRegistry(super.store, super.file);
  final writes = <Map<String, dynamic>>[];
  bool failWrite = false;
  bool patchFavoriteAfterEdit = false;
  bool supportsComments = true;
  String? profileUrl;
  SourceDescription? currentInteractions;
  @override
  SourceDescription? cachedDescription(String id) =>
      currentInteractions ?? super.cachedDescription(id);
  @override
  SourceWork get work => SourceWork.fromJson('sample.one', {
    'id': 'work',
    'title': '作品标题',
    'pageUrl': 'https://example.com/works/work',
    'isFavorite': false,
    'postedAt': '2026-10-09T10:30:00+08:00',
    'stats': {'views': 100, 'bookmarks': 20},
    'creator': {'id': 'author', 'name': '作者'},
    'tags': [
      {'name': '原文', 'translatedName': '译文'},
      {'name': '无翻译'},
    ],
    'assets': [
      {'id': 'one', 'width': 600, 'height': 400},
    ],
  });
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (['editFavorite', 'editFollow', 'sendComment'].contains(op)) {
      if (failWrite) {
        throw const PluginExecutionException('测试写入失败');
      }
      writes.add({'op': op, ...args});
      if (op == 'editFavorite' && patchFavoriteAfterEdit) {
        gallery.patch(WorkRef(id, '${args['id']}'), {'isFavorite': true});
      }
      if (op == 'editFollow') {
        gallery.patchEntity(id, 'creator', '${args['id']}', {
          'isFollowed': args['value'] == true,
        });
      }
      return {};
    }
    if (op == 'bookmarkInfo') return {'restrict': 'public', 'tags': '已有标签'};
    if (op == 'followInfo') return {'restrict': 'public', 'value': false};
    if (op == 'creator') {
      return {
        'id': 'author',
        'name': '作者',
        'backgroundUrl': 'fixture://cover',
        'avatarUrl': 'fixture://avatar',
        'description': '作者资料',
        if (profileUrl != null) 'profileUrl': profileUrl,
        'totalWorks': 1,
      };
    }
    if (op == 'creatorWorks' || op == 'related') return {'items': []};
    if (op == 'comments') {
      return {
        'comments': [
          {
            'id': 'comment',
            'author': {'id': 'other', 'name': '评论作者'},
            'text': '一条评论',
            'hasReplies': true,
            'postedAt': '2026-10-09T10:30:00+08:00',
          },
        ],
      };
    }
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe') {
      result['operations'] = [
        'getWork',
        'related',
        'favorite',
        'editFavorite',
        'bookmarkInfo',
        'follow',
        'editFollow',
        'followInfo',
        if (supportsComments) 'comments',
        'sendComment',
        'creator',
        'creatorWorks',
      ];
      result['actions'] = [
        {
          'id': 'editFavorite',
          'label': '收藏设置',
          'trigger': 'longPress',
          'target': 'favorite',
          'read': 'bookmarkInfo',
          'fields': [
            {
              'key': 'restrict',
              'label': '收藏可见性',
              'type': 'select',
              'options': [
                {'value': 'public', 'label': '公开'},
                {'value': 'private', 'label': '私密'},
              ],
            },
            {'key': 'tags', 'label': '收藏标签'},
          ],
        },
        {
          'id': 'editFollow',
          'label': '关注设置',
          'trigger': 'longPress',
          'target': 'follow',
          'scope': 'creator',
          'read': 'followInfo',
          'fields': [
            {'key': 'value', 'label': '关注作者', 'type': 'boolean'},
            {
              'key': 'restrict',
              'label': '关注可见性',
              'type': 'select',
              'options': [
                {'value': 'public', 'label': '公开关注'},
                {'value': 'private', 'label': '悄悄关注'},
              ],
            },
          ],
        },
        {'id': 'comments', 'label': '评论', 'page': true},
      ];
    }
    return result;
  }
}

void registerDetailCommentPagingTest() {
  testWidgets(
    'detail keeps its media and lets a swipe switch between work and comments',
    (tester) async {
      if (tester.binding is AutomatedTestWidgetsFlutterBinding) {
        tester.view.devicePixelRatio = 3;
        tester.view.physicalSize = const Size(1080, 2400);
        addTearDown(tester.view.reset);
      }
      final dir = Directory.systemTemp.createTempSync('comment-paging-');
      final file = File('${dir.path}/work.png');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await FileImage(file).evict();
          await file.delete();
          await dir.delete();
        });
      });
      final pixels = img.Image(width: 60, height: 40);
      img.fill(pixels, color: img.ColorRgb8(32, 130, 186));
      file.writeAsBytesSync(img.encodePng(pixels));
      final registry = DetailRegistry((await fixture()).store, file);
      await tester.pumpWidget(app(registry, const Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(file),
          tester.element(find.byType(Scaffold)),
        ).timeout(const Duration(seconds: 5)),
      );
      var nextPageRequests = 0;
      final sequence = GalleryWorkSequence(
        registry.work.instanceId,
        [registry.work.ref],
        loadMore: () async {
          nextPageRequests++;
          return [];
        },
      );
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref, sequence: sequence)),
      );
      await settleNativeImageFrames(tester, file);
      expect(find.byType(TabBarView), findsOneWidget);
      final mediaViewport = find.byType(NestedScrollView);
      final outerScroll = tester
          .state<NestedScrollViewState>(mediaViewport)
          .outerController;
      final sourceImage = find.descendant(
        of: find.byType(NestedScrollView, skipOffstage: false),
        matching: find.byType(SourceImage, skipOffstage: false),
        skipOffstage: false,
      );
      expect(sourceImage, findsOneWidget);
      final image = find.descendant(
        of: sourceImage,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RawImage &&
              widget.image?.width == pixels.width &&
              widget.image?.height == pixels.height,
          skipOffstage: false,
        ),
        skipOffstage: false,
      );
      Rect visibleImage() {
        expect(image, findsOneWidget);
        final visible = tester
            .getRect(image)
            .intersect(tester.getRect(mediaViewport));
        expect(visible.isEmpty, isFalse);
        expect(
          visible.bottom,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(TabBar)).dy),
        );
        expect(
          tester
              .hitTestOnBinding(visible.center)
              .path
              .any(
                (entry) => identical(entry.target, tester.renderObject(image)),
              ),
          isTrue,
        );
        return visible;
      }

      final mediaBounds = visibleImage();
      final media = tester.element(image);
      await tester.flingFrom(
        Offset(
          mediaBounds.left + mediaBounds.width * .85,
          mediaBounds.center.dy,
        ),
        Offset(-mediaBounds.width * .75, 0),
        900,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byTooltip('浏览选项'), findsNothing);
      expect(find.byTooltip('历史与屏蔽'), findsNothing);
      expect(find.byTooltip('切换来源'), findsOneWidget);
      final sourceOrb = find.byKey(const Key('floating_source_orb'));
      expect(sourceOrb, findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(TabBar)).dy,
        greaterThanOrEqualTo(mediaBounds.bottom),
      );
      expect(
        tester.getRect(find.byType(TabBar)).overlaps(tester.getRect(sourceOrb)),
        isFalse,
      );
      expect(find.text('收藏设置'), findsNothing);
      expect(find.text('编辑收藏'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('ID: work'),
        150,
        scrollable: _detailInfoScroll.first,
      );
      await tester.pumpAndSettle();
      expect(find.text('ID: work'), findsOneWidget);
      expect(find.text('600 × 400'), findsOneWidget);
      expect(find.byIcon(Icons.remove_red_eye_outlined), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('#原文'),
        200,
        scrollable: _detailInfoScroll.first,
      );
      await tester.pumpAndSettle();
      expect(find.text('#原文'), findsOneWidget);
      expect(find.text('译文'), findsOneWidget);
      expect(find.text('#无翻译'), findsOneWidget);
      expect(find.byType(InputChip), findsNothing);
      expect(find.text('查看评论'), findsNothing);
      final workScroll = tester.state<ScrollableState>(_detailInfoScroll.first);
      final commentsTab = find.widgetWithText(Tab, '评论');
      await tester.ensureVisible(commentsTab);
      await tester.pump();
      await tester.tap(commentsTab);
      await tester.pumpAndSettle();
      expect(find.byType(GalleryComments), findsOneWidget);
      expect(find.text('评论作者'), findsOneWidget);
      expect(tester.element(image), same(media));
      expect(find.byType(SourceWorkDetail), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      outerScroll.jumpTo(outerScroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final pager = tester
          .getRect(find.byType(TabBarView))
          .intersect(tester.getRect(mediaViewport));
      expect(pager.height, greaterThan(48));
      await tester.flingFrom(
        Offset(pager.left + pager.width * 0.12, pager.center.dy),
        Offset(pager.width * 0.76, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
      expect(
        tester.state<ScrollableState>(_detailInfoScroll.first),
        same(workScroll),
      );
      await tester.flingFrom(
        Offset(pager.right - pager.width * 0.12, pager.center.dy),
        Offset(-pager.width * 0.76, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);
      expect(find.text('一条评论').hitTestable(), findsOneWidget);
      expect(tester.element(image), same(media));
      final workTab = find.widgetWithText(Tab, '作品');
      // Without the legacy top-left bar, the work tab stays directly tappable.
      outerScroll.jumpTo(outerScroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(workTab.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
      outerScroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(visibleImage(), mediaBounds);
      expect(tester.element(image), same(media));
      expect(nextPageRequests, 0);
    },
  );
}

void main() {
  late DetailRegistry registry;
  setUp(() async {
    registry = DetailRegistry((await fixture()).store, File('unused-preview'));
  });

  testWidgets(
    'conditional interactions require an entity before remote reads',
    (tester) async {
      final action = SourceInteraction.fromJson({
        'id': 'favorite',
        'read': 'getWork',
        'stateKey': 'isFavorite',
        'when': {'type': 'post'},
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => performGalleryInteraction(
                  context,
                  registry,
                  'sample.one',
                  'work',
                  action,
                ),
                child: const Text('尝试互动'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('尝试互动'));
      await tester.pumpAndSettle();
      expect(registry.calls, isEmpty);
      expect(registry.writes, isEmpty);
    },
  );

  for (final change in [
    'entity',
    'declaration',
    'configuration',
    'removed declaration',
    'replaced operation',
  ]) {
    testWidgets(
      '$change changes while confirming prevent an interaction write',
      (tester) async {
        final action = SourceInteraction.fromJson({
          'id': 'favorite',
          'label': '收藏测试',
          'read': 'getWork',
          'stateKey': 'isFavorite',
          'confirmationRequired': true,
          'when': {'type': 'post'},
        });
        SourceDescription declaration(List<Map<String, dynamic>> actions) =>
            SourceDescription.fromJson({
              'operations': ['favorite', 'getWork', 'otherFavorite'],
              'interactions': actions,
            });
        registry.currentInteractions = declaration([action.data]);
        await tester.pumpWidget(
          app(
            registry,
            Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => performGalleryInteraction(
                    context,
                    registry,
                    'sample.one',
                    'work',
                    action,
                    entity: {...registry.work.data, 'type': 'post'},
                  ),
                  child: const Text('尝试互动'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('尝试互动'));
        await tester.pumpAndSettle();
        expect(find.text('收藏测试'), findsOneWidget);
        if (change == 'entity') {
          registry.gallery.patch(registry.work.ref, {'type': 'video'});
        } else if (change == 'configuration') {
          await registry.store.save(
            registry.store
                .find('sample.one')
                .copyWith(config: {'mode': 'other'}),
          );
        } else if (change == 'removed declaration') {
          registry.currentInteractions = declaration([]);
        } else {
          registry.currentInteractions = declaration([
            {
              ...action.data,
              if (change == 'declaration') 'enabled': false,
              if (change == 'replaced operation') 'operation': 'otherFavorite',
            },
          ]);
        }
        await tester.tap(find.text('收藏测试'));
        await tester.pumpAndSettle();
        expect(registry.calls, isNot(contains('favorite')));
        expect(registry.writes, isEmpty);
      },
    );
  }

  testWidgets(
    'work conditions hide inapplicable inline and floating interactions',
    (tester) async {
      final description = SourceDescription.fromJson({
        'operations': ['bookmark', 'like', 'getWork'],
        'interactions': [
          {
            'id': 'bookmark',
            'operation': 'bookmark',
            'read': 'getWork',
            'stateKey': 'isBookmarked',
            'when': {'type': 'post'},
          },
          {
            'id': 'like',
            'operation': 'like',
            'read': 'getWork',
            'stateKey': 'isLiked',
            'placement': 'floating',
            'when': {'type': 'post'},
          },
        ],
      });
      for (final type in ['post', 'video']) {
        final work = SourceWork.fromJson('sample.one', {
          'id': 'work',
          'type': type,
          'isLiked': false,
          'isBookmarked': false,
        });
        await tester.pumpWidget(
          app(
            registry,
            Scaffold(
              body: Column(
                children: [
                  GalleryInteractionRow(registry, work, description),
                  GalleryFloatingInteractions(registry, work, description),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(GalleryInteractionButton),
          type == 'post' ? findsNWidgets(2) : findsNothing,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an existing interaction button follows current entity conditions',
    (tester) async {
      final action = SourceInteraction.fromJson({
        'id': 'favorite',
        'label': '仅图文收藏',
        'read': 'getWork',
        'stateKey': 'isFavorite',
        'when': {'type': 'post'},
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryInteractionButton(
              registry,
              'sample.one',
              'work',
              action,
              entity: {...registry.work.data, 'type': 'post'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('仅图文收藏'), findsOneWidget);
      registry.gallery.patch(registry.work.ref, {'type': 'video'});
      await tester.pumpAndSettle();
      expect(find.text('仅图文收藏'), findsNothing);
    },
  );

  testWidgets('creator conditions hide following without a legacy fallback', (
    tester,
  ) async {
    registry.currentInteractions = SourceDescription.fromJson({
      'operations': ['follow', 'followInfo'],
      'interactions': [
        {
          'id': 'follow',
          'scope': 'creator',
          'read': 'followInfo',
          'stateKey': 'isFollowed',
          'when': {'extensions.canFollow': true},
        },
      ],
    });
    for (final allowed in [true, false, null]) {
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryFollowButton(registry, 'sample.one', {
              'id': 'author',
              if (allowed != null) 'extensions': {'canFollow': allowed},
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('关注'), allowed == true ? findsOneWidget : findsNothing);
    }
    expect(registry.calls, isEmpty);
  });

  testWidgets('work menus omit inapplicable declared favorites', (
    tester,
  ) async {
    final original = await registry.describe(registry.store.find('sample.one'));
    registry.currentInteractions = SourceDescription.fromJson({
      'operations': ['favorite', 'getWork', 'editFavorite', 'bookmarkInfo'],
      'actions': original.actions,
      'interactions': [
        {
          'id': 'favorite',
          'label': '仅图文收藏',
          'read': 'getWork',
          'stateKey': 'isFavorite',
          'when': {'type': 'post'},
        },
      ],
    });
    for (final type in ['post', 'video']) {
      final work = SourceWork.fromJson('sample.one', {
        ...registry.work.data,
        'type': type,
        'assets': <Object>[],
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(
              width: 320,
              height: 500,
              child: SourceWorkCard(registry, work),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(SourceWorkCard));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-preview-open')), findsNothing);
      expect(
        find.text('仅图文收藏'),
        type == 'post' ? findsOneWidget : findsNothing,
      );
      expect(find.text('收藏设置'), type == 'post' ? findsOneWidget : findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(registry.calls, isNot(contains('favorite')));
  });

  testWidgets('a legacy follow button respects a newly declared condition', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: GalleryFollowButton(registry, 'sample.one', {'id': 'author'}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(GalleryInteractionButton), findsNothing);
    registry.currentInteractions = SourceDescription.fromJson({
      'operations': ['follow', 'followInfo'],
      'interactions': [
        {
          'id': 'follow',
          'scope': 'creator',
          'read': 'followInfo',
          'stateKey': 'isFollowed',
          'when': {'extensions.canFollow': true},
        },
      ],
    });
    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(registry.calls, isNot(contains('follow')));
  });

  testWidgets('a legacy favorite button respects a newly declared condition', (
    tester,
  ) async {
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    expect(_detailFavorite, findsOneWidget);
    registry.currentInteractions = SourceDescription.fromJson({
      'operations': ['favorite', 'getWork'],
      'interactions': [
        {
          'id': 'favorite',
          'read': 'getWork',
          'stateKey': 'isFavorite',
          'when': {'type': 'post'},
        },
      ],
    });
    await tester.ensureVisible(_detailFavorite);
    await tester.pump();
    await tester.tap(_detailFavorite);
    await tester.pumpAndSettle();
    expect(registry.calls, isNot(contains('favorite')));
  });

  testWidgets('favorite settings recheck entity conditions before saving', (
    tester,
  ) async {
    final original = await registry.describe(registry.store.find('sample.one'));
    registry.currentInteractions = SourceDescription.fromJson({
      'operations': ['favorite', 'getWork', 'editFavorite', 'bookmarkInfo'],
      'actions': original.actions,
      'interactions': [
        {
          'id': 'favorite',
          'label': '仅图文收藏',
          'read': 'getWork',
          'stateKey': 'isFavorite',
          'when': {'type': 'post'},
        },
      ],
    });
    final work = SourceWork.fromJson('sample.one', {
      ...registry.work.data,
      'type': 'post',
      'assets': <Object>[],
    });
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: SizedBox(
            width: 320,
            height: 500,
            child: SourceWorkCard(registry, work),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(SourceWorkCard));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏设置'));
    await tester.pumpAndSettle();
    expect(find.text('已有标签'), findsOneWidget);
    registry.gallery.patch(work.ref, {'type': 'video'});
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(registry.writes, isEmpty);
  });

  testWidgets('successful settings may make their own condition false', (
    tester,
  ) async {
    final original = await registry.describe(registry.store.find('sample.one'));
    registry.patchFavoriteAfterEdit = true;
    registry.currentInteractions = SourceDescription.fromJson({
      'operations': ['favorite', 'getWork', 'editFavorite', 'bookmarkInfo'],
      'actions': original.actions,
      'interactions': [
        {
          'id': 'favorite',
          'read': 'getWork',
          'stateKey': 'isFavorite',
          'when': {'isFavorite': false},
        },
      ],
    });
    final form = original.actions.singleWhere((a) => a['id'] == 'editFavorite');
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showGalleryAction(
                context,
                registry,
                registry.work.ref,
                form,
                entity: registry.work.data,
              ),
              child: const Text('打开设置'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    expect(find.text('已有标签'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(registry.writes, hasLength(1));
    expect(registry.gallery.present(registry.work).isFavorite, true);
    expect(find.text('已有标签'), findsNothing);
    expect(find.text('没有可用操作'), findsNothing);
  });

  testWidgets(
    'legacy favorites use a current declaration with a distinct operation',
    (tester) async {
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();
      registry.currentInteractions = SourceDescription.fromJson({
        'operations': ['favorite', 'otherFavorite', 'getWork'],
        'interactions': [
          {
            'id': 'favorite',
            'operation': 'otherFavorite',
            'read': 'getWork',
            'stateKey': 'isFavorite',
            'when': {'isFavorite': false},
          },
        ],
      });
      await tester.ensureVisible(_detailFavorite);
      await tester.pump();
      await tester.tap(_detailFavorite);
      await tester.pumpAndSettle();
      expect(registry.calls, contains('otherFavorite'));
      expect(registry.calls, isNot(contains('favorite')));
    },
  );

  testWidgets('detail without comment capability shows just the work page', (
    tester,
  ) async {
    registry.supportsComments = false;
    var reads = 0;
    final sequence = GalleryWorkSequence(
      registry.work.instanceId,
      [registry.work.ref],
      loadMore: () async {
        reads++;
        return [];
      },
    );
    await tester.pumpWidget(
      app(registry, SourceWorkDetail(registry.work.ref, sequence: sequence)),
    );
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(SourceWorkDetail),
      const Offset(-350, 0),
      900,
    );
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(find.byTooltip('全屏查看图片'), findsNothing);
    expect(find.text('开始或继续阅读'), findsNothing);
    expect(find.byTooltip('上一个作品'), findsNothing);
    expect(find.byTooltip('下一个作品'), findsNothing);
    expect(find.byType(TabBarView), findsNothing);
  });

  registerDetailCommentPagingTest();

  testWidgets('tag long press saves locally and does not edit work bookmarks', (
    tester,
  ) async {
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('#原文'),
      200,
      scrollable: _detailInfoScroll.first,
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('#原文'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏标签（本地）'));
    await tester.pumpAndSettle();
    expect(registry.gallery.local('sample.one')['savedTags'], contains('原文'));
    expect(registry.writes, isEmpty);
  });

  testWidgets('work deposit is left of follow and retains its import entry', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final size in [const Size(400, 900), const Size(320, 900)]) {
      for (final scale in [1.0, 2.0]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          app(
            registry,
            SourceWorkDetail(registry.work.ref, key: UniqueKey()),
            scale: scale,
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('作者').first);
        await tester.pump();
        await tester.pumpAndSettle();
        final deposit = find.byType(AuthorLibraryButton);
        final follow = find.byTooltip('关注');
        expect(deposit, findsOneWidget);
        expect(find.text('入库到服务器'), findsNothing);
        expect(
          tester.getRect(deposit).right,
          lessThan(tester.getRect(follow).left),
        );
        expect(
          tester.getCenter(deposit).dy,
          closeTo(tester.getCenter(follow).dy, 1),
        );
        final authorButton = tester.widget<AuthorLibraryButton>(deposit);
        expect(authorButton.creatorRef.instanceId, 'sample.one');
        expect(authorButton.creatorRef.id, 'author');
        expect(authorButton.creatorRef.id, isNot(registry.work.id));
        expect(
          find.byKey(const ValueKey('detail-library-dock')),
          findsOneWidget,
        );
        expect(find.byTooltip('作品入库'), findsOneWidget);
        expect(find.byType(GalleryEntityMenuItems), findsNothing);
        expect(find.text('复制作品 ID'), findsNothing);
        for (final tooltip in ['分享作品', '复制链接', '打开原网页']) {
          final tool = find.byTooltip(tooltip);
          expect(tool, findsOneWidget);
          expect(
            find.ancestor(of: tool, matching: find.byType(HostActionTheme)),
            findsNothing,
          );
        }
        expect(registry.writes, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets(
    'bookmark long press reads settings and requires save before private write',
    (tester) async {
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(_detailFavorite);
      await tester.pump();
      await tester.longPress(_detailFavorite);
      await tester.pumpAndSettle();
      expect(find.text('已有标签'), findsOneWidget);
      expect(registry.writes, isEmpty);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('私密').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(registry.writes.single, containsPair('restrict', 'private'));
      expect(registry.writes.single, containsPair('tags', '已有标签'));
      expect(registry.writes.single, containsPair('op', 'editFavorite'));
    },
  );

  testWidgets(
    'creator retains cover without bars; long press can quietly follow a new author',
    (tester) async {
      await tester.pumpWidget(
        app(registry, const SourceCreator(CreatorRef('sample.one', 'author'))),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byTooltip('切换来源'), findsOneWidget);
      expect(find.bySemanticsLabel('作者头图'), findsOneWidget);
      expect(find.byType(GalleryEntityMenuItems), findsNothing);
      expect(find.text('复制作者 ID'), findsNothing);
      expect(find.text('关注设置'), findsNothing);
      await tester.longPress(find.text('关注'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      expect(registry.writes, isEmpty);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('悄悄关注').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(registry.writes.single, containsPair('restrict', 'private'));
      expect(registry.writes.single, containsPair('value', true));
      expect(find.text('已关注'), findsOneWidget);
    },
  );

  testWidgets('creator original page is direct and omitted for invalid links', (
    tester,
  ) async {
    for (final link in [
      'https://example.com/author',
      'javascript:alert(1)',
      'https://secret@example.com/author',
      '',
    ]) {
      registry.profileUrl = link;
      await tester.pumpWidget(
        app(
          registry,
          SourceCreator(
            const CreatorRef('sample.one', 'author'),
            key: UniqueKey(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('资料'));
      await tester.pumpAndSettle();
      final original = find.byTooltip('打开原网页');
      expect(
        original,
        link == 'https://example.com/author' ? findsOneWidget : findsNothing,
      );
      if (link == 'https://example.com/author') {
        expect(
          find.ancestor(of: original, matching: find.byType(HostActionTheme)),
          findsNothing,
        );
      }
      expect(find.byType(GalleryEntityMenuItems), findsNothing);
      expect(find.text('复制作者 ID'), findsNothing);
      expect(registry.writes, isEmpty);
    }
  });

  testWidgets(
    'reply stays in the comment composer and preserves separate drafts on failure',
    (tester) async {
      await tester.pumpWidget(
        app(registry, GalleryComments(registry, registry.work.ref)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '主评论草稿');
      await tester.tap(find.byTooltip('回复评论'));
      await tester.pumpAndSettle();
      expect(find.text('回复 评论作者'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '回复草稿');
      registry.failWrite = true;
      await tester.tap(find.byTooltip('发送评论'));
      await tester.pumpAndSettle();
      expect(find.text('回复草稿'), findsOneWidget);
      expect(
        registry.gallery.local('sample.one')['drafts'],
        containsPair('work:comment', '回复草稿'),
      );
      await tester.tap(find.byTooltip('取消回复'));
      await tester.pumpAndSettle();
      expect(find.text('主评论草稿'), findsOneWidget);
    },
  );

  testWidgets(
    'slow draft writes keep reply selection and sending mutually exclusive',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = SlowDraftPreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      await store.save(
        const SourceInstance(id: 'sample.one', pluginId: 'sample', name: '来源'),
      );
      registry = DetailRegistry(store, File('unused-preview'));
      await tester.pumpWidget(
        app(registry, GalleryComments(registry, registry.work.ref)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '主评论草稿');
      platform.gate = Completer<void>();
      await tester.tap(find.byTooltip('回复评论'));
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      await tester.tap(find.byTooltip('发送评论'));
      await tester.tap(find.byTooltip('回复评论'));
      await tester.pump();
      expect(registry.writes, isEmpty);
      platform.gate!.complete();
      await tester.pumpAndSettle();
      expect(
        registry.gallery.local('sample.one')['drafts'],
        containsPair('work:', '主评论草稿'),
      );
      expect(find.text('回复 评论作者'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '只给该评论的回复');
      await tester.tap(find.byTooltip('发送评论'));
      await tester.pumpAndSettle();
      expect(registry.writes.single, containsPair('parentId', 'comment'));
      expect(registry.writes.single, containsPair('text', '只给该评论的回复'));
      expect(find.text('主评论草稿'), findsOneWidget);
    },
  );

  testWidgets(
    'information and tag fit a narrow screen with large text and missing fields',
    (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: ListView(
              children: [
                GalleryWorkInformation(registry.work),
                GalleryWorkInformation(
                  SourceWork.fromJson('sample.one', {'id': 'empty'}),
                ),
                GalleryDetailTag(
                  '很长很长很长很长的原文标签',
                  translation: '很长的翻译内容',
                  onTap: () {},
                  onLongPress: () {},
                ),
              ],
            ),
          ),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('浏览 100'), findsOneWidget);
      expect(find.bySemanticsLabel('收藏 20'), findsOneWidget);
      semantics.dispose();
      expect(tester.takeException(), isNull);
    },
  );
}
