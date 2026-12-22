import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/html_bridge.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_upload_lease.dart';

import 'image_search_role_test.dart' show manifest, searchDeclaration;
import 'source_upload_lease_test.dart' show UploadPeer;

void main() {
  test('inline result thumbnails are bounded bytes without invented URLs', () {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9YQAAAAASUVORK5CYII=',
    );
    final thumb = SourceImageSearchThumbnail.fromJson({
      'base64': base64Encode(bytes),
    });
    expect(thumb.url, isNull);
    expect(thumb.inlineBytes, bytes);
    expect(
      () => SourceImageSearchThumbnail.fromJson({
        'base64': base64Encode(List.filled(128 * 1024 + 1, 0)),
      }),
      throwsFormatException,
    );
    expect(
      () => SourceImageSearchThumbnail.fromJson({
        'base64': base64Encode(bytes),
        'url': 'https://search.example/thumb.png',
      }),
      throwsFormatException,
    );
  });
  test('character rectangles use ordered normalized coordinates', () {
    for (final box in [
      [0.1, 0.2, 2.0, 0.9],
      [0.8, 0.2, 0.1, 0.9],
    ]) {
      expect(
        () => SourceImageSearchCharacter.fromJson({
          'name': 'Example',
          'box': box,
        }),
        throwsFormatException,
      );
    }
  });
  test(
    'scene episode ranges reject partial, fractional and reversed evidence',
    () {
      for (final range in [
        {'episodeStart': 7},
        {'episodeEnd': 12},
        {'episodeStart': 0, 'episodeEnd': 12},
        {'episodeStart': 7.5, 'episodeEnd': 12},
        {'episodeStart': 12, 'episodeEnd': 7},
      ]) {
        expect(
          () => SourceImageSearchScene.fromJson(range),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'bounded HTML collections preserve every link and its preceding label',
    () {
      final result = extractHtml({
        'html':
            '<div class="hit"><strong>Source:</strong><a href="https://one.example/1">One</a><strong>Author:</strong><a href="https://one.example/user">Creator</a></div>',
        'groups': [
          {
            'key': 'hits',
            'selector': '.hit',
            'requireComplete': true,
            'fields': [
              {
                'key': 'urls',
                'selector': 'a',
                'attribute': 'href',
                'all': true,
              },
              {
                'key': 'labels',
                'selector': 'a',
                'previousLabel': true,
                'all': true,
              },
            ],
          },
        ],
      });
      expect((result['hits'] as List).single, {
        'urls': ['https://one.example/1', 'https://one.example/user'],
        'labels': ['Source:', 'Author:'],
      });
    },
  );
  test('unknown pagination cannot silently become an image resend', () {
    final raw = Map<String, dynamic>.from(
      searchDeclaration()['imageSearch'] as Map,
    )..['paginationMode'] = 'automatic-resend';
    expect(
      () => SourceImageSearchDescription.fromJson(raw),
      throwsFormatException,
    );
  });
  test(
    'provider websites require an exact domain or an explicit wildcard grant',
    () {
      final raw = manifest(service: true)
        ..['domains'] = ['example.org']
        ..['requiredHostCapabilities'] = [
          'imageSearch.service',
          'imageUpload.scoped',
          'imageSearch.providerMetadata',
        ]
        ..['imageSearchProvider'] = {
          'category': 'general',
          'delivery': 'structured',
          'status': 'pending',
          'website': 'https://other.example.org/',
        };
      expect(() => PluginManifest.fromJson(raw), throwsFormatException);
    },
  );
  test(
    'a signed web-only service does not request image-upload permission',
    () {
      final raw = manifest(service: true)
        ..['permissions'] = <String>[]
        ..['requiredHostCapabilities'] = [
          'imageSearch.service',
          'imageSearch.web',
          'imageSearch.providerMetadata',
        ]
        ..['imageSearchProvider'] = {
          'category': 'general',
          'delivery': 'web',
          'status': 'pending',
          'website': 'https://search.example/',
          'reasonKey': 'pending',
        };
      final parsed = PluginManifest.fromJson(raw);
      expect(parsed.role, SourcePluginRole.imageSearch);
      expect(parsed.permissions, isNot(contains('upload')));
    },
  );
  test(
    'character matches preserve identification without an invented source URL',
    () {
      final result = SourceImageSearchPage.fromJson({
        'candidates': [
          {
            'id': 'character-1',
            'kind': 'character',
            'title': 'Rei',
            'character': {
              'name': 'Rei',
              'work': 'Example anime',
              'notConfident': true,
              'box': [0.1, 0.2, 0.8, 0.9],
            },
          },
        ],
      });
      expect(result.candidates.single.sourceUrl, isNull);
      expect(result.candidates.single.title, 'Rei');
      expect(result.candidates.single.mergeKey, isNull);
    },
  );
  for (final scenario in [
    'jsonBase64',
    'formBase64',
    'http-limit',
    'http-quota',
  ]) {
    final encoding = scenario.startsWith('http-') ? 'jsonBase64' : scenario;
    test(
      '$scenario upload preserves the image boundary and service status',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (_) async => null,
            write: (_, _) async {},
            delete: (_) async {},
          ),
        );
        final directory = await Directory.systemTemp.createTemp('search-json-');
        final input = await File(
          '${directory.path}/private-filename.png',
        ).writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10]);
        final peer = UploadPeer();
        if (scenario == 'http-limit') {
          peer.respond = (_) async => ResponseBody.fromString(
            '<html>Rate limited</html>',
            429,
            headers: {
              'content-type': ['text/html'],
              'retry-after': ['7'],
            },
          );
        }
        if (scenario == 'http-quota') {
          peer.respond = (_) async => ResponseBody.fromString(
            '{"error":"API access request limit reached."}',
            400,
            headers: {
              'content-type': ['application/json'],
            },
          );
        }
        final bridge = SourceHostBridge(
          store,
          http: Dio()..httpClientAdapter = peer,
          platformCall: (_, _, _, _) async => null,
        );
        final engine = PluginManifest.fromJson(manifest(service: true));
        const instance = SourceInstance(
          id: 'engine.one',
          pluginId: 'legacy',
          name: 'QA',
          role: SourcePluginRole.imageSearch,
        );
        final raw = Map<String, dynamic>.from(
          searchDeclaration()['imageSearch'] as Map,
        )..['uploadModes'] = ['multipart', encoding];
        final lease = SourceImageUploadLease(
          manifest: engine,
          instance: instance,
          description: SourceImageSearchDescription.fromJson(raw),
          file: input,
          mimeType: 'image/png',
          bytes: 8,
          width: 1,
          height: 1,
          attemptId: 'json-attempt',
          checkCurrent: () {},
        );
        try {
          final result = await lease.send(bridge, engine, instance, {
            'inputHandle': lease.inputHandle,
            'attemptId': 'json-attempt',
            'url': 'https://search.example/search',
            'encoding': encoding,
            'fileField': 'image',
            'fields': encoding == 'jsonBase64'
                ? {'page': 2, 'enabled': true}
                : {'page': '2'},
            'headers': {'Authorization': 'Bearer service-key'},
          }, CancelToken());
          if (scenario == 'http-limit') {
            expect(result['status'], 429);
            expect(result['data'], isNull);
            expect(result['headers'], containsPair('retry-after', '7'));
            return;
          }
          if (scenario == 'http-quota') {
            expect(result['status'], 400);
            expect(result['data'], {
              'error': 'API access request limit reached.',
            });
            return;
          }
          if (encoding == 'jsonBase64') {
            expect(jsonDecode(utf8.decode(peer.bodies.single)), {
              'page': 2,
              'enabled': true,
              'image': 'iVBORw0KGgo=',
            });
            expect(peer.requests.single.contentType, 'application/json');
          } else {
            final body = utf8.decode(peer.bodies.single);
            expect(body, contains('name="image"\r\n\r\niVBORw0KGgo='));
            expect(body, isNot(contains('filename=')));
            expect(body, contains('name="page"\r\n\r\n2'));
          }
          expect(
            peer.requests.single.headers['Authorization'],
            'Bearer service-key',
          );
          expect(
            utf8.decode(peer.bodies.single),
            isNot(contains('private-filename')),
          );
          expect(peer.requests.single.uri.query, isEmpty);
        } finally {
          await lease.close();
          bridge.http.close(force: true);
          await directory.delete(recursive: true);
        }
      },
    );
  }
}
