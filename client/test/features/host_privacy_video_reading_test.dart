import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/core/privacy_channel.dart';
import 'package:wowgallery/features/source_host/gallery_danmaku.dart';
import 'package:wowgallery/features/source_host/gallery_reader_layout.dart';
import 'package:wowgallery/features/source_host/privacy_settings.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/host_search_store.dart';
import 'package:wowgallery/plugins/reader_progress.dart';
import 'package:wowgallery/plugins/source_backup.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/video_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Privacy preferences and backup portability', () {
    test(
      'defaults, serialization and portablePreferences exclude appLock',
      () async {
        SharedPreferences.setMockInitialValues({});
        final sp = await SharedPreferences.getInstance();
        final prefs = LocalAppPreferences.fromJson(const {
          'appLockEnabled': true,
          'appLockTimeoutSeconds': 300,
          'secureScreen': true,
          'incognitoMode': true,
          'doubleBackToExit': true,
        }, loadLocalAppPreferences(sp));
        expect(prefs.appLockEnabled, true);
        expect(prefs.appLockTimeoutSeconds, 300);
        expect(prefs.secureScreen, true);
        expect(prefs.incognitoMode, true);
        expect(prefs.doubleBackToExit, true);

        final portable = SourceBackup.portablePreferences(prefs.toJson());
        expect(portable.containsKey('appLockEnabled'), false);
        expect(portable['secureScreen'], true);
        expect(portable['incognitoMode'], true);
        expect(portable['doubleBackToExit'], true);
      },
    );

    test(
      'global incognito pauses history, search, video and manga progress',
      () async {
        SharedPreferences.setMockInitialValues({});
        final sp = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(sp)],
        );
        addTearDown(container.dispose);

        await container
            .read(localPreferencesProvider.notifier)
            .change((current) => current.copyWith(incognitoMode: true));
        expect(isGlobalIncognitoEnabled(sp), true);

        final store = SourceStore(
          sp,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        );
        final gallery = GalleryState(store);
        final work = SourceWork.fromJson('inst.one', {
          'id': 'w1',
          'title': 'Secret Work',
          'type': 'manga',
          'assets': [
            {'id': 'a1', 'mimeType': 'image/png'},
          ],
        });
        await gallery.record(work);
        expect(gallery.local('inst.one')['history'] ?? const [], isEmpty);

        final search = HostSearchStore(sp);
        await search.record('secret query', 'works');
        expect(search.history, isEmpty);

        final readerProgress = ReaderProgressStore(sp);
        await readerProgress.save(
          'inst.one',
          'acct',
          'w1',
          const ReaderPosition('a1', 0, 0.5),
        );
        expect(readerProgress.read('inst.one', 'acct', 'w1'), isNull);

        final videoState = VideoState(sp);
        await videoState.saveProgress(
          'inst.one',
          'acct',
          'w1',
          'v1',
          const Duration(seconds: 42),
        );
        expect(videoState.progress('inst.one', 'acct', 'w1', 'v1'), isNull);
      },
    );
  });

  group('AppPrivacyGuard lifecycle lock', () {
    testWidgets('locks on startup, unlocks on auth, re-locks after timeout', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      var clock = DateTime(2026, 12, 13, 12, 0, 0);
      var authResult = false;
      var authCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PrivacyChannel.channel, (call) async {
            if (call.method == 'authenticate') {
              authCalls++;
              return authResult;
            }
            if (call.method == 'canAuthenticate') return true;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(PrivacyChannel.channel, null),
      );

      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(sp)],
      );
      addTearDown(container.dispose);
      await container
          .read(localPreferencesProvider.notifier)
          .change(
            (current) => current.copyWith(
              appLockEnabled: true,
              appLockTimeoutSeconds: 60,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: AppPrivacyGuard(
              now: () => clock,
              child: const Scaffold(body: Text('Gallery Home')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Locked on cold start when first prompt returned false.
      expect(
        find.byKey(const ValueKey('app-privacy-lock-overlay')),
        findsOneWidget,
      );
      expect(authCalls, 1);

      // Tap unlock with auth succeeding.
      authResult = true;
      await tester.tap(find.byKey(const ValueKey('app-privacy-unlock-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('app-privacy-lock-overlay')),
        findsNothing,
      );
      expect(find.text('Gallery Home'), findsOneWidget);

      // Pause and resume within 30s (< 60s timeout) -> stays unlocked.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock = clock.add(const Duration(seconds: 30));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('app-privacy-lock-overlay')),
        findsNothing,
      );

      // Pause and resume after 90s (>= 60s timeout) -> re-locks.
      authResult = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock = clock.add(const Duration(seconds: 90));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('app-privacy-lock-overlay')),
        findsOneWidget,
      );
    });
  });

  group('VideoState, DanmakuPreferences, and Manga scope', () {
    test(
      'VideoState supports 4K, cellular cap, codec, HDR, danmaku & gestures',
      () async {
        SharedPreferences.setMockInitialValues({});
        final sp = await SharedPreferences.getInstance();
        final state = VideoState(sp);

        await state.set(null, 'formatHeight', 2160);
        await state.set(null, 'formatHeightCellular', 720);
        await state.set(null, 'videoCodec', 'hevc');
        await state.set(null, 'preferHdr', true);
        await state.set(null, 'danmakuDefaultOn', true);
        await state.set(null, 'communitySegmentsMode', 'autoSkip');
        await state.set(null, 'seekStepSeconds', 15);
        await state.set(null, 'longPressSpeed', 2.5);
        await state.set(null, 'endAction', 'loop');

        final prefs = state.preferences();
        expect(prefs['formatHeight'], 2160);
        expect(prefs['formatHeightCellular'], 720);
        expect(prefs['videoCodec'], 'hevc');
        expect(prefs['preferHdr'], true);
        expect(prefs['danmakuDefaultOn'], true);
        expect(prefs['communitySegmentsMode'], 'autoSkip');
        expect(prefs['seekStepSeconds'], 15);
        expect(prefs['longPressSpeed'], 2.5);
        expect(prefs['endAction'], 'loop');

        await expectLater(
          state.set(null, 'videoCodec', 'vp9'),
          throwsFormatException,
        );
      },
    );

    test(
      'DanmakuPreferences persists and filters blocked keywords case-insensitively',
      () async {
        SharedPreferences.setMockInitialValues({});
        final sp = await SharedPreferences.getInstance();
        final prefs = const DanmakuPreferences().copyWith(
          blockedKeywords: ['Spoiler', '  spoiler ', '剧透'],
        );
        expect(prefs.blockedKeywords, ['Spoiler', '剧透']);
        await prefs.save(sp);

        final loaded = DanmakuPreferences.load(sp);
        expect(loaded.blockedKeywords, ['Spoiler', '剧透']);
        expect(loaded.isBlocked('Big SPOILER ahead'), true);
        expect(loaded.isBlocked('别剧透了'), true);
        expect(loaded.isBlocked('好看'), false);
      },
    );

    test('isMangaWork strictly matches works declared as manga', () {
      final manga = SourceWork.fromJson('one', {
        'id': 'm1',
        'type': 'manga',
        'assets': [
          {'id': '0'},
          {'id': '1'},
        ],
      });
      final illust = SourceWork.fromJson('one', {
        'id': 'i1',
        'type': 'illust',
        'assets': [
          {'id': '0'},
          {'id': '1'},
        ],
      });
      final untyped = SourceWork.fromJson('one', {
        'id': 'u1',
        'assets': [
          {'id': '0'},
          {'id': '1'},
        ],
      });
      expect(isMangaWork(manga), true);
      expect(isMangaWork(illust), false);
      expect(isMangaWork(untyped), false);
    });
  });
}
