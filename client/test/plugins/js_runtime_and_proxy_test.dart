import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart' as cryptography;
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../support/isolated/features/playback/loopback_stream_proxy.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/features/source_host/settings_search_catalog.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';
import '../support/isolated/plugins/engine/d4rt_plugin_engine.dart';
import 'package:wowgallery/plugins/engine/js_plugin_engine.dart';
import 'package:wowgallery/plugins/engine/plugin_execution_engine.dart';
import '../support/isolated/plugins/host_bridge/js_host_bridge.dart';
import '../support/isolated/plugins/host_bridge/memory_lru_cache.dart';
import '../support/isolated/plugins/host_bridge/sm3_and_crypto.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

class _FakeJsTransport implements JsRuntimeTransport {
  _FakeJsTransport(this._handler);

  final Future<Object?> Function(
    String source,
    String method,
    Map<String, dynamic> request,
    PluginHostCall host,
  )
  _handler;

  @override
  bool get isAvailable => true;

  @override
  Future<Object?> invoke({
    required String source,
    required String method,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    required int memoryLimitBytes,
    required Duration deadline,
    PluginCancellation? cancellation,
  }) => _handler(source, method, request, host);

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Dual-track PluginRuntimeDispatcher', () {
    test('routes by manifest runtime and rejects unknown runtimes', () async {
      final dispatcher = PluginRuntimeDispatcher(
        d4rtEngine: D4rtPluginEngine(),
        jsEngine: JsPluginEngine(
          transport: _FakeJsTransport(
            (source, method, req, host) async => {
              'engine': 'js-0.1',
              'op': method,
            },
          ),
        ),
      );

      expect(dispatcher.engineFor(null).kind, PluginRuntimeKind.d4rt);
      expect(dispatcher.engineFor('d4rt').kind, PluginRuntimeKind.d4rt);
      expect(dispatcher.engineFor('js-0.1').kind, PluginRuntimeKind.js01);
      expect(
        () => dispatcher.engineFor('wasm-99'),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'unsupported_runtime',
          ),
        ),
      );

