import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/features/source_host/gallery_interactions.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;
import 'gallery_frontend_test.dart' show app;

class SocialRegistry extends FixtureRegistry {
  SocialRegistry(super.store);
  String account = 'one';
  int sends = 0;
  bool replyPending = false;
  String? pendingCreatedId, confirmationHash;
  bool threadPaging = false, authFailure = false;
  Completer<Map<String, dynamic>>? delayedSend;
  @override
  Future<String> interactionAccount(String id, String credential) async =>
      account;
  @override
  Future<Map<String, dynamic>?> pendingInteraction(
    String id,
    String credential,
    String op,
    String entity,
  ) async => replyPending
      ? {
          'status': 'unknown',
          if (pendingCreatedId != null) 'createdId': pendingCreatedId,
        }
      : null;
  @override
  Future<Map<String, dynamic>> confirmPendingReply(
    String instance,
    String id,
    String? parentId,
    String createdId,
  ) async {
    replyPending = false;
    return {
      'confirmed': true,
      'createdId': createdId,
      'draftHash': confirmationHash,
    };
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> p, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(op);
    if (op == 'describe') {
      return {
        'operations': [
          'comments',
          'sendComment',
          'validateReply',
          'repost',
          'getWork',
        ],
        'commentEditor': {
          'draftScope': 'account',
          'accountCredential': 'userId',
          'validateOperation': 'validateReply',
          'confirmOperation': 'confirmComment',
          'title': '回复',
          'hint': '写下回复',
          'sendLabel': '发送回复',
        },
        'interactions': [
          {
            'id': 'repost',
            'label': '转帖',
            'operation': 'repost',
            'read': 'getWork',
            'stateKey': 'isReposted',
            'confirmationRequired': true,
          },
        ],
      };
    }
    if (op == 'comments' && authFailure) {
      await invalidateAccount(id, authenticationFailure: true);
      throw const PluginExecutionException('expired', code: 'auth');
    }
    if (op == 'comments' && threadPaging) {
      return p['cursor'] == null
          ? {
              'comments': [],
              'cursor': {'value': 'bottom'},
              'continuations': [
                {'value': 'a', 'module': 'A'},
                {'value': 'b', 'module': 'B'},
              ],
            }
          : {
              'comments': [
                {
                  'id': 'reply',
                  'text': '展开的回复',
                  'author': {'id': '3', 'name': '用户'},
                },
              ],
            };
    }
    if (op == 'comments') {
      return {
        'comments': [],
        'parent': {
          'id': '9',
          'description': '父帖',
          'creator': {'id': '1', 'name': '作者'},
        },
      };
    }
    if (op == 'getWork') return {'id': '9', 'isReposted': false};
    if (op == 'validateReply') return {'valid': true};
    if (op == 'sendComment') {
      sends++;
      if (delayedSend != null) return delayedSend!.future;
      replyPending = true;
      return {'confirmed': false, 'message': '结果待核对'};
    }
    return {'confirmed': true, 'isReposted': true};
  }
}

class _CommentMediaRegistry extends FixtureRegistry {
  _CommentMediaRegistry(super.store);

  static const resource = {
    'kind': 'http',
    'locator': 'https://example.com/picture.gif',
    'mimeType': 'image/gif',
  };
  final hints = <Map<String, dynamic>?>[];

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'describe') {
      return {
        'operations': ['comments'],
        'commentFeed': {'richMedia': true},
      };
    }
    return {
      'comments': [
        {
          'id': '1',
          'text': 'Attachment',
          'assets': [
            {'id': 'picture', 'thumbnailResource': resource},
          ],
        },
      ],
    };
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
    hints.add(hint);
    return File('test/fixtures/card_preview_two_frames.gif');
  }
}

class FollowingRegistry extends FixtureRegistry {
  FollowingRegistry(super.store);
  final requests = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> p, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'describe') {
      return {
        'operations': ['browse', 'search'],
        'entries': [
          {'id': 'following', 'label': '关注新作', 'template': 'gallery'},
          {'id': 'home', 'label': '媒体', 'template': 'gallery'},
        ],
        'navigation': {
          'startDestination': 'following',
          'destinations': [
            {
              'id': 'following',
              'label': '关注新作',
              'entries': ['following'],
            },
            {
              'id': 'media',
              'label': '媒体浏览',
              'entries': ['home'],
            },
          ],
        },
        'browseSpecs': [
          {'entry': 'following', 'emptyPageLimit': 3},
        ],
      };
    }
    requests.add({...p, 'operation': op});
    return {
      'items': [],
      if (p['entry'] == 'following')
        'cursor': {'value': 'next-${requests.length}'},
    };
  }
}

