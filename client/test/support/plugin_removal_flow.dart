import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

/// Exercise the management UI with an in-memory damaged install. Run last:
/// mock preferences replace only this isolated test engine's preferences.
Future<void> checkPluginRemovalFlow(WidgetTester tester) async {
  const id = 'example';
  SharedPreferences.setMockInitialValues({
    PluginPackages.installedKey: jsonEncode({
      id: {'enabled': false, 'removed': true},
    }),
  });
  final prefs = await SharedPreferences.getInstance();
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
    ),
  );
  final packages = PluginPackages(
    Directory(
      '${Directory.systemTemp.path}/plugin-qa-${DateTime.now().microsecondsSinceEpoch}',
    ),
    prefs,
    validate: (_) async {},
  );
  final registry = SourceRegistry(
    store,
    packages,
    SourceHostBridge(store, platformCall: (_, _, _, _) async => null),
    PlatformSourceBridge(store),
    useHostPersistence: false,
  );
  final queue = SourceDownloadQueue(registry, SourceDownloadStore(prefs));
  addTearDown(queue.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        sourceRegistryProvider.overrideWith((_) async => registry),
        sourceDownloadsProvider.overrideWith((_) async => queue),
      ],
      child: const MaterialApp(home: PluginManager()),
    ),
  );
  await tester.pumpAndSettle();
  Future<void> open() async {
    await tester.tap(find.byKey(const ValueKey('plugin-actions:example')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plugin-delete:example')));
    // The manager remains busy behind the modal until the user decides.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  await open();
  expect(packages.pluginIds, contains(id));
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(packages.pluginIds, contains(id));
  await open();
  final button = find.textContaining(RegExp(r'^(删除插件|Delete plugin)$'));
  expect(button, findsOneWidget);
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.runAsync(() async {
    for (var i = 0; i < 100 && !packages.wasDeleted(id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await tester.pumpAndSettle();
  expect(packages.wasDeleted(id), isTrue);
  expect(find.byKey(const ValueKey('plugin-card:example')), findsNothing);
}
