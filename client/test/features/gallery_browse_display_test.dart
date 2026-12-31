import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_browse_display.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/gallery_options_sheet.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;
import 'gallery_frontend_test.dart' show app;

class BrowseDisplayPreferences extends InMemorySharedPreferencesStore {
  BrowseDisplayPreferences() : super.empty();
  bool fail = false;
  int writes = 0;
  Completer<void>? blocked;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    writes++;
    await blocked?.future;
    return fail ? false : super.setValue(type, key, value);
  }
}

void main() {
  testWidgets('Only actionable browse sections occupy space', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GalleryOptionsButton(
            initialTab: 2,
            displayBuilder: (_, _) => const ListTile(title: Text('Layout')),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Layout'), findsOneWidget);
    expect(
      tester.getRect(find.byType(ListTile)).bottom,
      greaterThan(
        tester.view.physicalSize.height / tester.view.devicePixelRatio - 80,
      ),
    );
  });
  test(
    'live widths are owner scoped, do not persist/export and do not cross source/host scopes',
    () async {
      final registry = await fixture();
      final gallery = registry.gallery;
      final before = registry.store.preferences
          .getKeys()
          .map((key) => '$key=${registry.store.preferences.get(key)}')
          .toList();
      final portable = gallery.exportDisplay();
      final a = Object(), b = Object();
      gallery.previewColumnWidth('sample.one', 300, owner: a);
      expect(gallery.display('sample.one')['columnWidth'], 300);
      expect(gallery.display('sample.two')['columnWidth'], 0);
      expect(gallery.displayOverrides('sample.one'), isEmpty);
      expect(gallery.exportDisplay(), portable);
      expect(
        registry.store.preferences
            .getKeys()
            .map((key) => '$key=${registry.store.preferences.get(key)}')
            .toList(),
        before,
      );
      gallery.previewColumnWidth('sample.one', 140, owner: b);
      gallery.clearPreviewColumnWidth('sample.one', owner: a);
      expect(gallery.display('sample.one')['columnWidth'], 140);
      gallery.previewColumnWidth('sample.one', 220, owner: a, host: true);
      expect(gallery.hostDisplay('sample.one')['columnWidth'], 220);
      expect(gallery.display('sample.one')['columnWidth'], 140);
      gallery.clearPreviewColumnWidth('sample.one', owner: b);
      expect(gallery.display('sample.one')['columnWidth'], 0);
      expect(gallery.hostDisplay('sample.one')['columnWidth'], 220);
    },
  );

  testWidgets(
    'source browse sheet has compact rows; dragging updates real cards before persistence',
    (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final registry = await fixture();
      final source = registry.store.find('sample.one');
      await registry.store.save(source.copyWith(navigation: {}));
      await tester.pumpWidget(
        app(registry, const SourceBrowser(instanceId: 'sample.one')),
      );
      await tester.pumpAndSettle();
      final card = find.byType(SourceWorkCard).first;
      final initialWidth = tester.getSize(card).width;
      final calls = List<String>.from(registry.calls);
      await tester.tap(find.byTooltip(ht('rBrowsingOptions284')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('rDisplay566')));
      await tester.pumpAndSettle();
      expect(find.text(ht('hBrowseFollowGlobal')), findsNothing);
      expect(find.text(ht('hMasonry372')), findsOneWidget);
      final layout = find.byKey(const ValueKey('display-setting:layout'));
      await tester.ensureVisible(layout);
      await tester.pumpAndSettle();
      await tester.tap(layout);
      await tester.pumpAndSettle();
      await tester.tap(find.text(ht('hGrid236')));
      await tester.pumpAndSettle();
      expect(registry.gallery.displayOverrides('sample.one')['layout'], 'grid');
      expect(registry.gallery.display('sample.two')['layout'], 'masonry');
      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      var slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(300);
      await tester.pump();
      expect(tester.getSize(card).width, greaterThan(initialWidth));
      expect(registry.gallery.display('sample.one')['columnWidth'], 300);
      expect(
        registry.gallery
            .displayOverrides('sample.one')
            .containsKey('columnWidth'),
        isFalse,
      );
      slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChangeEnd!(300);
      await tester.pumpAndSettle();
      expect(
        registry.gallery.displayOverrides('sample.one')['columnWidth'],
        300,
      );
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(registry.gallery.display('sample.one')['columnWidth'], 300);
      expect(registry.calls, calls);
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in ['en', 'zh']) {
    for (final size in [const Size(320, 640), const Size(800, 360)]) {
      testWidgets(
        '$locale $size compact browse popup remains usable with 2x text in both themes',
        (tester) async {
          final previous = HostStrings.locale;
          HostStrings.locale = Locale(locale);
          addTearDown(() => HostStrings.locale = previous);
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final registry = await fixture();
          for (final brightness in Brightness.values) {
            for (final host in [false, true]) {
              await tester.pumpWidget(
                MaterialApp(
                  theme: ThemeData(brightness: brightness),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(2)),
                    child: child!,
                  ),
                  home: Scaffold(
                    body: GalleryOptionsButton(
                      initialTab: 2,
                      displayBuilder: (_, __) => host
                          ? GalleryBrowseDisplay.host(registry, 'library')
                          : GalleryBrowseDisplay(registry, 'sample.one'),
                    ),
                  ),
                ),
              );
              await tester.tap(find.byTooltip(ht('rBrowsingOptions284')));
              await tester.pumpAndSettle();
              final row = find.byKey(const ValueKey('display-setting:layout'));
              await tester.ensureVisible(row);
              await tester.pumpAndSettle();
              expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
              await tester.tap(row);
              await tester.pumpAndSettle();
              await tester.tap(find.text(ht('hGrid236')).last);
              await tester.pumpAndSettle();
              expect(find.byIcon(Icons.close_rounded), findsNothing);
              await tester.tapAt(const Offset(4, 4));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox());
            }
          }
        },
      );
    }
  }

  for (final host in [false, true]) {
    testWidgets(
      '${host ? 'host' : 'source'} sheet saves width once, rolls back failure, restores only displayed keys and drops abandoned draft',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final platform = BrowseDisplayPreferences();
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
          const SourceInstance(
            id: 'sample.one',
            pluginId: 'fixture',
            name: 'Sample',
          ),
        );
        final registry = FixtureRegistry(store);
        Future<void> setValue(String key, dynamic value) => host
            ? registry.gallery.setHostDisplay('library', key, value)
            : registry.gallery.setDisplay('sample.one', key, value);
        Map<String, dynamic> effective() => host
            ? registry.gallery.hostDisplay('library')
            : registry.gallery.display('sample.one');
        Map<String, dynamic> overrides() => host
            ? registry.gallery.hostDisplayOverrides('library')
            : registry.gallery.displayOverrides('sample.one');
        await setValue('columnWidth', 220);
        await setValue('readerMode', 'rtl');
        await setValue('detailQuality', 'original');
        await setValue('mangaQuality', 'original');
        await setValue('fullscreenQuality', 'medium');
        platform.writes = 0;
        await tester.pumpWidget(
          app(
            registry,
            Scaffold(
              body: GalleryOptionsButton(
                initialTab: 2,
                displayBuilder: (context, refresh) => host
                    ? GalleryBrowseDisplay.host(registry, 'library')
                    : GalleryBrowseDisplay(registry, 'sample.one'),
              ),
            ),
          ),
        );
        await tester.tap(find.byTooltip(ht('rBrowsingOptions284')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(Slider));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('display-setting:restrictedMask')),
          host ? findsNothing : findsOneWidget,
        );
        var slider = tester.widget<Slider>(find.byType(Slider));
        slider.onChanged!(280);
        slider.onChanged!(300);
        await tester.pump();
        expect(platform.writes, 0);
        expect(effective()['columnWidth'], 300);
        expect(overrides()['columnWidth'], 220);
        final blocked = Completer<void>();
        platform.blocked = blocked;
        tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(300);
        await tester.pump();
        expect(platform.writes, 1);
        expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
        platform.blocked = null;
        blocked.complete();
        await tester.pumpAndSettle();
        expect(overrides()['columnWidth'], 300);
        platform.fail = true;
        slider = tester.widget<Slider>(find.byType(Slider));
        slider.onChanged!(140);
        await tester.pump();
        tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(140);
        await tester.pumpAndSettle();
        expect(effective()['columnWidth'], 300);
        expect(
          find.text(ht('hCouldNotSaveDisplaySettingsTryAgain539')),
          findsOneWidget,
        );
        platform.fail = false;
        await tester.ensureVisible(find.text(ht('hBrowseResetGroup')));
        await tester.pumpAndSettle();
        platform.writes = 0;
        await tester.tap(find.text(ht('hBrowseResetGroup')));
        await tester.pumpAndSettle();
        expect(platform.writes, 1);
        expect(overrides(), {
          'readerMode': 'rtl',
          'detailQuality': 'original',
          'mangaQuality': 'original',
          'fullscreenQuality': 'medium',
        });
        await tester.ensureVisible(find.byType(Slider));
        await tester.pumpAndSettle();
        tester.widget<Slider>(find.byType(Slider)).onChanged!(180);
        await tester.pump();
        expect(effective()['columnWidth'], 180);
        final writes = platform.writes;
        expect(find.byIcon(Icons.close_rounded), findsNothing);
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(effective()['columnWidth'], 0);
        expect(platform.writes, writes);
        expect(registry.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