void main() {
  testWidgets('video comment attachment viewer keeps its authorized hint', (
    tester,
  ) async {
    final registry = _CommentMediaRegistry((await fixture()).store);
    await tester.pumpWidget(
      app(
        registry,
        GalleryComments(registry, const WorkRef('sample.one', '9')),
      ),
    );
    await tester.pumpAndSettle();
    final attachment = find.byType(SourceImage);
    expect(tester.widget<SourceImage>(attachment).firstFrameOnly, isTrue);
    await tester.tap(attachment);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final viewer = tester.widget<SourceMediaViewer>(
      find.byType(SourceMediaViewer),
    );
    expect(viewer.commentImages, isTrue);
    expect(viewer.work.assets.single['id'], 'picture');
    expect(viewer.applyBookmark, isFalse);
    expect(registry.hints, [
      _CommentMediaRegistry.resource,
      _CommentMediaRegistry.resource,
    ]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'confirming an old reply preserves a newer draft from another page',
    (tester) async {
      final registry = SocialRegistry((await fixture()).store)
        ..replyPending = true
        ..pendingCreatedId = 'old'
        ..confirmationHash = sha256
            .convert(utf8.encode('old draft'))
            .toString();
      await registry.gallery.updateLocal(
        'sample.one',
        (state) => {
          ...state,
          'drafts': {'one/9:': 'old draft'},
        },
      );
      await tester.pumpWidget(
        app(
          registry,
          GalleryComments(registry, const WorkRef('sample.one', '9')),
        ),
      );
      await tester.pumpAndSettle();
      await registry.gallery.updateLocal(
        'sample.one',
        (state) => {
          ...state,
          'drafts': {'one/9:': 'new draft from other page'},
        },
      );
      await tester.tap(find.text('重新核对回复'));
      await tester.pumpAndSettle();
      expect(
        jsonMap(registry.gallery.local('sample.one')['drafts'])['one/9:'],
        'new draft from other page',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(
        jsonMap(registry.gallery.local('sample.one')['drafts'])['one/9:'],
        'new draft from other page',
      );
    },
  );
  testWidgets(
    'default following preserves NASA media query and stops after three empty pages',
    (tester) async {
      final registry = FollowingRegistry((await fixture()).store);
      final source = registry.store.find('sample.one');
      await registry.store.save(
        source.copyWith(
          navigation: {
            'entry': 'home',
            'query': '@NASA',
            'filters': {'restrict': 'public'},
          },
        ),
      );
      await tester.pumpWidget(
        app(registry, const SourceBrowser(instanceId: 'sample.one')),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.length, 3);
      expect(
        registry.requests.every(
          (p) => p['entry'] == 'following' && p['query'] == '',
        ),
        true,
      );
      expect(find.text('继续查找图片'), findsOneWidget);
      await tester.tap(find.text('媒体浏览'));
      await tester.pumpAndSettle();
      expect(registry.requests.last['query'], '@NASA');
      expect(registry.requests.last['entry'], 'home');
    },
  );
  testWidgets('reply composer fits landscape with large text and keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 350);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final registry = SocialRegistry((await fixture()).store)
      ..replyPending = true;
    await tester.pumpWidget(
      app(
        registry,
        GalleryComments(registry, const WorkRef('sample.one', '9')),
        scale: 2,
        keyboard: 110,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('account change unlocks the composer while old send is pending', (
    tester,
  ) async {
    final registry = SocialRegistry((await fixture()).store)
      ..delayedSend = Completer();
    await tester.pumpWidget(
      app(
        registry,
        GalleryComments(registry, const WorkRef('sample.one', '9')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'old draft');
    await tester.tap(find.byTooltip('发送回复'));
    await tester.pump();
    registry.account = 'two';
    await registry.invalidateAccount('sample.one');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, true);
    registry.delayedSend!.complete({'confirmed': false});
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, true);
    expect(
      jsonMap(registry.gallery.local('sample.one')['drafts'])['one/9:'],
      'old draft',
    );
  });
  testWidgets('auth failure stops automatic reload and shows login error', (
    tester,
  ) async {
    final registry = SocialRegistry((await fixture()).store)
      ..authFailure = true;
    await tester.pumpWidget(
      app(
        registry,
        GalleryComments(registry, const WorkRef('sample.one', '9')),
      ),
    );
    await tester.pumpAndSettle();
    expect(registry.calls.where((v) => v == 'comments').length, 1);
    expect(find.textContaining('登录已失效'), findsOneWidget);
  });
  testWidgets('expanding one thread retains bottom and other thread cursors', (
    tester,
  ) async {
    final registry = SocialRegistry((await fixture()).store)
      ..threadPaging = true;
    await tester.pumpWidget(
      app(
        registry,
        GalleryComments(registry, const WorkRef('sample.one', '9')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('展开更多线程回复'), findsNWidgets(2));
    await tester.tap(find.text('展开更多线程回复').first);
    await tester.pumpAndSettle();
    expect(find.text('展开更多线程回复'), findsOneWidget);
    expect(find.text('加载更多评论'), findsOneWidget);
    expect(find.text('展开的回复'), findsOneWidget);
  });
  testWidgets('unknown reply keeps account draft and disables repeat send', (
    tester,
  ) async {
    final registry = SocialRegistry((await fixture()).store);
    await tester.pumpWidget(
      app(
        registry,
        GalleryComments(registry, const WorkRef('sample.one', '9')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'draft reply');
    await tester.tap(find.byTooltip('发送回复'));
    await tester.pumpAndSettle();
    expect(registry.sends, 1);
    expect(find.text('draft reply'), findsOneWidget);
    expect(
      jsonMap(registry.gallery.local('sample.one')['drafts'])['one/9:'],
      'draft reply',
    );
    await tester.tap(find.byTooltip('发送回复'));
    await tester.pumpAndSettle();
    expect(registry.sends, 1);
    registry.account = 'two';
    await registry.invalidateAccount('sample.one');
    await tester.pumpAndSettle();
    expect(find.text('draft reply'), findsNothing);
    expect(
      jsonMap(registry.gallery.local('sample.one')['drafts'])['one/9:'],
      'draft reply',
    );
  });
  testWidgets('repost opens explicit action before sending', (tester) async {
    final registry = SocialRegistry((await fixture()).store);
    final description = await registry.describe(
      registry.store.find('sample.one'),
    );
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: GalleryInteractionRow(
            registry,
            SourceWork.fromJson('sample.one', {'id': '9', 'isReposted': false}),
            description,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(registry.calls, isNot(contains('repost')));
    await tester.tap(find.text('转帖'));
    await tester.pumpAndSettle();
    expect(registry.calls, isNot(contains('repost')));
    await tester.tap(find.text('转帖').last);
    await tester.pumpAndSettle();
    expect(registry.calls.where((v) => v == 'repost').length, 1);
  });
}
