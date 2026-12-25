import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:dio/dio.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_instance_directory.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';

import '../features/source_host_test.dart' show fixture;

Map<String, dynamic> manifest({bool service = false}) => {
  'id': 'legacy',
  'name': 'Legacy',
  'version': '1.0.0',
  'sdkMajor': 1,
  'publisher': 'fixture',
  if (service) ...{
    'role': 'imageSearch',
    'sdk': {'min': '1.22.0', 'maxExclusive': '2.0.0'},
    'permissions': ['upload'],
    'domains': ['search.example'],
    'requiredHostCapabilities': ['imageSearch.service', 'imageUpload.scoped'],
  },
};

Map<String, dynamic> searchDeclaration({
  Map<String, dynamic> auth = const {},
}) => {
  'operations': ['imageSearch'],
  'auth': auth,
  'imageSearch': {
    'acceptedMimeTypes': ['image/png'],
    'maxBytes': 1024,
    'maxWidth': 64,
    'maxHeight': 64,
    'uploadTargets': [
      {'origin': 'https://search.example', 'path': '/search'},
    ],
  },
};

class DeclarationRuntime extends PluginRuntime {
  DeclarationRuntime(this.declaration, {this.onOperation});
  final Map<String, dynamic> declaration;
  final Future<Object?> Function(Map<String, dynamic>, PluginHostCall)?
  onOperation;
  final operations = <String>[];

