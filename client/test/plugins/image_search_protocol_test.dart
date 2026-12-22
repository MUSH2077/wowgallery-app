import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_image_search.dart';

Map<String, dynamic> service() => {
  'acceptedMimeTypes': ['image/jpeg', 'image/png'],
  'maxBytes': 1024 * 1024,
  'maxWidth': 2048,
  'maxHeight': 2048,
  'minIntervalMs': 1000,
  'uploadTargets': [
    {'origin': 'https://search.example', 'path': '/api/search'},
  ],
};

Map<String, dynamic> hit(String id, {int? page}) => {
  'id': id,
  'sourceUrl': 'https://art.example/posts/123',
  if (page != null) 'page': page,
  'title': 'Source title remains source content',
  'creator': 'Original author',
  'score': {'value': 87.2, 'label': 'Engine-specific similarity'},
};

void main() {
  test(
    'service declaration preserves exact upload targets and accepts static encodings',
    () {
      final raw = service();
      final spec = SourceImageSearchDescription.fromJson(raw);
      expect(spec.acceptedMimeTypes, ['image/jpeg', 'image/png']);
      expect(spec.maxBytes, 1024 * 1024);
      expect(spec.minIntervalMs, 1000);
      expect(
        spec.uploadTargets.single.accepts(
          Uri.parse('https://search.example/api/search?mode=color'),
        ),
        isTrue,
      );
      for (final url in [
        'https://search.example/other',
        'https://evil.example/api/search',
        'https://search.example.attacker.test/api/search',
        'http://search.example/api/search',
        'file://search.example/api/search',
        'javascript:alert(1)',
        'https://user@search.example/api/search',
        'https://search.example:8443/api/search',
        'https://search.example/api%2fsearch',
        'https://search.example/api/search#fragment',
      ]) {
        expect(
          spec.uploadTargets.single.accepts(Uri.parse(url)),
          isFalse,
          reason: url,
        );
      }
      (raw['acceptedMimeTypes'] as List).clear();
      expect(spec.acceptedMimeTypes, hasLength(2));
      expect(() => spec.uploadTargets.clear(), throwsUnsupportedError);
    },
  );

  test(
    'declarations reject unbounded, ambiguous or credential-bearing input targets',
    () {
      for (final edit in <void Function(Map<String, dynamic>)>[
        (v) => v['maxBytes'] = 0,
        (v) => v['maxBytes'] = SourceImageSearchLimits.maxUploadBytes + 1,
        (v) => v['maxWidth'] = double.infinity,
        (v) => v['acceptedMimeTypes'] = ['video/mp4'],
        (v) => v['acceptedMimeTypes'] = ['image/gif'],
        (v) => v['minIntervalMs'] = -1,
        (v) => v['uploadTargets'] = [],
        (v) => v['uploadTargets'] = [
          {'origin': 'https://*.example', 'path': '/api/search'},
        ],
        (v) => v['uploadTargets'] = [
          {
            'origin': 'https://user:secret@search.example',
            'path': '/api/search',
          },
        ],
        (v) => v['uploadTargets'] = [
          {
            'origin': 'https://search.example?token=secret',
            'path': '/api/search',
          },
        ],
        (v) => v['uploadTargets'] = [
          {'origin': 'https://search.example', 'path': '/a/../api/search'},
        ],
        (v) => v['uploadTargets'] = [
          {'origin': 'https://search.example', 'path': '/api/%2fsearch'},
        ],
      ]) {
        final raw = service();
        edit(raw);
        expect(
          () => SourceImageSearchDescription.fromJson(raw),
          throwsFormatException,
          reason: '$raw',
        );
      }
    },
  );

  test(
    'scores keep their raw meaning and unknown page references are not deduplicated',
    () {
      final unknown = SourceImageSearchHit.fromJson(hit('unknown'));
      final first = SourceImageSearchHit.fromJson(hit('first', page: 0));
      final second = SourceImageSearchHit.fromJson(hit('second', page: 1));
      expect(first.score!.value, 87.2);
      expect(first.score!.label, 'Engine-specific similarity');
      expect(first.page, 0);
      expect(unknown.mergeKey, isNull);
      expect(first.mergeKey, isNot(second.mergeKey));
      expect(
        SourceImageSearchHit.fromJson(hit('same-page', page: 0)).mergeKey,
        first.mergeKey,
      );
    },
  );

  test('malformed results never turn into empty successful pages', () {
    for (final raw in <Map<String, dynamic>>[
      {'candidates': 'login page'},
      {
        'candidates': [hit('same'), hit('same')],
      },
      {
        'candidates': [hit('negative', page: -1)],
      },
      {
        'candidates': [
          {...hit('unsafe'), 'sourceUrl': 'javascript:alert(1)'},
        ],
      },
      {
        'candidates': [
          {
            ...hit('credentials'),
            'sourceUrl': 'https://user:secret@art.example/post/1',
          },
        ],
      },
      {
        'candidates': [
          {
            ...hit('nan'),
            'score': {'value': double.nan, 'label': 'similarity'},
          },
        ],
      },
      {
        'candidates': [
          {
            ...hit('huge'),
            'title': 'x' * (SourceImageSearchLimits.maxTextLength + 1),
          },
        ],
      },
      {
        'candidates': [
          for (var i = 0; i <= SourceImageSearchLimits.maxCandidates; i++)
            hit('$i'),
        ],
      },
      {'candidates': [], 'retryAfterMs': -1},
      {
        'candidates': [],
        'cursor': {'data': 'x' * (SourceImageSearchLimits.maxCursorBytes + 1)},
      },
    ]) {
      expect(() => SourceImageSearchPage.fromJson(raw), throwsFormatException);
    }
  });

  test(
    'bounded pages are detached immutable data with explicit waiting metadata',
    () {
      final cursor = {
        'next': ['opaque'],
      };
      final raw = {
        'candidates': [hit('one', page: 2)],
        'cursor': cursor,
        'retryAfterMs': 5000,
      };
      final page = SourceImageSearchPage.fromJson(raw);
      expect(page.retryAfterMs, 5000);
      expect(page.candidates.single.page, 2);
      (cursor['next'] as List).clear();
      expect((page.cursor as Map)['next'], ['opaque']);
      expect(() => page.candidates.clear(), throwsUnsupportedError);
      expect(
        () => ((page.cursor as Map)['next'] as List).clear(),
        throwsUnsupportedError,
      );
      expect(
        SourceImageSearchPage.fromJson({'candidates': []}).candidates,
        isEmpty,
      );
    },
  );

  test(
    'cursor limits count encoded bytes and reject cyclic or non-JSON values',
    () {
      final cycle = <String, dynamic>{};
      cycle['self'] = cycle;
      for (final cursor in [
        cycle,
        {'value': Object()},
        {'value': '图' * 2000},
      ]) {
        expect(
          () => SourceImageSearchPage.fromJson({
            'candidates': [],
            'cursor': cursor,
          }),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'thumbnail references remain metadata and reject non-HTTPS file inputs',
    () {
      final valid = SourceImageSearchHit.fromJson({
        ...hit('thumb'),
        'thumbnail': {
          'url': 'https://thumb.example/1.jpg',
          'width': 160,
          'height': 90,
        },
      });
      expect(valid.thumbnail!.width, 160);
      for (final url in [
        'file:///private/image.png',
        'data:image/png;base64,private',
        'http://thumb.example/1.jpg',
      ]) {
        expect(
          () => SourceImageSearchHit.fromJson({
            ...hit('bad'),
            'thumbnail': {'url': url},
          }),
          throwsFormatException,
        );
      }
    },
  );
}
