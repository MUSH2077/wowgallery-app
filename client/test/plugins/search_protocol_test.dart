import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test('URL queries opt in by object, domain boundary and path', () {
    final search = SourceDescription.fromJson({
      'operations': ['search'],
      'search': {
        'urlQueries': [
          {
            'object': 'works',
            'hosts': ['example.org'],
            'includeSubdomains': true,
            'pathPrefix': '/post/',
          },
        ],
      },
    }).search;
    for (final url in [
      'https://example.org/post/2a_7b',
      'https://artist.example.org/post/2a_7b?view=all',
    ]) {
      expect(search.acceptsUrlQuery(url, 'works'), isTrue);
    }
    for (final url in [
      'https://example.org.attacker.test/post/2a_7b',
      'https://notexample.org/post/2a_7b',
      'https://example.org/posts/2a_7b',
      'https://example.org/post/',
      'https://user@example.org/post/2a_7b',
      'https://example.org:444/post/2a_7b',
      'file://example.org/post/2a_7b',
      'https://example.org/post/${'a' * 4096}',
    ]) {
      expect(search.acceptsUrlQuery(url, 'works'), isFalse, reason: url);
    }
    expect(
      search.acceptsUrlQuery('https://example.org/post/2a_7b', 'creators'),
      isFalse,
    );
    expect(
      SourceDescription.fromJson({
        'operations': ['search'],
      }).search.acceptsUrlQuery('https://example.org/post/2a_7b', 'works'),
      isFalse,
    );
    expect(
      () => SourceDescription.fromJson({
        'search': {
          'urlQueries': [
            {
              'object': 'works',
              'hosts': ['*'],
              'pathPrefix': '/post/',
            },
          ],
        },
      }),
      throwsFormatException,
    );
  });
  test('old search packages retain works without claiming author search', () {
    final spec = SourceDescription.fromJson({
      'operations': ['search'],
    });
    expect(spec.search.supports('works'), true);
    expect(spec.search.supports('creators'), false);
    expect(SourceDescription.fromJson({}).search.targets, isEmpty);
    expect(
      SourceDescription.fromJson({
        'operations': ['search'],
        'search': {'targets': []},
      }).search.targets,
      isEmpty,
    );
  });
  test(
    'optional description retains target parameters and direct identities',
    () {
      final spec = SourceDescription.fromJson({
        'operations': ['search'],
        'search': {
          'defaultEntry': 'home',
          'scope': '远端作品与作者',
          'suggestions': true,
          'targets': [
            {'id': 'works', 'label': '作品'},
            {
              'id': 'creators',
              'label': '作者',
              'parameters': {'resultType': 'creators'},
            },
          ],
          'inputs': [
            {'type': 'work', 'kind': 'numeric'},
            {
              'type': 'creator',
              'kind': 'url',
              'hosts': ['example.org'],
              'pathMarker': 'users',
            },
          ],
        },
      });
      expect(spec.search.target('creators')!.parameters, {
        'resultType': 'creators',
      });
      expect(
        spec.search.recognize('https://example.org/users/24').single.id,
        '24',
      );
      expect(spec.search.recognize('https://other.org/users/24'), isEmpty);
      expect(spec.search.suggestions, true);
      expect(
        () => SourceDescription.fromJson({
          'search': {
            'inputs': [
              {'type': 'work', 'kind': 'numeric', 'pattern': r'^((a+)+)$'},
            ],
          },
        }),
        throwsFormatException,
      );
    },
  );
  test('search pages preserve all public result types and opaque cursor', () {
    final page = SourcePage.fromJson('one', {
      'items': [
        {'id': 'work'},
      ],
      'creators': [
        {'id': 'creator'},
      ],
      'collections': [
        {'id': 'album'},
      ],
      'records': [
        {'id': 'record', 'body': 'text'},
      ],
      'cursor': {'next': 20},
      'warning': '当前目录',
    });
    expect(page.works.single.instanceId, 'one');
    expect(page.creators.single['id'], 'creator');
    expect(page.records.single['body'], 'text');
    expect(page.toJson()['cursor'], {'next': 20});
    expect(
      SourcePage.fromJson('one', page.toJson()).collections.single['id'],
      'album',
    );
  });
}
