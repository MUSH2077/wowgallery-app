import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test(
    'an in-work sequence advances by stable asset ID and stops at its end',
    () {
      final work = SourceWork.fromJson('source.one', {
        'id': 'video:opaque',
        'assets': [
          {'id': '9007199254740993123', 'mediaKind': 'video'},
          {'id': '9007199254740993124', 'mediaKind': 'video'},
        ],
        'playbackSequence': {
          'assetIds': ['9007199254740993123', '9007199254740993124'],
          'autoAdvance': true,
          'stableFormatIds': true,
        },
      });
      final sequence = work.playbackSequence!;
      expect(sequence.autoAdvance, isTrue);
      expect(sequence.stableFormatIds, isTrue);
      (work.data['playbackSequence'] as Map)['stableFormatIds'] = false;
      expect(sequence.stableFormatIds, isTrue);
      final next = sequence.nextAsset('9007199254740993123');
      expect(next?.toJson(), {
        'instanceId': 'source.one',
        'workId': 'video:opaque',
        'id': '9007199254740993124',
        'quality': 'original',
      });
      expect(sequence.nextAsset('9007199254740993124'), isNull);
      expect(sequence.nextAsset('not-in-this-work'), isNull);
    },
  );

  test('a sequence admits only unambiguous video assets from its own work', () {
    final videos = <Map<String, dynamic>>[
      {'id': 'p1', 'mediaKind': 'video'},
      {'id': 'p2', 'mediaKind': 'video'},
      {'id': 'cover', 'mediaKind': 'image'},
      {'id': 'loop', 'mediaKind': 'video', 'loop': true},
    ];
    final cases = <Map<String, dynamic>>[
      {
        'playbackSequence': {
          'assetIds': ['p1', 'source.other:p2'],
          'autoAdvance': true,
        },
      },
      {
        'playbackSequence': {
          'assetIds': ['p1', 'cover'],
          'autoAdvance': true,
        },
      },
      {
        'playbackSequence': {
          'assetIds': ['p1', 'loop'],
          'autoAdvance': true,
        },
      },
      {
        'playbackSequence': {
          'assetIds': ['p1', 'p1'],
          'autoAdvance': true,
        },
      },
      {
        'assets': [
          ...videos,
          {'id': 'p2', 'mediaKind': 'video'},
        ],
        'playbackSequence': {
          'assetIds': ['p1', 'p2'],
          'autoAdvance': true,
        },
      },
      {
        'mediaComplete': false,
        'playbackSequence': {
          'assetIds': ['p1', 'p2'],
          'autoAdvance': true,
        },
      },
    ];
    for (final data in cases) {
      final work = SourceWork.fromJson('source.one', {
        'id': 'video:opaque',
        'assets': videos,
        ...data,
      });
      expect(
        () => work.playbackSequence,
        throwsFormatException,
        reason: '$data',
      );
    }
  });

  test(
    'sequence declarations are bounded and reject malformed field types',
    () {
      final assets = [
        {'id': 'p1', 'mediaKind': 'video'},
      ];
      for (final declaration in <Object>[
        {},
        {'assetIds': []},
        {
          'assetIds': [1],
        },
        {
          'assetIds': [''],
        },
        {
          'assetIds': ['p1'],
          'autoAdvance': 'true',
        },
        {
          'assetIds': ['p1'],
          'autoAdvance': 1,
        },
        {
          'assetIds': ['p1'],
          'autoAdvance': true,
          'stableFormatIds': 'true',
        },
      ]) {
        final work = SourceWork.fromJson('source.one', {
          'id': 'video:opaque',
          'assets': assets,
          'playbackSequence': declaration,
        });
        expect(() => work.playbackSequence, throwsFormatException);
      }
      final oversized = SourceWork.fromJson('source.one', {
        'id': 'video:opaque',
        'assets': List.generate(
          1001,
          (i) => {'id': 'p$i', 'mediaKind': 'video'},
        ),
        'playbackSequence': {
          'assetIds': ['p1'],
          'autoAdvance': true,
        },
      });
      expect(() => oversized.playbackSequence, throwsFormatException);
      final longId = 'p' * 513;
      final longWork = SourceWork.fromJson('source.one', {
        'id': 'video:opaque',
        'assets': [
          {'id': longId, 'mediaKind': 'video'},
        ],
        'playbackSequence': {
          'assetIds': [longId],
          'autoAdvance': true,
        },
      });
      expect(() => longWork.playbackSequence, throwsFormatException);
    },
  );

  test('legacy works stay manual and sequence snapshots are immutable', () {
    final legacy = SourceWork.fromJson('source.one', {
      'id': 'legacy',
      'assets': [],
    });
    expect(legacy.playbackSequence, isNull);
    final ids = List.generate(1000, (i) => 'p$i');
    final work = SourceWork.fromJson('source.one', {
      'id': 'video:opaque',
      'assets': ids.map((id) => {'id': id, 'mediaKind': 'video'}).toList(),
      'playbackSequence': {'assetIds': ids},
    });
    final sequence = work.playbackSequence!;
    ids[0] = 'changed-after-read';
    expect(sequence.autoAdvance, isFalse);
    expect(sequence.stableFormatIds, isFalse);
    expect(sequence.assetIds.first, 'p0');
    expect(sequence.nextAsset('p0')?.id, 'p1');
    expect(sequence.nextAsset('p999'), isNull);
    expect(() => sequence.assetIds.clear(), throwsUnsupportedError);
  });

  test(
    'canonical IDs and malformed work or loop flags cannot bypass admission',
    () {
      for (final data in <Map<String, dynamic>>[
        {
          'assets': [
            {'id': '123', 'mediaKind': 'video'},
            {'id': 123, 'mediaKind': 'video'},
          ],
        },
        for (final loop in ['true', 'false', 1, 0])
          {
            'assets': [
              {'id': '123', 'mediaKind': 'video', 'loop': loop},
            ],
          },
        for (final complete in ['true', 'false', 1, 0])
          {'mediaComplete': complete},
        {
          'assets': [
            {'mediaKind': 'video'},
          ],
          'playbackSequence': {
            'assetIds': ['null'],
            'autoAdvance': true,
          },
        },
        {
          'assets': [
            {'id': 1.5, 'mediaKind': 'video'},
          ],
          'playbackSequence': {
            'assetIds': ['1.5'],
            'autoAdvance': true,
          },
        },
      ]) {
        final work = SourceWork.fromJson('source.one', {
          'id': 'video:opaque',
          'assets': [
            {'id': '123', 'mediaKind': 'video'},
          ],
          'playbackSequence': {
            'assetIds': ['123'],
            'autoAdvance': true,
          },
          ...data,
        });
        expect(
          () => work.playbackSequence,
          throwsFormatException,
          reason: '$data',
        );
      }
      final legacyId = SourceWork.fromJson('source.one', {
        'id': 'video:opaque',
        'assets': [
          {'id': 123, 'mediaKind': 'video'},
          {'id': 456, 'mediaKind': 'video'},
        ],
        'playbackSequence': {
          'assetIds': ['123', '456'],
          'autoAdvance': true,
        },
      });
      expect(legacyId.playbackSequence?.nextAsset('123')?.id, '456');
    },
  );
}
