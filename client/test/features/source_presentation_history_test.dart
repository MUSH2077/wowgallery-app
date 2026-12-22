import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class _HistoryDatabase extends HostDatabase {
  _HistoryDatabase() : super(NativeDatabase.memory());
  final reads = <String>[];
  @override
  dynamic read(String scope) {
    reads.add(scope);
    return super.read(scope);
  }
}

class _LocalizedRegistry extends FixtureRegistry {
  _LocalizedRegistry(super.store);
  String locale = 'en';
  @override
  String Function() get uiLocale =>
      () => locale;
}

void main() {
  test(
    'preview authorization retains its fingerprint without reading history',
    () async {
      final registry = await fixture();
      addTearDown(registry.disposeCache);
      await registry.store.preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          for (final value in registry.store.instances)
            value
                .copyWith(
                  config: {
                    ...value.config,
                    'nested': {
                      'items': [
                        1,
                        true,
                        null,
                        {'text': 'value'},
                      ],
                    },
                  },
                )
                .toJson(),
        ]),
      );
      final instances = registry.store.instances;
      final instance = registry.store.find('sample.one');
      final expected = jsonEncode([
        registry.accountVersion(instance.id),
        instance.pluginId,
        instance.enabled,
        instance.config,
        registry.packages.activationContext(instance.pluginId),
        registry.packages.isEnabled(instance.pluginId),
      ]);
      final database = _HistoryDatabase();
      addTearDown(database.close);
      registry.store.database = database;
      final work = SourceWork.fromJson(instance.id, {
        'id': 'known',
        'title': 'Known preview',
        'assets': [],
      });
      expect(registry.browseSessionContext(instance.id), expected);
      final preview = GalleryDetailPreview.capture(registry, work, expected)!;
      expect(preview.resolve(registry, work.ref)?.title, 'Known preview');
      expect(database.reads, isEmpty);

      await registry.store.preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          for (final value in instances)
            {...value.toJson(), if (value.id == instance.id) 'enabled': false},
        ]),
      );
      expect(registry.browseSessionContext(instance.id), isNot(expected));
      expect(registry.store.metadata(instance.id)!.enabled, false);
      expect(preview.resolve(registry, work.ref), isNull);
      expect(GalleryDetailPreview.capture(registry, work, expected), isNull);
      expect(database.reads, isEmpty);
    },
  );

  test(
    'UI localization follows identity and locale without reading history',
    () async {
      final registry = _LocalizedRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      final database = _HistoryDatabase();
      addTearDown(database.close);
      registry.store.database = database;
      for (final plugin in ['sample', 'other']) {
        registry.messageCatalogs[plugin] = PluginLocalization.fromJson({
          'defaultLocale': 'en',
          'locales': {
            'en': {'heading': '$plugin heading'},
            'zh-Hans': {'heading': '$plugin 标题'},
          },
        });
      }
      final declaration = {'labelKey': 'heading', 'label': 'fallback'};
      expect(
        registry.presentUi('sample.one', declaration)['label'],
        'sample heading',
      );
      expect(database.reads, isEmpty);
      registry.locale = 'zh-Hans';
      expect(
        registry.presentUi('sample.one', declaration)['label'],
        'sample 标题',
      );
      final instances = registry.store.instances;
      await registry.store.preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          for (final instance in instances)
            {
              ...instance.toJson(),
              if (instance.id == 'sample.one') 'pluginId': 'other',
            },
        ]),
      );
      database.reads.clear();
      expect(
        registry.presentUi('sample.one', declaration)['label'],
        'other 标题',
      );
      expect(
        registry.presentUi('sample.two', declaration)['label'],
        'sample 标题',
      );
      expect(database.reads, isEmpty);
      expect(declaration['label'], 'fallback');
      expect(
        () => registry.presentUi('missing', declaration),
        throwsStateError,
      );
    },
  );

  testWidgets('browse header update does not load live search history', (
    tester,
  ) async {
    final registry = await fixture();
    final container = ProviderContainer(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
    );
    addTearDown(container.dispose);
    Widget app(String header) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: SourceBrowser(instanceId: 'sample.one', header: Text(header)),
      ),
    );
    await tester.pumpWidget(app('Before'));
    await tester.pumpAndSettle();
    final database = _HistoryDatabase();
    addTearDown(database.close);
    registry.store.database = database;
    await tester.pumpWidget(app('After'));
    await tester.pumpAndSettle();
    expect(find.text('After'), findsOneWidget);
    expect(find.text('账号一'), findsWidgets);
    expect(database.reads, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
