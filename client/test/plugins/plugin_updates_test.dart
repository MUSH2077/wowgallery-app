import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/plugin_updates.dart';

class UpdatePackages extends PluginPackages {
  UpdatePackages(super.root, super.preferences)
    : super(validate: (value) async {});
  @override
  bool trusts(String publisher, List<int> key) => publisher == 'trusted';
  @override
  Future<SourcePackage?> inspect(String id) async => SourcePackage(
    PluginManifest.fromJson({
      'id': id,
      'name': id,
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'trusted',
      'permissions': [],
      'domains': [],
    }),
    '',
  );
}

class UpdateRepositories extends PluginRepositories {
  UpdateRepositories(PluginPackages packages) : super(packages, Dio());
  @override
  List<String> get urls => ['trusted', 'unknown', 'broken'];
  @override
  Future<PluginRepositoryIndex> fetch(String url) async {
    if (url == 'broken') throw const FormatException('offline');
    return PluginRepositoryIndex(url, [], [
      {'id': 'sample', 'version': '1.0.1'},
    ]);
  }
}

void main() {
  test(
    'default checks suggest signed trusted updates without installing or trusting publishers',
    () async {
      SharedPreferences.setMockInitialValues({});
      final packages = UpdatePackages(
        Directory.systemTemp,
        await SharedPreferences.getInstance(),
      );
      final updates = await checkPluginUpdates(UpdateRepositories(packages));
      expect(updates, [
        {'id': 'sample', 'name': 'sample', 'version': '1.0.1'},
      ]);
      expect((await packages.inspect('sample'))!.manifest.version, '1.0.0');
    },
  );
}
