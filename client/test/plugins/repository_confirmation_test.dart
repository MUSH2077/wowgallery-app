import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/plugin_updates.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';

void main() {
  if (Platform.environment['WOWGALLERY_CATALOG'] == null) return;
  testWidgets(
    'new, cancellation, confirmation, daily-check setting and reopening stay separate',
    (tester) async {
      final index = File(
        '${Platform.environment['WOWGALLERY_CATALOG']}/index.json',
      ).readAsBytesSync();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      final requests = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options.uri);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: ResponseBody.fromBytes(index, 200),
              ),
            );
          },
        ),
      );
      final packages = PluginPackages(
        Directory.systemTemp,
        prefs,
        validate: validateSourcePackage,
      );
      final registry = SourceRegistry(
        store,
        packages,
        SourceHostBridge(
          store,
          http: dio,
          platformCall: (instance, op, args, cancel) async => null,
        ),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      );
      final repos = PluginRepositories(packages, dio);
      Future<void> open() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: const MaterialApp(home: PluginManager()),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      final enable = find.text(ht('hEnableOfficial'));
      await tester.scrollUntilVisible(
        enable,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(enable);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text(ht('hConfirmRepository')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(prefs.getStringList(PluginRepositories.key), isNull);
      expect(find.text(ht('hConfirmRepository')), findsNothing);
      await tester.pump(const Duration(hours: 25));
      await open();
      await checkPluginUpdates(repos);
      expect(requests, isEmpty);
      await tester.tap(enable);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(requests, isEmpty);
      await tester.tap(find.text(ht('hConfirmRepository')));
      await tester.pumpAndSettle();
      expect(requests, [Uri.parse(PluginRepositories.official)]);
      expect(repos.urls, [PluginRepositories.official]);
      expect(packages.pluginIds, isEmpty);
      await tester.tap(find.text(ht('hAutoCheckPlugins')));
      await tester.pumpAndSettle();
      expect(repos.autoCheck, isFalse);
      await open();
      expect(requests, hasLength(1));
      await repos.remove(PluginRepositories.official);
      await repos.setAutoCheck(true);
      await open();
      await tester.pump(const Duration(hours: 25));
      expect(requests, hasLength(1));
      expect(repos.urls, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      dio.close(force: true);
    },
  );
}
