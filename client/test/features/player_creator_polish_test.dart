import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/video_player_controls.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/video_playback.dart';
import 'package:wowgallery/plugins/video_state.dart';
import 'package:wowgallery/shared/widgets/gallery_panels.dart';
import 'package:wowgallery/shared/widgets/wow_alphabet_index_bar.dart';

import '../plugins/video_playback_test.dart' show Engine, Transport;

VideoPlaybackController _buildPlayer() => VideoPlaybackController(
  pool: VideoPlaybackPool(),
  reference: const AssetRef(WorkRef('sample.one', 'v1'), 'video'),
  open: (_, __) async => Transport(),
  engine: (_) => Engine(<String>[]),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('alphabetIndexKey & WowAlphabetIndexBar', () {
    test('maps English, Japanese Kana, Chinese Pinyin, and fallback #', () {
      expect(alphabetIndexKey('alice'), 'A');
      expect(alphabetIndexKey('@Bob'), 'B');
      expect(alphabetIndexKey('【Zed】'), 'Z');
      expect(alphabetIndexKey('あかり'), 'A');
      expect(alphabetIndexKey('ミク'), 'M');
      expect(alphabetIndexKey('ガオ'), 'G');
      expect(alphabetIndexKey('白狐'), 'B');
      expect(alphabetIndexKey('画师'), 'H');
      expect(alphabetIndexKey('张飞'), 'Z');
      expect(alphabetIndexKey('12345'), '#');
      expect(alphabetIndexKey('   '), '#');
    });

    testWidgets('tap selects index and drag shows floating preview bubble', (
      tester,
    ) async {
      final selected = <int>[];
      final map = buildAlphabetIndexMap(const [
        'Alice',
        '白狐',
        '画师',
        'Zed',
      ], (v) => v);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 640,
              child: Stack(
                children: [
                  const SizedBox.expand(),
                  WowAlphabetIndexBar(
                    letterToIndex: map,
                    onSelectIndex: selected.add,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey('wow-alphabet-index-bar'));
      expect(bar, findsOneWidget);

      final topCenter = tester.getTopLeft(bar) + const Offset(11, 8);
      final gesture = await tester.startGesture(topCenter);
      await tester.pump();
      expect(find.byKey(const ValueKey('wow-alphabet-bubble')), findsOneWidget);
      expect(selected, isNotEmpty);
      expect(selected.first, 0);

      await gesture.moveTo(tester.getBottomLeft(bar) - const Offset(-11, 20));
      await tester.pump();
      expect(selected.last, 3);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('wow-alphabet-bubble')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Video detail menu, side-panel dismissal, and VideoState persistence', () {
    test(
      'VideoState supports all 7 speeds and persists player settings',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final state = VideoState(prefs);

        expect(VideoState.speeds, [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]);
        await state.set('fixture.1', 'speed', 1.75);
        await state.set('fixture.1', 'muted', true);
        await state.set('fixture.1', 'danmakuDefaultOn', false);
        await state.set('fixture.1', 'formatHeight', 720);

        final loaded = state.preferences('fixture.1');
        expect(loaded['speed'], 1.75);
        expect(loaded['muted'], isTrue);
        expect(loaded['danmakuDefaultOn'], isFalse);
        expect(loaded['formatHeight'], 720);
      },
    );

    testWidgets(
      'galleryPlayerPanel dismisses on tapping left blank backdrop without close icon',
      (tester) async {
        var closed = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      await Navigator.of(context).push<void>(
                        galleryPlayerPanel<void>(
                          context,
                          (_) => const Text('Panel Body'),
                        ),
                      );
                      closed = true;
                    },
                    child: const Text('Open Panel'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Panel'));
        await tester.pumpAndSettle();
        expect(find.text('Panel Body'), findsOneWidget);
        expect(find.byIcon(Icons.close), findsNothing);
        expect(
          find.byKey(const ValueKey('player-panel-backdrop')),
          findsOneWidget,
        );

        await tester.tapAt(const Offset(16, 200));
        await tester.pumpAndSettle();
        expect(closed, isTrue);
        expect(find.text('Panel Body'), findsNothing);
      },
    );

    testWidgets(
      'video detail dropdown omits mute and speed options while persisting inline toggles',
      (tester) async {
        final player = _buildPlayer();
        await player.prepare();

        bool? mutedCallback;
        var formatsOpened = false;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 420,
                height: 240,
                child: VideoPlayerControls(
                  player: player,
                  active: true,
                  fullscreen: false,
                  compact: true,
                  detailControls: true,
                  title: 'Test video',
                  media: SourceMediaItem.fromJson({
                    'id': 'video',
                    'mediaKind': 'video',
                  }),
                  onFullscreen: () {},
                  onFormats: () async => formatsOpened = true,
                  onMutedChanged: (v) => mutedCallback = v,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open the detail video options dropdown.
        await tester.tap(find.byTooltip('播放选项'));
        await tester.pumpAndSettle();

        final formatsItem = find.byWidgetPredicate(
          (w) => w is PopupMenuItem<String> && w.value == 'formats',
        );
        expect(formatsItem, findsOneWidget);
        expect(find.textContaining('倍速'), findsNothing);
        expect(find.text('开启声音'), findsNothing);
        expect(find.text('静音'), findsNothing);

        // Selecting formats still works.
        await tester.tap(formatsItem);
        await tester.pumpAndSettle();
        expect(formatsOpened, isTrue);

        // Fullscreen mode exposes mute & speed controls and persists changes.
        double? speedCallback;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 820,
                height: 380,
                child: VideoPlayerControls(
                  player: player,
                  active: true,
                  fullscreen: true,
                  title: 'Test video',
                  media: SourceMediaItem.fromJson({
                    'id': 'video',
                    'mediaKind': 'video',
                  }),
                  onFullscreen: () {},
                  onMutedChanged: (v) => mutedCallback = v,
                  onSpeedChanged: (v) => speedCallback = v,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('开启声音'));
        await tester.pumpAndSettle();
        expect(mutedCallback, isFalse);

        await tester.tap(find.byTooltip('倍速'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is CheckedPopupMenuItem<double> && w.value == 1.5,
          ),
        );
        await tester.pumpAndSettle();
        expect(speedCallback, 1.5);

        await tester.pumpWidget(const SizedBox.shrink());
        player.dispose();
      },
    );

    testWidgets(
      'double tap triggers frosted toggle pulse HUD and auto-dismisses cleanly',
      (tester) async {
        final player = _buildPlayer();
        await player.prepare();
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 820,
                height: 380,
                child: VideoPlayerControls(
                  player: player,
                  active: true,
                  fullscreen: true,
                  title: 'Pulse test',
                  media: SourceMediaItem.fromJson({
                    'id': 'video',
                    'mediaKind': 'video',
                  }),
                  onFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final surface = find.byKey(const ValueKey('video-gesture-surface'));
        final tapPoint = tester.getTopLeft(surface) + const Offset(120, 190);
        await tester.tapAt(tapPoint);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tapAt(tapPoint);
        await tester.pump(const Duration(milliseconds: 60));

        expect(
          find.byKey(const ValueKey('video-toggle-pulse-hud')),
          findsOneWidget,
        );

        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('video-toggle-pulse-hud')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        player.dispose();
      },
    );
  });

}
