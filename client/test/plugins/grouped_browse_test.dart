import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test(
    'hidden dependencies cannot activate stale fields and normalization is idempotent',
    () {
      const controls = BrowseControls(
        filters: [
          {'key': 'kind', 'default': 'image'},
          {
            'type': 'group',
            'when': {'kind': 'image'},
            'children': [
              {'key': 'mode', 'default': 'x'},
            ],
          },
          {
            'key': 'extra',
            'when': {'mode': 'y'},
          },
        ],
      );
      final normalized = controls.normalize({
        'kind': 'video',
        'mode': 'y',
        'extra': 'chosen',
      });
      expect(normalized, {'kind': 'video'});
      expect(controls.normalize(normalized), normalized);
    },
  );
  test('loaded multi-select uses OR and tri-state exclusion stays local', () {
    const controls = BrowseControls(
      filters: [
        {
          'key': 'star',
          'scope': 'loaded',
          'dataKey': 'starred',
          'type': 'tristate',
          'default': 'all',
          'options': [
            {'value': 'all', 'state': 'ignore'},
            {'value': 'yes', 'state': 'include'},
            {'value': 'no', 'state': 'exclude'},
          ],
        },
        {
          'type': 'group',
          'children': [
            {
              'key': 'categories',
              'scope': 'loaded',
              'dataKey': 'categories',
              'type': 'multiselect',
              'options': [
                {'value': 'a'},
                {'value': 'b'},
                {'value': 'c'},
              ],
            },
          ],
        },
      ],
    );
    final items = [
      {
        'id': 'a',
        'starred': false,
        'categories': ['a'],
      },
      {
        'id': 'b',
        'starred': false,
        'categories': ['b'],
      },
      {
        'id': 'c',
        'starred': true,
        'categories': ['c'],
      },
    ];
    expect(
      controls
          .applyLoaded(items, {
            'star': 'no',
            'categories': ['a', 'b'],
          })
          .map((v) => v['id']),
      ['a', 'b'],
    );
    expect(
      controls.remoteValues({
        'star': 'no',
        'categories': ['a', 'b'],
      }),
      isEmpty,
    );
  });
  test(
    'nested groups never become parameters and hidden or invalid choices reset to valid defaults',
    () {
      const controls = BrowseControls(
        filters: [
          {
            'key': 'kind',
            'type': 'select',
            'default': 'image',
            'options': [
              {'value': 'image'},
              {'value': 'video'},
            ],
          },
          {
            'type': 'group',
            'label': 'Images',
            'when': {'kind': 'image'},
            'children': [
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
                    'key': 'categories',
                    'type': 'multiselect',
                    'default': [],
                    'options': [
                      {'value': 'a'},
                      {'value': 'b'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      );
      BrowseControls.validate(controls.filters, controls.sorts);
      expect(
        controls.remoteValues({
          'kind': 'image',
          'star': 'no',
          'categories': ['b', 'invalid', 'b'],
        }),
        {
          'kind': 'image',
          'star': 'no',
          'categories': ['b'],
        },
      );
      expect(
        controls.normalize({
          'kind': 'video',
          'star': 'yes',
          'categories': ['a'],
        }),
        {'kind': 'video'},
      );
      expect(controls.normalize({'star': 'invalid'})['star'], 'all');
      expect(
        () => BrowseControls.validate([
          {'key': 'same'},
          {
            'type': 'group',
            'children': [
              {'key': 'same'},
            ],
          },
        ], []),
        throwsFormatException,
      );
      expect(controls.forValues({'kind': 'video'}).filters.length, 1);
    },
  );
}
