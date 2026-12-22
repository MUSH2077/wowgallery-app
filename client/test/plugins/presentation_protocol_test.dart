import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test(
    'interaction conditions validate bounded scalar paths and preserve legacy actions',
    () {
      final base = <String, dynamic>{
        'id': 'favorite',
        'read': 'getWork',
        'stateKey': 'isFavorite',
      };
      expect(SourceInteraction.fromJson(base).appliesTo(null), true);
      final action = SourceInteraction.fromJson({
        ...base,
        'when': {'type': 'post', 'extensions.canSave': true, 'stats.pages': 2},
      });
      expect(
        action.appliesTo({
          'type': 'post',
          'extensions': {'canSave': true},
          'stats': {'pages': 2},
        }),
        true,
      );
      for (final entity in <Map<String, dynamic>?>[
        null,
        {},
        {'type': 'post'},
        {
          'type': 'post',
          'extensions': {'canSave': false},
          'stats': {'pages': 2},
        },
        {
          'type': 'post',
          'extensions': <Object>[],
          'stats': {'pages': 2},
        },
      ]) {
        expect(action.appliesTo(entity), false);
      }
      for (final invalid in <Object?>[
        null,
        false,
        <Object>[],
        {'type': null},
        {'type': <Object>[]},
        {'type': <String, dynamic>{}},
        {'type': double.nan},
        {'type': double.infinity},
        {'type': 9007199254740992},
        {'type': 'x' * 1025},
        {for (var i = 0; i < 9; i++) 'v$i': true},
        {'bad..path': true},
        {'1path': true},
        {List.filled(9, 'a').join('.'): true},
        {'x' * 65: true},
      ]) {
        expect(
          () => SourceInteraction.fromJson({...base, 'when': invalid}),
          throwsFormatException,
        );
      }
    },
  );

  test('interaction conditions use raw entity fields across UI locales', () {
    final localization = PluginLocalization.fromJson({
      'defaultLocale': 'en',
      'locales': {
        'en': {'post': 'Translated post'},
      },
    });
    final description = SourceDescription.fromJson(
      localization.declaration({
        'interactions': [
          {
            'id': 'favorite',
            'read': 'getWork',
            'stateKey': 'isFavorite',
            'label': 'Post',
            'labelKey': 'post',
            'when': {'label': 'Post', 'labelKey': 'post'},
          },
        ],
      }, 'en'),
    );
    final interaction = description.interactions.single;
    expect(interaction.label, 'Translated post');
    expect(interaction.appliesTo({'label': 'Post', 'labelKey': 'post'}), true);
    expect(
      interaction.appliesTo({'label': 'Translated post', 'labelKey': 'post'}),
      false,
    );
  });

  test('legacy transport kinds do not hide images', () {
    final catalogVideo = SourceMediaItem.fromJson({
      'id': 'part',
      'mediaKind': 'video',
      'formatCatalog': true,
    });
    expect(catalogVideo.hasFormatCatalog, isTrue);
    expect(catalogVideo.playableVariants, isEmpty);
    expect(
      SourceMediaItem.fromJson({
        'id': 'image',
        'formatCatalog': true,
      }).hasFormatCatalog,
      isFalse,
    );
    expect(
      SourceMediaItem.fromJson({
        'id': 'video',
        'mediaKind': 'video',
        'formatCatalog': 'true',
      }).hasFormatCatalog,
      isFalse,
    );
    expect(
      SourceMediaItem.fromJson({
        'kind': 'ugoira',
        'mimeType': 'image/jpeg',
      }).previewSupported,
      true,
    );
    expect(
      SourceMediaItem.fromJson({'kind': 'ugoira'}).kind,
      SourceMediaKind.frameAnimation,
    );
    for (final transport in ['smb', 'webdav', 'http', 'local', 'document']) {
      expect(
        SourceMediaItem.fromJson({
          'kind': transport,
          'mimeType': 'image/jpeg',
        }).imageSupported,
        true,
      );
      expect(
        SourceMediaItem.fromJson({'kind': transport}).imageSupported,
        true,
      );
    }
    expect(
      SourceMediaItem.fromJson({'kind': 'smb', 'mimeType': 'video/mp4'}).kind,
      SourceMediaKind.video,
    );
  });
  test(
    'invalid regions fail description validation before display or activation',
    () {
      expect(
        () => SourceDescription.fromJson({
          'presentation': {
            'work.information': {
              'blocks': [
                {'id': 'same', 'type': 'body'},
                {'id': 'same', 'type': 'tags'},
              ],
            },
          },
        }),
        throwsFormatException,
      );
    },
  );
  test(
    'legacy content and opaque extensions retain identity and media order',
    () {
      final work = SourceWork.fromJson('one', {
        'id': 'same',
        'assets': [
          {'id': 'image'},
          {'id': 'clip', 'mediaKind': 'video', 'mimeType': 'video/mp4'},
          {'id': 'sound', 'mediaKind': 'audio'},
          {'id': 'future', 'mediaKind': 'other'},
        ],
        'extensions': {
          'siteFeature': {'v': 42},
        },
      });
      expect(work.ref.toJson(), {'instanceId': 'one', 'id': 'same'});
      expect(work.mediaItems.map((value) => value.id), [
        'image',
        'clip',
        'sound',
        'future',
      ]);
      expect(work.mediaItems.map((value) => value.kind), [
        SourceMediaKind.image,
        SourceMediaKind.video,
        SourceMediaKind.audio,
        SourceMediaKind.unknown,
      ]);
      expect(work.extensions['siteFeature'], {'v': 42});
      expect(AssetRef(work.ref, 'clip').toJson(), {
        'instanceId': 'one',
        'workId': 'same',
        'id': 'clip',
        'quality': 'original',
      });
      expect(
        SourceMediaItem.fromJson({
          'kind': 'animated_gif',
          'mimeType': 'video/mp4',
        }).imageSupported,
        false,
      );
      expect(
        SourceMediaItem.fromJson({'mimeType': 'image/gif'}).imageSupported,
        true,
      );
    },
  );
  test(
    'regions preserve native skeleton and order additions; unknown blocks are explicit',
    () {
      final region = SourceRegion.fromJson({
        'order': ['extra', 'content', 'extra'],
        'blocks': [
          {'id': 'extra', 'type': 'statistics', 'dataKey': 'extensions.stats'},
          {'id': 'future', 'type': 'poll'},
        ],
      });
      expect(region.arrange(['content']), ['extra', 'content', 'future']);
      expect(
        region.blocks.first.value({
          'extensions': {
            'stats': [1],
          },
        }),
        [1],
      );
      expect(region.blocks.last.supported, false);
      expect(
        () => SourceRegion.fromJson({
          'blocks': [
            {'id': 'x', 'type': 'body'},
            {'id': 'x', 'type': 'media'},
          ],
        }),
        throwsFormatException,
      );
      expect(
        SourceDescription.fromJson(
          {},
        ).presentation.region('work.information').blocks,
        isEmpty,
      );
    },
  );
  test(
    'unsupported required host capabilities reject package before activation',
    () {
      final manifest = {
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'fixture',
        'permissions': <String>[],
      };
      expect(
        PluginManifest.fromJson(
          manifest,
        ).toJson().containsKey('requiredHostCapabilities'),
        false,
      );
      expect(
        PluginManifest.fromJson({
          ...manifest,
          'requiredHostCapabilities': ['block.statistics'],
        }).requiredHostCapabilities,
        ['block.statistics'],
      );
      expect(
        () => PluginManifest.fromJson({
          ...manifest,
          'requiredHostCapabilities': ['block.poll'],
        }),
        throwsFormatException,
      );
      expect(
        creatorStatistics({
          'totalWorks': 2,
        }).map((v) => '${v['label']} ${v['value']}').join(' · '),
        '作品 2 · 漫画 - · 收藏 - · 关注 -',
      );
      expect(
        creatorStatistics({
          'statistics': [
            {'label': '粉丝', 'value': 7},
          ],
        }),
        [
          {'label': '粉丝', 'value': 7},
        ],
      );
    },
  );
}
