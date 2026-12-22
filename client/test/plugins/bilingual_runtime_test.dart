import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'current interpreted declarations resolve English UI without changing machine values',
    () async {
      final ids =
          (jsonDecode(await File('../plugins/catalog.json').readAsString())
                  as List)
              .cast<String>();
      final missing = <String>[];
      for (final id in ids) {
        final manifest = PluginManifest.fromJson(
          jsonMap(
            jsonDecode(
              await File('../plugins/$id/manifest.json').readAsString(),
            ),
          ),
        );
        final raw = jsonMap(
          await const PluginRuntime().execute(
            source: await File('../plugins/$id/main.dart').readAsString(),
            request: {
              'operation': 'describe',
              'validateOnly': true,
              'uiLocale': 'en',
              'config': {},
              'parameters': {},
            },
            host: (op, args) async => op == 'credentials'
                ? <String, dynamic>{}
                : throw StateError(op),
          ),
        );
        final english = manifest.localization.declaration(raw, 'en');
        void check(Object? node, String path) {
          if (node is List) {
            for (var i = 0; i < node.length; i++) {
              check(node[i], '$path/$i');
            }
          }
          if (node is Map) {
            for (final entry in node.entries) {
              if (PluginLocalization.uiFields.contains(entry.key) &&
                  !{'name', 'title'}.contains(entry.key) &&
                  entry.value is String &&
                  RegExp(r'[\u3400-\u9fff]').hasMatch(entry.value)) {
                missing.add('$id:$path/${entry.key}=${entry.value}');
              }
              check(entry.value, '$path/${entry.key}');
            }
          }
        }

        check(english, '');
        expect(english['operations'], raw['operations']);
        final zh = manifest.localization.declaration(raw, 'zh-Hans');
        expect(zh['operations'], raw['operations']);
        var locale = 'zh-Hans';
        final description = SourceDescription.fromJson(
          raw,
          localization: manifest.localization,
          uiLocale: () => locale,
        );
        final entries = description.capabilities.entries
            .map((v) => v['id'])
            .toList();
        locale = 'en';
        expect(
          description.capabilities.entries.map((v) => v['id']).toList(),
          entries,
        );
        expect(manifest.localization.isEmpty, isFalse);
      }
      expect(missing, isEmpty, reason: missing.join('\n'));
    },
  );

  test(
    'template compatibility matching is bounded and parameterized errors retain references',
    () {
      final catalog = PluginLocalization.fromJson({
        'defaultLocale': 'zh-Hans',
        'locales': {
          'zh-Hans': {
            'bounded': '{p0}{p1}{p2}{p3}{p4}{p5}X',
            'error': '请求 {p0} 失败',
          },
          'en': {'error': 'Request {p0} failed'},
        },
      });
      expect(catalog.identify('${'a' * 4000}Y'), isNull);
      final error = const PluginExecutionException(
        '请求 7 失败',
        code: 'source',
      ).withLocalization(catalog, 'example');
      expect(error.messageKey, 'error');
      expect(error.messageArgs, {'p0': '7'});
      expect(
        catalog.text(
          error.messageKey,
          locale: 'en',
          fallback: error.message,
          args: error.messageArgs,
        ),
        'Request 7 failed',
      );
      expect(
        const PluginExecutionException(
          'Host error',
        ).withLocalization(catalog, 'example').pluginId,
        isNull,
      );
    },
  );
}
