import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_action_bar.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'gallery_frontend_test.dart' show app;
import 'source_host_test.dart' show FixtureRegistry, fixture;

class _PhaseARegistry extends FixtureRegistry {
  _PhaseARegistry(super.store);

  bool failCommentLike = false;
  Completer<void>? commentLikeGate;
  bool failTriple = false;
  bool commentLiked = false, videoLiked = false;
  bool watchLater = false;
  bool tripleLiked = false;
  int tripleCoins = 0;
  bool tripleFavoured = false;
  bool watchLaterNotNeeded = false;
  int commentLikes = 10;
  final callsLog = <(String, Map<String, dynamic>)>[];

  @override
  Future<String> interactionAccount(String id, String credential) async =>
      'user-1';

  @override
  Future<Map<String, dynamic>?> pendingForm(
    String instance,
    String id,
    Map<String, dynamic> action,
  ) async => null;

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> p, {
    PluginCancellation? cancellation,
  }) async {
    callsLog.add((op, {...p}));
    if (op == 'describe') {
      return {
        'operations': [
          'comments',
          'commentReplies',
          'commentState',
          'likeComment',
          'commentEmotes',
          'sendComment',
          'videoLikeInfo',
          'videoLike',
          'videoTripleInfo',
          'videoTriple',
          'videoWatchLaterInfo',
          'videoWatchLater',
        ],
        'commentFeed': {
          'sorts': ['hot', 'latest'],
          'threads': true,
          'richMedia': true,
          'likeInteraction': 'commentLike',
        },
        'commentEditor': {
          'operation': 'sendComment',
          'emojiOperation': 'commentEmotes',
          'hint': '写评论',
          'sendLabel': '发送',
        },
        'interactions': [
          {
            'id': 'commentLike',
            'label': '点赞评论',
            'operation': 'likeComment',
            'read': 'commentState',
            'stateKey': 'isLiked',
            'countKey': 'likes',
            'when': {'type': 'comment'},
          },
        ],
      };
    }
    if (op == 'comments') {
      return {
        'comments': [
          {
            'id': 'c1',
            'text': '主评论内容',
            'author': {'id': 'up-1', 'name': 'UP测试', 'level': 6},
            'pinned': true,
            'likedByCreator': true,
            'likes': commentLikes,
            'isLiked': commentLiked,
            'hasReplies': true,
            'replyCount': 2,
            'replies': [
              {
                'id': 'r1',
                'rootId': 'c1',
                'text': '热评预览回复',
                'author': {'id': 'u2', 'name': '路人甲'},
              },
            ],
          },
        ],
      };
    }
    if (op == 'commentReplies') {
      return {
        'parent': {
          'id': 'c1',
          'text': '主评论内容',
          'author': {'id': 'up-1', 'name': 'UP测试', 'level': 6},
        },
        'comments': [
          {
            'id': 'r1',
            'rootId': 'c1',
            'text': '楼中楼第一条回复',
            'author': {'id': 'u2', 'name': '路人甲'},
          },
        ],
      };
    }
    if (op == 'commentState') {
      return {'isLiked': commentLiked, 'likes': commentLikes};
    }
    if (op == 'likeComment') {
      await commentLikeGate?.future;
      if (failCommentLike) {
        throw const PluginExecutionException('点赞失败', code: 'network');
      }
      commentLiked = p['value'] == true;
      commentLikes += commentLiked ? 1 : -1;
      return {
        'confirmed': true,
        'isLiked': commentLiked,
        'likes': commentLikes,
      };
    }
    if (op == 'commentEmotes') {
      return {
        'emojis': [
          {'id': '[doge]', 'token': '[doge]'},
          {'id': '[大哭]', 'token': '[大哭]'},
        ],
        'packages': [
          {
            'id': 'pkg1',
            'name': '小黄脸',
            'size': 1,
            'emojis': [
              {'id': '[doge]', 'token': '[doge]'},
            ],
          },
          {
            'id': 'pkg2',
            'name': '热词',
            'size': 2,
            'emojis': [
              {'id': '[大哭]', 'token': '[大哭]', 'label': '大哭'},
            ],
          },
        ],
      };
    }
    if (op == 'videoLikeInfo') return {'value': videoLiked};
    if (op == 'videoLike') {
      videoLiked = p['value'] == true;
      return {'confirmed': true};
    }
    if (op == 'videoTripleInfo') {
      return {
        'confirm': true,
        'tripled': tripleLiked && tripleCoins >= 1 && tripleFavoured,
        '_readLiked': tripleLiked,
        '_readCoins': tripleCoins,
        '_readFavoured': tripleFavoured,
      };
    }
    if (op == 'videoTriple') {
      if (failTriple) {
        throw const PluginExecutionException('三连失败', code: 'network');
      }
      tripleLiked = true;
      tripleCoins = 2;
      tripleFavoured = true;
      return {'confirmed': true, 'tripled': true};
    }
    if (op == 'videoWatchLaterInfo') {
      return {'value': watchLater, 'isWatchLater': watchLater};
    }
    if (op == 'videoWatchLater') {
      if (watchLaterNotNeeded) {
        return {
          'confirmed': true,
          'writeStatus': 'notNeeded',
          'isWatchLater': watchLater,
        };
      }
      watchLater = p['value'] == true;
      return {'confirmed': true, 'isWatchLater': watchLater};
    }
    return {};
  }
}

