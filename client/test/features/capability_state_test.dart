import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/plugin_capability_tree.dart';
import 'package:wowgallery/features/source_host/settings_search.dart';
import 'package:wowgallery/features/source_host/settings_search_catalog.dart';
import 'package:wowgallery/features/source_host/video_settings.dart';
import 'package:wowgallery/plugins/playback_capabilities.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;
import 'observability_settings_test.dart' show show;

SourceDescription video({
  String? track,
  bool assetOperation = true,
  bool containers = true,
}) => SourceDescription.fromJson({
  'operations': [
    'resolveMedia',
    'videoDanmaku',
    if (assetOperation) 'timeline',
    'captions',
    'album',
    'chapters',
  ],
  'playback': {
    if (containers) 'containers': ['video/mp4'],
    if (track != null) 'danmakuOperation': track,
    'subtitlesOperation': 'captions',
    'communitySegmentsOperation': 'chapters',
    'episodeDirectoryOperation': 'album',
  },
});

class _Registry extends FixtureRegistry {
  _Registry(super.store, {super.bundled});
  final declarations = <String, SourceDescription>{};
  // Run the real interpreter on the test binding's real clock. Widget pumps
  // advance a fake clock and cannot service isolate messages on their own.
  final inspected = <String>[];
  SourceDescription? local;
  @override
  Future<SourceDescription> localPluginSpecification(
    String pluginId, {
    PluginCancellation? cancellation,
  }) async {
    if (local == null) {
      return super.localPluginSpecification(
        pluginId,
        cancellation: cancellation,
      );
    }
    inspected.add(pluginId);
    return local!;
  }

  final identity = Completer<Map<String, dynamic>>();
  @override
  SourceDescription? cachedDescription(String id) => declarations[id];
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    if (operation == 'accountInfo') return identity.future;
    throw StateError('Unexpected live call: $operation');
  }
}

Map<String, CapabilityLeaf> leaves(SourceDescription d) => {
  for (final leaf in PluginCapabilityProfile.build(
    description: d,
    manifest: null,
    isZh: false,
  ).allLeaves)
    leaf.id: leaf,
};

