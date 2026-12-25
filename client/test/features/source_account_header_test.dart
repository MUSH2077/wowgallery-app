import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/source_identity_icon.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'source_host_test.dart' show FixtureRegistry;

const accountHeaderKey = ValueKey('source-settings:account-header');

class AccountHeaderRegistry extends FixtureRegistry {
  AccountHeaderRegistry(super.store, this.descriptor);
  final Map<String, dynamic> descriptor;
  final requests = <(String, String)>[];
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    requests.add((instanceId, operation));
    if (operation == 'describe') return descriptor;
    throw StateError('Unexpected account operation: $operation');
  }
}

Future<AccountHeaderRegistry> accountHeaderFixture({
  String kind = 'form',
  bool accountFields = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final secrets = <String, String>{};
  final registry = AccountHeaderRegistry(
    SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (key) async => secrets[key],
        write: (key, value) async => secrets[key] = value,
        delete: (key) async => secrets.remove(key),
      ),
    ),
    {
      'operations': ['beginAuth', 'completeAuth'],
      'auth': {
        'kind': kind,
        if (kind == 'form')
          'fields': [
            {'key': 'username', 'label': 'Fixture username'},
          ],
      },
      'notice': 'Fixture authorization details',
      'settings': [
        if (accountFields)
          {
            'key': 'handle',
            'group': 'account',
            'label': 'Fixture account field',
          },
        {'key': 'baseUrl', 'group': 'connection', 'label': 'Fixture address'},
      ],
    },
  );
  for (final id in ['one', 'two']) {
    await registry.store.save(
      SourceInstance(id: 'sample.$id', pluginId: 'sample', name: 'Plugin $id'),
    );
  }
  addTearDown(registry.disposeLibraryFixture);
  return registry;
}

Widget accountHeaderApp(
  AccountHeaderRegistry registry, {
  String instance = 'sample.one',
  String language = 'zh',
  ThemeData? theme,
  double textScale = 2,
}) => ProviderScope(
  key: ValueKey('account-header-$instance'),
  overrides: [
    sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
    sourceRegistryProvider.overrideWith((_) async => registry),
  ],
  child: MaterialApp(
    theme: theme ?? buildDarkTheme(),
    locale: Locale(language),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: SourceSettings(instance, key: ValueKey(instance)),
  ),
);

void main() {
  late bool previousHitPolicy;
  setUp(() {
    previousHitPolicy = WidgetController.hitTestWarningShouldBeFatal;
    WidgetController.hitTestWarningShouldBeFatal = true;
  });
  tearDown(() {
    WidgetController.hitTestWarningShouldBeFatal = previousHitPolicy;
    HostStrings.locale = const Locale('zh');
  });
  for (final language in ['zh', 'en']) {
    for (final (kind, fields) in [
      ('form', false),
      ('oauth', false),
      ('permission', false),
      ('none', true),
      ('none', false),
    ]) {
      testWidgets(
        '$language $kind fields=$fields avatar opens declared account section',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          HostStrings.locale = Locale(language);
          final registry = await accountHeaderFixture(
            kind: kind,
            accountFields: fields,
          );
          await tester.pumpWidget(
            accountHeaderApp(
              registry,
              language: language,
              theme: language == 'en' ? buildLightTheme() : buildDarkTheme(),
            ),
          );
          await tester.pumpAndSettle();
          final header = tester.widget<ListTile>(find.byKey(accountHeaderKey));
          final hasAccount = kind != 'none' || fields;
          expect(header.onTap != null, hasAccount);
          expect(header.trailing != null, hasAccount);
          expect(
            find.byKey(const ValueKey('source-settings:account')),
            findsNothing,
          );
          expect(find.text('Fixture authorization details'), findsNothing);
          final verticalScrollable = find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          );
          final connection = find.byKey(
            const ValueKey('source-settings:connection'),
          );
          await tester.scrollUntilVisible(
            connection,
            250,
            scrollable: verticalScrollable,
          );
          await tester.pumpAndSettle();
          expect(connection, findsOneWidget);
          if (hasAccount) {
            await tester.scrollUntilVisible(
              find.byKey(accountHeaderKey),
              -250,
              scrollable: verticalScrollable,
            );
            await tester.pumpAndSettle();
            final avatar = find.descendant(
              of: find.byKey(accountHeaderKey),
              matching: find.byType(SourceIdentityIcon),
            );
            await tester.tap(avatar);
            await tester.pumpAndSettle();
            final page = tester.widget<SourceSettings>(
              find.byType(SourceSettings).last,
            );
            expect(page.section, 'account');
            expect(page.instanceId, 'sample.one');
            await tester.scrollUntilVisible(
              find.text('Fixture authorization details'),
              250,
              scrollable: verticalScrollable,
            );
            await tester.pumpAndSettle();
            expect(find.text('Fixture authorization details'), findsOneWidget);
            if (fields) {
              final field = find.byType(TextField);
              await tester.scrollUntilVisible(
                field,
                250,
                scrollable: verticalScrollable,
              );
              await tester.pumpAndSettle();
              expect(
                tester.widget<TextField>(field).decoration?.labelText,
                'Fixture account field',
              );
            }
            expect(
              find.text(
                ht(
                  kind == 'permission'
                      ? 'hPermissionsAndAuthorization414'
                      : 'hAccountAndAuthorization644',
                ),
              ),
              findsOneWidget,
            );
          }
          expect(registry.calls.toSet(), {'describe'});
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
  testWidgets(
    'header retains instance identity and refreshes account summary after return',
    (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      // Match the synthetic landscape surface, not portrait device pixels.
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      HostStrings.locale = const Locale('en');
      final registry = await accountHeaderFixture();
      await registry.store.save(
        registry.store
            .find('sample.two')
            .copyWith(
              name: 'Plugin two with a long instance name for landscape layout',
            ),
      );
      await registry.store.secrets.write(
        'sample.one',
        'accountName',
        'Account one',
      );
      await registry.store.secrets.write(
        'sample.two',
        'accountName',
        'Account two',
      );
      for (final id in ['one', 'two']) {
        await tester.pumpWidget(
          accountHeaderApp(
            registry,
            instance: 'sample.$id',
            language: 'en',
            theme: buildDarkTheme(amoled: true),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Account $id'), findsOneWidget);
      }
      registry.requests.clear();
      final avatar = find.descendant(
        of: find.byKey(accountHeaderKey),
        matching: find.byType(SourceIdentityIcon),
      );
      await tester.ensureVisible(avatar);
      await tester.pumpAndSettle();
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SourceSettings>(find.byType(SourceSettings).last)
            .instanceId,
        'sample.two',
      );
      await registry.store.secrets.write(
        'sample.two',
        'accountName',
        'Updated account two',
      );
      Navigator.of(tester.element(find.byType(SourceSettings).last)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Updated account two'), findsOneWidget);
      expect(
        await registry.store.secrets.read('sample.one', 'accountName'),
        'Account one',
      );
      expect(registry.requests.map((r) => r.$1).toSet(), {'sample.two'});
      expect(registry.requests.map((r) => r.$2).toSet(), {'describe'});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
