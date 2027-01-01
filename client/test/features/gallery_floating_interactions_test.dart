import 'dart:async';
import 'dart:io';
import 'dart:ui' show SemanticsAction;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/features/source_host/gallery_interactions.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/shared/widgets/host_action_theme.dart';
import 'gallery_detail_interactions_test.dart' show DetailRegistry;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;

class FloatingRegistry extends DetailRegistry {
  FloatingRegistry(super.store, super.file);
  final gates = <String, Completer<void>>{};
  final states = <String, bool>{'isLiked': false, 'isBookmarked': true};
  bool official = false;
  Map<String, dynamic>? interactionWhen;
  String workType = 'post';
  bool requireConfirmation = false;
  int epoch = 0;
  @override
  int accountVersion(String id) => epoch;
  @override
  Future<void> invalidateAccount(
    String id, {
    bool revokeFavoriteCovers = true,
    bool authenticationFailure = false,
    PluginExecutionException? accessFailure,
    PluginCancellation? completingRead,
    int? expectedAccount,
  }) async {
    await super.invalidateAccount(
      id,
      revokeFavoriteCovers: revokeFavoriteCovers,
      authenticationFailure: authenticationFailure,
      accessFailure: accessFailure,
      completingRead: completingRead,
      expectedAccount: expectedAccount,
    );
    epoch++;
    gallery.notifyInteraction();
  }

  @override
  SourceWork get work => SourceWork.fromJson('sample.one', {
    ...super.work.data,
    ...states,
    'type': workType,
    'description': '帖子正文',
  });
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'like' || op == 'bookmark') {
      writes.add({'op': op, ...args});
      await gates[op]?.future;
      if (failWrite) throw const PluginExecutionException('测试写入失败');
      final stateKey = op == 'like' ? 'isLiked' : 'isBookmarked';
      states[stateKey] = args['value'] == true;
      gallery.patch(WorkRef(id, '${args['id']}'), {stateKey: states[stateKey]});
      return {'confirmed': true, stateKey: states[stateKey]};
    }
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'comments') {
      result['comments'] = [
        for (final item in jsonMaps(result['comments']))
          {...item, 'pageUrl': 'https://example.com/reply/comment'},
      ];
    }
    if (op == 'describe') {
      result['operations'] = [
        'getWork',
        if (!official) ...['like', 'bookmark', 'comments', 'commentReplies'],
        'sendComment',
      ];
      result['interactions'] = [
        for (final pair in [
          ('like', '点赞', 'isLiked', 'heart'),
          ('bookmark', '书签', 'isBookmarked', 'bookmark'),
          ('repost', '转帖', 'isReposted', 'repost'),
        ])
          {
            'id': pair.$1,
            'label': pair.$2,
            'operation': pair.$1,
            'read': 'getWork',
            'stateKey': pair.$3,
            'icon': pair.$4,
            'placement': 'floating',
            if (interactionWhen != null) 'when': interactionWhen,
            if (requireConfirmation) 'confirmationRequired': true,
            'enabled': !official && pair.$1 != 'repost',
            if (official || pair.$1 == 'repost')
              'disabledReason': official ? '需要网页登录会话' : '转帖功能暂缓',
          },
      ];
      result['actions'] = [
        {
          'id': 'comments',
          'label': '查看回复',
          'page': true,
          'placement': 'body',
          'readOnly': true,
          'enabled': !official,
          if (official) 'disabledReason': '需要网页登录会话',
        },
      ];
      result['commentEditor'] = {'title': '回复', 'operation': 'sendComment'};
    }
    return result;
  }
}