void main() {
  test('a raw operation or missing binding cannot advertise a video track', () {
    for (final d in [
      video(),
      video(track: 'timeline', assetOperation: false),
      video(track: 'timeline', containers: false),
    ]) {
      final playback = PlaybackCapabilities(d);
      expect(playback.has(VideoFeature.danmaku), isFalse);
      expect(
        playback.forAsset(VideoFeature.danmaku, {'danmaku': true}),
        isNull,
      );
      expect(leaves(d)['videoDanmaku']?.supported, isNot(true));
      expect(
        videoControlsFor(playback: playback).map((c) => c.id),
        isNot(contains('video:danmakuStyle')),
      );
    }
    final d = video(track: 'timeline');
    final playback = PlaybackCapabilities(d);
    expect(leaves(d)['videoDanmaku']!.technicalIds, ['timeline']);
    expect(
      playback.forAsset(VideoFeature.danmaku, {
        'stats': {'danmaku': 3},
      }),
      isNull,
    );
    expect(
      playback.forAsset(VideoFeature.danmaku, {'danmaku': true}),
      'timeline',
    );
    expect(playback.forAsset(VideoFeature.segments, {'danmaku': true}), isNull);
    expect(
      playback.forAsset(VideoFeature.segments, {'communitySegments': true}),
      'chapters',
    );
    expect(playback.forAsset(VideoFeature.subtitles, {}), 'captions');
    expect(playback.operation(VideoFeature.episodes), 'album');
    expect(playback.has(VideoFeature.formats), isFalse);
  });

  test(
    'subtitle preferences and save controls require matching declarations',
    () {
      for (final key in ['getWork', 'formats', 'save', 'captions', null]) {
        final d = SourceDescription.fromJson({
          'operations': [
            'resolveMedia',
            'getWork',
            'formats',
            'save',
            'captions',
          ].where((op) => op != key).toList(),
          'playback': {
            'containers': ['video/mp4'],
            'formatsOperation': 'formats',
            'prepareSaveOperation': 'save',
            'subtitlesOperation': 'captions',
          },
        });
        final playback = PlaybackCapabilities(d);
        final settings = videoControlsFor(
          playback: playback,
        ).map((control) => control.id);
        expect(settings.contains('video:subtitleScale'), key != 'captions');
        expect(
          settings.contains('video:subtitleBackground'),
          key != 'captions',
        );
        expect(playback.offersSave, key == null || key == 'captions');
        expect(
          leaves(d)['prepareVideoSave']?.supported ?? false,
          playback.offersSave,
        );
      }
    },
  );

  test(
    'legacy season bindings remain valid but invalid or write aliases cannot start a directory read',
    () {
      for (final name in [
        null,
        '',
        'bad name',
        'missing',
        'follow',
        'send',
        'custom',
      ]) {
        final d = SourceDescription.fromJson({
          'operations': ['pgcSeason', 'follow', 'send', 'custom'],
          'actions': [
            {'id': 'custom', 'confirmedWrite': true},
          ],
          'commentEditor': {'operation': 'send'},
          'playback': {if (name != null) 'episodeDirectoryOperation': name},
        });
        expect(
          PlaybackCapabilities(d).operation(VideoFeature.episodes),
          name == null ? 'pgcSeason' : null,
        );
      }
    },
  );

  test(
    'a confirmed mutation cannot masquerade as any automatic video read',
    () {
      final features = PlaybackCapabilities(
        SourceDescription.fromJson({
          'operations': ['resolveMedia', 'update'],
          'actions': [
            {'id': 'change', 'operation': 'update', 'confirmedWrite': true},
          ],
          'playback': {
            'containers': ['video/mp4'],
            'danmakuOperation': 'update',
            'formatsOperation': 'update',
            'communitySegmentsOperation': 'update',
            'subtitlesOperation': 'update',
            'episodeDirectoryOperation': 'update',
          },
        }),
      );
      for (final kind in VideoFeature.values.where(
        (v) => v != VideoFeature.save,
      )) {
        expect(features.has(kind), isFalse);
      }
    },
  );

  test('declared entries and enabled editors drive the profile', () {
    for (final enabled in [false, true]) {
      final d = SourceDescription.fromJson({
        'operations': ['browse', 'sendComment', 'creatorBookmarks', 'custom'],
        'entries': [
          {'id': 'shelves', 'label': 'My shelves'},
        ],
        'commentEditor': {'operation': 'sendComment', 'enabled': enabled},
        'actions': [
          {
            'id': 'link',
            'operation': 'custom',
            'page': true,
            'label': 'Open shelf',
          },
        ],
      });
      final result = leaves(d);
      expect(result['entry:shelves']!.title, 'My shelves');
      expect(result['sendComment']!.supported, enabled);
      expect(result['creatorFavorites']!.supported, isTrue);
      expect(result['action:link']!.access, CapabilityAccess.read);
    }
  });

  test(
    'stored names do not authorize incomplete credentials and late account info cannot cross a source change',
    () async {
      final store = (await fixture()).store;
      final values = <String, String>{};
      final secure = SourceSecrets(
        read: (k) async => values[k],
        write: (k, v) async {
          values[k] = v;
        },
        delete: (k) async {
          values.remove(k);
        },
      );
      final r = _Registry(SourceStore(store.preferences, secure));
      addTearDown(r.disposeCache);
      const id = 'sample.one';
      final d = SourceDescription.fromJson({
        'auth': {
          'kind': 'form',
          'credentialKeys': ['accountName', 'username', 'apiKey'],
          'requiredFields': ['username', 'apiKey'],
        },
        'operations': ['accountInfo'],
      });
      await secure.write(id, 'accountName', 'Local name');
      await secure.write(id, 'username', 'sample');
      final partial = await r.accountSummary(id, d);
      expect(partial.state, SourceAccountState.partial);
      expect(partial.hasSavedFields, isTrue);
      expect(partial.configured, isFalse);
      await secure.write(id, 'apiKey', 'example');
      expect(
        (await r.accountSummary(id, d)).state,
        SourceAccountState.configured,
      );
      expect(
        (await r.accountSummary('sample.two', d)).state,
        SourceAccountState.anonymous,
      );
      expect(r.calls, isEmpty);
      final pending = r.accountSummary(id, d, refresh: true);
      await Future<void>.delayed(Duration.zero);
      expect(r.calls, ['accountInfo']);
      await r.store.save(r.store.find(id).copyWith(enabled: false));
      r.identity.complete({'id': 'old', 'name': 'Old identity'});
      await expectLater(
        pending,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
    },
  );

  registerCapabilityWidgetTests();
}

void registerCapabilityWidgetTests() {
  testWidgets(
    'settings search uses the same per-instance track and refreshes on disable',
    (tester) async {
      final r = _Registry((await fixture()).store)
        ..declarations['sample.one'] = video(track: 'timeline')
        ..declarations['sample.two'] = video();
      addTearDown(r.disposeCache);
      await show(tester, r, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'Show danmaku by default',
      );
      await tester.pumpAndSettle();
      final result = find.byKey(
        const ValueKey('settings-result:sample.one:video:danmakuDefaultOn'),
      );
      expect(result, findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('settings-result:sample.two:video:danmakuDefaultOn'),
        ),
        findsNothing,
      );
      await r.packages.setEnabled('sample', false);
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      expect(r.calls, isEmpty);
    },
  );

  testWidgets(
    'unconfigured packages expose local metadata without a live describe',
    (tester) async {
      final r = _Registry(
        (await fixture()).store,
        bundled: {
          'new-video': SourcePackage(
            PluginManifest.fromJson({
              'id': 'new-video',
              'name': 'New video',
              'version': '1.0.0',
              'sdkMajor': 1,
              'publisher': 'fixture',
              'permissions': [],
              'domains': [],
            }),
            "Future<dynamic> sourcePlugin(Map request) async => {'operations':['resolveMedia'],'playback':{'containers':['video/mp4']}};",
          ),
        },
      );
      addTearDown(r.disposeCache);
      r.local = await tester.runAsync(
        () => r.localPluginSpecification('new-video'),
      );
      expect(r.local!.playback.supported, isTrue);
      await show(tester, r, const PluginCapabilityIndex());
      await tester.ensureVisible(find.text('New video'));
      await tester.pumpAndSettle();
      expect(r.inspected, isEmpty);
      await tester.tap(find.text('New video'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('本地声明，实际权限').evaluate().length +
            find.textContaining('Local declaration.').evaluate().length,
        1,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join('|'),
      );
      expect(r.inspected, ['new-video']);
      expect(r.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an overlay enabled on one account never leaks to another and disappears on disable',
    (tester) async {
      final r = _Registry((await fixture()).store)
        ..declarations['sample.one'] = video(track: 'timeline')
        ..declarations['sample.two'] = video();
      addTearDown(r.disposeCache);
      expect(offersVideoSetting(r, null, VideoFeature.danmaku), isTrue);
      expect(
        offersVideoSetting(r, 'sample.two', VideoFeature.danmaku),
        isFalse,
      );
      await show(tester, r, VideoSettings(r, instanceId: 'sample.one'));
      final button = find.byKey(
        const ValueKey('settings-target:video:danmakuDefaultOn'),
      );
      await tester.scrollUntilVisible(
        button,
        400,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      await r.packages.setEnabled('sample', false);
      await tester.pumpAndSettle();
      expect(offersVideoSetting(r, null, VideoFeature.danmaku), isFalse);
      expect(button, findsNothing);
      expect(r.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
