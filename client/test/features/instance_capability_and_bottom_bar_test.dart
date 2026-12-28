import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_bottom_bar_editor.dart';
import 'package:wowgallery/features/source_host/source_bottom_bar_resolver.dart';
import 'package:wowgallery/features/source_host/source_capability_settings.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_bottom_bar_policy.dart';
import 'package:wowgallery/plugins/source_capability_policy.dart';
import 'package:wowgallery/plugins/source_media_policy.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'source_host_test.dart' show FixtureRegistry;

Map<String, dynamic> _richDeclarationJson() => {
  'operations': [
    'browse',
    'search',
    'searchSuggestions',
    'getWork',
    'resolveMedia',
    'favorite',
    'follow',
    'comments',
    'sendComment',
    'creator',
    'creatorWorks',
    'discoverCreatorLinks',
    'resolveCreator',
    'related',
    'accountInfo',
  ],
  'entries': [
    {'id': 'discover', 'label': '发现'},
    {'id': 'ranking', 'label': '排行榜'},
    {'id': 'following', 'label': '关注新作'},
    {'id': 'bookmarks', 'label': '收藏'},
  ],
  'navigation': {
    'startDestination': 'discover',
    'destinations': [
      {
        'id': 'discover',
        'label': '发现',
        'kind': 'browse',
        'section': 'browse',
        'icon': 'explore',
        'entries': ['discover'],
      },
      {
        'id': 'ranking',
        'label': '排行榜',
        'kind': 'browse',
        'section': 'browse',
        'icon': 'trending',
        'entries': ['ranking'],
      },
      {
        'id': 'following',
        'label': '关注',
        'kind': 'browse',
        'section': 'activity',
        'icon': 'people',
        'entries': ['following'],
      },
      {
        'id': 'bookmarks',
        'label': '收藏',
        'kind': 'browse',
        'section': 'personal',
        'icon': 'favorite',
        'entries': ['bookmarks'],
      },
      {'id': 'settings', 'label': '设置', 'kind': 'settings', 'icon': 'settings'},
    ],
  },
  'search': {
    'suggestions': true,
    'targets': [
      {'id': 'works', 'label': '作品'},
    ],
  },
  'interactions': [
    {
      'id': 'fav',
      'label': '收藏',
      'operation': 'favorite',
      'read': 'bookmarkInfo',
      'stateKey': 'isFavorite',
      'scope': 'work',
    },
    {
      'id': 'fol',
      'label': '关注',
      'operation': 'follow',
      'read': 'followInfo',
      'stateKey': 'isFollowed',
      'scope': 'creator',
    },
  ],
  'commentFeed': {'operation': 'comments'},
  'commentEditor': {'operation': 'sendComment'},
  'creatorIntegration': {'discoveryOperation': 'discoverCreatorLinks'},
};

Map<String, dynamic> _simpleSourceJson() => {
  'operations': ['browse', 'getWork', 'resolveMedia'],
  'entries': [
    {'id': 'all', 'label': '全部'},
  ],
  'navigation': {
    'startDestination': 'all',
    'destinations': [
      {
        'id': 'all',
        'label': '全部',
        'kind': 'browse',
        'section': 'browse',
        'entries': ['all'],
      },
      {'id': 'settings', 'label': '设置', 'kind': 'settings', 'icon': 'settings'},
    ],
  },
};

class _RawSpecFixtureRegistry extends FixtureRegistry {
  _RawSpecFixtureRegistry(super.store, this.rawJson);
  final Map<String, dynamic> rawJson;

  @override
  Future<SourceDescription> rawSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson(rawJson);

  @override
  Future<SourceDescription> rawLocalSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson(rawJson);

  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    final raw = SourceDescription.fromJson(rawJson);
    final policy = capabilityPolicies.policyFor(id);
    if (policy.isDefault) return raw;
    return SourceDescription.fromJson(
      SourceCapabilityProjector.projectRawJson(rawJson, raw, policy),
    );
  }

  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) => specification(id, cancellation: cancellation);
}