void main() {
  late FloatingRegistry registry;
  setUp(
    () async => registry = FloatingRegistry(
      (await fixture()).store,
      File('unused-preview'),
    ),
  );

  testWidgets('matching entity conditions allow the declared interaction', (
    tester,
  ) async {
    registry.interactionWhen = {'type': 'post'};
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('点赞'));
    await tester.pump();
    await tester.tap(find.byTooltip('点赞'));
    await tester.pumpAndSettle();
    expect(registry.writes, [
      {'op': 'like', 'id': 'work', 'value': true},
    ]);
  });

  testWidgets('queued controls retain the source configuration from the tap', (
    tester,
  ) async {
    registry.gates['like'] = Completer<void>();
    final description = await registry.describe(
      registry.store.find('sample.one'),
    );
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: Row(
            children: [
              for (final action in description.interactions.where(
                (v) => v.enabled,
              ))
                GalleryInteractionButton(
                  registry,
                  'sample.one',
                  'work',
                  action,
                  entity: registry.work.data,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('点赞'));
    await tester.pump();
    await tester.tap(find.byTooltip('点赞'));
    await tester.pump();
    await tester.ensureVisible(find.byTooltip('取消书签'));
    await tester.pump();
    await tester.tap(find.byTooltip('取消书签'));
    await tester.pump();
    expect(registry.writes.map((w) => w['op']), ['like']);
    await registry.store.save(
      registry.store.find('sample.one').copyWith(config: {'mode': 'other'}),
    );
    registry.gates['like']!.complete();
    await tester.pumpAndSettle();
    expect(registry.writes.map((w) => w['op']), ['like']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail floats independent states and opens read-only replies', (
    tester,
  ) async {
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    final box = find.byKey(const ValueKey('detail-remote-action-box'));
    expect(box, findsOneWidget);
    final like = find.byTooltip('点赞');
    final bookmark = find.byTooltip('取消书签');
    final repost = find.byTooltip('转帖功能暂缓');
    expect(find.descendant(of: box, matching: like), findsOneWidget);
    expect(find.descendant(of: box, matching: bookmark), findsOneWidget);
    expect(find.descendant(of: box, matching: repost), findsOneWidget);
    final likeRect = tester.getRect(like);
    final bookmarkRect = tester.getRect(bookmark);
    final repostRect = tester.getRect(repost);
    expect(likeRect.height, greaterThanOrEqualTo(48));
    expect(likeRect.width, greaterThanOrEqualTo(48));
    expect(likeRect.left, lessThan(bookmarkRect.left));
    expect(bookmarkRect.left, lessThan(repostRect.left));
    expect(bookmarkRect.center.dy, closeTo(likeRect.center.dy, 1));
    expect(repostRect.center.dy, closeTo(likeRect.center.dy, 1));
    await tester.ensureVisible(repost);
    await tester.pump();
    await tester.tap(repost.hitTestable());
    expect(registry.writes, isEmpty);
    expect(find.text('查看回复'), findsNothing);
    final comments = find.widgetWithText(Tab, '评论');
    await tester.ensureVisible(comments);
    await tester.pump();
    await tester.tap(comments.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(GalleryComments), findsOneWidget);
    expect(
      tester.widget<GalleryComments>(find.byType(GalleryComments)).embedded,
      isTrue,
    );
    expect(find.text('评论作者'), findsOneWidget);
    expect(find.byTooltip('打开原网页'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.widgetWithText(Tab, '作品'));
    await tester.pumpAndSettle();
    expect(find.byType(GalleryComments).hitTestable(), findsNothing);
  });

  testWidgets(
    'each control waits independently and failed writes retain state',
    (tester) async {
      registry.gates['like'] = Completer<void>();
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('点赞'));
      await tester.pump();
      final like = find.byTooltip('点赞');
      final likePosition = tester.getCenter(like.hitTestable());
      await tester.tap(like);
      await tester.pump();
      await tester.tapAt(likePosition);
      await tester.ensureVisible(find.byTooltip('取消书签'));
      await tester.pump();
      await tester.tap(find.byTooltip('取消书签'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
      expect(registry.writes.map((v) => v['op']), ['like']);
      registry.gates['like']!.complete();
      await tester.pumpAndSettle();
      expect(registry.writes.map((v) => v['op']), ['like', 'bookmark']);
      expect(find.byTooltip('取消点赞'), findsOneWidget);
      expect(find.byTooltip('书签'), findsOneWidget);
      registry.failWrite = true;
      await tester.ensureVisible(find.byTooltip('书签'));
      await tester.pump();
      await tester.tap(find.byTooltip('书签'));
      await tester.pumpAndSettle();
      expect(find.text('测试写入失败'), findsOneWidget);
      expect(find.byTooltip('书签'), findsOneWidget);
      expect(find.byTooltip('取消点赞'), findsOneWidget);
    },
  );

  testWidgets(
    'unknown and official states are explicit; narrow large text fits',
    (tester) async {
      registry.states.clear();
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref), scale: 2),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.help_outline), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      registry.official = true;
      await tester.pumpWidget(
        app(
          registry,
          SourceWorkDetail(registry.work.ref, key: UniqueKey()),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('需要网页登录会话'), findsNWidgets(4));
      final officialAction = find.byTooltip('需要网页登录会话').first;
      await tester.ensureVisible(officialAction);
      await tester.pump();
      await tester.tap(officialAction.hitTestable());
      expect(registry.writes, isEmpty);
      await tester.scrollUntilVisible(
        find.text('查看回复'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(
              find.ancestor(
                of: find.text('查看回复'),
                matching: find.byType(TextButton),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'floating actions remain visible in both themes with accessible taps',
    (tester) async {
      final semantics = tester.ensureSemantics();
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          app(
            registry,
            Theme(
              data: ThemeData(
                colorScheme: ColorScheme.fromSeed(
                  seedColor: Colors.blue,
                  brightness: brightness,
                ),
              ),
              child: SourceWorkDetail(registry.work.ref, key: UniqueKey()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final like = find.bySemanticsLabel('点赞');
        expect(like, findsOneWidget);
        expect(
          tester
              .getSemantics(like)
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          true,
        );
        expect(
          tester.getRect(like).bottom,
          lessThanOrEqualTo(tester.view.physicalSize.height),
        );
        expect(tester.takeException(), isNull);
      }
      semantics.dispose();
    },
  );

  test(
    'queued interactions cannot follow a previous account into a new session',
    () async {
      final gate = Completer<void>();
      final ran = <String>[];
      final first = registry.queueInteraction(
        'sample.one',
        'work',
        'work',
        () async {
          ran.add('first');
          await gate.future;
        },
      );
      final next = registry.queueInteraction(
        'sample.one',
        'work',
        'work',
        () async => ran.add('next'),
      );
      final assertion = expectLater(
        next,
        throwsA(isA<PluginExecutionException>()),
      );
      await Future<void>.delayed(Duration.zero);
      registry.epoch++;
      gate.complete();
      await first;
      await assertion;
      expect(ran, ['first']);
      await registry.queueInteraction(
        'sample.one',
        'work',
        'work',
        () async => ran.add('current'),
      );
      expect(ran, ['first', 'current']);
    },
  );

  testWidgets(
    'floating actions follow their monochrome source and replies keep the host palette',
    (tester) async {
      final brand = SourceBranding.fromJson({
        'color': '#000000',
        'light': {'foreground': '#000000', 'background': '#000000'},
        'dark': {'foreground': '#FFFFFF', 'background': '#000000'},
      });
      for (final host in [buildLightTheme(), buildDarkTheme()]) {
        await tester.pumpWidget(
          app(
            registry,
            ProviderScope(
              overrides: [
                sourceBrandingProvider(
                  'sample.one',
                ).overrideWith((ref) async => brand),
              ],
              child: HostTheme(
                data: host,
                child: Theme(
                  data: host,
                  child: SourceWorkDetail(registry.work.ref, key: UniqueKey()),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final expectedActiveBg = host.brightness == Brightness.dark
            ? Colors.white
            : Colors.black;
        final expectedActiveFg = host.brightness == Brightness.dark
            ? Colors.black
            : Colors.white;
        final bookmarkTile = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byTooltip('取消书签'),
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(
          (bookmarkTile.decoration! as BoxDecoration).color,
          expectedActiveBg,
        );
        final bookmarkIcon = tester.widget<Icon>(
          find.descendant(
            of: find.byTooltip('取消书签'),
            matching: find.byIcon(Icons.bookmark),
          ),
        );
        expect(bookmarkIcon.color, expectedActiveFg);
        expect(
          find.descendant(
            of: find.byTooltip('点赞'),
            matching: find.byIcon(Icons.favorite_border),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byTooltip('取消书签'),
            matching: find.byIcon(Icons.bookmark),
          ),
          findsOneWidget,
        );
        final repostSemantics = tester.widget<Semantics>(
          find.descendant(
            of: find.byTooltip('转帖功能暂缓'),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.enabled != null,
            ),
          ),
        );
        expect(repostSemantics.properties.enabled, isFalse);
        expect(
          tester.widget<Icon>(find.byIcon(Icons.repeat)).color,
          isNot(Colors.white),
        );
        final reply = find.widgetWithText(Tab, '评论');
        await tester.tap(reply);
        await tester.pumpAndSettle();
        expect(
          Theme.of(
            tester.element(find.byType(GalleryComments)),
          ).colorScheme.primary,
          host.colorScheme.primary,
        );
        await tester.tap(find.widgetWithText(Tab, '作品'));
        await tester.pumpAndSettle();
        registry.gates['like'] = Completer<void>();
        await tester.ensureVisible(find.byTooltip('点赞'));
        await tester.pump();
        await tester.tap(find.byTooltip('点赞'));
        await tester.pump();
        final progress = tester.widget<CircularProgressIndicator>(
          find.descendant(
            of: find.byTooltip('点赞'),
            matching: find.byType(CircularProgressIndicator),
          ),
        );
        expect(progress.color, isNotNull);
        expect(find.byTooltip('取消书签'), findsOneWidget);
        registry.gates['like']!.complete();
        await tester.pumpAndSettle();
        expect(find.byTooltip('取消点赞'), findsOneWidget);
        registry.states['isLiked'] = false;
        registry.gallery.patch(registry.work.ref, {'isLiked': false});
        expect(tester.takeException(), isNull);
      }
    },
  );
}
