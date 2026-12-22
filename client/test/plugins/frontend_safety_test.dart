import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/html_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/features/source_host/gallery_rich_text.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';

class TextAdapter implements HttpClientAdapter {
  String body = 'hello', mime = 'text/html';
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody(
    Stream.fromIterable([Uint8List.fromList(utf8.encode(body))]),
    200,
    headers: {
      'content-type': [mime],
    },
  );
  @override
  void close({bool force = false}) {}
}

void main() {
  late SourceStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'sample', name: 'One'),
    );
  });
  test(
    'invalid and active-content links never throw or launch unsafe schemes',
    () {
      expect(galleryLink('https://[invalid', 'https://example.test'), isNull);
      expect(
        galleryLink('javascript:alert(1)', 'https://example.test'),
        isNull,
      );
      expect(galleryLink('https://user:password@example.test'), isNull);
      expect(
        galleryLink('/works/1', 'https://example.test').toString(),
        'https://example.test/works/1',
      );
    },
  );
  test(
    'tag expression cost is bounded including persisted unsafe rules',
    () async {
      final gallery = GalleryState(store);
      final attack =
          '${List.filled(30, 'a?').join()}${List.filled(30, 'a').join()}';
      expect(
        () => GalleryState.validateTagPattern(attack),
        throwsFormatException,
      );
      expect(
        () => GalleryState.validateTagPattern('(a+)+'),
        throwsFormatException,
      );
      expect(
        () => GalleryState.validateTagPattern(r'\*sky.*'),
        returnsNormally,
      );
      await gallery.updateLocal(
        'one',
        (s) => {
          ...s,
          'blocked': [
            {'kind': 'tagPattern', 'value': attack},
          ],
        },
      );
      final work = SourceWork.fromJson('one', {
        'id': 'w',
        'tags': [
          {'name': List.filled(29, 'a').join()},
        ],
      });
      expect(gallery.hidden(work), false);
      await gallery.block('one', 'tagPattern', '^sky.*');
      expect(
        gallery.hidden(
          SourceWork.fromJson('one', {
            'id': 'w',
            'tags': [
              {'name': 'sky blue'},
            ],
          }),
        ),
        true,
      );
    },
  );
  test(
    'local author rules apply to comments; history carries no URLs or headers',
    () async {
      final gallery = GalleryState(store);
      await gallery.block('one', 'creator', '5');
      expect(gallery.commentHidden('one', 'comment', authorId: '5'), true);
      expect(gallery.commentHidden('one', 'comment', authorId: '6'), false);
      await gallery.record(
        SourceWork.fromJson('one', {
          'id': 'w',
          'assets': [
            {
              'id': 'a',
              'width': 100,
              'height': 200,
              'originalUrl': 'https://secret',
              'thumbnailResource': {
                'headers': {'Authorization': 'secret'},
              },
            },
          ],
        }),
      );
      final history = jsonMaps(gallery.local('one')['history']).single;
      expect(history['assets'], [
        {'id': 'a', 'width': 100, 'height': 200},
      ]);
      expect(history.toString(), isNot(contains('secret')));
      await gallery.toggleSavedTag('one', 'sky');
      await gallery.toggleSavedTag('one', 'sky');
      expect(gallery.local('one')['savedTags'], isEmpty);
    },
  );
  test(
    'sequence preserves order, deduplicates pages, excludes other instances',
    () async {
      var calls = 0;
      final sequence = GalleryWorkSequence(
        'one',
        [const WorkRef('one', 'a'), const WorkRef('one', 'b')],
        loadMore: () async {
          calls++;
          return calls == 1
              ? [
                  const WorkRef('one', 'b'),
                  const WorkRef('one', 'c'),
                  const WorkRef('other', 'bad'),
                ]
              : [];
        },
      );
      expect((await sequence.move(const WorkRef('one', 'a'), 1))!.id, 'b');
      expect(calls, 0);
      expect((await sequence.move(const WorkRef('one', 'b'), 1))!.id, 'c');
      expect(sequence.refs.map((v) => v.id), ['a', 'b', 'c']);
      expect(await sequence.move(const WorkRef('one', 'c'), 1), isNull);
      expect(await sequence.move(const WorkRef('one', 'c'), 1), isNull);
      expect(calls, 2);
      expect((await sequence.move(const WorkRef('one', 'c'), -1))!.id, 'b');
    },
  );
  test(
    'sequence rechecks local visibility for already loaded references',
    () async {
      final blocked = <String>{};
      final sequence = GalleryWorkSequence('one', [
        const WorkRef('one', 'a'),
        const WorkRef('one', 'b'),
        const WorkRef('one', 'c'),
      ], isAllowed: (ref) => !blocked.contains(ref.id));
      blocked.add('b');
      expect((await sequence.move(const WorkRef('one', 'a'), 1))!.id, 'c');
      expect((await sequence.move(const WorkRef('one', 'c'), -1))!.id, 'a');
    },
  );
  test('HTML extraction caps input and result rows', () {
    expect(
      () => extractHtml({'html': 'a' * (1024 * 1024 + 1)}),
      throwsFormatException,
    );
    final data = extractHtml({
      'html': List.filled(100, '<p>x</p>').join(),
      'groups': [
        {
          'key': 'p',
          'selector': 'p',
          'fields': [
            {'key': 'text'},
          ],
        },
      ],
    });
    expect(data['p'], hasLength(64));
  });
  test('text bridge enforces domain, MIME and streamed byte limits', () async {
    final adapter = TextAdapter();
    final bridge = SourceHostBridge(
      store,
      http: Dio()..httpClientAdapter = adapter,
      platformCall: (_, __, ___, ____) async => null,
    );
    final manifest = PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['http'],
      'domains': ['example.test'],
    });
    Future<Map<String, dynamic>> request() =>
        bridge.request(manifest, store.find('one'), {
          'url': 'https://example.test/page',
          'responseType': 'text',
          'maxBytes': 10,
        }, CancelToken());
    expect((await request())['data'], 'hello');
    // DWR receipts are read as bounded text, never evaluated by the bridge.
    for (final mime in [
      'text/javascript;charset=UTF-8',
      'application/javascript',
    ]) {
      adapter.mime = mime;
      adapter.body = 'throw 1;';
      expect((await request())['data'], 'throw 1;');
      adapter.body = 'x' * 11;
      await expectLater(request(), throwsA(isA<PluginExecutionException>()));
    }
    adapter.mime = 'text/html';
    adapter.body = 'x' * 11;
    await expectLater(request(), throwsA(isA<PluginExecutionException>()));
    adapter.body = 'hello';
    adapter.mime = 'image/png';
    await expectLater(request(), throwsA(isA<PluginExecutionException>()));
    expect(
      () => bridge.checkUri(
        manifest,
        store.find('one'),
        Uri.parse('https://evil.test'),
      ),
      throwsA(isA<PluginExecutionException>()),
    );
  });
}
