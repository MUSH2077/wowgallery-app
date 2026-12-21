import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_actions.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';

class _Rules extends Fake implements SourceRegistry {
  int epoch = 1;
  String text = 'first\nsecond';
  final writes = <Object?>[];
  bool pending = false;
  int reads = 0;

  @override
  int accountVersion(String id) => epoch;
  @override
  String browseSessionContext(String id) => '$id/$epoch';
  @override
  SourceDescription? cachedDescription(String id) => null;
  @override
  Map<String, dynamic> presentUi(String id, Map<String, dynamic> value) =>
      value;
  @override
  Future<Map<String, dynamic>?> pendingForm(
    String instance,
    String id,
    Map<String, dynamic> action,
  ) async => pending ? {'_hostFingerprint': 'pending'} : null;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'readRules') {
      reads++;
      return {'text': text};
    }
    if (operation != 'writeRules') throw StateError('unexpected operation');
    writes.add(parameters['text']);
    return {'confirmed': true};
  }
}

const _action = <String, dynamic>{
  'id': 'rules',
  'label': 'Account rules',
  'scope': 'account',
  'settingsPage': true,
  'operation': 'writeRules',
  'read': 'readRules',
  'confirmedWrite': true,
  'fields': [
    {'key': 'text', 'type': 'multiline', 'label': 'Rules'},
  ],
};

