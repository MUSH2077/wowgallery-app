import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/feedback_screen.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'source_host_test.dart' show FixtureRegistry, fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HostSettings registers feedback section cleanly', () {
    HostStrings.locale = const Locale('zh');
    final allSections = HostSettings.groups.values.expand((v) => v).toList();
    expect(allSections, contains(HostSettingsSection.feedback));
    expect(HostSettings.labels[HostSettingsSection.feedback], '问题反馈');
    expect(HostSettings.icons[HostSettingsSection.feedback], isNotNull);
    expect(HostSettings.descriptions[HostSettingsSection.feedback], isNotEmpty);
  });

  testWidgets(
    'FeedbackScreen supports log recording toggle, issue filtering, contact email and author links at 360dp / 2x text',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      SharedPreferences.setMockInitialValues({});
      final base = await fixture();
      final registry = FixtureRegistry(
        SourceStore(
          base.store.preferences,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        ),
      );
      final requestedStates = <String>[];
      Future<List<GithubIssueItem>> fakeFetch(String state) async {
        requestedStates.add(state);
        if (state == 'closed') {
          return [
            GithubIssueItem(
              number: 42,
              title: '修复漫画评论子页入口',
              state: 'closed',
              htmlUrl: 'https://github.com/MUSH2077/wowgallery-app/issues/42',
              updatedAt: DateTime(2026, 12, 30),
              labels: const ['enhancement'],
              author: 'MUSH2077',
              comments: 2,
            ),
          ];
        }
        return [
          GithubIssueItem(
            number: 108,
            title: '适配更多漫画来源评论声明',
            state: 'open',
            htmlUrl: 'https://github.com/MUSH2077/wowgallery-app/issues/108',
            updatedAt: DateTime(2026, 12, 31),
            labels: const ['plugin', 'bug'],
            author: 'MUSH2077',
            comments: 1,
          ),
        ];
      }

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final theme in [buildLightTheme(), buildDarkTheme()]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [sourceRegistryProvider.overrideWith((_) => registry)],
            child: MaterialApp(
              locale: const Locale('zh'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: FeedbackScreen(issueFetcher: fakeFetch),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('feedback-title-field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('feedback-body-field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('feedback-submit-github')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }

      // Switch back to 1x text for interaction assertions.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sourceRegistryProvider.overrideWith((_) => registry)],
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildLightTheme(),
            home: FeedbackScreen(issueFetcher: fakeFetch),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Log recording toggle updates HostDiagnostics live.
      final verticalScroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      expect(registry.diagnostics.enabled, isFalse);
      final logToggle = find.byKey(const ValueKey('feedback-log-toggle'));
      await tester.scrollUntilVisible(
        logToggle,
        200,
        scrollable: verticalScroll,
      );
      await tester.tap(logToggle);
      await tester.pumpAndSettle();
      expect(registry.diagnostics.enabled, isTrue);

      // GitHub Issues list shows open issue, then switches to closed.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('feedback-issue-108')),
        200,
        scrollable: verticalScroll,
      );
      expect(find.textContaining('#108'), findsOneWidget);
      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      expect(requestedStates, contains('closed'));
      expect(find.textContaining('#42'), findsOneWidget);

      // Contact email and author/repo GitHub tiles exist.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('feedback-author-github')),
        200,
        scrollable: verticalScroll,
      );
      expect(find.text(kFeedbackEmail), findsOneWidget);
      expect(find.byKey(const ValueKey('feedback-copy-email')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('feedback-author-github')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('feedback-repo-github')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