void main() {
  testWidgets(
    'double-tap sends only a positive like and coalesces repeated taps',
    (tester) async {
      for (final liked in [true, false]) {
        final registry = _PhaseARegistry((await fixture()).store)
          ..videoLiked = liked;
        final key = GlobalKey<GalleryActionBarState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GalleryActionBar(
                key: key,
                registry: registry,
                reference: const WorkRef('sample.one', 'video:owned'),
                vertical: true,
                actions: const [
                  {
                    'id': 'videoLike',
                    'mode': 'toggle',
                    'icon': 'thumbUp',
                    'stateKey': 'isLiked',
                    'read': 'videoLikeInfo',
                    'operation': 'videoLike',
                    'confirmedWrite': true,
                    'label': '点赞',
                  },
                ],
              ),
            ),
          ),
        );
        key.currentState!
          ..likeOnce()
          ..likeOnce();
        await tester.pumpAndSettle();
        key.currentState!.likeOnce();
        await tester.pumpAndSettle();
        expect(registry.videoLiked, isTrue);
        expect(
          registry.callsLog.where((e) => e.$1 == 'videoLikeInfo'),
          hasLength(1),
        );
        final writes = registry.callsLog.where((e) => e.$1 == 'videoLike');
        expect(writes, hasLength(liked ? 0 : 1));
        if (!liked) expect(writes.single.$2['value'], isTrue);
      }
    },
  );
  testWidgets(
    'embedded comments open in-place reply thread, switch grouped emotes, and roll back failed optimistic likes',
    (tester) async {
      final registry = _PhaseARegistry((await fixture()).store);
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryComments(
              registry,
              const WorkRef('sample.one', 'video:BV1xx411c7mD'),
              embedded: true,
              creatorId: 'up-1',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Creator UP badge, level badge, pinned & creator-liked pills render cleanly.
      expect(find.text('UP'), findsOneWidget);
      expect(find.text('Lv.6'), findsOneWidget);
      expect(find.text('置顶'), findsOneWidget);
      expect(find.text('UP 主点赞'), findsOneWidget);

      // Optimistic comment like updates immediately, then rolls back on failure.
      registry.failCommentLike = true;
      final gate = registry.commentLikeGate = Completer<void>();
      expect(find.text('10'), findsOneWidget);
      await tester.tap(find.text('10'));
      await tester.pump();
      expect(find.text('11'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('10'), findsOneWidget);

      // Grouped inline emoji panel switches packages and inserts token.
      await tester.tap(find.byTooltip('选择表情'));
      await tester.pumpAndSettle();
      expect(find.text('[doge]'), findsOneWidget);
      expect(find.text('热词'), findsOneWidget);
      await tester.tap(find.text('热词'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('[大哭]'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '[大哭]',
      );
      await tester.tap(find.byTooltip('选择表情'));
      await tester.pumpAndSettle();

      // Opening replies in embedded mode mounts the in-place thread overlay.
      await tester.ensureVisible(find.textContaining('查看回复'));
      await tester.tap(find.textContaining('查看回复'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(('embedded-comment-thread', 'c1'))),
        findsOneWidget,
      );
      expect(find.text('楼中楼第一条回复'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(('embedded-comment-thread', 'c1'))),
        findsNothing,
      );
    },
  );

  testWidgets(
    'action bar long-press charge triggers triple confirmed write and rolls back on failure',
    (tester) async {
      final registry = _PhaseARegistry((await fixture()).store);
      const actions = <Map<String, dynamic>>[
        {
          'id': 'videoLike',
          'operation': 'videoLike',
          'read': 'videoLikeInfo',
          'icon': 'thumbUp',
          'mode': 'toggle',
          'longPressAction': 'videoTriple',
          'comboActionIds': ['videoLike', 'videoCoin', 'videoFavorite'],
          'label': '点赞',
        },
        {
          'id': 'videoCoin',
          'operation': 'videoCoin',
          'read': 'videoCoinInfo',
          'icon': 'coin',
          'label': '投币',
        },
        {
          'id': 'videoFavorite',
          'operation': 'videoFavorite',
          'read': 'videoFavoriteInfo',
          'icon': 'star',
          'label': '视频收藏夹',
        },
        {
          'id': 'videoTriple',
          'operation': 'videoTriple',
          'read': 'videoTripleInfo',
          'confirmedWrite': true,
          'icon': 'triple',
          'mode': 'combo',
          'comboActionIds': ['videoLike', 'videoCoin', 'videoFavorite'],
          'label': '一键三连',
        },
      ];

      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryActionBar(
              registry: registry,
              reference: const WorkRef('sample.one', 'video:BV1xx411c7mD'),
              actions: actions,
              entity: const {
                'stats': {'likes': 42, 'coins': 7, 'bookmarks': 15},
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Standalone triple button is hidden; combo remains reachable via long-press Like.
      expect(find.text('一键三连'), findsNothing);
      expect(
        find.byKey(const ValueKey(('detail-action-bar-item', 'videoTriple'))),
        findsNothing,
      );

      // Long-press Like past 1.05s charge duration to trigger triple combo.
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('点赞')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 1200));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(
        registry.callsLog.any((entry) => entry.$1 == 'videoTriple'),
        isTrue,
      );
      for (final id in ['videoLike', 'videoCoin', 'videoFavorite']) {
        final item = find.byKey(ValueKey(('detail-action-bar-item', id)));
        expect(tester.widget<Semantics>(item).properties.selected, isTrue);
      }

      // Now test rollback on failure in disableAnimations mode via long-press Like.
      final failRegistry = _PhaseARegistry((await fixture()).store)
        ..failTriple = true;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: app(
            failRegistry,
            Scaffold(
              body: GalleryActionBar(
                registry: failRegistry,
                reference: const WorkRef('sample.one', 'video:BV1xx411c7mD'),
                actions: actions,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final failGesture = await tester.startGesture(
        tester.getCenter(find.text('点赞')),
      );
      await tester.pump(const Duration(milliseconds: 1200));
      await failGesture.up();
      await tester.pumpAndSettle();
      for (final id in ['videoLike', 'videoCoin', 'videoFavorite']) {
        final item = find.byKey(ValueKey(('detail-action-bar-item', id)));
        expect(tester.widget<Semantics>(item).properties.selected, isFalse);
      }
      expect(find.textContaining('三连失败'), findsOneWidget);
    },
  );

  testWidgets(
    'triple combo persists active state across empty-field rebuilds and patches gallery',
    (tester) async {
      final registry = _PhaseARegistry((await fixture()).store);
      const ref = WorkRef('sample.one', 'video:BV1xx411c7mD');
      const actions = <Map<String, dynamic>>[
        {
          'id': 'videoLike',
          'operation': 'videoLike',
          'read': 'videoLikeInfo',
          'icon': 'thumbUp',
          'mode': 'toggle',
          'stateKey': 'isLiked',
          'countKey': 'likes',
          'longPressAction': 'videoTriple',
          'comboActionIds': ['videoLike', 'videoCoin', 'videoFavorite'],
          'label': '点赞',
        },
        {
          'id': 'videoCoin',
          'operation': 'videoCoin',
          'read': 'videoCoinInfo',
          'icon': 'coin',
          'stateKey': 'coins',
          'countKey': 'coins',
          'label': '投币',
        },
        {
          'id': 'videoFavorite',
          'operation': 'videoFavorite',
          'read': 'videoFavoriteInfo',
          'icon': 'star',
          'stateKey': 'folderIds',
          'countKey': 'bookmarks',
          'label': '视频收藏夹',
        },
        {
          'id': 'videoTriple',
          'operation': 'videoTriple',
          'read': 'videoTripleInfo',
          'confirmedWrite': true,
          'icon': 'triple',
          'mode': 'combo',
          'stateKey': 'tripled',
          'comboActionIds': ['videoLike', 'videoCoin', 'videoFavorite'],
          'label': '一键三连',
        },
      ];

      Widget buildBar(Map<String, dynamic> entity) => app(
        registry,
        Scaffold(
          body: GalleryActionBar(
            registry: registry,
            reference: ref,
            actions: actions,
            entity: entity,
          ),
        ),
      );

      await tester.pumpWidget(
        buildBar(const {
          'stats': {'likes': 10, 'coins': 2, 'bookmarks': 5},
        }),
      );
      await tester.pumpAndSettle();

      // Long-press Like past 500ms timeout + 1.05s charge duration to trigger triple combo.
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('点赞')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 1200));
      await gesture.up();
      await tester.pumpAndSettle();

      // Rebuild with a fresh entity lacking isLiked/coins/folderIds.
      await tester.pumpWidget(
        buildBar(const {
          'stats': {'likes': 11, 'coins': 3, 'bookmarks': 6},
        }),
      );
      await tester.pumpAndSettle();

      for (final id in ['videoLike', 'videoCoin', 'videoFavorite']) {
        final item = find.byKey(ValueKey(('detail-action-bar-item', id)));
        expect(
          tester.widget<Semantics>(item).properties.selected,
          isTrue,
          reason: id,
        );
      }
      final patched = registry.gallery.present(
        SourceWork.fromJson(ref.instanceId, {'id': ref.id}),
      );
      expect(patched.data['isLiked'], isTrue);
      expect(patched.data['coins'], 1);
      expect(patched.data['folderIds'], isNotEmpty);
      expect(patched.data['tripled'], isTrue);
      // Updated stats reconciled without double-counting.
      expect(find.text('11'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('6'), findsOneWidget);
    },
  );

  testWidgets(
    'non-bool stateKey values resolve active state and watchLater hydrates and toggles cleanly',
    (tester) async {
      final registry = _PhaseARegistry((await fixture()).store)
        ..watchLater = true;
      expect(galleryActionValueActive(true), isTrue);
      expect(galleryActionValueActive(false), isFalse);
      expect(galleryActionValueActive(2), isTrue);
      expect(galleryActionValueActive(0), isFalse);
      expect(galleryActionValueActive(const ['f1']), isTrue);
      expect(galleryActionValueActive(const <String>[]), isFalse);
      expect(galleryActionValueActive(null), isFalse);

      const ref = WorkRef('sample.one', 'video:BV1xx411c7mD');
      const actions = <Map<String, dynamic>>[
        {
          'id': 'videoCoin',
          'operation': 'videoCoin',
          'read': 'videoCoinInfo',
          'icon': 'coin',
          'stateKey': 'coins',
          'label': '投币',
        },
        {
          'id': 'videoFavorite',
          'operation': 'videoFavorite',
          'read': 'videoFavoriteInfo',
          'icon': 'star',
          'stateKey': 'folderIds',
          'label': '收藏',
        },
        {
          'id': 'videoWatchLater',
          'operation': 'videoWatchLater',
          'read': 'videoWatchLaterInfo',
          'confirmedWrite': true,
          'icon': 'watchLater',
          'mode': 'toggle',
          'stateKey': 'isWatchLater',
          'label': '稍后再看',
        },
      ];

      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryActionBar(
              registry: registry,
              reference: ref,
              actions: actions,
              entity: const {
                'coins': 2,
                'folderIds': ['folder-1'],
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Semantics>(
              find.byKey(
                const ValueKey(('detail-action-bar-item', 'videoCoin')),
              ),
            )
            .properties
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<Semantics>(
              find.byKey(
                const ValueKey(('detail-action-bar-item', 'videoFavorite')),
              ),
            )
            .properties
            .selected,
        isTrue,
      );
      // Hydrated watchLater state on mount.
      final watchLaterItem = find.byKey(
        const ValueKey(('detail-action-bar-item', 'videoWatchLater')),
      );
      expect(
        tester.widget<Semantics>(watchLaterItem).properties.selected,
        isTrue,
      );
      expect(
        registry.gallery
            .present(SourceWork.fromJson(ref.instanceId, {'id': ref.id}))
            .data['isWatchLater'],
        isTrue,
      );

      // Toggle watchLater OFF.
      await tester.tap(find.text('稍后再看'));
      await tester.pumpAndSettle();
      expect(registry.watchLater, isFalse);
      expect(
        tester.widget<Semantics>(watchLaterItem).properties.selected,
        isFalse,
      );

      // Toggle watchLater ON with notNeeded keeps confirmed state.
      registry.watchLater = true;
      registry.watchLaterNotNeeded = true;
      await tester.tap(find.text('稍后再看'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Semantics>(watchLaterItem).properties.selected,
        isTrue,
      );
    },
  );
}
