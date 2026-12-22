import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  SourceWork work({
    int score = 5,
    String rating = 'g',
    List<String> tags = const ['blue_hair'],
  }) => SourceWork.fromJson('a', {
    'id': '42',
    'rating': rating,
    'tags': [
      for (final tag in tags) {'name': tag},
    ],
    'stats': {'score': score},
    'extensions': {
      'uploaderId': 7,
      'status': ['pending'],
    },
  });
  test('bounded filters preserve AND, OR, negation and missing fields', () {
    final filter = SourceVisibility.fromJson({
      'predicates': [
        {
          'op': 'all',
          'items': [
            {
              'op': 'any',
              'items': [
                {'op': 'tag', 'value': 'blue_hair'},
                {'op': 'tag', 'value': 'red_hair'},
              ],
            },
            {
              'op': 'not',
              'items': [
                {'op': 'tag', 'value': 'solo'},
              ],
            },
            {'op': 'lt', 'field': 'score', 'value': 10},
            {'op': 'eq', 'field': 'uploaderId', 'value': '7'},
          ],
        },
      ],
    });
    expect(filter.hides(work()), true);
    expect(filter.hides(work(score: 20)), false);
    expect(filter.hides(work(tags: ['blue_hair', 'solo'])), false);
    expect(
      filter.hides(SourceWork.fromJson('a', {'id': '42', 'tags': []})),
      false,
    );
  });
  test('unknown executable or credential fields are rejected', () {
    expect(
      () => SourceVisibility.fromJson({
        'predicates': [
          {'op': 'eq', 'field': 'apiKey', 'value': 'secret'},
        ],
      }),
      throwsFormatException,
    );
  });
  test('missing metadata under negation does not widen filtering', () {
    final filter = SourceVisibility.fromJson({
      'predicates': [
        {
          'op': 'not',
          'items': [
            {'op': 'eq', 'field': 'uploaderId', 'value': '8'},
          ],
        },
      ],
    });
    expect(filter.hides(SourceWork.fromJson('a', {'id': '42'})), false);
  });
  test('choice interaction accepts only declared numeric states', () {
    final choice = SourceInteraction.fromJson({
      'id': 'vote',
      'operation': 'vote',
      'read': 'state',
      'stateKey': 'vote',
      'choices': [
        {'value': 1},
        {'value': 0},
        {'value': -1},
      ],
    });
    expect(choice.accepts(-1), true);
    expect(choice.accepts(null), false);
    expect(choice.accepts(true), false);
  });
}
