import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'loaded scopes filter and stably sort without becoming remote parameters',
    () {
      const controls = BrowseControls(
        filters: [
          {
            'key': 'minViews',
            'scope': 'loaded',
            'type': 'number',
            'dataKey': 'extensions.views',
            'match': 'min',
          },
          {
            'key': 'tag',
            'scope': 'loaded',
            'dataKey': 'tags',
            'match': 'contains',
          },
          {'key': 'restrict', 'scope': 'remote', 'default': 'public'},
        ],
        sorts: [
          {
            'value': 'views',
            'reverse': 'viewsAsc',
            'scope': 'loaded',
            'dataKey': 'extensions.views',
          },
          {'value': 'date', 'scope': 'remote'},
        ],
      );
      final items = [
        {
          'id': 'one',
          'tags': ['cat'],
          'extensions': {'views': 5},
        },
        {
          'id': 'two',
          'tags': ['cat'],
          'extensions': {'views': 9},
        },
        {
          'id': 'three',
          'tags': ['dog'],
          'extensions': {'views': 9},
        },
        {
          'id': 'missing',
          'tags': ['cat'],
        },
      ];
      expect(
        controls.remoteValues({'minViews': 5, 'sort': 'views', 'tag': 'cat'}),
        {'restrict': 'public'},
      );
      expect(
        controls.applyLoaded(items, {'sort': 'views'}).map((v) => v['id']),
        ['two', 'three', 'one', 'missing'],
      );
      expect(
        controls
            .applyLoaded(items, {
              'sort': 'viewsAsc',
              'tag': 'cat',
              'minViews': 5,
            })
            .map((v) => v['id']),
        ['one', 'two'],
      );
      expect(controls.isLoadedChange('sort', null), false);
      const conditional = BrowseControls(
        filters: [
          {
            'key': 'special',
            'scope': 'loaded',
            'dataKey': 'special',
            'when': {'kind': 'image'},
          },
          {'key': 'kind'},
        ],
        defaults: {'special': true},
      );
      expect(
        conditional.forValues({'kind': 'video'}).remoteValues({
          'kind': 'video',
        }),
        {'kind': 'video'},
      );
      expect(
        () => SourceDescription.fromJson({
          'filters': [
            {'key': 'bad', 'scope': 'loaded', 'dataKey': '../secret'},
          ],
        }),
        throwsFormatException,
      );
    },
  );
  test(
    'signed old/new packages execute descriptions and failed declaration preserves rollback',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp(
        'boundary-interpreter-',
      );
      addTearDown(() => root.delete(recursive: true));
      final signer = Ed25519();
      final key = await signer.newKeyPair();
      final public = await key.extractPublicKey();
      const runtime = PluginRuntime();
      final packages = PluginPackages(
        root,
        prefs,
        validate: (package) async {
          SourceDescription.fromJson(
            jsonMap(
              await runtime.execute(
                source: package.source,
                request: {'operation': 'describe', 'validateOnly': true},
                host: (op, args) async =>
                    throw StateError('Unexpected bridge call'),
              ),
            ),
          );
        },
      );
      await packages.trust('fixture', public.bytes);
      Future<SignedPluginPackage> signed(
        String version,
        Map<String, dynamic> description,
      ) async {
        final source =
            "import 'dart:convert'; Future<dynamic> sourcePlugin(Map request) async => jsonDecode(${jsonEncode(jsonEncode(description))});";
        final manifest = {
          'id': 'fixture',
          'name': 'Fixture',
          'version': version,
          'sdkMajor': 1,
          'publisher': 'fixture',
          'permissions': [],
        };
        final archive = Archive()
          ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
          ..addFile(ArchiveFile.string('main.dart', source));
        final bytes = ZipEncoder().encode(archive);
        return SignedPluginPackage(
          bytes,
          (await signer.sign(bytes, keyPair: key)).bytes,
          public.bytes,
        );
      }

      await packages.install(
        await signed('1.0.0', {
          'operations': ['browse'],
        }),
      );
      final description = {
        'operations': ['browse', 'siteAction'],
        'filters': [
          {
            'type': 'group',
            'label': 'State',
            'children': [
              {
                'key': 'star',
                'type': 'tristate',
                'default': 'all',
                'options': [
                  {'value': 'all', 'state': 'ignore'},
                  {'value': 'yes', 'state': 'include'},
                  {'value': 'no', 'state': 'exclude'},
                ],
              },
              {
                'key': 'tags',
                'type': 'multiselect',
                'default': [],
                'options': [
                  {'value': 'cat'},
                  {'value': 'dog'},
                ],
              },
            ],
          },
        ],
        'presentation': {
          'work.information': {
            'blocks': [
              {
                'id': 'stats',
                'type': 'statistics',
                'dataKey': 'extensions.site.stats',
              },
              {'id': 'special', 'type': 'poll', 'label': '新的投票组件'},
              {
                'id': 'action',
                'type': 'actions',
                'operation': 'siteAction',
                'value': [],
              },
            ],
          },
        },
      };
      await packages.install(await signed('1.1.0', description));
      final active = (await packages.active('fixture'))!;
      final spec = SourceDescription.fromJson(
        jsonMap(
          await runtime.execute(
            source: active.source,
            request: {'operation': 'describe'},
            host: (op, args) async =>
                throw StateError('Unexpected bridge call'),
          ),
        ),
      );
      expect(spec.capabilities.supports('siteAction'), true);
      expect(
        spec.capabilities.controls('browse', null).remoteValues({
          'star': 'no',
          'tags': ['cat'],
        }),
        {
          'star': 'no',
          'tags': ['cat'],
        },
      );
      final blocks = spec.presentation.region('work.information').blocks;
      expect(
        blocks.first.value({
          'extensions': {
            'site': {
              'stats': [42],
            },
          },
        }),
        [42],
      );
      expect(blocks[1].supported, false);
      await expectLater(
        packages.install(
          await signed('1.2.0', {
            'presentation': {
              'work.media': {
                'blocks': [
                  {'id': 'duplicate', 'type': 'media'},
                  {'id': 'duplicate', 'type': 'media'},
                ],
              },
            },
          }),
        ),
        throwsFormatException,
      );
      expect((await packages.active('fixture'))!.manifest.version, '1.1.0');
      await packages.rollback('fixture');
      expect((await packages.active('fixture'))!.manifest.version, '1.0.0');
    },
  );
}
