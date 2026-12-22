import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test('local history remains available without remote account entries', () {
    final description = SourceDescription.fromJson({
      'entries': [],
      'navigation': {
        'destinations': [
          {
            'id': 'history',
            'label': 'History',
            'kind': 'history',
            'section': 'personal',
          },
        ],
        'startDestination': 'history',
      },
    });
    expect(description.navigation.destinations.single.kind, 'history');
    expect(description.navigation.destinations.single.entries, isEmpty);
    expect(description.navigation.startDestination, isNull);
  });
  test(
    'personal remains a stable section when account entries are unavailable',
    () {
      final nav = SourceDescription.fromJson({
        'entries': [
          {'id': 'home'},
        ],
        'navigation': {
          'destinations': [
            {
              'id': 'home',
              'label': 'Discover',
              'section': 'browse',
              'entries': ['home'],
            },
            {
              'id': 'saved',
              'label': 'Saved',
              'section': 'personal',
              'entries': ['favorites'],
            },
          ],
        },
      }).navigation;
      expect(nav.destinations.map((d) => d.section), ['browse', 'personal']);
      expect(nav.destinations.last.entries, isEmpty);
      expect(
        () => SourceDestination.fromJson({
          'id': 'bad',
          'label': 'Bad',
          'section': 'local',
        }),
        throwsFormatException,
      );
    },
  );
  test(
    'declared starting destination is filtered by available capabilities',
    () {
      SourceDescription description(List<Map<String, dynamic>> entries) =>
          SourceDescription.fromJson({
            'entries': entries,
            'navigation': {
              'startDestination': 'following',
              'destinations': [
                {
                  'id': 'following',
                  'label': '关注',
                  'entries': ['following'],
                },
                {
                  'id': 'media',
                  'label': '媒体',
                  'entries': ['home'],
                },
              ],
            },
          });
      expect(
        description([
          {'id': 'following'},
          {'id': 'home'},
        ]).navigation.startDestination,
        'following',
      );
      expect(
        description([
          {'id': 'home'},
        ]).navigation.startDestination,
        isNull,
      );
    },
  );
  test('account capabilities remove unavailable plugin destinations', () {
    final description = SourceDescription.fromJson({
      'entries': [
        {'id': 'home', 'label': '作品'},
      ],
      'navigation': {
        'destinations': [
          {
            'id': 'library',
            'label': '图库',
            'entries': ['home', 'favorites'],
          },
          {
            'id': 'activity',
            'label': '活动',
            'entries': ['activity'],
          },
          {'id': 'settings', 'label': '设置', 'kind': 'settings'},
        ],
      },
    });
    expect(description.navigation.destinations.map((tab) => tab.id), [
      'library',
      'settings',
    ]);
    expect(description.navigation.destinations.first.entries, ['home']);
  });
  test(
    'older plugins retain every browse entry in a common source section',
    () {
      final description = SourceDescription.fromJson({
        'entries': [
          {'id': 'albums', 'label': '相册'},
          {'id': 'folders', 'label': '目录'},
        ],
      });
      expect(description.navigation.destinations.first.entries, [
        'albums',
        'folders',
      ]);
      expect(description.navigation.destinations.last.kind, 'settings');
    },
  );
  test('duplicate or external navigation kinds are rejected', () {
    for (final destinations in [
      [
        {'id': 'settings', 'label': '设置', 'kind': 'settings'},
        {'id': 'settings', 'label': '其他', 'kind': 'settings'},
      ],
      [
        {'id': 'link', 'label': '链接', 'kind': 'https://example.com'},
      ],
    ]) {
      expect(
        () => SourceDescription.fromJson({
          'navigation': {'destinations': destinations},
        }),
        throwsFormatException,
      );
    }
  });
}