  @override
  Future<Object?> execute({
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    String runtime = 'd4rt',
    void Function()? onCancel,
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    final operation = request['operation'] as String;
    operations.add(operation);
    if (operation == 'describe') return jsonDecode(jsonEncode(declaration));
    if (onOperation != null) return onOperation!(request, host);
    if (operation == 'identityAuth') return {'id': 'synthetic-account'};
    return {'ok': true};
  }
}

Future<
  ({SourceRegistry registry, DeclarationRuntime runtime, List<String> reads})
>
roleRegistry(
  Map<String, dynamic> declaration, {
  bool service = true,
  bool enabled = true,
  List<String> extraCapabilities = const [],
  Future<Object?> Function(Map<String, dynamic>, PluginHostCall)? onOperation,
}) async {
  final base = await fixture();
  final reads = <String>[];
  final store = SourceStore(
    base.store.preferences,
    SourceSecrets(
      read: (key) async {
        reads.add(key);
        if (key.endsWith(':expiresAt')) return '2000-01-01T00:00:00Z';
        if (key.endsWith(':userId')) return 'synthetic-account';
        return null;
      },
      write: (_, _) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    SourceInstance(
      id: 'role.one',
      pluginId: 'legacy',
      name: 'Synthetic role fixture',
      enabled: enabled,
      role: service ? SourcePluginRole.imageSearch : SourcePluginRole.content,
    ),
  );
  final runtime = DeclarationRuntime(declaration, onOperation: onOperation);
  final registry = SourceRegistry(
    store,
    PluginPackages(
      Directory.systemTemp,
      store.preferences,
      bundled: {
        'legacy': SourcePackage(
          PluginManifest.fromJson({
            ...manifest(service: service),
            'requiredHostCapabilities': [
              if (service) ...['imageSearch.service', 'imageUpload.scoped'],
              ...extraCapabilities,
            ],
          }),
          '',
        ),
      },
      validate: (_) async {},
    ),
    SourceHostBridge(store, platformCall: (_, _, _, _) async => null),
    PlatformSourceBridge(store),
    runtime: runtime,
    useHostPersistence: false,
  );
  return (registry: registry, runtime: runtime, reads: reads);
}

void main() {
  test('service auth delegates cannot trigger another image upload', () {
    for (final field in ['refreshOperation', 'identityOperation']) {
      expect(
        () => SourceInstanceDirectory.requireAuthDelegates(
          SourcePluginRole.imageSearch,
          {field: 'imageSearch'},
        ),
        throwsFormatException,
      );
    }
  });
  for (final service in [false, true]) {
    for (final path in [
      'active',
      'disabled',
      'local',
      'plugin',
      'description',
    ]) {
      test(
        'all $path declarations reject invalid signed role service=$service',
        () async {
          final f = await roleRegistry(
            service
                ? {
                    'operations': ['browse'],
                  }
                : searchDeclaration(),
            service: service,
            enabled: path != 'disabled',
          );
          final result = switch (path) {
            'active' || 'disabled' => f.registry.specification('role.one'),
            'local' => f.registry.localSpecification('role.one'),
            'plugin' => f.registry.localPluginSpecification('legacy'),
            _ => f.registry.descriptionFor('role.one'),
          };
          await expectLater(result, throwsFormatException);
          expect(f.registry.cachedDescription('role.one'), isNull);
          expect(f.reads, isEmpty);
        },
      );
    }
    for (final field in ['refreshOperation', 'identityOperation']) {
      test(
        'auth $field cannot delegate across instance role service=$service',
        () async {
          final auth = {
            'refreshOperation': 'refreshAuth',
            field: service ? 'getWork' : 'imageSearch',
          };
          final f = await roleRegistry(
            service
                ? searchDeclaration(auth: auth)
                : {
                    'operations': ['search'],
                    'auth': auth,
                  },
            service: service,
          );
          await expectLater(
            f.registry.call('role.one', service ? 'imageSearch' : 'search', {}),
            throwsA(
              isA<PluginExecutionException>().having(
                (e) => e.code,
                'code',
                'role_operation',
              ),
            ),
          );
          expect(f.reads, isEmpty);
          expect(f.runtime.operations, ['describe']);
        },
      );
    }
  }
  test(
    'a service can renew and verify the same account before its operation',
    () async {
      final f = await roleRegistry(
        searchDeclaration(
          auth: {
            'refreshOperation': 'refreshAuth',
            'identityOperation': 'identityAuth',
            'identityCredential': 'userId',
          },
        ),
      );
      final epoch = f.registry.accountVersion('role.one');
      expect(await f.registry.call('role.one', 'imageSearch', {}), {
        'ok': true,
      });
      expect(f.runtime.operations, [
        'describe',
        'refreshAuth',
        'identityAuth',
        'imageSearch',
      ]);
      expect(f.registry.accountVersion('role.one'), epoch);
      expect(f.reads.where((key) => key.endsWith(':userId')), hasLength(1));
    },
  );

  test(
    'local declarations reject role mismatch before interpreting config or credentials',
    () async {
      final base = await fixture();
      final service = SourcePackage(
        PluginManifest.fromJson({...manifest(service: true), 'id': 'sample'}),
        "dynamic sourcePlugin(Map request) { throw 'synthetic script must not run'; }",
      );
      final packages = PluginPackages(
        Directory.systemTemp,
        base.store.preferences,
        bundled: {'sample': service},
        validate: (_) async {},
      );
      final registry = SourceRegistry(
        base.store,
        packages,
        SourceHostBridge(base.store, platformCall: (_, _, _, _) async => null),
        PlatformSourceBridge(base.store),
        useHostPersistence: false,
      );
      await expectLater(
        registry.localSpecification('sample.one'),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'role_mismatch',
          ),
        ),
      );
      await expectLater(
        registry.specification('sample.one'),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'role_mismatch',
          ),
        ),
      );
    },
  );

  test('directory cancellation is not presented as a missing plugin', () async {
    await expectLater(
      SourceInstanceDirectory.resolve(
        [const SourceInstance(id: 'one', pluginId: 'legacy', name: 'One')],
        (_) async => throw const PluginExecutionException(
          'cancelled',
          code: 'cancelled',
        ),
      ),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'cancelled',
        ),
      ),
    );
  });
  test(
    'service directory uses verified package role and retains unavailable records separately',
    () async {
      final legacy = PluginManifest.fromJson(manifest());
      final engine = PluginManifest.fromJson({
        ...manifest(service: true),
        'id': 'engine',
      });
      final counts = <String, int>{};
      final directory = await SourceInstanceDirectory.resolve(
        [
          const SourceInstance(
            id: 'content',
            pluginId: 'legacy',
            name: 'Content',
          ),
          const SourceInstance(
            id: 'engine-one',
            pluginId: 'engine',
            name: 'Engine',
            role: SourcePluginRole.imageSearch,
          ),
          const SourceInstance(
            id: 'engine-two',
            pluginId: 'engine',
            name: 'Second engine',
            role: SourcePluginRole.imageSearch,
          ),
          const SourceInstance(
            id: 'forged',
            pluginId: 'engine',
            name: 'Forged content',
          ),
          const SourceInstance(
            id: 'missing',
            pluginId: 'absent',
            name: 'Missing',
          ),
          const SourceInstance(
            id: 'corrupt',
            pluginId: 'broken',
            name: 'Broken',
          ),
        ],
        (id) async {
          counts[id] = (counts[id] ?? 0) + 1;
          if (id == 'broken') {
            throw const FormatException('Synthetic package failure');
          }
          return switch (id) {
            'legacy' => SourcePackage(legacy, ''),
            'engine' => SourcePackage(engine, ''),
            _ => null,
          };
        },
      );
      expect(directory.content.map((i) => i.id), ['content']);
      expect(directory.imageSearch.map((i) => i.id), [
        'engine-one',
        'engine-two',
      ]);
      expect(directory.unavailable.map((i) => i.id), [
        'forged',
        'missing',
        'corrupt',
      ]);
      expect(directory.failures['forged'], SourceDirectoryFailure.roleMismatch);
      expect(
        directory.failures['corrupt'],
        SourceDirectoryFailure.verification,
      );
      expect(counts['engine'], 1);
      expect(() => directory.content.clear(), throwsUnsupportedError);
    },
  );

  test(
    'role mismatch is rejected before credentials or another host effect',
    () async {
      final base = await fixture();
      var secretReads = 0;
      final store = SourceStore(
        base.store.preferences,
        SourceSecrets(
          read: (_) async {
            secretReads++;
            return 'synthetic-source-secret';
          },
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      var platformCalls = 0;
      final bridge = SourceHostBridge(
        store,
        platformCall: (_, _, _, _) async {
          platformCalls++;
          return null;
        },
      );
      final service = PluginManifest.fromJson({
        ...manifest(service: true),
        'permissions': ['upload', 'auth', 'secrets'],
      });
      await expectLater(
        bridge.call(
          service,
          base.store.find('sample.one'),
          'credentials',
          {},
          CancelToken(),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'role_mismatch',
          ),
        ),
      );
      expect(platformCalls, 0);
      expect(secretReads, 0);
      await expectLater(
        bridge.call(
          PluginManifest.fromJson({
            ...manifest(),
            'permissions': ['auth', 'secrets'],
          }),
          base.store.find('sample.one'),
          'credentials',
          {},
          CancelToken(),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'plugin_mismatch',
          ),
        ),
      );
      expect(secretReads, 0);
      for (final operation in [
        'browse',
        'search',
        'getWork',
        'resolveMedia',
        'favorite',
      ]) {
        expect(
          () => SourceInstanceDirectory.requireOperation(
            SourcePluginRole.imageSearch,
            operation,
          ),
          throwsA(isA<PluginExecutionException>()),
        );
      }
      expect(
        () => SourceInstanceDirectory.requireOperation(
          base.store.find('sample.one').role,
          'imageSearch',
        ),
        throwsA(isA<PluginExecutionException>()),
      );
    },
  );

  test(
    'service login/configuration availability stays independent of its signed role',
    () {
      final service = PluginManifest.fromJson(manifest(service: true));
      final waiting = SourceDescription.fromJson({
        'operations': ['beginAuth'],
        'auth': {'kind': 'form'},
      });
      SourceInstanceDirectory.validateDescription(service.role, waiting);
      expect(waiting.imageSearch, isNull);
      expect(
        () => SourceInstanceDirectory.validateDescription(
          service.role,
          SourceDescription.fromJson({
            'operations': ['imageSearch'],
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => SourceInstanceDirectory.validateDescription(
          service.role,
          SourceDescription.fromJson({
            'operations': ['search'],
          }),
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'legacy manifest and instance identities remain content without digest migration',
    () {
      final legacy = PluginManifest.fromJson(manifest());
      expect(legacy.role, SourcePluginRole.content);
      expect(legacy.toJson().containsKey('role'), isFalse);
      const source = 'dynamic sourcePlugin(Map request) => {};';
      expect(
        sha256
            .convert(utf8.encode('${jsonEncode(legacy.toJson())}\n$source'))
            .toString(),
        '3f1bfc277b3d6c6adf97cf9ba03f5c06248fe349ddb6e7fac4265f7b1821c905',
      );
      final instance = SourceInstance.fromJson({
        'id': 'old',
        'pluginId': 'legacy',
        'name': 'Old',
      });
      expect(instance.role, SourcePluginRole.content);
      expect(instance.toJson().containsKey('role'), isFalse);
    },
  );

  test(
    'signed service role requires new compatibility, capabilities and narrow upload permission',
    () {
      final service = PluginManifest.fromJson(manifest(service: true));
      expect(service.role, SourcePluginRole.imageSearch);
      expect(service.toJson()['role'], 'imageSearch');
      expect(
        PluginManifest.fromJson(service.toJson()).role,
        SourcePluginRole.imageSearch,
      );
      for (final edit in <void Function(Map<String, dynamic>)>[
        (v) => v['sdk'] = {'min': '1.21.0', 'maxExclusive': '2.0.0'},
        (v) => v['permissions'] = [],
        (v) => v['permissions'] = ['upload', 'documents'],
        (v) => v['permissions'] = ['upload', 'media'],
        (v) => v['permissions'] = ['upload', 'smb'],
        (v) => v['domains'] = [],
        (v) => v['requiredHostCapabilities'] = ['imageSearch.service'],
        (v) => v['role'] = 'unknown',
      ]) {
        final raw = manifest(service: true);
        edit(raw);
        expect(() => PluginManifest.fromJson(raw), throwsFormatException);
      }
      expect(
        () => PluginManifest.fromJson({
          ...manifest(),
          'permissions': ['upload'],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'service instances preserve role across edits and cannot replace credential-bound role',
    () async {
      final base = await fixture();
      final instance = await base.store.add(
        'engine',
        'Engine',
        role: SourcePluginRole.imageSearch,
      );
      expect(base.store.find(instance.id).role, SourcePluginRole.imageSearch);
      await base.store.save(
        base.store
            .find(instance.id)
            .copyWith(name: 'Renamed', config: {'mode': 'color'}),
      );
      expect(base.store.find(instance.id).role, SourcePluginRole.imageSearch);
      final changed = SourceInstance.fromJson({
        ...base.store.find(instance.id).toJson(),
        'role': 'content',
      });
      await expectLater(base.store.save(changed), throwsFormatException);
      expect(base.store.find(instance.id).role, SourcePluginRole.imageSearch);
    },
  );

  test(
    'optional image search description stays separate from keyword search',
    () {
      expect(
        SourceDescription.fromJson({
          'operations': ['browse'],
        }).imageSearch,
        isNull,
      );
      final description = SourceDescription.fromJson({
        'operations': ['imageSearch'],
        'imageSearch': {
          'acceptedMimeTypes': ['image/png'],
          'maxBytes': 1024,
          'maxWidth': 64,
          'maxHeight': 64,
          'uploadTargets': [
            {'origin': 'https://search.example', 'path': '/search'},
          ],
        },
      });
      expect(description.imageSearch!.maxBytes, 1024);
      expect(description.search.targets, isEmpty);
      expect(description.capabilities.supports('search'), isFalse);
      expect(
        () => SourceDescription.fromJson({'imageSearch': 'not a declaration'}),
        throwsFormatException,
      );
    },
  );
}
