import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  for (final plugin in ['device', 'webdav', 'smb']) {
    for (final operation in ['browse', 'search']) {
      test(
        '$plugin $operation declares and forwards remote directory order',
        () async {
          final source = await File(
            '../plugins/$plugin/main.dart',
          ).readAsString();
          const runtime = PluginRuntime(diagnostics: true);
          final description = SourceDescription.fromJson(
            jsonMap(
              await runtime.execute(
                source: source,
                request: {
                  'operation': 'describe',
                  'parameters': {},
                  'config': {},
                },
                host: (_, __) async => {},
              ),
            ),
          );
          final entry = plugin == 'device' ? 'directories' : 'home';
          final controls = description.capabilities.controls(operation, entry);
          final values = controls.normalize({
            'entry': entry,
            'sort': 'natural_desc',
          });
          expect(values['sort'], 'natural_desc');
          expect(controls.remoteValues(values)['sort'], 'natural_desc');
          expect(controls.normalize({'entry': entry})['sort'], 'name');
          var calls = 0;
          await runtime.execute(
            source: source,
            request: {
              'operation': operation,
              'parameters': {
                'entry': entry,
                'sort': 'natural_desc',
                'cursor': {'offset': 60},
              },
              'config': {'directoryUri': 'content://fixture/tree/photos'},
            },
            host: (op, args) async {
              calls++;
              expect(op, plugin == 'device' ? 'documents' : plugin);
              expect(args['sort'], 'natural_desc');
              expect(args['cursor'], {'offset': 60});
              return {'items': []};
            },
          );
          expect(calls, 1);
        },
      );
    }
  }

  test(
    'device system albums keep their date order and never receive directory sorts',
    () async {
      final source = await File('../plugins/device/main.dart').readAsString();
      const runtime = PluginRuntime(diagnostics: true);
      final description = SourceDescription.fromJson(
        jsonMap(
          await runtime.execute(
            source: source,
            request: {'operation': 'describe', 'parameters': {}, 'config': {}},
            host: (_, __) async => {},
          ),
        ),
      );
      for (final operation in ['browse', 'search']) {
        final controls = description.capabilities.controls(operation, 'albums');
        expect(
          controls.normalize({'entry': 'albums', 'sort': 'natural'})['sort'],
          isNull,
        );
        await runtime.execute(
          source: source,
          request: {
            'operation': operation,
            'parameters': {'entry': 'albums', 'sort': 'natural'},
            'config': {},
          },
          host: (op, args) async {
            expect(op, 'media');
            expect(args.containsKey('sort'), false);
            return {'items': []};
          },
        );
      }
    },
  );
}
