import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_card_preview.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';
import 'package:wowgallery/features/source_host/gallery_settings_body.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'source_host_test.dart' show FixtureRegistry;

class DisplayPreferences extends InMemorySharedPreferencesStore {
  DisplayPreferences() : super.empty();
  int writes = 0;
  bool fail = false;
  Completer<void>? delayed;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    writes++;
    await delayed?.future;
    return fail ? false : super.setValue(type, key, value);
  }
}

void main() {
  late DisplayPreferences platform;
  late FixtureRegistry registry;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    platform = DisplayPreferences();
    SharedPreferencesStorePlatform.instance = platform;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final store = SourceStore(
      prefs,
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'sample', pluginId: 'fixture', name: 'Sample'),
    );
    registry = FixtureRegistry(store);
    platform.writes = 0;
  });

  Widget page({
    bool defaults = false,
    bool reader = false,
    double scale = 1,
    Brightness brightness = Brightness.light,
  }) => MaterialApp(
    theme: ThemeData(brightness: brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: GallerySettingsBody(
        registry,
        instanceId: defaults ? null : 'sample',
        sections: reader
            ? [
                GalleryDisplaySection.quality,
                GalleryDisplaySection.reading,
                GalleryDisplaySection.progress,
              ]
            : [GalleryDisplaySection.layout, GalleryDisplaySection.cards],
      ),
    ),
  );

  test(
    'equal overrides persist; page reset is atomic and preserves reader overrides on failure',
    () async {
      await registry.gallery.setDisplay('sample', 'layout', 'masonry');
      await registry.gallery.setDisplay('sample', 'detailQuality', 'original');
      expect(
        registry.gallery.displayOverrides('sample').containsKey('layout'),
        isTrue,
      );
      await registry.gallery.setDefaultDisplay('layout', 'list');
      expect(registry.gallery.display('sample')['layout'], 'masonry');
      platform.writes = 0;
      platform.fail = true;
      await expectLater(
        registry.gallery.resetDisplayKeys('sample', {'layout', 'showTitle'}),
        throwsStateError,
      );
      expect(registry.gallery.displayOverrides('sample')['layout'], 'masonry');
      await expectLater(
        registry.gallery.setDisplay('sample', 'showTitle', false),
        throwsStateError,
      );
      expect(registry.gallery.display('sample')['showTitle'], isTrue);
      platform.fail = false;
      platform.writes = 0;
      var notifications = 0;
      registry.gallery.addListener(() => notifications++);
      await registry.gallery.resetDisplayKeys('sample', {
        'layout',
        'showTitle',
      });
      expect(platform.writes, 1);
      expect(notifications, 1);
      expect(registry.gallery.displayOverrides('sample'), {
        'detailQuality': 'original',
      });
      expect(registry.gallery.display('sample')['layout'], 'list');
    },
  );

  testWidgets(
    'compact choices, accessible single restore and page restore keep inheritance',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await registry.gallery.setDisplay('sample', 'layout', 'grid');
      await registry.gallery.setDisplay('sample', 'detailQuality', 'original');
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text(ht('hBrowseFollowGlobal')), findsNothing);
      expect(find.text(ht('hBrowseSourceOverride')), findsNothing);
      expect(find.text(ht('hCompactInheritanceHint')), findsOneWidget);
      final row = find.byKey(const ValueKey('display-setting:layout'));
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      final resetSemantics = tester.widget<Semantics>(
        find.descendant(of: row, matching: find.byType(Semantics)).first,
      );
      expect(
        resetSemantics.properties.customSemanticsActions!.keys.first.label,
        ht('hBrowseResetInheritance'),
      );
      await tester.longPress(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('hBrowseResetInheritance')));
      await tester.pumpAndSettle();
      expect(registry.gallery.displayOverrides('sample'), {
        'detailQuality': 'original',
      });
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('hMasonry372')).last);
      await tester.pumpAndSettle();
      expect(registry.gallery.displayOverrides('sample')['layout'], 'masonry');
      platform.writes = 0;
      await tester.tap(find.text(ht('hBrowseResetGroup')));
      await tester.pumpAndSettle();
      expect(platform.writes, 1);
      expect(registry.gallery.displayOverrides('sample'), {
        'detailQuality': 'original',
      });
      expect(registry.calls, isEmpty);
      semantics.dispose();
    },
  );

  testWidgets(
    'slider drafts preview without writes, saves once at release and rolls back on failure',
    (tester) async {
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      final previewBefore = tester.getRect(
        find.byKey(const ValueKey('gallery-preview-content')),
      );
      var slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(280);
      slider.onChanged!(300);
      await tester.pump();
      expect(
        tester
            .widget<GalleryCardPreview>(find.byType(GalleryCardPreview))
            .values['columnWidth'],
        300,
      );
      expect(registry.gallery.display('sample')['columnWidth'], 0);
      expect(platform.writes, 0);
      slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChangeEnd!(300);
      await tester.pumpAndSettle();
      expect(platform.writes, 1);
      expect(registry.gallery.display('sample')['columnWidth'], 300);
      platform.fail = true;
      slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(140);
      await tester.pump();
      expect(
        tester
            .widget<GalleryCardPreview>(find.byType(GalleryCardPreview))
            .values['columnWidth'],
        140,
      );
      tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(140);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<GalleryCardPreview>(find.byType(GalleryCardPreview))
            .values['columnWidth'],
        300,
      );
      expect(
        find.text(ht('hCouldNotSaveDisplaySettingsTryAgain539')),
        findsOneWidget,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('gallery-preview-content'))),
        previewBefore,
      );
      expect(registry.calls, isEmpty);
    },
  );

  testWidgets(
    'all layouts and info toggles update read-only samples; preview scroll and collapse do not write',
    (tester) async {
      expect(galleryCardSamples.length, 12);
      await tester.pumpWidget(page(defaults: true));
      await tester.pumpAndSettle();
      for (final mode in ['masonry', 'grid', 'list', 'image']) {
        await registry.gallery.setDefaultDisplay('layout', mode);
        await tester.pumpAndSettle();
        final cards = tester.widgetList<GalleryCardView>(
          find.byType(GalleryCardView),
        );
        expect(cards, isNotEmpty);
        expect(
          cards.every(
            (card) =>
                card.onTap == null &&
                card.onLongPress == null &&
                card.onCreatorTap == null,
          ),
          isTrue,
        );
        expect(cards.every((card) => card.settings['layout'] == mode), isTrue);
        await tester.drag(
          find.byKey(const PageStorageKey('gallery-preview-scroll')),
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
      }
      for (final key in [
        'showTitle',
        'showCreator',
        'showSourceBadge',
        'showLocalStatus',
        'showMediaBadges',
        'showTime',
      ]) {
        await registry.gallery.setDefaultDisplay(key, false);
      }
      await registry.gallery.setDefaultDisplay('coverFit', 'contain');
      await registry.gallery.setDefaultDisplay('layout', 'grid');
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(
        find
            .descendant(
              of: find.byType(GalleryCardPreview),
              matching: find.byType(Image),
            )
            .first,
      );
      expect(image.fit, BoxFit.contain);
      expect(
        find.descendant(
          of: find.byType(GalleryCardPreview),
          matching: find.text(ht('hCardPreviewSource')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(GalleryCardPreview),
          matching: find.byIcon(Icons.star),
        ),
        findsNothing,
      );
      final writes = platform.writes;
      await tester.tap(find.byKey(const ValueKey('gallery-preview-toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('gallery-preview-content')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('gallery-preview-toggle')));
      await tester.pumpAndSettle();
      expect(platform.writes, writes);
      expect(registry.calls, isEmpty);
    },
  );

  testWidgets(
    'a real slider gesture saves global width once and disables competing width actions',
    (tester) async {
      await tester.pumpWidget(page(defaults: true));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(platform.writes, 0);
      final draft = tester
          .widget<GalleryCardPreview>(find.byType(GalleryCardPreview))
          .values['columnWidth'];
      expect(draft, isNot(0));
      final pending = Completer<void>();
      platform.delayed = pending;
      final oldSlider = tester.widget<Slider>(find.byType(Slider));
      await gesture.up();
      await tester.pump();
      expect(platform.writes, 1);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      final follow = tester.widget<TextButton>(
        find.widgetWithText(
          TextButton,
          ht('hTargetColumnWidthFollowsDensity354'),
        ),
      );
      expect(follow.onPressed, isNull);
      oldSlider.onChangeEnd!(0); // A stale callback cannot queue a second save.
      await tester.pump();
      expect(platform.writes, 1);
      platform.delayed = null;
      pending.complete();
      await tester.pumpAndSettle();
      expect(registry.gallery.defaultDisplay['columnWidth'], draft);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNotNull);
    },
  );

  testWidgets(
    'preview uses density then custom width then manual columns with the existing narrow limit',
    (tester) async {
      tester.view.physicalSize = const Size(600, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(page(defaults: true));
      await tester.pumpAndSettle();
      double firstWidth() =>
          tester.getSize(find.byKey(const ValueKey('gallery-sample:0'))).width;
      expect(firstWidth(), closeTo(140, .1));
      await registry.gallery.setDefaultDisplay('columnWidth', 320);
      await tester.pumpAndSettle();
      expect(firstWidth(), closeTo(288, .1));
      await registry.gallery.setDefaultDisplay('columnsPortrait', 3);
      await tester.pumpAndSettle();
      expect(firstWidth(), closeTo(568 / 3, .1));
      tester.view.physicalSize = const Size(320, 640);
      await registry.gallery.setDefaultDisplay('columnsPortrait', 6);
      await tester.pumpAndSettle();
      expect(firstWidth(), closeTo(148, .1));
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in ['en', 'zh']) {
    for (final size in [const Size(320, 640), const Size(800, 360)]) {
      testWidgets(
        '$locale $size light/dark and 2x text keep both settings pages usable',
        (tester) async {
          final previous = HostStrings.locale;
          HostStrings.locale = Locale(locale);
          addTearDown(() => HostStrings.locale = previous);
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          for (final brightness in Brightness.values) {
            for (final defaults in [false, true]) {
              for (final reader in [false, true]) {
                await tester.pumpWidget(
                  page(
                    defaults: defaults,
                    reader: reader,
                    scale: 2,
                    brightness: brightness,
                  ),
                );
                await tester.pumpAndSettle();
                if (!reader) {
                  final content = find.byKey(
                    const ValueKey('gallery-preview-content'),
                  );
                  expect(
                    tester.getSize(content).height,
                    size.width > size.height ? 140 : 220,
                  );
                  final row = find.byKey(
                    const ValueKey('display-setting:layout'),
                  );
                  await tester.scrollUntilVisible(
                    row,
                    100,
                    scrollable: find
                        .descendant(
                          of: find.byType(SettingsPageBody),
                          matching: find.byType(Scrollable),
                        )
                        .first,
                  );
                  await tester.pumpAndSettle();
                  await tester.tap(row);
                  await tester.pumpAndSettle();
                  await tester.tap(find.text(ht('hGrid236')).last);
                  await tester.pumpAndSettle();
                }
                expect(tester.takeException(), isNull);
                await tester.pumpWidget(const SizedBox());
              }
            }
          }
        },
      );
    }
  }
}
