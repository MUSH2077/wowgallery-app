import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

Map<String, dynamic> catalogFixture(AssetRef ref) => {
  'workId': ref.work.id,
  'assetId': ref.id,
  'videoFormats': [
    <String, dynamic>{'id': 'main', 'kind': 'video'},
  ],
  'audioFormats': <Map<String, dynamic>>[],
};

void main() {
  test('saving keeps independently quantized duration observations', () {
    final saving = <String, dynamic>{
      'downloadAllowed': true,
      'previewExcluded': true,
      'assetDuration': {
        'value': 1401511,
        'unit': 'milliseconds',
        'source': 'selectedAsset',
        'quantization': 'wholeUnitUnknownRounding',
      },
      'playbackDuration': {
        'value': 1401651,
        'unit': 'milliseconds',
        'source': 'playbackResponse',
        'quantization': 'wholeUnitUnknownRounding',
      },
    };
    final observation = SourceMediaSaving.fromJson(saving);
    expect(observation.toJson(), saving);
    expect(observation.assetDuration!.value, 1401511);
    expect(observation.playbackDuration!.value, 1401651);
    expect(
      observation.assetDuration!.unit,
      SourceMediaDurationUnit.milliseconds,
    );
    expect(
      observation.assetDuration!.source,
      SourceMediaDurationSource.selectedAsset,
    );
    expect(
      observation.playbackDuration!.source,
      SourceMediaDurationSource.playbackResponse,
    );
    expect(
      observation.assetDuration!.quantization,
      SourceMediaDurationQuantization.wholeUnitUnknownRounding,
    );
  });

  test('old preliminary saving observations keep duration unknown', () {
    final old = SourceMediaSaving.fromJson({
      'downloadAllowed': true,
      'previewExcluded': true,
    });
    expect(old.assetDuration, isNull);
    expect(old.playbackDuration, isNull);
    expect(
      SourceMediaSaving.fromJson({
        'assetDuration': null,
        'playbackDuration': null,
      }).toJson(),
      isEmpty,
    );
    expect(hostCapabilityIds, contains('media.saveDurationObservations'));
  });

  for (final (i, patch) in <Map<String, dynamic>>[
    {'value': 0},
    {'value': -1},
    {'value': 1.5},
    {'value': '20'},
    {'value': 9007199254740992},
    {'unit': 'microseconds'},
    {'unit': null},
    {'source': 'playbackResponse'},
    {'source': 'unknown'},
    {'quantization': 'exact'},
    {'quantization': null},
    {'extra': true},
  ].indexed) {
    test('duration observation rejects ambiguous declarations ($i)', () {
      expect(
        () => SourceMediaSaving.fromJson({
          'assetDuration': {
            'value': 20,
            'unit': 'seconds',
            'source': 'selectedAsset',
            'quantization': 'wholeUnitUnknownRounding',
            ...patch,
          },
        }),
        throwsFormatException,
      );
    });
  }

  test('duration observations snapshot mutable source maps', () {
    final duration = <String, dynamic>{
      'value': 20,
      'unit': 'seconds',
      'source': 'selectedAsset',
      'quantization': 'wholeUnitUnknownRounding',
    };
    final result = SourceMediaSaving.fromJson({'assetDuration': duration});
    duration['value'] = 1;
    expect(result.assetDuration!.value, 20);
    expect(result.playbackDuration, isNull);
  });

  test('saving preparation requires a declared bounded operation name', () {
    expect(SourcePlaybackDescription.fromJson({}).prepareSaveOperation, isNull);
    expect(
      SourcePlaybackDescription.fromJson({
        'prepareSaveOperation': 'inspectSave',
      }).prepareSaveOperation,
      'inspectSave',
    );
    for (final value in [
      7,
      '',
      '../save',
      'https://media.example/save',
      List.filled(65, 'a').join(),
    ]) {
      expect(
        SourcePlaybackDescription.fromJson({
          'prepareSaveOperation': value,
        }).prepareSaveOperation,
        isNull,
      );
    }
    expect(hostCapabilityIds, contains('media.savePreparation'));
    expect(hostCapabilityIds, isNot(contains('media.completeSave')));
  });
  test('saving evidence remains separate from unknown raw preview flags', () {
    const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
    final catalog = SourceMediaCatalog.fromJson({
      ...catalogFixture(ref),
      'durationMs': 20000,
      'saving': {'downloadAllowed': true, 'previewExcluded': true},
    }, ref: ref);
    expect(catalog.sourcePreview, isNull);
    expect(catalog.sourceEncrypted, isNull);
    expect(catalog.savingInspectionAvailable, isTrue);
    expect(catalog.toJson()['saving'], {
      'downloadAllowed': true,
      'previewExcluded': true,
    });
  });

  test(
    'unknown saving observations are preserved without authorizing inspection',
    () {
      const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
      final catalog = SourceMediaCatalog.fromJson({
        ...catalogFixture(ref),
        'durationMs': 20000,
        'saving': <String, dynamic>{},
      }, ref: ref);
      expect(catalog.saving!.downloadAllowed, isNull);
      expect(catalog.saving!.previewExcluded, isNull);
      expect(catalog.savingInspectionAvailable, isFalse);
      expect(catalog.toJson()['saving'], isEmpty);
    },
  );

  for (final entry in <String, Map<String, dynamic>>{
    'absent evidence': {'saving': null},
    'unknown permission': {
      'saving': {'previewExcluded': true},
    },
    'denied permission': {
      'saving': {'downloadAllowed': false, 'previewExcluded': true},
    },
    'unknown preview': {
      'saving': {'downloadAllowed': true},
    },
    'preview not excluded': {
      'saving': {'downloadAllowed': true, 'previewExcluded': false},
    },
    'known preview': {'sourcePreview': true},
    'known encryption': {'sourceEncrypted': true},
    'unknown duration': {'durationMs': null},
  }.entries) {
    test(
      '${entry.key} prevents saving inspection even with other affirmative flags',
      () {
        const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
        final catalog = SourceMediaCatalog.fromJson({
          ...catalogFixture(ref),
          'durationMs': 20000,
          'saving': {'downloadAllowed': true, 'previewExcluded': true},
          ...entry.value,
        }, ref: ref);
        expect(catalog.savingInspectionAvailable, isFalse);
      },
    );
  }

  for (final (index, invalid) in <Object>[
    'allowed',
    [true],
    {'downloadAllowed': 1},
    {'downloadAllowed': 'true'},
    {'previewExcluded': 0},
    {'previewExcluded': 'false'},
    {
      'downloadAllowed': true,
      'previewExcluded': true,
      'locator': 'https://media.example/private',
    },
    {7: true},
  ].indexed) {
    test('malformed saving observations fail closed (case $index)', () {
      const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
      expect(
        () => SourceMediaCatalog.fromJson({
          ...catalogFixture(ref),
          'saving': invalid,
        }, ref: ref),
        throwsFormatException,
      );
    });
  }

  test(
    'a catalog snapshots saving observations before its source map changes',
    () {
      const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
      final evidence = {'downloadAllowed': true, 'previewExcluded': true};
      final catalog = SourceMediaCatalog.fromJson({
        ...catalogFixture(ref),
        'durationMs': 20000,
        'saving': evidence,
      }, ref: ref);
      evidence['downloadAllowed'] = false;
      evidence['previewExcluded'] = false;
      expect(catalog.savingInspectionAvailable, isTrue);
      expect(catalog.toJson()['saving'], {
        'downloadAllowed': true,
        'previewExcluded': true,
      });
    },
  );

  test(
    'unknown profile identity and malformed advertisements cannot authorize a request',
    () {
      const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
      final unknown = SourceMediaCatalog.fromJson(
        {
          ...catalogFixture(ref),
          'profiles': [
            {'id': 'q80', 'label': '1080P'},
          ],
          'audioFormats': [
            {'id': 'aac', 'kind': 'audio'},
          ],
        },
        ref: ref,
        requestedProfileId: 'q80',
      );
      expect(unknown.requestedProfileAvailable, isNull);
      expect(
        () => SourceMediaSelection.choose(
          unknown,
          videoId: 'main',
          audioId: 'aac',
        ),
        throwsFormatException,
      );
      for (final patch in <Map<String, dynamic>>[
        {'profiles': 'invalid'},
        {
          'profiles': [null],
        },
        {
          'profiles': [
            {'id': 'q80', 'label': ''},
          ],
        },
        {
          'profiles': [
            {'id': 'q80', 'label': 'bad\nlabel'},
          ],
        },
        {
          'profiles': [
            {'id': '../q80', 'label': 'Invalid'},
          ],
        },
        {
          'profiles': List.generate(
            65,
            (i) => {'id': 'p$i', 'label': 'Profile'},
          ),
        },
        {
          'profiles': [
            {'id': 'q80', 'label': 'One'},
            {'id': 'q80', 'label': 'Two'},
          ],
        },
        {
          'audioFormats': [
            {'id': 'audio', 'kind': 'audio', 'profileId': 'q80'},
          ],
        },
      ]) {
        expect(
          () => SourceMediaCatalog.fromJson({
            ...catalogFixture(ref),
            ...patch,
          }, ref: ref),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'advertised profiles never authorize a substituted lower-quality selection',
    () {
      const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
      final raw = <String, dynamic>{
        ...catalogFixture(ref),
        'profiles': [
          {
            'id': 'q80',
            'label': '1080P',
            'locator': 'https://untrusted.example/ignored',
          },
          {'id': 'q32', 'label': '480P'},
        ],
        'videoFormats': [
          {'id': 'v32', 'kind': 'video', 'profileId': 'q32'},
        ],
        'audioFormats': [
          {'id': 'aac', 'kind': 'audio'},
        ],
      };
      final unavailable = SourceMediaCatalog.fromJson(
        raw,
        ref: ref,
        requestedProfileId: 'q80',
      );
      expect(unavailable.profiles.map((profile) => profile.label), [
        '1080P',
        '480P',
      ]);
      expect(unavailable.requestedProfileAvailable, isFalse);
      expect(
        () => SourceMediaSelection.choose(
          unavailable,
          videoId: 'v32',
          audioId: 'aac',
        ),
        throwsFormatException,
      );
      final available = SourceMediaCatalog.fromJson(
        raw,
        ref: ref,
        requestedProfileId: 'q32',
      );
      expect(available.requestedProfileAvailable, isTrue);
      expect(
        SourceMediaSelection.choose(
          available,
          videoId: 'v32',
          audioId: 'aac',
        ).video.profileId,
        'q32',
      );
      expect(available.toJson()['profiles'], [
        {'id': 'q80', 'label': '1080P'},
        {'id': 'q32', 'label': '480P'},
      ]);
      expect(() => available.profiles.clear(), throwsUnsupportedError);
    },
  );
  test('only explicit silence permits a selection without an audio track', () {
    const ref = AssetRef(WorkRef('source.one', 'episode:42'), 'part:1');
    final unknown = SourceMediaCatalog.fromJson(catalogFixture(ref), ref: ref);
    expect(
      () =>
          SourceMediaSelection.choose(unknown, videoId: 'main', audioId: null),
      throwsFormatException,
    );
    final silent = SourceMediaCatalog.fromJson({
      ...catalogFixture(ref),
      'hasAudio': false,
    }, ref: ref);
    final choice = SourceMediaSelection.fromJson({
      'videoFormatId': 'main',
      'audioFormatId': null,
      'resource': {'locator': 'https://untrusted.example/ignored'},
    }, catalog: silent);
    expect(choice.audio, isNull);
    expect(choice.toJson(), {'videoFormatId': 'main', 'audioFormatId': null});
    for (final json in [
      {'videoFormatId': 'main'},
      {'videoFormatId': 'main', 'audioFormatId': 42},
      {'videoFormatId': 42, 'audioFormatId': null},
      {'videoFormatId': 'main', 'audioFormatId': 'missing'},
    ]) {
      expect(
        () => SourceMediaSelection.fromJson(json, catalog: silent),
        throwsFormatException,
      );
    }
  });
  test(
    'track selection keeps independent IDs and never serializes transport or host proofs',
    () {
      const ref = AssetRef(WorkRef('source.one', 'video:fixture'), 'part:1');
      final catalog = SourceMediaCatalog.fromJson({
        ...catalogFixture(ref),
        'audioFormats': [
          {'id': 'main', 'kind': 'audio', 'codecs': 'mp4a.40.2'},
        ],
      }, ref: ref);
      final selection = SourceMediaSelection.choose(
        catalog,
        videoId: 'main',
        audioId: 'main',
      );
      expect(selection.catalog.ref.work.id, 'video:fixture');
      expect(selection.video.id, 'main');
      expect(selection.audio?.codecs, 'mp4a.40.2');
      expect(selection.toJson(), {
        'videoFormatId': 'main',
        'audioFormatId': 'main',
      });
      final restored = SourceMediaSelection.fromJson(
        selection.toJson(),
        catalog: catalog,
      );
      expect(restored.video.id, 'main');
      expect(restored.audio?.id, 'main');
      expect(
        () => SourceMediaSelection.choose(
          catalog,
          videoId: 'missing',
          audioId: 'main',
        ),
        throwsFormatException,
      );
      expect(
        () => SourceMediaSelection.choose(
          catalog,
          videoId: 'main',
          audioId: 'missing',
        ),
        throwsFormatException,
      );
      expect(
        () => SourceMediaSelection.choose(
          catalog,
          videoId: 'main',
          audioId: null,
        ),
        throwsFormatException,
      );
      expect(
        () => SourceMediaSelection.fromJson({
          'videoFormatId': 'main',
        }, catalog: catalog),
        throwsFormatException,
      );
    },
  );
  test(
    'catalogs reject mismatched identities, malformed roles and unbounded offers',
    () {
      const ref = AssetRef(
        WorkRef('source.one', 'video:BV1h5QaY5EaH'),
        '28984280061',
      );
      final invalid = <Map<String, dynamic>>[
        {'workId': 'episode:29857'},
        {'assetId': '28984280062'},
        {'assetId': 28984280061},
        {'_error': 'denied'},
        {'durationMs': 0},
        {'durationMs': 1.5},
        {'sourcePreview': 0},
        {'sourceEncrypted': 'false'},
        {'hasAudio': 1},
        {'videoFormats': []},
        {'audioFormats': null},
        {
          'videoFormats': List.generate(
            129,
            (i) => {'id': 'v$i', 'kind': 'video'},
          ),
        },
        {
          'audioFormats': List.generate(
            65,
            (i) => {'id': 'a$i', 'kind': 'audio'},
          ),
        },
        {
          'videoFormats': [
            {'id': 'v', 'kind': 'audio'},
          ],
        },
        {
          'audioFormats': [
            {'id': 'a', 'kind': 'video'},
          ],
        },
        {
          'videoFormats': [
            {'id': 'v', 'kind': 'video'},
            {'id': 'v', 'kind': 'video'},
          ],
        },
        {
          'videoFormats': [
            <Object, Object>{'id': 'v', 'kind': 'video', 0: 'bad'},
          ],
        },
        {
          'hasAudio': false,
          'audioFormats': [
            {'id': 'a', 'kind': 'audio'},
          ],
        },
      ];
      for (final fields in invalid) {
        expect(
          () => SourceMediaCatalog.fromJson({
            ...catalogFixture(ref),
            ...fields,
          }, ref: ref),
          throwsFormatException,
          reason: '$fields',
        );
      }
      for (final empty in [
        const AssetRef(WorkRef('', 'work'), 'asset'),
        const AssetRef(WorkRef('source', ''), 'asset'),
        const AssetRef(WorkRef('source', 'work'), ''),
      ]) {
        expect(
          () => SourceMediaCatalog.fromJson(catalogFixture(empty), ref: empty),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'catalogs preserve explicit silence and raw source flags without inventing grants',
    () {
      const ref = AssetRef(
        WorkRef('source.one', 'episode:29857'),
        '1234567890123456789012345',
      );
      final silent = SourceMediaCatalog.fromJson({
        ...catalogFixture(ref),
        'hasAudio': false,
        'sourcePreview': true,
        'sourceEncrypted': false,
        'downloadAllowed': true,
        'playbackAllowed': true,
      }, ref: ref);
      expect(silent.ref.id, '1234567890123456789012345');
      expect(silent.duration, isNull);
      expect(silent.hasAudio, isFalse);
      expect(silent.audioFormats, isEmpty);
      expect(silent.sourcePreview, isTrue);
      expect(silent.sourceEncrypted, isFalse);
      expect(silent.toJson().containsKey('downloadAllowed'), isFalse);
      expect(silent.toJson().containsKey('playbackAllowed'), isFalse);
      final unknown = SourceMediaCatalog.fromJson(
        catalogFixture(ref),
        ref: ref,
      );
      expect(unknown.hasAudio, isNull);
      final independentIds = SourceMediaCatalog.fromJson({
        ...catalogFixture(ref),
        'hasAudio': true,
        'audioFormats': [
          {'id': 'main', 'kind': 'audio'},
        ],
      }, ref: ref);
      expect(independentIds.videoFormats.single.id, 'main');
      expect(independentIds.audioFormats.single.id, 'main');
      expect(independentIds.hasAudio, isTrue);
    },
  );
  test(
    'catalog metadata is bound to the requested asset and snapshots its tracks',
    () {
      const ref = AssetRef(
        WorkRef('source.one', 'video:BV1h5QaY5EaH'),
        '28984280061',
      );
      final source = <String, dynamic>{
        'instanceId': 'source.other',
        'workId': ref.work.id,
        'assetId': ref.id,
        'durationMs': 20000,
        'videoFormats': [
          <String, dynamic>{
            'id': 'video-main',
            'kind': 'video',
            'codecs': 'avc1.64001E',
            'width': 852,
            'height': 480,
            'frameRate': '23.810',
            'resource': {'locator': 'https://private.example/video'},
          },
        ],
        'audioFormats': [
          <String, dynamic>{
            'id': 'audio-main',
            'kind': 'audio',
            'codecs': 'mp4a.40.2',
          },
        ],
        'headers': {'Cookie': 'fixture-private'},
      };
      final catalog = SourceMediaCatalog.fromJson(source, ref: ref);
      ((source['videoFormats'] as List).single as Map)['width'] = 1;
      expect(catalog.ref.work.instanceId, 'source.one');
      expect(catalog.ref.work.id, ref.work.id);
      expect(catalog.ref.id, ref.id);
      expect(catalog.duration, const Duration(seconds: 20));
      expect(catalog.videoFormats.single.width, 852);
      expect(catalog.videoFormats.single.frameRate, '23.810');
      expect(catalog.audioFormats.single.codecs, 'mp4a.40.2');
      expect(catalog.hasAudio, isNull);
      expect(catalog.sourcePreview, isNull);
      expect(catalog.sourceEncrypted, isNull);
      expect(() => catalog.videoFormats.clear(), throwsUnsupportedError);
      expect(catalog.toJson(), {
        'workId': ref.work.id,
        'assetId': ref.id,
        'durationMs': 20000,
        'videoFormats': [
          {
            'id': 'video-main',
            'kind': 'video',
            'codecs': 'avc1.64001E',
            'width': 852,
            'height': 480,
            'frameRate': '23.810',
          },
        ],
        'audioFormats': [
          {'id': 'audio-main', 'kind': 'audio', 'codecs': 'mp4a.40.2'},
        ],
      });
    },
  );
  test('malformed format metadata fails before reaching a native decoder', () {
    final invalid = <Map<String, dynamic>>[
      {'kind': 'image'},
      {'id': '../track'},
      {'codecs': 'avc1."/>'},
      {'mimeType': 'audio/mp4'},
      {'hdrType': 'future'},
      {'width': 0},
      {'width': 1.5},
      {'width': 2147483648},
      {'bitRate': 9007199254740992},
      {'height': '480'},
      {'channels': 2},
      {'frameRate': '0'},
      {'frameRate': '0.000'},
      {'frameRate': '60/0'},
      {'frameRate': '1e3'},
      {'frameRate': '30/abc'},
    ];
    for (final fields in invalid) {
      expect(
        () => SourceMediaFormat.fromJson({
          'id': 'video',
          'kind': 'video',
          ...fields,
        }),
        throwsFormatException,
        reason: '$fields',
      );
    }
    for (final fields in <Map<String, dynamic>>[
      {'width': 1},
      {'hdrType': 'sdr'},
      {'sampleRate': -1},
      {'channels': '2'},
    ]) {
      expect(
        () => SourceMediaFormat.fromJson({
          'id': 'audio',
          'kind': 'audio',
          ...fields,
        }),
        throwsFormatException,
        reason: '$fields',
      );
    }
    final source = {
      'id': 'video',
      'kind': 'video',
      'frameRate': '30000/1001',
      'width': 1920,
    };
    final format = SourceMediaFormat.fromJson(source);
    source['width'] = 1;
    expect(format.width, 1920);
    expect(format.frameRate, '30000/1001');
  });

  test(
    'format metadata preserves actual codecs and unknown range without transport',
    () {
      final format = SourceMediaFormat.fromJson({
        'id': '32-avc',
        'kind': 'video',
        'mimeType': 'video/mp4',
        'codecs': 'avc1.64001E',
        'width': 852,
        'height': 480,
        'frameRate': '23.810',
        'bitRate': 681471,
        'resource': {
          'locator': 'https://media.example/temporary',
          'headers': {'Cookie': 'fixture'},
        },
      });
      expect(format.kind, SourceMediaKind.video);
      expect(format.hdrType, null);
      expect(format.toJson(), {
        'id': '32-avc',
        'kind': 'video',
        'mimeType': 'video/mp4',
        'codecs': 'avc1.64001E',
        'width': 852,
        'height': 480,
        'frameRate': '23.810',
        'bitRate': 681471,
      });
    },
  );

  test(
    'absent format fields stay unknown rather than becoming SDR or zero',
    () {
      final format = SourceMediaFormat.fromJson({
        'id': 'future',
        'kind': 'video',
      });
      expect(format.codecs, null);
      expect(format.width, null);
      expect(format.height, null);
      expect(format.hdrType, null);
      expect(format.frameRate, null);
      expect(format.toJson(), {'id': 'future', 'kind': 'video'});
    },
  );
}
