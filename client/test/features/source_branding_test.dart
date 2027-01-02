import 'package:wowgallery/core/host_strings.dart';
import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/app/app.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/design_tokens.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/gallery_creator_header.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/library/library_providers.dart';
import 'package:wowgallery/features/source_host/host_action_theme.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

final blue = SourceBranding.fromJson({
  'color': '#0066FF',
  'light': {'foreground': '#1447E6', 'background': '#DBEAFE'},
  'dark': {'foreground': '#51A2FF', 'background': '#4D1C398E'},
});
final amber = SourceBranding.fromJson({
  'color': '#B45309',
  'light': {'foreground': '#973C00', 'background': '#FEF3C6'},
});

class CoverRegistry extends FixtureRegistry {
  CoverRegistry(super.store);
  final requests = <AssetRef>[];
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    requests.add(ref);
    return Future.error(const FileSystemException('fixture unavailable'));
  }
}

void main() {
  setUp(() => HostStrings.locale = const Locale('zh'));
  testWidgets(
    'black brand keeps host stripe and source actions legible in both themes',
    (tester) async {
      final brand = SourceBranding.fromJson({
        'color': '#000000',
        'light': {'foreground': '#000000', 'background': '#000000'},
        'dark': {'foreground': '#FFFFFF', 'background': '#000000'},
      });
      for (final theme in [buildLightTheme(), buildDarkTheme()]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceBrandingProvider(
                'black',
              ).overrideWith((ref) async => brand),
            ],
            child: MaterialApp(
              theme: applySourceBranding(theme, blue),
              home: Scaffold(
                body: Column(
                  children: [
                    HostActionTheme(
                      instanceId: 'black',
                      mark: true,
                      selected: true,
                      child: FilledButton(
                        onPressed: () {},
                        child: const Text('作品入库'),
                      ),
                    ),
                    SourceActionTheme(
                      'black',
                      child: TextButton(
                        onPressed: () {},
                        child: const Text('X 书签'),
                      ),
                    ),
                    Theme(
                      data: applySourceBranding(theme, brand),
                      child: ChoiceChip(
                        label: const Text('书签栏目'),
                        selected: true,
                        onSelected: (_) {},
                      ),
                    ),
                    const SourceBrandBadge('black', 'X'),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final hostCapsules = tester
            .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
            .where((box) {
              final fg = box.foregroundDecoration;
              return fg is BoxDecoration &&
                  fg.border is Border &&
                  (fg.border! as Border).left.width == 1 &&
                  fg.borderRadius == BorderRadius.circular(14);
            })
            .toList();
        expect(hostCapsules.length, 1);
        final decoration = hostCapsules.single.decoration as BoxDecoration;
        expect(decoration.color, hostActionAccentColor(theme));
        expect(
          tester
              .widgetList<DecoratedBox>(find.byType(DecoratedBox))
              .where(
                (box) =>
                    box.decoration is BoxDecoration &&
                    (box.decoration as BoxDecoration).border ==
                        const Border(
                          left: BorderSide(color: Colors.white, width: 3),
                        ),
              ),
          isEmpty,
        );
        final button = Theme.of(
          tester.element(find.text('X 书签')),
        ).textButtonTheme.style!;
        expect(button.backgroundColor!.resolve({}), Colors.black);
        expect(button.foregroundColor!.resolve({}), Colors.white);
        expect(tester.widget<Text>(find.text('X')).style!.color, Colors.white);
        expect(
          DefaultTextStyle.of(tester.element(find.text('书签栏目'))).style.color,
          Colors.white,
        );
        expect(
          Theme.of(
            tester.element(find.text('书签栏目')),
          ).colorScheme.onTertiaryContainer,
          Colors.white,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
  test('optional branding round trips and legacy manifests stay unchanged', () {
    final raw = <String, dynamic>{
      'id': 'sample',
      'name': 'Sample',
      'publisher': 'fixture',
      'sdkMajor': 1,
      'version': '1.0.0',
    };
    final legacy = PluginManifest.fromJson(raw);
    expect(legacy.branding.color, isNull);
    expect(legacy.toJson().containsKey('branding'), isFalse);
    final updated = PluginManifest.fromJson({
      ...raw,
      'branding': blue.toJson(),
    });
    expect(updated.branding.color, 0xff0066ff);
    expect(updated.branding.dark.background, 0x4d1c398e);
    expect(
      PluginManifest.fromJson(updated.toJson()).branding.toJson(),
      blue.toJson(),
    );
    expect(SourceBranding.fromJson({'color': 'red'}).color, isNull);
  });

  test('source palette follows brightness and preserves host surfaces', () {
    for (final base in [
      buildLightTheme(),
      buildDarkTheme(),
      buildDarkTheme(amoled: true),
    ]) {
      final themed = applySourceBranding(base, blue);
      expect(
        themed.colorScheme.primary,
        base.brightness == Brightness.light
            ? const Color(0xff1447e6)
            : const Color(0xff51a2ff),
      );
      expect(
        themed.extension<WowDesignTokens>()!.accent,
        themed.colorScheme.primary,
      );
      expect(themed.colorScheme.surface, base.colorScheme.surface);
      expect(themed.colorScheme.primaryContainer.a, 1);
      expect(
        applySourceBranding(base, SourceBranding.fromJson({})),
        same(base),
      );
    }
  });

  test(
    'partial palettes preserve seed fallback and current surface blending',
    () {
      for (final theme in [
        buildLightTheme(),
        buildDarkTheme(),
        buildDarkTheme(amoled: true),
      ]) {
        final generated = ColorScheme.fromSeed(
          seedColor: const Color(0xff0066ff),
          brightness: theme.brightness,
        );
        for (final foreground in [null, '#80AAFF']) {
          for (final background in [null, '#4D1C398E']) {
            final palette = {
              if (foreground != null) 'foreground': foreground,
              if (background != null) 'background': background,
            };
            final colors = SourceBrandColors.resolve(
              theme,
              SourceBranding.fromJson({
                'color': '#0066FF',
                'light': palette,
                'dark': palette,
              }),
            );
            expect(
              colors.foreground,
              foreground == null ? generated.primary : const Color(0xff80aaff),
            );
            expect(
              colors.background,
              Color.alphaBlend(
                background == null
                    ? generated.primaryContainer
                    : const Color(0x4d1c398e),
                theme.colorScheme.surface,
              ),
            );
          }
        }
      }
    },
  );

  testWidgets('app theme follows imperative source push, pop, and menu home', (
    tester,
  ) async {
    final registry = await fixture();
    await registry.store.preferences.setString(
      'wowgallery_preferences_local_v1',
      '{"localePreference":"zh-Hans"}',
    );
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) =>
              const SourceScaffold(title: '混合图片', body: Text('home')),
        ),
        GoRoute(
          path: '/sources/:id',
          builder: (_, state) => SourceScaffold(
            instanceId: state.pathParameters['id'],
            title: '浏览',
            body: const Text('source'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            registry.store.preferences,
          ),
          sourceRegistryProvider.overrideWith((ref) async => registry),
          routerProvider.overrideWithValue(router),
          sourceBrandingProvider(
            'sample.one',
          ).overrideWith((ref) async => blue),
          sourceBrandingProvider(
            'sample.two',
          ).overrideWith((ref) async => amber),
        ],
        child: const WowGalleryApp(),
      ),
    );
    await tester.pumpAndSettle();
    Color currentColor() => Theme.of(
      tester.element(find.byType(SourceScaffold).last),
    ).colorScheme.primary;
    final hostColor = currentColor();
    unawaited(router.push('/sources/sample.one'));
    await tester.pumpAndSettle();
    expect(currentColor(), const Color(0xff1447e6));
    unawaited(router.push('/sources/sample.two'));
    await tester.pumpAndSettle();
    expect(currentColor(), const Color(0xff973c00));
    router.pop();
    await tester.pumpAndSettle();
    expect(currentColor(), const Color(0xff1447e6));
    expect(find.byType(BackButton), findsNothing);
    await tester.tap(find.byTooltip('切换来源'));
    await tester.pumpAndSettle();
    final homeOrb = find.byKey(const ValueKey('radial-orb:home'));
    expect(homeOrb, findsOneWidget);
    expect(
      Theme.of(tester.element(homeOrb)).colorScheme.primary,
      const Color(0xff1447e6),
    );
    await tester.tap(find.byKey(const ValueKey('radial-orb:src:sample.two')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/sources/sample.two');
    expect(currentColor(), const Color(0xff973c00));
    await tester.tap(find.byTooltip('切换来源'));
    await tester.pumpAndSettle();
    await tester.tap(homeOrb);
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/');
    expect(currentColor(), hostColor);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settings and history routes keep source and host themes separate',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('host-settings-theme-');
      addTearDown(() => root.deleteSync(recursive: true));
      final registry = await fixture();
      await registry.store.preferences.setString(
        'wowgallery_preferences_local_v1',
        '{"localePreference":"zh-Hans"}',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              registry.store.preferences,
            ),
            sourceRegistryProvider.overrideWith((ref) async => registry),
            creatorLibraryProvider.overrideWith(
              (ref) async => CreatorLibraryStore(root),
            ),
            sourceBrandingProvider(
              'sample.one',
            ).overrideWith((ref) async => blue),
          ],
          child: const WowGalleryApp(),
        ),
      );
      await tester.pumpAndSettle();
      final router = ProviderScope.containerOf(
        tester.element(find.byType(WowGalleryApp)),
      ).read(routerProvider);
      router.go('/settings');
      await tester.pumpAndSettle();
      Color currentColor() => Theme.of(
        tester.element(find.byType(SourceScaffold).last),
      ).colorScheme.primary;
      final hostColor = currentColor();
      unawaited(router.push('/sources/sample.one/settings'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/sources/sample.one/settings');
      expect(currentColor(), const Color(0xff1447e6));
      await tester.scrollUntilVisible(
        find.text('应用下载设置'),
        160,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('应用下载设置')),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用下载设置'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/settings/downloads');
      expect(currentColor(), hostColor);
      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(
            tester.element(find.byType(Scaffold).first),
          ).backButtonTooltip,
        ),
      );
      await tester.pumpAndSettle();
      expect(currentColor(), const Color(0xff1447e6));
      final historyTile = find.byKey(const ValueKey('source-settings:history'));
      await tester.scrollUntilVisible(
        historyTile,
        160,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await Scrollable.ensureVisible(
        tester.element(historyTile),
        alignment: .3,
      );
      await tester.pumpAndSettle();
      await tester.tap(historyTile);
      await tester.pumpAndSettle();
      expect(currentColor(), const Color(0xff1447e6));
      final openHistoryTile = find.byKey(
        const ValueKey('source-settings-open-history'),
      );
      expect(openHistoryTile, findsOneWidget);
      await tester.tap(openHistoryTile);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/sources/sample.one/history');
      expect(currentColor(), const Color(0xff1447e6));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'source exit remains available while registry fails at narrow large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = GoRouter(
        initialLocation: '/sources/offline',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: '/sources/offline',
            builder: (_, __) => const SourceScaffold(
              instanceId: 'offline',
              title: '加载失败',
              resolveDescription: false,
              body: Text('offline'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith(
              (ref) async => throw StateError('offline'),
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('radial-orb:home')));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'creator cover uses controlled media and keeps its area on load failure',
    (tester) async {
      final registry = CoverRegistry((await fixture()).store);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryCreatorHeader(
              registry,
              CreatorRef('sample.one', '3'),
              const {'backgroundUrl': 'https://example.test/cover.jpg'},
            ),
          ),
        ),
      );
      final loadingHeight = tester
          .getSize(find.byType(GalleryCreatorHeader))
          .height;
      await tester.pumpAndSettle();
      expect(registry.requests.single.id, 'background');
      expect(
        tester.getSize(find.byType(GalleryCreatorHeader)).height,
        loadingHeight,
      );
      expect(loadingHeight, 204);
      expect(find.byIcon(Icons.person_outline), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryCreatorHeader(
              registry,
              CreatorRef('sample.one', '3'),
              const {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.requests, hasLength(1));
      expect(tester.getSize(find.byType(GalleryCreatorHeader)).height, 0);
    },
  );
}
