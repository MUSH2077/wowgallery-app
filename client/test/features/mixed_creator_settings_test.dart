import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/mixed_creator_settings.dart';
import 'package:wowgallery/plugins/creator_library.dart';

void main() {
  testWidgets(
    'source defaults and author overrides remain usable at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final directory = Directory.systemTemp.createTempSync('mixed-settings-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final library = CreatorLibraryStore(directory);
      Future<void> saveTap(Finder target, bool Function() saved) async {
        await tester.tap(target);
        for (var attempt = 0; !saved() && attempt < 50; attempt++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(saved(), true);
        await tester.pumpAndSettle();
      }

      final integration = SourceDescription.fromJson({
        'operations': ['creatorWorks'],
        'creatorIntegration': {
          'streams': [
            {'id': 'illust', 'label': '插画', 'operation': 'creatorWorks'},
            {'id': 'manga', 'label': '漫画', 'operation': 'creatorWorks'},
          ],
        },
      }).creatorIntegration;
      for (final (theme, locale) in [
        (buildLightTheme(), const Locale('zh')),
        (buildDarkTheme(), const Locale('zh')),
        (buildLightTheme(), const Locale('en')),
        (buildDarkTheme(), const Locale('en')),
      ]) {
        HostStrings.locale = locale;
        Widget page({String? author}) => MaterialApp(
          theme: theme,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  MixedCreatorSettings(
                    library,
                    'one',
                    integration,
                    creatorId: author,
                    key: ValueKey(author),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpWidget(page());
        await tester.pumpAndSettle();
        final manga = find.byKey(const ValueKey('mixed-source:manga'));
        await tester.ensureVisible(manga);
        await tester.pumpAndSettle();
        await saveTap(
          manga,
          () =>
              library.mixedPreferences.choice('one', entryId: 'manga') == false,
        );
        expect(
          library.mixedPreferences.entryEnabled(
            'one',
            integration.streams.last,
          ),
          false,
        );
        await tester.pumpWidget(page(author: 'creator'));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('mixed-author:manga:inherit'));
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        await tester.tap(field);
        await tester.pumpAndSettle();
        await saveTap(
          find.text(locale.languageCode == 'en' ? 'Include' : '参与').last,
          () =>
              library.mixedPreferences.choice(
                'one',
                creatorId: 'creator',
                entryId: 'manga',
              ) ==
              true,
        );
        expect(
          library.mixedPreferences.entryEnabled(
            'one',
            integration.streams.last,
            creatorId: 'creator',
          ),
          true,
        );
        final reset = find.text(
          locale.languageCode == 'en' ? 'Restore defaults' : '恢复默认',
        );
        await tester.ensureVisible(reset);
        await tester.pumpAndSettle();
        await saveTap(
          reset,
          () =>
              library.mixedPreferences.choice(
                'one',
                creatorId: 'creator',
                entryId: 'manga',
              ) ==
              null,
        );
        expect(
          library.mixedPreferences.entryEnabled(
            'one',
            integration.streams.last,
            creatorId: 'creator',
          ),
          false,
        );
        expect(tester.takeException(), isNull);
        await tester.runAsync(
          () => library.setMixedParticipation('one', reset: true),
        );
      }
      HostStrings.locale = const Locale('zh');
    },
  );
}