Future<void> _open(
  WidgetTester t,
  _Rules r, {
  Map<String, dynamic> action = _action,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showGalleryAction(
              context,
              r,
              const WorkRef('sample.one', ''),
              action,
            ),
            child: const Text('Open editor'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('Open editor'));
  await t.pumpAndSettle();
}

Future<void> checkSettingsDismissal(WidgetTester t) async {
  final r = _Rules();
  await _open(t, r);
  expect(r.reads, 1);
  final save = find.byType(FilledButton);
  await t.ensureVisible(save);
  await t.pumpAndSettle();
  expect(t.widget<FilledButton>(save).onPressed, isNull);
  await t.tapAt(t.getCenter(save));
  await t.pumpAndSettle();
  expect(r.writes, isEmpty);
  final close = find.byType(CloseButton);
  await t.ensureVisible(close);
  await t.pumpAndSettle();
  expect(t.getSize(close).shortestSide, greaterThanOrEqualTo(48));
  await t.tap(close);
  await t.pumpAndSettle();
  expect(find.text('Open editor').hitTestable(), findsOneWidget);
  expect(r.writes, isEmpty);
  await t.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('restores a nested default omitted by the server', (t) async {
    final r = _Rules();
    await _open(
      t,
      r,
      action: {
        ..._action,
        'fields': [
          {
            'type': 'group',
            'label': 'General',
            'children': [
              {'key': 'mode', 'type': 'text', 'default': 'standard'},
            ],
          },
        ],
      },
    );
    final save = find.byType(FilledButton);
    final field = find.byType(TextFormField);
    expect(find.text('standard'), findsOneWidget);
    await t.enterText(field, 'custom');
    await t.pumpAndSettle();
    final stale = t.widget<FilledButton>(save).onPressed!;
    await t.enterText(field, 'standard');
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(save).onPressed, isNull);
    stale();
    await t.pumpAndSettle();
    expect(r.writes, isEmpty);
  });

  for (final (type, before, edit, restored)
      in <(String, Object?, Object, Object)>[
        ('multiselect', ['a', 'b'], ['b'], ['b', 'a']),
        ('multiselect', null, ['a'], <String>[]),
        ('select', 1, '2', '1'),
        ('boolean', null, true, false),
        ('orderedIds', [1, 2], ['2', '1'], ['1', '2']),
      ]) {
    testWidgets('reverting $type ($before) restores the original payload', (
      t,
    ) async {
      final r = _Rules();
      await _open(
        t,
        r,
        action: {
          ..._action,
          'defaults': {if (before != null) 'value': before},
          'fields': [
            {
              'key': 'value',
              'type': type,
              'options': [
                {'value': 1, 'label': 'one'},
                {'value': 2, 'label': 'two'},
              ],
            },
            {'key': 'text', 'type': 'text'},
          ],
        },
      );
      final save = find.byType(FilledButton);
      GalleryFields fields() =>
          t.widget<GalleryFields>(find.byType(GalleryFields));
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      fields().onChanged('value', edit);
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      fields().onChanged('value', restored);
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      fields().onChanged('text', 'another edit');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      expect(fields().values['value'], before);
      expect(fields().values.containsKey('value'), before != null);
      expect(r.writes, isEmpty);
    });
  }
  testWidgets(
    'untouched remote settings dismiss without writing',
    checkSettingsDismissal,
  );
  testWidgets('settings editor refuses unchanged and reverted remote values', (
    t,
  ) async {
    final r = _Rules();
    await _open(t, r);
    final button = find.byType(FilledButton);
    expect(r.reads, 1);
    expect(t.widget<FilledButton>(button).onPressed, isNull);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(r.writes, isEmpty);
    await t.enterText(find.byType(TextFormField), 'changed');
    await t.pumpAndSettle();
    final stale = t.widget<FilledButton>(button).onPressed!;
    await t.enterText(find.byType(TextFormField), r.text);
    await t.pumpAndSettle();
    stale();
    await t.pumpAndSettle();
    expect(r.writes, isEmpty);
    expect(t.widget<FilledButton>(button).onPressed, isNull);
    await t.enterText(find.byType(TextFormField), 'changed');
    await t.pumpAndSettle();
    final submit = t.widget<FilledButton>(button).onPressed!;
    submit();
    submit();
    await t.pumpAndSettle();
    expect(r.writes, ['changed']);
    expect(find.text('Open editor').hitTestable(), findsOneWidget);
  });
  testWidgets(
    'account rules can be cleared but an empty value stays unchanged',
    (t) async {
      final r = _Rules()..text = '';
      await _open(t, r);
      final field = find.byType(TextFormField);
      await t.enterText(field, 'temporary');
      await t.pumpAndSettle();
      await t.enterText(field, '');
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await t.tap(find.byType(CloseButton));
      await t.pumpAndSettle();
      expect(r.writes, isEmpty);
      r.text = 'non-empty';
      await t.tap(find.text('Open editor'));
      await t.pumpAndSettle();
      await t.enterText(field, '');
      await t.pumpAndSettle();
      await t.tap(find.byType(FilledButton));
      await t.pumpAndSettle();
      expect(r.writes, [null]);
    },
  );
  testWidgets('stale account and pending write cannot submit', (t) async {
    final r = _Rules();
    await _open(t, r);
    await t.enterText(find.byType(TextFormField), 'a');
    await t.pumpAndSettle();
    final stale = t.widget<FilledButton>(find.byType(FilledButton)).onPressed!;
    r.epoch++;
    stale();
    await t.pumpAndSettle();
    expect(r.writes, isEmpty);
    await t.tap(find.byType(CloseButton));
    await t.pumpAndSettle();
    r.pending = true;
    await t.tap(find.text('Open editor'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), 'b');
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(r.writes, isEmpty);
  });
  testWidgets(
    'commands without a read and explicit deletes keep their actions',
    (t) async {
      for (final action in [
        {..._action}..remove('read'),
        {
          ..._action,
          'parameters': {'delete': true},
        },
      ]) {
        final r = _Rules();
        await _open(t, r, action: action);
        await t.tap(find.byType(FilledButton));
        await t.pumpAndSettle();
        expect(r.writes, hasLength(1));
      }
    },
  );
  for (final brightness in Brightness.values) {
    testWidgets('explicit close without saving at large type in $brightness', (
      t,
    ) async {
      t.view.physicalSize = const Size(360, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final r = _Rules();
      await _open(t, r, scale: 2, brightness: brightness);
      final close = find.byType(CloseButton);
      expect(t.getSize(close).shortestSide, greaterThanOrEqualTo(48));
      await t.tap(close);
      await t.pumpAndSettle();
      expect(find.text('Open editor').hitTestable(), findsOneWidget);
      expect(r.writes, isEmpty);
      expect(t.takeException(), isNull);
    });
  }
}
