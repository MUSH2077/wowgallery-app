import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_plugin_version.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';

void main() {
  testWidgets(
    'account settings distinguish active and approval-pending versions',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        PluginPackages.installedKey: jsonEncode({
          'sample': {
            'authorization': {
              'publisher': 'test',
              'permissions': [],
              'domains': [],
            },
          },
        }),
      });
      Map<String, dynamic> manifest(String version) => {
        'id': 'sample',
        'name': 'Sample',
        'version': version,
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': <String>[],
        'domains': <String>[],
      };
      final packages = PluginPackages(
        Directory.systemTemp,
        await SharedPreferences.getInstance(),
        validate: (_) async {},
        bundled: {
          'sample': SourcePackage(
            PluginManifest.fromJson(manifest('1.1.0')),
            '',
          ),
        },
      );
      final archive = Archive()
        ..addFile(
          ArchiveFile.string('manifest.json', jsonEncode(manifest('1.2.0'))),
        )
        ..addFile(ArchiveFile.string('main.dart', ''));
      packages.pendingBundled['sample'] = SignedPluginPackage(
        ZipEncoder().encode(archive),
        [],
        [],
      );
      packages.updateFailures['sample'] = '新版插件需要批准访问范围，保留当前版本';
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourcePluginVersion(
              packages: packages,
              pluginId: 'sample',
              onOpenManagement: () => opened = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1.1.0'), findsOneWidget);
      expect(find.textContaining('1.2.0'), findsOneWidget);
      expect(find.textContaining('新版插件需要批准访问范围'), findsOneWidget);
      tester.element(find.byType(SourcePluginVersion)).markNeedsBuild();
      await tester.pump();
      expect(find.text('1.1.0'), findsOneWidget);
      expect(find.textContaining('1.2.0'), findsOneWidget);
      await tester.tap(find.byType(ListTile));
      expect(opened, isTrue);
      expect((await packages.active('sample'))!.manifest.version, '1.1.0');
      packages.bundled['sample'] = SourcePackage(
        PluginManifest.fromJson(manifest('1.3.0')),
        '',
      );
      packages.pendingBundled.clear();
      packages.updateFailures.clear();
      await packages.setEnabled('sample', true);
      await tester.pumpAndSettle();
      expect(find.text('1.3.0'), findsOneWidget);
      expect(find.textContaining('1.2.0'), findsNothing);
    },
  );
}
