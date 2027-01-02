import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/features/source_host/source_switcher.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'source_host_test.dart' show FixtureRegistry;

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final hi = math.max(l1, l2);
  final lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  testWidgets(
    'SourceSwitchOverlay action orbs (Home, Switch, Add) remain high-contrast in dark mode',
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
      // Add 10 content instances so Home + 10 sources + Add triggers the Switch ('more') orb.
      for (var i = 0; i < 10; i++) {
        await store.save(
          SourceInstance(id: 'src.$i', pluginId: 'sample', name: 'Source $i'),
        );
      }
      final registry = FixtureRegistry(store);
      final darkBrand = SourceBranding.fromJson({
        'color': 0xFF1A237E,
        'dark': {'foreground': 0xFF283593, 'background': 0xFF0D1333},
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
            sourceBrandingProvider(
              'src.0',
            ).overrideWith((_) async => darkBrand),
          ],
          child: MaterialApp(
            theme: buildLightTheme(),
            darkTheme: buildDarkTheme(),
            themeMode: ThemeMode.dark,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: const Scaffold(
              body: SourceSwitchOverlay(
                instanceId: 'src.0',
                child: SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('floating_source_orb')));
      await tester.pumpAndSettle();

      void assertOrbContrast(String keyId) {
        final orbFinder = find.byKey(ValueKey('radial-orb:$keyId'));
        expect(orbFinder, findsOneWidget, reason: 'Missing orb $keyId');
        final container = tester.widget<Container>(
          find
              .descendant(of: orbFinder, matching: find.byType(Container))
              .first,
        );
        final decoration = container.decoration! as BoxDecoration;
        final icon = tester.widget<Icon>(
          find.descendant(of: orbFinder, matching: find.byType(Icon)),
        );
        expect(decoration.color, isNotNull);
        expect(icon.color, isNotNull);
        final ratio = _contrastRatio(decoration.color!, icon.color!);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason:
              'Orb $keyId icon contrast too low in dark mode: $ratio (${icon.color} on ${decoration.color})',
        );
      }

      // Page 0 contains Home + first 8 sources + Switch ('more').
      assertOrbContrast('home');
      assertOrbContrast('more');
      // Switch to page 1 to verify the Add orb as well.
      await tester.tap(find.byKey(const ValueKey('radial-orb:more')));
      await tester.pumpAndSettle();
      assertOrbContrast('add');
      expect(tester.takeException(), isNull);
    },
  );
}
