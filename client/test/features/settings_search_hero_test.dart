import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/settings_search.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';
import 'package:wowgallery/shared/widgets/wow_motion_kit.dart';

void main() {
  testWidgets('SettingsSearchScreen wraps WowSearchBar in WowSearchHero', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSearchScreen([]),
        ),
      ),
    );

    final hero = find.byType(WowSearchHero);
    expect(hero, findsOneWidget);
    expect(
      find.descendant(
        of: hero,
        matching: find.byKey(const ValueKey('settings-search-query')),
      ),
      findsOneWidget,
    );
    expect(tester.widget<Hero>(find.byType(Hero)).tag, settingsSearchHeroTag);
  });

  testWidgets('WowSearchHero flies smoothly into SettingsSearchScreen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            appBar: AppBar(
              title: WowSearchHero(
                tag: settingsSearchHeroTag,
                child: WowSearchBar(
                  fieldKey: const ValueKey('settings-inline-search'),
                  controller: controller,
                  hintText: 'Search settings',
                ),
              ),
            ),
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  wowBidirectionalRoute<void>(
                    builder: (_) => const SettingsSearchScreen([]),
                  ),
                ),
                child: const Text('Open Search'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('settings-search-query')), findsOneWidget);
  });
}
