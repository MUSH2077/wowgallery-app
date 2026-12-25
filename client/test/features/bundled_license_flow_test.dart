import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/bundled_licenses.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'settings_search_navigation_test.dart' show searchFixture;

void main() => registerLicenseFlow();

void registerLicenseFlow({
  Future<void> Function(WidgetTester tester, String name)? capture,
}) {
  testWidgets('WG14 settings opens bundled SMB licenses and returns', (
    tester,
  ) async {
    if (tester.binding is AutomatedTestWidgetsFlutterBinding) {
      tester.view.physicalSize = const Size(410, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    final prior = HostStrings.locale;
    addTearDown(() => HostStrings.locale = prior);
    HostStrings.locale = const Locale('zh');
    registerBundledLicenses();
    // In host widget tests rootBundle reads need the real I/O loop. On Android
    // leave the full registry intact, including Flutter's own licenses.
    if (tester.binding is AutomatedTestWidgetsFlutterBinding) {
      final entries = await tester.runAsync(
        () => LicenseRegistry.licenses.toList(),
      );
      expect(entries, isNotNull);
      LicenseRegistry.reset();
      addTearDown(LicenseRegistry.reset);
      LicenseRegistry.addLicense(() => Stream.fromIterable(entries!));
    }
    final registry = await searchFixture(
      readSecret: () => fail('Unexpected credential read'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((_) async => registry),
          sharedPreferencesProvider.overrideWithValue(
            registry.store.preferences,
          ),
        ],
        child: const MaterialApp(
          locale: Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: HostSettings(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder verticalScrollable() => find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    Future<void> open(Finder target) async {
      if (target.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          target,
          460,
          maxScrolls: 90,
          scrollable: verticalScrollable().last,
        );
      }
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pump();
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 20),
      );
    }

    final about = find.byKey(const ValueKey('host-settings:about'));
    await open(about);
    final licenses = find.text(ht('hThirdPartyLicenses175'));
    expect(licenses, findsOneWidget);
    await capture?.call(tester, 'wg14-about');
    await open(licenses);
    expect(find.byType(LicensePage), findsOneWidget);
    await open(find.text('libsmb2 DCE/RPC (BSD-2-Clause)'));
    final holder = find.textContaining('2026 by Ronnie Sahlberg');
    await tester.scrollUntilVisible(
      holder,
      250,
      scrollable: verticalScrollable().last,
    );
    expect(find.textContaining('BSD 2-Clause'), findsWidgets);
    expect(holder, findsOneWidget);
    await capture?.call(tester, 'wg14-dce-license');
    for (final year in [2020, 2018]) {
      final notice = find.textContaining('$year by Ronnie Sahlberg');
      await tester.scrollUntilVisible(
        notice,
        310,
        maxScrolls: 35,
        scrollable: verticalScrollable().last,
      );
      expect(notice, findsOneWidget);
    }
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(licenses, findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(about, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
