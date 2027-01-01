import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/mixed_participant_picker.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_participation.dart';
import 'package:wowgallery/plugins/mixed_browse_scheme.dart';
import 'mixed_creator_browser_test.dart'
    show MixedFixtureRegistry, MemoryCreatorLibrary, pumpMixed;
import 'source_host_test.dart' show fixture;

List<LibraryCreator> participants() => [
  LibraryCreator.fromJson({
    'id': 'alpha',
    'name': 'Alpha',
    'aliases': ['First artist'],
    'accounts': [
      {
        'id': 'one',
        'instanceId': 'site',
        'creatorId': '1',
        'name': 'Account one',
      },
      {
        'id': 'two',
        'instanceId': 'site',
        'creatorId': '2',
        'name': 'Account two',
      },
      {
        'id': 'external',
        'url': 'https://external.example/artist',
        'name': 'External link',
      },
    ],
  }),
  LibraryCreator.fromJson({
    'id': 'beta',
    'name': 'Beta',
    'accounts': [
      {
        'id': 'three',
        'instanceId': 'site',
        'creatorId': '3',
        'name': 'Account three',
      },
    ],
  }),
];
MixedParticipationCatalog participantCatalog() => MixedParticipationCatalog(
  instances: {
    'site': SourceDescription.fromJson({
      'operations': ['creatorWorks'],
    }),
  },
  instanceNames: {'site': 'Artist site'},
);

List<LibraryCreator> stateParticipants() => [
  LibraryCreator.fromJson({
    'id': 'alpha',
    'name': 'Alpha',
    'accounts': [
      {
        'id': 'one',
        'instanceId': 'site',
        'creatorId': '1',
        'name': 'Ready account',
      },
      {
        'id': 'disabled',
        'instanceId': 'disabled',
        'creatorId': '2',
        'name': 'Offline account',
      },
      {
        'id': 'login',
        'instanceId': 'login',
        'creatorId': '3',
        'name': 'Private account',
      },
      {
        'id': 'unknown',
        'instanceId': 'unknown',
        'creatorId': '4',
        'name': 'Pending account',
      },
      {
        'id': 'public',
        'url': 'https://artists.example/42',
        'name': 'Public account',
      },
      {
        'id': 'external',
        'url': 'https://outside.example/42',
        'name': 'External link',
      },
    ],
  }),
];
MixedParticipationCatalog stateCatalog() => MixedParticipationCatalog(
  instances: {
    'site': SourceDescription.fromJson({
      'operations': ['creatorWorks'],
    }),
    'disabled': SourceDescription.fromJson({
      'operations': ['creatorWorks'],
    }),
    'login': SourceDescription.fromJson({
      'operations': ['health'],
    }),
    'unknown': null,
  },
  plugins: {
    'site': SourceDescription.fromJson({
      'operations': ['creatorWorks'],
      'creatorIntegration': {
        'inputs': [
          {
            'type': 'creator',
            'kind': 'url',
            'hosts': ['artists.example'],
            'numericPathSegment': 0,
          },
        ],
      },
    }),
  },
  disabledInstances: {'disabled'},
  signInInstances: {'login'},
  instanceNames: {
    'site': 'Artist site',
    'disabled': 'Disabled site',
    'login': 'Private site',
    'unknown': 'Pending site',
  },
);

