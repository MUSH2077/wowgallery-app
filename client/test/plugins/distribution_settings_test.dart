import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  testWidgets(
    'opening and cancelling remain offline; consent fetches only the index',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dir = Directory.systemTemp.createTempSync('opt-in-ui-');
      final packages = PluginPackages(
        dir,
        prefs,
        validate: validateSourcePackage,
      );
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      final platform = PlatformSourceBridge(store);
      final bridge = SourceHostBridge(store, platformCall: platform.call);
      final registry = SourceRegistry(
        store,
        packages,
        bridge,
        platform,
        useHostPersistence: false,
      );
      final urls = <String>[];
      bridge.http.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (options, handler) {
            urls.add(options.uri.toString());
            // No socket or signed test key is required for the failure path.
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );
      final repositories = PluginRepositories(packages, bridge.http);
      addTearDown(() async {
        await registry.disposeCache();
        await store.pendingSaves;
        store.dispose();
        dir.deleteSync(recursive: true);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: const MaterialApp(home: PluginManager()),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> open() async {
        final enable = find.text(ht('hEnableOfficial'));
        await tester.ensureVisible(enable);
        await tester.tap(enable);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(ht('hConfirmRepository')), findsOneWidget);
        expect(urls, isEmpty);
      }

      await open();
      await tester.tap(find.text(ht('hCancel393')));
      await tester.pumpAndSettle();
      expect(repositories.urls, isEmpty);
      await open();
      await tester.tap(find.text(ht('hConfirmRepository')));
      await tester.pumpAndSettle();
      expect(urls, [PluginRepositories.official]);
      expect(repositories.urls, isEmpty);
      expect(packages.pluginIds, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
