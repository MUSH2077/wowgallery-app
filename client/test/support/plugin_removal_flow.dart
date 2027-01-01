import 'dart:convert';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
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
Future<void> checkPluginRemovalFlow(
  WidgetTester tester, {
  bool? deleteSettings,
}) async {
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
      storedKeys: () async => <String>[],
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
    ),
  );
  if (deleteSettings != null) {
    await store.save(
      SourceInstance(
        id: 'example.one',
        pluginId: id,
        name: 'Saved example',
        config: const {'mode': 'manual'},
      ),
    );
  }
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
  if (deleteSettings != null) {
    // SourceIdentityIcon prepares the shared avatar via native file/image I/O.
    // Complete it outside the fake clock before testing removal of that source.
    await tester.runAsync(registry.appearance.ensureDefaultGreyAvatar);
    addTearDown(() async {
      if (await packages.root.exists()) {
        await packages.root.delete(recursive: true);
      }
    });
  }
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

  final checkbox = find.byKey(const ValueKey('plugin-delete-settings:example'));
  Future<void> toggle() async {
    expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
    await tester.ensureVisible(checkbox);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(checkbox);
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(checkbox).value, isTrue);
  }

  await open();
  if (deleteSettings != null) await toggle();
  expect(packages.pluginIds, contains(id));
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(packages.pluginIds, contains(id));
  await open();
  if (deleteSettings != null) {
    expect(store.find('example.one').config['mode'], 'manual');
    expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
    if (deleteSettings) await toggle();
  }
  final button = find.textContaining(RegExp(r'^(删除插件|Delete plugin)$'));
  expect(button, findsOneWidget);
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  // File locks and avatar I/O finish on the real event loop. Alternate
  // real events with fake frames so the dialog and deletion both advance.
  Future<void> settleRemoval(bool Function() done) async {
    for (var i = 0; i < 100; ++i) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (done() && !tester.binding.hasScheduledFrame) break;
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  await settleRemoval(
    () =>
        packages.wasDeleted(id) &&
        (deleteSettings != true || store.findOrNull('example.one') == null),
  );
  expect(packages.wasDeleted(id), isTrue);
  expect(find.byKey(const ValueKey('plugin-card:example')), findsNothing);
  if (deleteSettings == false) {
    expect(store.find('example.one').config['mode'], 'manual');
    final forget = find.byKey(const ValueKey('plugin-forget:example.one'));
    for (final confirm in [false, true]) {
      await tester.ensureVisible(forget);
      await tester.pumpAndSettle();
      await tester.tap(forget);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final action = find.textContaining(
        RegExp(r'^(删除来源及配置|Delete source and settings)$'),
      );
      expect(action, findsOneWidget);
      if (confirm) {
        await tester.tap(action);
        await settleRemoval(() => store.findOrNull('example.one') == null);
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      if (!confirm) expect(store.findOrNull('example.one'), isNotNull);
    }
    expect(forget, findsNothing);
  }
  expect(store.findOrNull('example.one'), isNull);
}
