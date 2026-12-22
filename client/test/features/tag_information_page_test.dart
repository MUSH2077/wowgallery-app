import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/tag_information_page.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/core/host_strings.dart';

import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show FixtureRegistry, fixture;

class TagRegistry extends FixtureRegistry {
  TagRegistry(super.store);
  final reads = <(String, String, Map<String, dynamic>)>[];
  final pending = <Completer<Map<String, dynamic>>>[];
  bool delay = false, failAliases = false;
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'operations': [
      'wiki',
      'relatedTags',
      'tagAliases',
      'tagImplicationsOut',
      'tagImplicationsIn',
      'search',
    ],
  });
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    reads.add((id, op, {...parameters}));
    if (delay) {
      final response = Completer<Map<String, dynamic>>();
      pending.add(response);
      return response.future;
    }
    if (op == 'wiki') {
      return {
        'records': [
          {
            'id': 'wiki',
            'title': 'Wiki body retained',
            'description': 'Public synthetic content',
          },
        ],
      };
    }
    if (op == 'tagAliases' && failAliases) {
      throw const PluginExecutionException('Aliases offline');
    }
    if (op == 'tagAliases') {
      return {
        'canonicalName': 'canonical',
        'tags': [
          {'name': 'alias'},
        ],
      };
    }
    return {
      'tags': [
        {
          'name': op == 'relatedTags'
              ? 'cooccur'
              : op == 'tagImplicationsOut'
              ? 'outgoing'
              : 'incoming',
        },
      ],
    };
  }
}

void main() {
  late Locale previousLocale;
  setUp(() {
    previousLocale = HostStrings.locale;
    HostStrings.locale = const Locale('en');
  });
  tearDown(() => HostStrings.locale = previousLocale);
  testWidgets(
    'Wiki and related tags survive relation failure; retry only that group',
    (tester) async {
      final registry = TagRegistry((await fixture()).store)..failAliases = true;
      await tester.pumpWidget(
        app(registry, TagInformationPage(registry, 'sample.one', 'tag')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wiki body retained'), findsOneWidget);
      expect(find.text('Aliases offline'), findsOneWidget);
      expect(registry.reads, hasLength(5));
      registry.failAliases = false;
      await tester.ensureVisible(find.text('Retry this section'));
      await tester.tap(find.text('Retry this section'));
      await tester.pumpAndSettle();
      expect(find.text('canonical'), findsOneWidget);
      expect(registry.reads.where((v) => v.$2 == 'wiki'), hasLength(1));
      expect(registry.reads.where((v) => v.$2 == 'tagAliases'), hasLength(2));
    },
  );

  testWidgets(
    'same tag in a different source instance drops late old responses',
    (tester) async {
      final registry = TagRegistry((await fixture()).store)..delay = true;
      final id = ValueNotifier('sample.one');
      addTearDown(id.dispose);
      await tester.pumpWidget(
        app(
          registry,
          ValueListenableBuilder<String>(
            valueListenable: id,
            builder: (_, value, child) =>
                TagInformationPage(registry, value, 'same-tag'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(registry.pending, hasLength(5));
      id.value = 'sample.two';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(registry.pending, hasLength(10));
      for (final response in registry.pending.take(5)) {
        response.complete({
          'tags': [
            {'name': 'stale'},
          ],
        });
      }
      for (final response in registry.pending.skip(5)) {
        response.complete({
          'tags': [
            {'name': 'current'},
          ],
        });
      }
      await tester.pumpAndSettle();
      expect(find.text('stale'), findsNothing);
      expect(registry.reads.take(5).every((v) => v.$1 == 'sample.one'), true);
      expect(registry.reads.skip(5).every((v) => v.$1 == 'sample.two'), true);
      expect(find.text('current'), findsWidgets);
    },
  );

  testWidgets(
    'account invalidation clears pending groups and permits a fresh retry',
    (tester) async {
      final registry = TagRegistry((await fixture()).store)..delay = true;
      await tester.pumpWidget(
        app(registry, TagInformationPage(registry, 'sample.one', 'tag')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(registry.pending, hasLength(5));
      await registry.invalidateAccount('sample.one');
      await tester.pump();
      for (final response in registry.pending) {
        response.complete({
          'tags': [
            {'name': 'stale-account'},
          ],
        });
      }
      await tester.pumpAndSettle();
      expect(find.text('stale-account'), findsNothing);
      expect(
        find.text('Source context changed. Tap to reload'),
        findsOneWidget,
      );
      registry.delay = false;
      await tester.tap(find.text('Source context changed. Tap to reload'));
      await tester.pumpAndSettle();
      expect(find.text('canonical'), findsOneWidget);
    },
  );

  testWidgets(
    'normal credential renewal keeps the same account page and pending results',
    (tester) async {
      final registry = TagRegistry((await fixture()).store)..delay = true;
      await tester.pumpWidget(
        app(registry, TagInformationPage(registry, 'sample.one', 'tag')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(registry.pending, hasLength(5));
      final before = registry.browseSessionContext('sample.one');
      await registry.store.secrets.write(
        'sample.one',
        'syntheticRenewal',
        'public-test-only',
      );
      expect(registry.browseSessionContext('sample.one'), before);
      for (final response in registry.pending) {
        response.complete({
          'tags': [
            {'name': 'renewed'},
          ],
        });
      }
      await tester.pumpAndSettle();
      expect(find.text('renewed'), findsWidgets);
      expect(registry.reads, hasLength(5));
    },
  );

  testWidgets(
    'tag click searches exact tag; long press loads next level and back reuses page',
    (tester) async {
      final registry = TagRegistry((await fixture()).store);
      String? query;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, state) => Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                height: 400,
                child: TagInformationPage(registry, 'sample.one', 'tag'),
              ),
            ),
          ),
          GoRoute(
            path: '/sources/:instance/browse/search',
            builder: (_, state) {
              query = state.uri.queryParameters['query'];
              return const Scaffold(body: Text('Search destination'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(app(registry, const SizedBox(), router: router));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('canonical'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('canonical'));
      await tester.pumpAndSettle();
      expect(query, 'canonical');
      router.pop();
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(5));
      await tester.scrollUntilVisible(
        find.text('canonical'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final parentScroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final parentOffset = parentScroll.pixels;
      expect(parentOffset, greaterThan(0));
      await tester.longPress(find.text('canonical'));
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(10));
      expect(
        registry.reads.skip(5).every((v) => v.$3['query'] == 'canonical'),
        true,
      );
      router.pop();
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(10));
      expect(find.text('tag'), findsOneWidget);
      expect(parentScroll.pixels, parentOffset);
    },
  );
}
