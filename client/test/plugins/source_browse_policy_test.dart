import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';

void main() {
  test(
    'offline discovery preserves configured search scopes without granting live operations',
    () {
      final d = SourceDescription.fromJson({
        'search': {
          'targets': [
            {'id': 'works', 'entry': 'searchOnly'},
            {'id': 'creators', 'entry': 'people'},
          ],
        },
      });
      expect(d.search.supports('works'), isTrue);
      expect(d.searchEntry('creators', null), 'people');
      expect(d.canOpenPage('search'), isFalse);
      expect(d.tagDestination('x'), isNull);
    },
  );

  final d = SourceDescription.fromJson({
    'operations': [
      'browse',
      'search',
      'shelves',
      'canWatch',
      'watchAuthor',
      'follow',
      'album',
      'subscribeAuthor',
      'readAuthor',
    ],
    'entries': [
      {
        'id': 'renamed',
        'tagTarget': {
          'entry': 'locker',
          'parameter': 'topic',
          'inherit': ['audience', 'cursor'],
        },
        'collectionTarget': {'entry': 'locker', 'parameter': 'topic'},
      },
      {'id': 'locker', 'operation': 'shelves', 'resultKind': 'works'},
      {'id': 'retired', 'enabled': false},
      {
        'id': 'broken',
        'tagTarget': {'entry': 'retired', 'parameter': 'topic'},
      },
      {
        'id': 'blocked',
        'tagTarget': {'entry': 'locker', 'parameter': 'cursor'},
      },
    ],
    'browseSpecs': [
      {
        'operation': 'shelves',
        'entry': 'locker',
        'filters': [
          {'key': 'topic'},
          {'key': 'audience'},
          {'key': 'authorKey', 'role': 'creator'},
        ],
      },
    ],
    'search': {
      'targets': [
        {'id': 'works', 'label': 'Stories', 'entry': 'locker'},
        {'id': 'creators', 'entry': 'retired'},
      ],
    },
    'creatorIntegration': {
      'streams': [
        {'id': 'pictures', 'operation': 'album', 'label': 'Albums'},
        {'id': 'bad', 'operation': 'subscribeAuthor'},
        {
          'id': 'spoof',
          'operation': 'shelves',
          'parameters': {'id': 'another'},
        },
      ],
    },
    'interactions': [
      {
        'id': 'custom',
        'scope': 'creator',
        'intent': 'follow',
        'operation': 'subscribeAuthor',
        'read': 'readAuthor',
        'stateKey': 'subscribed',
      },
    ],
  });

  test(
    'renamed entry maps only declared filters and validates disabled destinations',
    () {
      expect(
        creatorFilterKey(d.capabilities.controls('shelves', 'locker')),
        'authorKey',
      );
      expect(
        d
            .tagDestination(
              'a b',
              entry: 'renamed',
              filters: {
                'audience': 'self',
                'cursor': 'x',
                'authorKey': 'other',
              },
            )
            ?.parameters,
        {'entry': 'locker', 'topic': 'a b', 'audience': 'self'},
      );
      expect(
        d.collectionDestination({'id': '9'}, entry: 'renamed')?.parameters,
        {'entry': 'locker', 'topic': '9'},
      );
      expect(d.tagDestination('x', entry: 'broken'), isNull);
      expect(d.tagDestination('x', entry: 'blocked'), isNull);
      expect(d.tagDestination('x')?.parameters, {
        'query': 'x',
        'entry': 'locker',
      });
      expect(d.search.supports('creators'), isFalse);
      expect(d.searchEntry('works', 'retired'), 'locker');
      expect(
        d.navigation.destinations.first.entries,
        isNot(contains('retired')),
      );
      expect(
        SourceDescription.fromJson({
          'search': {
            'targets': [
              {'id': 'works'},
            ],
          },
        }).tagDestination('x'),
        isNull,
      );
    },
  );
  test(
    'creator scope, visibility and collection links reject writes and reserved parameters',
    () {
      expect(d.canFollowCreator({'id': '1'}), isTrue);
      expect(d.creatorStreams.map((v) => v.operation), ['album']);
      expect(
        d
            .creatorPages({}, works: 'Works', bookmarks: 'Saved')
            .single['operation'],
        'album',
      );
      expect(d.isWorkPage('album', {}), isTrue);
      expect(d.isWorkPage('shelves', {'entry': 'locker'}), isTrue);
      expect(d.isWorkPage('subscribeAuthor', {'entry': 'locker'}), isFalse);
      expect(
        d.collectionDestination({'id': '9', 'operation': 'subscribeAuthor'}),
        isNull,
      );
      expect(
        d.collectionDestination({
          'id': '9',
          'operation': 'album',
          'parameters': {'cursor': 'x'},
        }),
        isNull,
      );
    },
  );
  test('only the q dialect strips top-level sort clauses', () {
    const q = 'sort:old "sort:kept value" cat sort:next';
    expect(queryAfterSortChange(q, 'q'), '"sort:kept value" cat');
    expect(queryAfterSortChange(q, null), q);
  });
}
