import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'primary_navigation_test.dart' as navigation;
import 'source_host_test.dart' show fixture;
import 'source_session_test.dart' as session;

class FailedDescription extends session.SessionFixture {
  FailedDescription(super.store);
  int descriptionReads = 0;
  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    descriptionReads++;
    throw StateError('synthetic declaration failure');
  }
}

void main() {
  testWidgets(
    'cached failed declaration stays titleless across locale changes',
    (tester) async {
      final previous = HostStrings.locale;
      addTearDown(() => HostStrings.locale = previous);
      final registry = FailedDescription((await fixture()).store);
      final container = await navigation.mountRoot(
        tester,
        registry,
        '/sources/sample.one',
      );
      final locale = ValueNotifier(const Locale('zh'));
      addTearDown(locale.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: locale,
          builder: (context, value, _) {
            HostStrings.locale = value;
            return UncontrolledProviderScope(
              container: container,
              child: MaterialApp.router(
                locale: value,
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                routerConfig: container.read(routerProvider),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<SourceScaffold>(find.byType(SourceScaffold)).title,
        isNull,
      );
      final reads = registry.descriptionReads;
      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(
        tester.widget<SourceScaffold>(find.byType(SourceScaffold)).title,
        isNull,
      );
      expect(registry.descriptionReads, reads);
    },
  );

  testWidgets('retained host library accepts a changed starred query', (
    tester,
  ) async {
    final registry = session.SessionFixture((await fixture()).store);
    final container = await navigation.mountRoot(
      tester,
      registry,
      '/library?starred=true',
    );
    expect(
      tester
          .widget<LocalFavoritesScreen>(find.byType(LocalFavoritesScreen))
          .initialStarredOnly,
      isTrue,
    );
    container.read(routerProvider).go('/library?starred=false');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LocalFavoritesScreen>(find.byType(LocalFavoritesScreen))
          .initialStarredOnly,
      isFalse,
    );
  });
}