      final result = await dispatcher.execute(
        runtime: 'js-0.1',
        source: 'export default function createPlugin() {}',
        request: {'operation': 'search', 'query': 'dawn'},
        host: (op, args) async => null,
      );
      expect(result, {'engine': 'js-0.1', 'op': 'search'});
      await dispatcher.dispose();
    });
  });

  group('JsPluginEngine timeout, cancellation, and fault isolation', () {
    test('aborts runaway execution at deadline', () async {
      var cancelledCallbackInvoked = false;
      final engine = JsPluginEngine(
        deadline: const Duration(milliseconds: 50),
        transport: _FakeJsTransport(
          (_, _, _, _) => Completer<Object?>().future,
        ),
      );

      await expectLater(
        engine.execute(
          source: 'while(true){}',
          request: {'operation': 'search'},
          host: (_, _) async => null,
          onCancel: () => cancelledCallbackInvoked = true,
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'timeout',
          ),
        ),
      );
      expect(cancelledCallbackInvoked, isTrue);
    });

    test(
      'propagates PluginCancellation and isolates sandbox crashes',
      () async {
        final cancellation = PluginCancellation();
        final engine = JsPluginEngine(
          transport: _FakeJsTransport((_, method, _, _) async {
            if (method == 'boom') throw StateError('OOM 32 MiB exceeded');
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return 'late';
          }),
        );

        await expectLater(
          engine.execute(
            source: 'export default function createPlugin() {}',
            request: {'operation': 'boom'},
            host: (_, _) async => null,
          ),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'plugin_sandbox_error',
            ),
          ),
        );

        final pending = engine.execute(
          source: 'export default function createPlugin() {}',
          request: {'operation': 'slow'},
          host: (_, _) async => null,
          cancellation: cancellation,
        );
        cancellation.cancel(reason: PluginCancellationReason.selectionChanged);
        await expectLater(
          pending,
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'cancelled',
            ),
          ),
        );
      },
    );
  });

  group('MemoryLruByteCache, SM3/AES-CTR, and 7-group JsHostBridge', () {
    test('LRU cache enforces byte ceiling and TTL strictly in memory', () {
      var now = 1000;
      final cache = MemoryLruByteCache(maxBytes: 10, nowMs: () => now);
      cache.setBytes('a', Uint8List.fromList([1, 2, 3, 4]));
      cache.setBytes('b', Uint8List.fromList([5, 6, 7, 8]), ttlMs: 500);
      expect(cache.totalBytes, 8);

      // Touch 'a' so 'b' becomes LRU, then insert 5 bytes -> evicts 'b'.
      expect(cache.getBytes('a'), [1, 2, 3, 4]);
      cache.setBytes('c', Uint8List.fromList([9, 10, 11, 12, 13]));
      expect(cache.has('b'), isFalse);
      expect(cache.has('a'), isTrue);
      expect(cache.totalBytes, 9);

      cache.setBytes('exp', Uint8List.fromList([42]), ttlMs: 100);
      now = 1150;
      expect(cache.has('exp'), isFalse);
    });

    test(
      'SM3 matches GB/T 32905-2016 test vector and batch AES-CTR decrypts unaligned slices',
      () async {
        expect(
          sm3Hex(Uint8List.fromList(utf8.encode('abc'))),
          '66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0',
        );

        final keyBytes = hexToBytes('00112233445566778899aabbccddeeff');
        final ivHex = '0102030405060708090a0b0c0d0e0f10';
        final nonce = hexToBytes(ivHex);
        final plainFull = utf8.encode('0123456hello-world-encrypted-payload!');
        final cipher = cryptography.AesCtr.with128bits(
          macAlgorithm: cryptography.MacAlgorithm.empty,
        );
        final secretBox = await cipher.encrypt(
          plainFull,
          secretKey: cryptography.SecretKey(keyBytes),
          nonce: nonce,
        );
        // Store only cipherText starting at skipBytes=7 (unaligned offset).
        final cache = MemoryLruByteCache();
        cache.setBytes(
          'raw:seg',
          Uint8List.fromList(secretBox.cipherText.sublist(7)),
        );

        final cryptoSuite = const HostCryptoSuite();
        final out = await cryptoSuite.aesCtrDecryptBatch(
          cache: cache,
          keyBytes: keyBytes,
          sourceCacheKey: 'raw:seg',
          outputCacheKey: 'plain:seg',
          segments: [
            AesCtrSegment(
              offset: 0,
              length: secretBox.cipherText.length - 7,
              ivHex: ivHex,
              skipBytes: 7,
            ),
          ],
        );
        expect(
          utf8.decode(cache.getBytes(out.cacheKey)!),
          'hello-world-encrypted-payload!',
        );
      },
    );

    test(
      'JsHostBridge enforces origin allowlist and supports responseCacheKey',
      () async {
        final bridge = JsHostBridge(
          allowedOrigins: {
            'https://api.example.com',
            'https://*.cdn.example.com',
          },
          httpTransport: (req) async => JsHostHttpReply(
            status: 200,
            headers: {'content-type': 'text/html'},
            bodyBytes: Uint8List.fromList(
              utf8.encode('<div><a href="/w/1">Title 1</a></div>'),
            ),
          ),
        );

        // Disallowed origin must be blocked.
        await expectLater(
          bridge.call('http.request', {'url': 'https://evil.example.net/api'}),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'permission',
            ),
          ),
        );

        // Wildcard subdomain + direct write into host.cache.
        final cachedRes =
            await bridge.call('http.request', {
                  'url': 'https://img.cdn.example.com/page.html',
                  'responseCacheKey': 'page:raw',
                })
                as Map<String, dynamic>;
        expect(cachedRes['body'], '');
        expect(cachedRes['bodyCacheKey'], 'page:raw');
        expect(await bridge.call('cache.has', {'key': 'page:raw'}), isTrue);

        final htmlText =
            await bridge.call('cache.get', {'key': 'page:raw'}) as String;
        final nodes =
            await bridge.call('html.select', {
                  'html': htmlText,
                  'selector': 'a',
                })
                as List;
        expect(nodes.length, 1);
        expect((nodes.first as Map)['text'], 'Title 1');
      },
    );
  });

  group('LoopbackStreamProxy Range seek and releaseAfterSend', () {
    test(
      'rejects invalid tokens and serves 50 range seeks with zero cache leak',
      () async {
        final proxy = LoopbackStreamProxy();
        final cache = MemoryLruByteCache();
        final sourceMedia = Uint8List.fromList(
          List<int>.generate(1024, (i) => i % 251),
        );

        final session = await proxy.openSession(
          cache: cache,
          handler: (req) async {
            if (req.method == 'HEAD') {
              return LoopbackProxyResponse(
                status: HttpStatus.ok,
                contentType: 'video/mp4',
                headers: {
                  'accept-ranges': 'bytes',
                  'content-length': '${sourceMedia.length}',
                },
              );
            }
            var start = 0;
            var end = sourceMedia.length - 1;
            if (req.range != null && req.range!.startsWith('bytes=')) {
              final parts = req.range!.substring(6).split('-');
              start = int.parse(parts[0]);
              end = parts[1].isEmpty
                  ? sourceMedia.length - 1
                  : int.parse(parts[1]);
            }
            final slice = Uint8List.sublistView(sourceMedia, start, end + 1);
            final key = 'seg:$start-$end';
            cache.setBytes(key, slice);
            return LoopbackProxyResponse(
              status: HttpStatus.partialContent,
              contentType: 'video/mp4',
              headers: {
                'content-range': 'bytes $start-$end/${sourceMedia.length}',
                'accept-ranges': 'bytes',
              },
              bodyCacheKey: key,
              releaseAfterSend: true,
            );
          },
        );

        final client = HttpClient();
        try {
          // Invalid token -> 403 Forbidden.
          final badReq = await client.getUrl(
            Uri.parse(
              'http://127.0.0.1:${proxy.port}/s/invalid-token/video.mp4',
            ),
          );
          final badRes = await badReq.close();
          expect(badRes.statusCode, HttpStatus.forbidden);
          await badRes.drain<void>();

          // Valid HEAD request.
          final streamUri = proxy.buildStreamUri(session.token, '/video.mp4');
          final headReq = await client.headUrl(streamUri);
          final headRes = await headReq.close();
          expect(headRes.statusCode, HttpStatus.ok);
          expect(headRes.headers.value('accept-ranges'), 'bytes');
          await headRes.drain<void>();

          // 50 consecutive byte-range seeks with releaseAfterSend -> 0 bytes leaked.
          for (var i = 0; i < 50; i++) {
            final start = (i * 17) % 900;
            final end = start + 63;
            final req = await client.getUrl(streamUri);
            req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
            final res = await req.close();
            expect(res.statusCode, HttpStatus.partialContent);
            final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
            expect(bytes, sourceMedia.sublist(start, end + 1));
          }

          // Wait a tick for post-flush cache release.
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(cache.totalBytes, 0);
        } finally {
          client.close(force: true);
          proxy.closeSession(session.token);
          await proxy.dispose();
        }
      },
    );
  });

  group(
    'Production js-0.1 packaging, PluginRuntime dispatch & unified SourceSettings groups',
    () {
      List<int> zipFiles(Map<String, String> entries) {
        final archive = Archive();
        for (final entry in entries.entries) {
          final bytes = utf8.encode(entry.value);
          archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
        }
        return ZipEncoder().encode(archive);
      }

      test(
        'SourcePackage.decode supports js-0.1 (.wgp with index.js) and preserves d4rt',
        () {
          final jsZip = zipFiles({
            'manifest.json': jsonEncode({
              'id': 'demo.js.source',
              'name': 'Demo JS Source',
              'version': '1.0.0',
              'runtime': 'js-0.1',
              'permissions': {
                'network': {
                  'origins': ['https://api.example.com'],
                },
                'capabilities': ['network'],
              },
            }),
            'index.js':
                'export default function() { return { search() { return {}; } }; }',
          });
          final jsPkg = SourcePackage.decode(jsZip);
          expect(jsPkg.isJsRuntime, isTrue);
          expect(jsPkg.runtime, 'js-0.1');
          expect(jsPkg.manifest.id, 'demo.js.source');
          expect(jsPkg.manifest.domains, ['api.example.com']);
          expect(jsPkg.manifest.permissions, {'http'});
          expect(jsPkg.manifest.sdkMajor, 1);
          expect(jsPkg.source, contains('export default function'));

          // Missing index.js for js-0.1 must fail loudly.
          final badJsZip = zipFiles({
            'manifest.json': jsonEncode({
              'id': 'demo.js.bad',
              'name': 'Bad JS',
              'version': '1.0.0',
              'runtime': 'js-0.1',
            }),
            'main.dart': 'void main() {}',
          });
          expect(() => SourcePackage.decode(badJsZip), throwsFormatException);

          // Standard d4rt package keeps runtime == 'd4rt'.
          final d4rtZip = zipFiles({
            'manifest.json': jsonEncode({
              'id': 'demo.d4rt.source',
              'name': 'Demo D4rt',
              'version': '1.0.0',
              'sdkMajor': 1,
              'publisher': 'wowgallery.test',
              'category': 'online',
              'domains': <String>[],
              'permissions': <String>[],
            }),
            'main.dart': 'dynamic run(dynamic req, dynamic host) => {};',
          });
          final d4rtPkg = SourcePackage.decode(d4rtZip);
          expect(d4rtPkg.isJsRuntime, isFalse);
          expect(d4rtPkg.runtime, 'd4rt');
          expect(d4rtPkg.manifest.id, 'demo.d4rt.source');
        },
      );

      test(
        'PluginRuntime.execute dispatches runtime=js-0.1 to JsPluginEngine',
        () async {
          final runtime = PluginRuntime(
            jsEngine: JsPluginEngine(
              transport: _FakeJsTransport((source, method, req, host) async {
                return {
                  'dispatched': 'js-0.1',
                  'method': method,
                  'surfaceId': req['surfaceId'],
                };
              }),
            ),
          );
          final out = await runtime.execute(
            source: 'export default function() { return {}; }',
            request: {'operation': 'renderSurface', 'surfaceId': 'home'},
            host: (_, _) async => null,
            runtime: 'js-0.1',
          );
          expect(out, {
            'dispatched': 'js-0.1',
            'method': 'renderSurface',
            'surfaceId': 'home',
          });
        },
      );

      test(
        'SourceSettingsTemplate.groups separates account, search, and connection',
        () {
          final desc = SourceDescription.fromJson({
            'auth': {'kind': 'token', 'fields': <dynamic>[]},
            'settings': [
              {
                'key': 'default_query',
                'label': 'Default Query',
                'group': 'search',
              },
              {'key': 'base_url', 'label': 'Base URL', 'group': 'connection'},
              {'key': 'rating', 'label': 'Rating', 'group': 'content'},
            ],
          });
          final groups = SourceSettingsTemplate.groups(desc);
          final entryIdsByGroup = groups
              .map((g) => g.entries.map((e) => e.id).toList())
              .toList();
          expect(
            entryIdsByGroup.any(
              (ids) => ids.contains('account') && !ids.contains('connection'),
            ),
            isTrue,
          );
          expect(
            entryIdsByGroup.any(
              (ids) =>
                  ids.contains('search') &&
                  !ids.contains('account') &&
                  !ids.contains('connection'),
            ),
            isTrue,
          );
          expect(
            entryIdsByGroup.any(
              (ids) =>
                  ids.contains('connection') &&
                  !ids.contains('account') &&
                  !ids.contains('search'),
            ),
            isTrue,
          );
          // Browsing group splits Feed/Cards, Image, Manga, and Sharing cleanly.
          final browsingIds = entryIdsByGroup.firstWhere(
            (ids) => ids.contains('display'),
          );
          expect(
            browsingIds,
            containsAllInOrder(['display', 'image', 'manga', 'sharing']),
          );
        },
      );

      test(
        'HostSettings promotes Plugins & Repositories and splits gallery setting pages',
        () {
          expect(
            HostSettings.labelKeys[HostSettingsSection.sources],
            'hPluginsAndRepositories103',
          );
          expect(gallerySettingPage('layout'), 'display');
          expect(gallerySettingPage('detailQuality'), 'image');
          expect(gallerySettingPage('longPressSaveDirect'), 'image');
          expect(gallerySettingPage('videoPreviewMode'), 'video');
          expect(gallerySettingPage('readerMode'), 'manga');
          expect(gallerySettingPage('readerClear'), 'manga');
          expect(gallerySettingPage('shareTemplate'), 'sharing');
        },
      );
    },
  );

  group('DECL-04 js-0.1 async host-RPC helpers and package decoding', () {
    test(
      'buildJsPluginInvocationScript wraps both export default and sourcePlugin',
      () {
        final esm = buildJsPluginInvocationScript(
          'export default function createPlugin(host) { return { search: async (r) => r }; }',
          'search',
          {'query': 'sky'},
        );
        expect(esm, contains('return function createPlugin(host)'));
        expect(esm, contains('"search"'));
        expect(esm, contains('"query":"sky"'));

        final envelope = buildJsPluginInvocationScript(
          'async function sourcePlugin(request) { return request; }',
          'browse',
          {'operation': 'browse'},
        );
        expect(envelope, contains('sourcePlugin'));
        expect(envelope, contains('__wgFinish'));
      },
    );

    test(
      'executeJsHostBatch runs calls concurrently and guards 4xx HTTP errors',
      () async {
        final replies = await executeJsHostBatch(
          [
            {
              'id': 1,
              'operation': 'crypto',
              'arguments': {
                'kind': 'md5Batch',
                'texts': ['a', 'b'],
              },
            },
            {
              'id': 2,
              'operation': 'http',
              'arguments': {'url': 'https://example.invalid/401'},
            },
            {
              'id': 3,
              'operation': 'http',
              'arguments': {
                'url': 'https://example.invalid/404',
                'allowHttpErrors': true,
              },
            },
          ],
          (op, args) async {
            if (op == 'crypto') {
              return {
                'values': [
                  '0cc175b9c0f1b6a831c399e269772661',
                  '92eb5ffee6ae2fec3ad71c777531578f',
                ],
              };
            }
            if (args['url'] == 'https://example.invalid/401') {
              return {'status': 401};
            }
            return {'status': 404, 'data': 'missing'};
          },
        );
        expect(replies[0]['ok'], isTrue);
        expect((replies[0]['value'] as Map)['values'], hasLength(2));
        expect(replies[1]['ok'], isFalse);
        expect(replies[1]['code'], 'auth');
        expect(replies[2]['ok'], isTrue);
        expect((replies[2]['value'] as Map)['status'], 404);
      },
    );

    test(
      'kJsHostBootstrapSource exposes hostCall and ergonomic host.* helpers',
      () {
        expect(kJsHostBootstrapSource, contains('hostCall'));
        expect(kJsHostBootstrapSource, contains('md5Batch'));
        expect(kJsHostBootstrapSource, contains('hmacSha256'));
        expect(kJsHostBootstrapSource, contains('randomHex'));
        expect(kJsHostBootstrapSource, contains('sessionCache'));
        expect(kJsHostBootstrapSource, contains('__wgDrainPending'));
        expect(kJsHostBootstrapSource, contains('__wgResolveBatch'));
        expect(kJsHostBootstrapSource, contains('__wgPollDone'));
      },
    );
  });
}
