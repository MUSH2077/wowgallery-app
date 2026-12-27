import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/source_switcher.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'source switch tooltip follows locale without replacing the button',
    (tester) async {
      final originalLocale = HostStrings.locale;
      addTearDown(() => HostStrings.locale = originalLocale);
      final registry = await fixture();
      final container = ProviderContainer(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
      );
      addTearDown(container.dispose);

      Future<void> showLocale(String language) async {
        HostStrings.locale = Locale(language);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              locale: Locale(language),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(
                body: SourceSwitchOverlay(child: SizedBox.expand()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await showLocale('zh');
      final button = tester.element(find.byType(SourceSwitchOverlay));
      expect(find.byTooltip('切换来源'), findsOneWidget);
      await showLocale('en');
      expect(tester.element(find.byType(SourceSwitchOverlay)), same(button));
      expect(find.byTooltip('Switch source'), findsOneWidget);
      expect(find.byTooltip('切换来源'), findsNothing);
      await showLocale('zh');
      expect(tester.element(find.byType(SourceSwitchOverlay)), same(button));
      expect(find.byTooltip('切换来源'), findsOneWidget);
      expect(find.byTooltip('Switch source'), findsNothing);
    },
  );
}
