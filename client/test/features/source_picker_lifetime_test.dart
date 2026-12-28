import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_switcher.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show fixture, fixtureContentPackage;

class _RecordingPackages extends PluginPackages {
  _RecordingPackages(super.root, super.preferences)
    : super(
        validate: (_) async {},
        bundled: {'sample': fixtureContentPackage()},
      );
  final inspections = <String>[];

  @override
  Future<SourcePackage?> inspect(String id) {
    inspections.add(id);
    return super.inspect(id);
  }
}

void main() {
  testWidgets(
    'opening the source picker does not reload the directory on shader completion',
    (tester) async {
      final existing = await fixture();
      final root = Directory.systemTemp.createTempSync('picker-');
      addTearDown(() => root.deleteSync(recursive: true));
      final packages = _RecordingPackages(root, existing.store.preferences);
      final registry = SourceRegistry(
        existing.store,
        packages,
        existing.bridge,
        existing.platform,
        useHostPersistence: false,
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () => showSourceSwitcher(context, registry),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('账号一'), findsOneWidget);
      expect(find.text('账号二'), findsOneWidget);
      // Both instances share one directory lookup and one branding lookup.
      expect(packages.inspections.where((id) => id == 'sample'), hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
