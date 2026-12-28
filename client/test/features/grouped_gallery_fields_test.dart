import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';

void main() {
  testWidgets('nested scopes preserve independent source and host callbacks', (
    tester,
  ) async {
    final edits = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GalleryScopedFields(
              fields: const [
                {
                  'type': 'group',
                  'label': 'Advanced',
                  'children': [
                    {'key': 'flag', 'label': 'Remote', 'type': 'boolean'},
                    {
                      'key': 'localAi',
                      'label': 'Local',
                      'type': 'boolean',
                      'scope': 'loaded',
                    },
                    {'key': 'fixed', 'label': 'Reserved', 'type': 'boolean'},
                  ],
                },
              ],
              hiddenKeys: const {'fixed'},
              values: const {},
              hostValues: const {},
              onChanged: (key, value) => edits.add('source:$key'),
              onHostChanged: (key, value) => edits.add('host:$key'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Reserved'), findsNothing);
    expect(find.text('Advanced'), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Remote')).dy,
      lessThan(tester.getTopLeft(find.text(ht('hLocalConditions'))).dy),
    );
    for (final label in [
      'Remote',
      'Local${ht('rExtraLoadedResults7')}',
      ht('hHideAiLoadedResults593'),
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(edits, ['source:flag', 'source:localAi', 'host:localAi']);
  });

  testWidgets('selected conditions show their actual query or loaded scope', (
    tester,
  ) async {
    final previousLocale = HostStrings.locale;
    HostStrings.locale = const Locale('en');
    addTearDown(() => HostStrings.locale = previousLocale);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GalleryScopedConditionSummary(
            fields: const [
              {
                'type': 'group',
                'children': [
                  {'key': 'query', 'label': 'Query', 'default': ''},
                  {
                    'key': 'media',
                    'label': 'Media',
                    'scope': 'loaded',
                    'default': 'all',
                  },
                  {'key': 'hidden', 'label': 'Hidden', 'default': ''},
                ],
              },
            ],
            values: const {'query': 'cats', 'media': 'video', 'hidden': 'x'},
            hiddenKeys: const {'hidden'},
            hostValues: const {'localAi': true},
            onChanged: (_, __) {},
            onHostChanged: (_, __) {},
          ),
        ),
      ),
    );
    expect(find.text('Source query'), findsOneWidget);
    expect(find.text('Loaded results only'), findsOneWidget);
    expect(find.text('Hidden: x'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Query: cats')).dy,
      lessThan(tester.getTopLeft(find.text('Loaded results only')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Media: video')).dy,
      greaterThan(tester.getTopLeft(find.text('Loaded results only')).dy),
    );
    expect(find.byType(InputChip), findsNWidgets(3));
  });

  testWidgets(
    'loaded-only summaries preserve source and host field ownership',
    (tester) async {
      final sourceChanges = <String, dynamic>{};
      final hostChanges = <String, dynamic>{};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryScopedConditionSummary(
              fields: const [
                {
                  'key': 'localAnimation',
                  'label': 'Source animation',
                  'scope': 'loaded',
                  'default': 'any',
                },
              ],
              values: const {'localAnimation': 'video'},
              hostValues: const {'localAnimation': 'only'},
              onChanged: (key, value) => sourceChanges[key] = value,
              onHostChanged: (key, value) => hostChanges[key] = value,
            ),
          ),
        ),
      );
      expect(find.text(ht('hBrowseSourceQuery')), findsNothing);
      expect(find.text(ht('hBrowseLoadedScope')), findsOneWidget);
      for (final chip in tester.widgetList<InputChip>(find.byType(InputChip))) {
        chip.onDeleted!();
      }
      expect(sourceChanges, {'localAnimation': 'any'});
      expect(hostChanges, {'localAnimation': 'all'});
    },
  );

  testWidgets(
    'default and hidden conditions leave no misleading scope heading',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryScopedConditionSummary(
              fields: const [
                {'key': 'query', 'default': ''},
                {'key': 'hidden', 'scope': 'loaded', 'default': 'all'},
              ],
              values: const {'query': '', 'hidden': 'video'},
              hiddenKeys: const {'hidden'},
              hostValues: const {'localAi': false, 'localAnimation': 'all'},
              onChanged: (_, __) {},
              onHostChanged: (_, __) {},
            ),
          ),
        ),
      );
      expect(find.byType(InputChip), findsNothing);
      expect(find.byType(ListTile), findsNothing);
    },
  );

  testWidgets(
    'summary distinguishes typed stable values and treats multi-select order as a set',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryConditionSummary(
              fields: const [
                {
                  'key': 'typed',
                  'type': 'tristate',
                  'default': 1,
                  'options': [
                    {'value': 1, 'label': 'Number'},
                    {'value': '1', 'label': 'String'},
                  ],
                },
                {
                  'key': 'multi',
                  'type': 'multiselect',
                  'default': ['a', 'b'],
                },
              ],
              values: const {
                'typed': '1',
                'multi': ['b', 'a'],
              },
              onChanged: (_, __) {},
            ),
          ),
        ),
      );
      expect(find.byType(InputChip), findsOneWidget);
      expect(find.text('typed: String'), findsOneWidget);
    },
  );
  testWidgets(
    'same-name and unnamed sibling groups have distinct stable identities',
    (tester) async {
      for (final name in ['State', '状态', '']) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: GalleryFields(
                  fields: [
                    {
                      'type': 'group',
                      'label': name,
                      'children': [
                        {'key': 'first', 'type': 'boolean'},
                      ],
                    },
                    {
                      'type': 'group',
                      'label': name,
                      'children': [
                        {'key': 'second', 'type': 'boolean'},
                      ],
                    },
                  ],
                  values: const {},
                  onChanged: (_, __) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExpansionTile), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'nested groups submit declared tri-state values and stable multi-select arrays',
    (tester) async {
      final values = <String, dynamic>{'star': 'all', 'tags': <String>[]};
      final fields = <Map<String, dynamic>>[
        {
          'type': 'group',
          'label': 'State',
          'children': [
            {
              'type': 'group',
              'label': 'Details',
              'children': [
                {
                  'key': 'star',
                  'label': 'Star',
                  'type': 'tristate',
                  'default': 'all',
                  'options': [
                    {'value': 'all', 'state': 'ignore', 'label': 'Any'},
                    {'value': 'yes', 'state': 'include', 'label': 'Include'},
                    {'value': 'no', 'state': 'exclude', 'label': 'Exclude'},
                  ],
                },
                {
                  'key': 'tags',
                  'label': 'Tags',
                  'type': 'multiselect',
                  'default': [],
                  'options': [
                    {'value': 'a', 'label': 'Alpha'},
                    {'value': 'b', 'label': 'Beta'},
                  ],
                },
              ],
            },
          ],
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SingleChildScrollView(
                child: GalleryFields(
                  fields: fields,
                  values: values,
                  onChanged: (key, value) =>
                      setState(() => values[key] = value),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude'));
      await tester.pump();
      await tester.tap(find.text('Alpha'));
      await tester.pump();
      await tester.tap(find.text('Beta'));
      await tester.pump();
      expect(values, {
        'star': 'no',
        'tags': ['a', 'b'],
      });
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha').hitTestable(), findsNothing);
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(values['tags'], ['a', 'b']);
      expect(tester.takeException(), isNull);
    },
  );
}