void main() {
  setUp(() => HostStrings.locale = const Locale('en'));
  tearDown(() => HostStrings.locale = const Locale('zh'));
  testWidgets(
    'retired media preferences remain readable without being rewritten',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      await library.setSetting('mixed/all', {'mediaRange': 'retired'});
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(ht('rBrowsingOptions284')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const ValueKey('mixed-media-range')),
            )
            .value,
        'image',
      );
      expect((library.settings['mixed/all'] as Map)['mediaRange'], 'retired');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'unavailable account states and binding failure remain actionable',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MixedParticipantPicker(
                creators: stateParticipants(),
                catalog: stateCatalog(),
                isSelected: (_, __) => false,
                onChanged: (_, __, ___, {required bool author}) async {},
                onLink: (_, __) async {
                  attempts++;
                  throw StateError('Binding unavailable');
                },
              ),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('mixed-participant-search')),
        'Public account',
      );
      await tester.pumpAndSettle();
      expect(find.text('External link'), findsNothing);
      final link = find.widgetWithText(TextButton, ht('hMixedBindAccount'));
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.textContaining('Binding unavailable'), findsOneWidget);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(attempts, 2);
    },
  );
  testWidgets(
    'live popup preserves partial selection under a previously excluded author',
    (tester) async {
      final registry = MixedFixtureRegistry((await fixture()).store);
      final library = MemoryCreatorLibrary();
      final creator = library.items.single;
      await library.setSetting('mixed/all', {
        'excludedAuthors': [creator.id],
      });
      await pumpMixed(tester, registry, library);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(ht('rBrowsingOptions284')));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('mixed-participant-search'));
      await tester.ensureVisible(search);
      await tester.pumpAndSettle();
      expect(registry.pages, 0);
      await tester.ensureVisible(
        find.byKey(ValueKey('mixed-author-expand:${creator.id}')),
      );
      await tester.tap(
        find.byKey(ValueKey('mixed-author-expand:${creator.id}')),
      );
      await tester.pumpAndSettle();
      var saves = 0;
      library.addListener(() => saves++);
      final one = find.byKey(
        ValueKey('mixed-member:${mixedMemberKey(creator.id, 'sample.one')}'),
      );
      await tester.ensureVisible(one);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(one);
        final timer = Stopwatch()..start();
        while (!library.mixedPreferences
                .selection('mixed/all')
                .includesAuthor(creator.id) &&
            timer.elapsed < const Duration(seconds: 5)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      final selection = library.mixedPreferences.selection('mixed/all');
      expect(selection.includesAuthor(creator.id), true);
      expect(selection.includesAccount('sample.one'), true);
      expect(selection.includesAccount('sample.two'), false);
      expect(saves, 1);
      expect(registry.pages, 0);
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(registry.pages, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final locale in ['en', 'zh']) {
    testWidgets('group selection, search and expansion restore in $locale', (
      tester,
    ) async {
      HostStrings.locale = Locale(locale);
      final selected = <String>{};
      var saves = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, update) => MixedParticipantPicker(
                  creators: participants(),
                  catalog: participantCatalog(),
                  isSelected: (_, a) => selected.contains(a.id),
                  onIncludeAll: () async {},
                  onChanged:
                      (_, accounts, value, {required bool author}) async {
                        saves++;
                        update(() {
                          for (final a in accounts) {
                            value ? selected.add(a.id) : selected.remove(a.id);
                          }
                        });
                      },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Account one'), findsNothing);
      expect(find.text('External link'), findsNothing);
      expect(find.text(ht('hIncludeAllAccounts90')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-author:alpha')));
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(selected, {'one', 'two'});
      await tester.tap(find.byKey(const ValueKey('mixed-author-expand:alpha')));
      await tester.pumpAndSettle();
      expect(find.text('Account one'), findsOneWidget);
      expect(find.text(ht('hIncludeAllAccounts90')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('mixed-participant-search')),
        'Account three',
      );
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(CheckboxListTile, 'Account three'),
        findsOneWidget,
      );
      expect(find.text('Alpha'), findsNothing);
      expect(saves, 1);
      await tester.enterText(
        find.byKey(const ValueKey('mixed-participant-search')),
        '',
      );
      await tester.pumpAndSettle();
      expect(find.text('Account one'), findsOneWidget);
      expect(find.text('Account three'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('failed batch leaves selection intact and allows retry', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MixedParticipantPicker(
              creators: participants(),
              catalog: participantCatalog(),
              isSelected: (_, __) => false,
              onChanged: (_, __, ___, {required bool author}) async {
                calls++;
                throw StateError('Save failed');
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('mixed-scheme-author:alpha')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Save failed'), findsOneWidget);
    expect(
      tester
          .widget<Checkbox>(
            find.byKey(const ValueKey('mixed-scheme-author:alpha')),
          )
          .value,
      false,
    );
    await tester.tap(find.byKey(const ValueKey('mixed-scheme-author:alpha')));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });
}
