import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/saved_search.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'isolated_library_fixture.dart';

/// Offline data at the registry seam; no installed source or credentials are used.
class CreatorReturnFixture extends SourceRegistry with IsolatedLibraryFixture {
  CreatorReturnFixture(SourceStore store)
    : super(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async => throw StateError('No fixture package loading'),
          bundled: {
            'creator-return-fixture': SourcePackage(
              PluginManifest.fromJson({
                'id': 'creator-return-fixture',
                'name': 'Offline creator return',
                'version': '1.0.0',
                'sdkMajor': 1,
                'publisher': 'fixture',
              }),
              'Future<dynamic> sourcePlugin(Map r) async => {"operations":["search","creator","detail"]};',
            ),
          },
        ),
        SourceHostBridge(
          store,
          platformCall: (_, _, _, _) async => throw StateError(
            'Native operations are forbidden in this fixture',
          ),
        ),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      );

  static const instanceId = 'creator-return.one';
  final reads = <(String, Map<String, dynamic>)>[];
  Completer<Map<String, dynamic>>? creatorGate;

  static Map<String, dynamic> get profile => {
    'id': 'author-1',
    'name': 'QA Author',
    'description': 'Offline creator profile',
  };

  static Map<String, dynamic> get declaration => {
    'operations': ['search', 'creator', 'detail'],
    'search': {
      'targets': [
        {'id': 'works', 'label': 'Works'},
        {
          'id': 'creators',
          'label': 'Authors',
          'parameters': {'resultType': 'creators'},
        },
      ],
    },
  };

  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    return SourceDescription.fromJson(declaration);
  }

  @override
  Future<SourceDescription> localPluginSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) => localSpecification(id, cancellation: cancellation);

  @override
  Future<SourceDescription> specification(
    String instanceId, {
    PluginCancellation? cancellation,
  }) => describe(store.find(instanceId));

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (instanceId != CreatorReturnFixture.instanceId) {
      throw StateError('Unexpected fixture instance');
    }
    reads.add((operation, {...parameters}));
    if (operation == 'describe') {
      return declaration;
    }
    if (operation == 'search') {
      return {
        'creators': [
          {
            ...profile,
            'previewWorks': [
              for (var i = 1; i <= 3; i++)
                {'id': 'preview-$i', 'title': 'Preview $i', 'assets': []},
            ],
          },
          {'id': 'author-2', 'name': 'QA Other Author'},
        ],
      };
    }
    if (operation == 'creator') return creatorGate?.future ?? profile;
    if (operation == 'detail') {
      return {'id': parameters['id'], 'title': 'Preview work', 'assets': []};
    }
    throw StateError('Unexpected fixture operation: $operation');
  }

  static Future<CreatorReturnFixture> create(
    SharedPreferences preferences, {
    bool isolateLibrary = false,
  }) async {
    final store = SourceStore(
      preferences,
      SourceSecrets(
        read: (_) async => null,
        write: (_, _) async => throw StateError('No fixture credentials'),
        delete: (_) async => throw StateError('No fixture credentials'),
      ),
    );
    await store.save(
      const SourceInstance(
        id: instanceId,
        pluginId: 'creator-return-fixture',
        name: 'Offline QA Source',
      ),
    );
    final registry = CreatorReturnFixture(store);
    if (isolateLibrary) await registry.initializeLibraryFixture();
    await registry.searchSettings.saveScheme(
      SavedSearch(
        id: 'creator-return',
        name: 'QA Creator Return',
        query: 'offline',
        object: 'creators',
        sources: [SavedSearchSource(instanceId: instanceId)],
      ),
    );
    return registry;
  }
}