void main() {
  test(
    'partial declarations preserve write aliases and lifecycle exemptions',
    () {
      final raw = SourceDescription.fromJson({
        ..._richDeclarationJson(),
        'operations': [
          'getWork',
          'vote',
          'customAuth',
          'imageSearch',
          'refreshAuth',
          'alias',
        ],
        'interactions': [
          for (final name in ['alias', 'outOfBand', 'refreshAuth'])
            {
              'id': name,
              'operation': name,
              'read': 'getWork',
              'stateKey': 'isFavorite',
              'scope': 'work',
            },
        ],
        'commentEditor': {'operation': 'postReply'},
      });
      const policy = SourceCapabilityPolicy(readOnly: true);
      final denied = policy.resolveBlockedOperations(raw);
      expect(denied.toList(), [
        'vote',
        'customAuth',
        'imageSearch',
        'alias',
        'outOfBand',
        'postReply',
      ]);
      for (final op in denied) {
        expect(requiresIsolatedExecution(raw, op), isTrue, reason: op);
        expect(policy.allowsOperation(raw, op), isFalse, reason: op);
      }
      for (final op in ['getWork', 'refreshAuth', 'undeclaredAuth']) {
        expect(policy.allowsOperation(raw, op), isTrue, reason: op);
      }
      for (final op in ['saveFollowingGroup', 'videoWatchLater', 'favorite']) {
        expect(policy.allowsOperation(null, op), isFalse, reason: op);
        expect(policy.allowsOperation(raw, op), isFalse, reason: op);
      }
    },
  );

  test('entry and operation overrides do not disable unrelated operations', () {
    final raw = SourceDescription.fromJson(_richDeclarationJson());
    const policy = SourceCapabilityPolicy(
      disabledEntries: {'discover'},
      disabledOperations: {'follow', 'accountInfo'},
    );
    expect(policy.allowsOperation(raw, 'accountInfo'), isTrue);
    expect(policy.allowsOperation(raw, 'browse'), isTrue);
    expect(policy.allowsOperation(raw, 'follow'), isFalse);
    expect(policy.allowsOperation(raw, 'favorite'), isTrue);
  });

  group('T-30 & T-31: Instance Capability Policy & Read-Only Enforcement', () {
    test(
      'read-only mode prunes writes while keeping reads & anonymous creator mapping',
      () {
        final rawJson = _richDeclarationJson();
        final raw = SourceDescription.fromJson(rawJson);
        const policy = SourceCapabilityPolicy(readOnly: true);

        final projectedJson = SourceCapabilityProjector.projectRawJson(
          rawJson,
          raw,
          policy,
        );
        final effective = SourceDescription.fromJson(projectedJson);

        // Write operations & UI declarations removed.
        expect(effective.capabilities.supports('favorite'), isFalse);
        expect(effective.capabilities.supports('follow'), isFalse);
        expect(effective.capabilities.supports('sendComment'), isFalse);
        expect(effective.interactions, isEmpty);
        expect(effective.commentEditor, isEmpty);

        // Read operations & anonymous creator mapping remain intact!
        expect(effective.capabilities.supports('browse'), isTrue);
        expect(effective.capabilities.supports('search'), isTrue);
        expect(effective.capabilities.supports('comments'), isTrue);
        expect(effective.capabilities.supports('discoverCreatorLinks'), isTrue);
        expect(
          effective.creatorIntegration.discoveryOperation,
          'discoverCreatorLinks',
        );

        // Runtime operation gate matches projection.
        expect(policy.allowsOperation(raw, 'favorite'), isFalse);
        expect(policy.allowsOperation(raw, 'follow'), isFalse);
        expect(policy.allowsOperation(raw, 'sendComment'), isFalse);
        expect(policy.allowsOperation(raw, 'discoverCreatorLinks'), isTrue);
        expect(policy.allowsOperation(raw, 'refreshAuth'), isTrue);
        expect(policy.allowsOperation(raw, 'describe'), isTrue);
      },
    );

    test(
      'disabling media_download blocks download/offline via SourceMediaPolicy while keeping preview',
      () {
        final rawJson = _richDeclarationJson();
        final raw = SourceDescription.fromJson(rawJson);
        final policy = SourceCapabilityPolicy(
          disabledDomains: {CapabilityDomain.mediaDownload.id},
        );

        final projected = SourceDescription.fromJson(
          SourceCapabilityProjector.projectRawJson(rawJson, raw, policy),
        );
        final mediaPolicy = SourceMediaPolicy(projected);
        expect(mediaPolicy.allows('image', SourceMediaUse.preview), isTrue);
        expect(mediaPolicy.allows('image', SourceMediaUse.download), isFalse);
        expect(mediaPolicy.allows('image', SourceMediaUse.offline), isFalse);
      },
    );

    test(
      'disabling personalRemote & search cleanly updates destinations and search targets',
      () {
        final rawJson = _richDeclarationJson();
        final raw = SourceDescription.fromJson(rawJson);
        final policy = SourceCapabilityPolicy(
          disabledDomains: {
            CapabilityDomain.search.id,
            CapabilityDomain.personalRemote.id,
            CapabilityDomain.creatorMapping.id,
          },
        );

        final effective = SourceDescription.fromJson(
          SourceCapabilityProjector.projectRawJson(rawJson, raw, policy),
        );
        expect(effective.capabilities.supports('search'), isFalse);
        expect(effective.search.targets, isEmpty);
        expect(effective.search.suggestions, isFalse);
        expect(effective.creatorIntegration.discoveryOperation, isNull);
        expect(
          effective.capabilities.supports('discoverCreatorLinks'),
          isFalse,
        );
        expect(
          effective.navigation.destinations.map((d) => d.id),
          isNot(containsAll(['following', 'bookmarks'])),
        );
        expect(
          effective.navigation.destinations.map((d) => d.id),
          containsAll(['discover', 'ranking', 'settings']),
        );
      },
    );

    test(
      'SourceHostBridge blocks non-GET HTTP writes when readOnly unless auth lifecycle exempt',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = SourceStore(
          prefs,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        );
        const instance = SourceInstance(
          id: 'db.readonly',
          pluginId: 'danbooru',
          name: 'Danbooru ReadOnly',
        );
        final manifest = PluginManifest.fromJson({
          'id': 'danbooru',
          'name': 'Danbooru',
          'version': '1.0.0',
          'publisher': 'wowgallery.sites',
          'sdkMajor': 1,
          'entry': 'main.dart',
          'permissions': ['http'],
          'domains': ['danbooru.donmai.us'],
        });

        final bridge = SourceHostBridge(
          store,
          platformCall: (_, _, _, _) async => null,
        )..isReadOnlyInstance = (id) => id == 'db.readonly';

        await expectLater(
          () => bridge.call(manifest, instance, 'http', {
            'method': 'POST',
            'url': 'https://danbooru.donmai.us/favorites.json',
          }, CancelToken()),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'capability_disabled',
            ),
          ),
        );
      },
    );

    test(
      'SourceCapabilityPolicyStore persists per-instance policies across reload',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storeA = SourceCapabilityPolicyStore(prefs);
        await storeA.setReadOnly('pixiv.1', true);
        await storeA.setDomainEnabled(
          'pixiv.1',
          CapabilityDomain.search,
          false,
        );

        expect(storeA.policyFor('pixiv.1').readOnly, isTrue);
        expect(storeA.policyFor('pixiv.2').readOnly, isFalse);

        final storeB = SourceCapabilityPolicyStore(prefs);
        expect(storeB.policyFor('pixiv.1').readOnly, isTrue);
        expect(
          storeB.policyFor('pixiv.1').isDomainDisabled(CapabilityDomain.search),
          isTrue,
        );
        expect(storeB.policyFor('pixiv.2').isDefault, isTrue);
      },
    );
  });

  group('T-33: Declarative Per-Instance Source Bottom Bar Resolver', () {
    test(
      'start destinations select their section unless pinned or overridden',
      () {
        final data = _richDeclarationJson();
        (data['navigation'] as Map)['startDestination'] = 'following';
        final desc = SourceDescription.fromJson(data);
        String selected({
          String? start,
          String? section,
          SourceBottomBarConfig config = const SourceBottomBarConfig(),
        }) => SourceBottomBarResolver.matchSelectedTabId(
          tabs: SourceBottomBarResolver.resolve(desc, config).tabs,
          description: desc,
          configuredStartDestination: start,
          explicitSection: section,
        );

        expect(selected(), 'sec:activity');
        expect(selected(start: 'bookmarks'), 'sec:personal');
        expect(selected(start: 'removed'), 'sec:activity');
        expect(selected(start: 'bookmarks', section: 'browse'), 'sec:browse');
        expect(
          selected(
            config: SourceBottomBarConfig(
              customized: true,
              slots: [
                SourceBottomBarSlot.section('browse'),
                SourceBottomBarSlot.section('activity'),
                SourceBottomBarSlot.destination('following'),
              ],
            ),
          ),
          'dst:following',
        );
      },
    );

    test(
      'smart defaults omit empty activity/personal tabs on simple sources',
      () {
        final simple = SourceDescription.fromJson(_simpleSourceJson());
        final resolved = SourceBottomBarResolver.resolve(
          simple,
          const SourceBottomBarConfig(),
        );
        expect(resolved.tabs.map((t) => t.id), [
          'sec:browse',
          'sec:local',
          'sec:settings',
        ]);
        expect(resolved.showBottomBar, isTrue);
        expect(resolved.needsAppBarSettingsShortcut, isFalse);
      },
    );

    test(
      'custom pinned destination/entry tabs auto-prune when disabled by capability policy',
      () {
        final rawJson = _richDeclarationJson();
        final raw = SourceDescription.fromJson(rawJson);
        final config = SourceBottomBarConfig(
          customized: true,
          slots: [
            SourceBottomBarSlot.destination('discover'),
            SourceBottomBarSlot.destination('ranking'),
            SourceBottomBarSlot.destination('bookmarks'),
            SourceBottomBarSlot.section('local'),
          ],
        );

        // Before disabling personalRemote: 4 tabs, Settings removed -> AppBar fallback active.
        final fullBar = SourceBottomBarResolver.resolve(raw, config);
        expect(fullBar.tabs.map((t) => t.id), [
          'dst:discover',
          'dst:ranking',
          'dst:bookmarks',
          'sec:local',
        ]);
        expect(fullBar.needsAppBarSettingsShortcut, isTrue);

        // After disabling personalRemote: dst:bookmarks auto-prunes cleanly!
        final restricted = SourceDescription.fromJson(
          SourceCapabilityProjector.projectRawJson(
            rawJson,
            raw,
            SourceCapabilityPolicy(
              disabledDomains: {CapabilityDomain.personalRemote.id},
            ),
          ),
        );
        final prunedBar = SourceBottomBarResolver.resolve(restricted, config);
        expect(prunedBar.tabs.map((t) => t.id), [
          'dst:discover',
          'dst:ranking',
          'sec:local',
        ]);
      },
    );

    test(
      'single-tab layout auto-hides bottom bar and empty custom layout falls back to settings',
      () {
        final simple = SourceDescription.fromJson(_simpleSourceJson());
        final oneTab = SourceBottomBarResolver.resolve(
          simple,
          SourceBottomBarConfig(
            customized: true,
            slots: [SourceBottomBarSlot.section('browse')],
          ),
        );
        expect(oneTab.tabs.length, 1);
        expect(oneTab.showBottomBar, isFalse);
        expect(oneTab.needsAppBarSettingsShortcut, isTrue);

        final emptyFallback = SourceBottomBarResolver.resolve(
          simple,
          const SourceBottomBarConfig(customized: true, slots: []),
        );
        expect(emptyFallback.tabs.map((t) => t.id), ['sec:settings']);
        expect(emptyFallback.needsAppBarSettingsShortcut, isFalse);
      },
    );
  });

  group('T-32 & T-34: Capability Settings & Bottom Bar Studio Widgets', () {
    testWidgets(
      'SourceCapabilitySettings toggles read-only mode and locks remote_write',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = SourceStore(
          prefs,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        );
        await store.save(
          const SourceInstance(id: 'pixiv.1', pluginId: 'pixiv', name: 'Pixiv'),
        );
        final registry = _RawSpecFixtureRegistry(store, _richDeclarationJson());

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(body: SourceCapabilitySettings(registry, 'pixiv.1')),
          ),
        );
        await tester.pumpAndSettle();

        final roSwitch = find.byKey(
          const ValueKey('capability-readonly-switch'),
        );
        expect(roSwitch, findsOneWidget);
        await tester.tap(roSwitch);
        await tester.pumpAndSettle();

        expect(
          registry.capabilityPolicies.policyFor('pixiv.1').readOnly,
          isTrue,
        );
        expect(find.text('只读锁定'), findsOneWidget);
        final resetFinder = find.byKey(
          const ValueKey('capability-reset-defaults'),
        );
        // A cached row may exist while its button is still below the viewport.
        await tester.scrollUntilVisible(resetFinder.hitTestable(), 240);
        await tester.pumpAndSettle();
        expect(resetFinder, findsOneWidget);
        expect(resetFinder.hitTestable(), findsOneWidget);
        await tester.tap(resetFinder);
        await tester.pumpAndSettle();
        expect(
          registry.capabilityPolicies.policyFor('pixiv.1').isDefault,
          isTrue,
        );
      },
    );

    testWidgets(
      'SourceBottomBarEditor supports pinning destinations and jiggle-shatter removing settings with AppBar notice',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = SourceStore(
          prefs,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        );
        await store.save(
          const SourceInstance(
            id: 'db.1',
            pluginId: 'danbooru',
            name: 'Danbooru',
          ),
        );
        final registry = _RawSpecFixtureRegistry(store, _simpleSourceJson());

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(body: SourceBottomBarEditor(registry, 'db.1')),
          ),
        );
        await tester.pumpAndSettle();

        // Default simple source has 3 tabs: browse, local, settings.
        expect(
          find.byKey(const ValueKey('bottom-bar-tab:sec:browse')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('bottom-bar-tab:sec:local')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('bottom-bar-tab:sec:settings')),
          findsOneWidget,
        );

        // Long-press settings tab -> enters jiggle edit mode showing × badge.
        await tester.longPress(
          find.byKey(const ValueKey('bottom-bar-tab:sec:settings')),
        );
        await tester.pump(const Duration(milliseconds: 120));
        final deleteBtn = find.byKey(
          const ValueKey('bottom-bar-delete:sec:settings'),
        );
        expect(deleteBtn, findsOneWidget);

        await tester.tap(deleteBtn);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('移除「设置」？'), findsOneWidget);

        await tester.tap(find.text('确认移除'));
        await tester.pump(const Duration(milliseconds: 500));

        // Settings removed -> store updated & zero-lockout notice appears!
        expect(registry.bottomBars.configFor('db.1').slots.map((s) => s.id), [
          'sec:browse',
          'sec:local',
        ]);
        expect(find.textContaining('顶栏右上角已自动保留'), findsOneWidget);
      },
    );
  });
}
