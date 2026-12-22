import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:wowgallery/plugins/video_save_matroska.dart';

void main() {
  test(
    'preserves fixed-writer Dolby5 IPT-PQ-C2 matrix15 as a narrow extension',
    () async {
      // Owned profile5 TrackEntry with both the bound mapping and raw Colour.
      final bytes = List<int>.filled(24, 0)
        ..[0] = 1
        ..[2] = 10
        ..[3] = 53;
      final result = await inspect(
        fixture(
          track: element(0xae, [
            ...u(0xd7, 1),
            ...u(0x73c5, 123),
            ...u(0x83, 1),
            ...text(0x86, 'V_MPEGH/ISO/HEVC'),
            ...element(0x63a2, [1, ...List.filled(22, 0)]),
            ...element(0xe0, [
              ...u(0xb0, 160),
              ...u(0xba, 90),
              ...element(0x55b0, [
                ...u(0x55b1, 15),
                ...u(0x55ba, 16),
                ...u(0x55b2, 10),
              ]),
            ]),
            ...element(0x41e4, [
              ...u(0x41e7, 0x64766343),
              ...element(0x41ed, bytes),
            ]),
          ]),
        ),
      );
      final track = result.tracks.single;
      expect(track.colourFields!['MatrixCoefficients'], 15);
      expect(
        track.blockAdditionMappings.single.dolbyVisionFields['profile'],
        5,
      );
      expect(track.codecPrivateVerified, isFalse);
    },
  );
  for (final matrix in [16, 17, 18, 255]) {
    test(
      'unsupported matrix $matrix remains refused beside extension15',
      () async {
        await expectLater(
          inspect(fixture(track: colourTrack(u(0x55b1, matrix)))),
          throwsA(mkvError('unsupported_value')),
        );
      },
    );
  }
  test(
    'reads owned bounded track metadata without reading cluster payload',
    () async {
      final source = BytesRASource(fixture());
      final result = await VideoSaveMatroskaInspection.read(
        source,
        checkCurrent: () {},
      );
      final track = result.tracks.single;
      expect(track.number, 1);
      expect(track.uid, BigInt.from(123));
      expect(track.type, 1);
      expect(track.codecId, 'V_MPEG4/ISO/AVC');
      expect(track.codecPrivate?.bytes, [1, 100, 0, 40, 255, 225, 0]);
      expect(track.videoFields['PixelWidth'], 160);
      expect(track.videoFields['PixelHeight'], 90);
      expect(track.colourFields, isNull);
      expect(track.masteringFields, isNull);
      expect(track.blockAdditionMappings, isEmpty);
      expect(result.skippedClusters, 1);
      expect(result.completeMediaVerified, isFalse);
      expect(() => result.tracks.clear(), throwsUnsupportedError);
      expect(() => track.codecPrivate!.bytes[0] = 2, throwsUnsupportedError);
    },
  );
  test(
    'preserves Colour presence and original mastering float widths and bits',
    () async {
      final result = await VideoSaveMatroskaInspection.read(
        BytesRASource(
          fixture(
            track: avcTrack(
              video: [
                ...u(0xb0, 160),
                ...u(0xba, 90),
                ...element(0x55b0, [
                  ...u(0x55b1, 9),
                  ...u(0x55b2, 10),
                  ...u(0x55b3, 1),
                  ...u(0x55b4, 1),
                  ...u(0x55b5, 0),
                  ...u(0x55b6, 0),
                  ...u(0x55b7, 1),
                  ...u(0x55b8, 2),
                  ...u(0x55b9, 1),
                  ...u(0x55ba, 16),
                  ...u(0x55bb, 9),
                  ...u(0x55bc, 1000),
                  ...u(0x55bd, 400),
                  ...element(0x55d0, [
                    ...f(0x55d1, 0.5, 4),
                    ...f(0x55d2, 0.25, 8),
                    ...f(0x55d3, 0.3, 8),
                    ...f(0x55d4, 0.6, 4),
                    ...f(0x55d5, 0.15, 4),
                    ...f(0x55d6, 0.06, 8),
                    ...f(0x55d7, 0.3127, 8),
                    ...f(0x55d8, 0.329, 4),
                    ...f(0x55d9, 1000, 8),
                    ...f(0x55da, 0.0001, 4),
                  ]),
                ]),
              ],
            ),
          ),
        ),
        checkCurrent: () {},
      );
      final track = result.tracks.single;
      expect(track.colourFields, {
        'MatrixCoefficients': 9,
        'BitsPerChannel': 10,
        'ChromaSubsamplingHorz': 1,
        'ChromaSubsamplingVert': 1,
        'CbSubsamplingHorz': 0,
        'CbSubsamplingVert': 0,
        'ChromaSitingHorz': 1,
        'ChromaSitingVert': 2,
        'Range': 1,
        'TransferCharacteristics': 16,
        'Primaries': 9,
        'MaxCLL': 1000,
        'MaxFALL': 400,
      });
      expect(track.masteringFields, hasLength(10));
      expect(track.masteringFields!['PrimaryRChromaticityX']!.width, 4);
      expect(
        track.masteringFields!['PrimaryRChromaticityX']!.rawBits,
        BigInt.from(0x3f000000),
      );
      expect(track.masteringFields!['PrimaryRChromaticityY']!.width, 8);
      expect(
        track.masteringFields!['PrimaryRChromaticityY']!.rawBits,
        BigInt.parse('3fd0000000000000', radix: 16),
      );
      expect(track.masteringFields!['LuminanceMax']!.value, 1000);
    },
  );
  test(
    'binds Dolby configuration mapping without inventing a block ID',
    () async {
      final configuration = List<int>.filled(24, 0)
        ..[0] = 1
        ..[2] = 16
        ..[3] = 53
        ..[4] = 16; // profile8,level6,RPU+BL,compat1
      final track = await VideoSaveMatroskaInspection.read(
        BytesRASource(
          fixture(
            track: videoTrack(
              'V_MPEGH/ISO/HEVC',
              [1, ...List.filled(22, 0)],
              extra: [
                ...u(0x55ee, 0),
                ...element(0x41e4, [
                  ...element(
                    0x41ed,
                    configuration,
                  ), // arrival order must not matter
                  ...text(0x41a4, 'Dolby Vision configuration'),
                  ...u(0x41e7, 0x64767643),
                ]),
              ],
            ),
          ),
        ),
        checkCurrent: () {},
      );
      final mapping = track.tracks.single.blockAdditionMappings.single;
      expect(mapping.value, isNull);
      expect(mapping.name, 'Dolby Vision configuration');
      expect(mapping.type, 0x64767643);
      expect(mapping.extraData.bytes, configuration);
      expect(mapping.dolbyVisionFields['profile'], 8);
      expect(mapping.perBlockAssociationVerified, isFalse);
    },
  );
  test(
    'reads AAC audio declarations and preserves unsigned 64-bit track UID',
    () async {
      final result = await VideoSaveMatroskaInspection.read(
        BytesRASource(
          fixture(
            track: element(0xae, [
              ...u(0xd7, 2),
              ...element(0x73c5, List.filled(8, 255)),
              ...u(0x83, 2),
              ...text(0x86, 'A_AAC'),
              ...element(0x63a2, [0x11, 0x90]),
              ...element(0xe1, [
                ...f(0xb5, 48000, 8),
                ...u(0x9f, 2),
                ...u(0x6264, 16),
              ]),
            ]),
          ),
        ),
        checkCurrent: () {},
      );
      final track = result.tracks.single;
      expect(track.number, 2);
      expect(track.uid, BigInt.parse('ffffffffffffffff', radix: 16));
      expect(track.audioFields, {'Channels': 2, 'BitDepth': 16});
      expect(track.audioFloatFields['SamplingFrequency']!.value, 48000);
      expect(track.videoFields, isEmpty);
      expect(track.colourFields, isNull);
    },
  );
  test('traverses bounded writer metadata before and after clusters', () async {
    final result = await VideoSaveMatroskaInspection.read(
      BytesRASource(
        fixture(
          beforeTracks: element(0x1549a966, [
            ...u(0x2ad7b1, 1000000),
            ...f(0x4489, 1234.5, 8),
            ...text(0x4d80, 'Lavf'),
            ...text(0x5741, 'Lavf'),
          ]),
          afterTracks: [
            ...element(
              0x1254c367,
              element(0x7373, [
                ...element(0x63c0, u(0x63c5, 123)),
                ...element(0x67c8, [
                  ...text(0x45a3, 'DURATION'),
                  ...text(0x4487, '00:00:01.234'),
                ]),
              ]),
            ),
            ...element(
              0x1c53bb6b,
              element(0xbb, [
                ...u(0xb3, 0),
                ...element(0xb7, [...u(0xf7, 1), ...u(0xf1, 0)]),
              ]),
            ),
          ],
        ),
      ),
      checkCurrent: () {},
    );
    expect(result.segmentFields, {'TimestampScale': 1000000});
    expect(result.segmentFloatFields['Duration']!.value, 1234.5);
    expect(result.segmentFloatFields['Duration']!.width, 8);
    expect(result.skippedClusters, 1);
  });

  test(
    'retains empty/partial HDR presence and never supplies default CLL',
    () async {
      final result = await inspect(
        fixture(
          track: colourTrack([
            ...u(0x55b9, 0),
            ...element(0x55d0, f(0x55d1, -0.0, 8)),
          ]),
        ),
      );
      final track = result.tracks.single;
      expect(track.colourFields, {'Range': 0});
      expect(track.colourFields!.containsKey('MaxCLL'), isFalse);
      expect(track.colourFields!.containsKey('MaxFALL'), isFalse);
      expect(track.masteringFields, hasLength(1));
      expect(
        track.masteringFields!['PrimaryRChromaticityX']!.rawBits,
        BigInt.parse('8000000000000000', radix: 16),
      );
      final empty = await inspect(
        fixture(track: colourTrack([...element(0x55d0, [])])),
      );
      expect(empty.tracks.single.masteringFields, isEmpty);
      expect(empty.tracks.single.masteringFields, isNotNull);
    },
  );

  for (final item in <String, (List<int>, String)>{
    'ContentEncodings even empty': (
      avcTrack(extra: element(0x6d80, [])),
      'content_encodings_unsupported',
    ),
    'misplaced encryption': (
      avcTrack(extra: element(0x5035, [])),
      'unsupported_element',
    ),
    'unknown track type': (avcTrack(type: 3), 'track_type_unsupported'),
    'unknown codec': (
      videoTrack('V_FUTURE', [1, 2, 3, 4, 5, 6, 7]),
      'codec_unsupported',
    ),
    'invalid AV1 config prefix': (
      videoTrack('V_AV1', [0, 0, 0, 0]),
      'codec_private_unsupported',
    ),
    'short HEVC config': (
      videoTrack('V_MPEGH/ISO/HEVC', [1, 2]),
      'codec_private_unsupported',
    ),
    'unknown track field': (
      avcTrack(extra: element(0x6624, [])),
      'unsupported_element',
    ),
    'duplicate TrackNumber': (avcTrack(extra: u(0xd7, 1)), 'duplicate'),
    'unknown colour field': (colourTrack(u(0x55be, 1)), 'unsupported_element'),
    'duplicate colour field': (
      colourTrack([...u(0x55bc, 1), ...u(0x55bc, 2)]),
      'duplicate',
    ),
    'undefined matrix': (colourTrack(u(0x55b1, 99)), 'unsupported_value'),
    'reserved primaries': (colourTrack(u(0x55bb, 3)), 'unsupported_value'),
    'undefined transfer': (colourTrack(u(0x55ba, 99)), 'unsupported_value'),
    'undefined range': (colourTrack(u(0x55b9, 4)), 'unsupported_value'),
    'unknown chroma siting': (colourTrack(u(0x55b8, 3)), 'unsupported_value'),
    'CLL outside supported source word': (
      colourTrack(u(0x55bc, 65536)),
      'unsupported_value',
    ),
    'duplicate mastering': (
      colourTrack([...element(0x55d0, []), ...element(0x55d0, [])]),
      'duplicate',
    ),
    'duplicate coordinate': (
      colourTrack(
        element(0x55d0, [...f(0x55d1, 0.5, 4), ...f(0x55d1, 0.4, 8)]),
      ),
      'duplicate',
    ),
    'NaN coordinate': (
      colourTrack(element(0x55d0, f(0x55d1, double.nan, 4))),
      'unsupported_value',
    ),
    'infinite luminance': (
      colourTrack(element(0x55d0, f(0x55d9, double.infinity, 8))),
      'unsupported_value',
    ),
    'negative coordinate': (
      colourTrack(element(0x55d0, f(0x55d1, -0.1, 4))),
      'unsupported_value',
    ),
    'coordinate above one': (
      colourTrack(element(0x55d0, f(0x55d2, 1.1, 8))),
      'unsupported_value',
    ),
    'inverted luminance': (
      colourTrack(element(0x55d0, [...f(0x55d9, 0.1, 8), ...f(0x55da, 1, 4)])),
      'unsupported_value',
    ),
    'float width 3': (
      colourTrack(element(0x55d0, element(0x55d1, [0, 0, 0]))),
      'malformed',
    ),
    'unknown mastering child': (
      colourTrack(element(0x55d0, f(0x55db, 0.1, 8))),
      'unsupported_element',
    ),
  }.entries) {
    test('rejects ${item.key}', () async {
      await expectLater(
        inspect(fixture(track: item.value.$1)),
        throwsA(mkvError(item.value.$2)),
      );
    });
  }

  for (final item in <String, (int, int, int, int)>{
    'unverified EL profile7': (0x64766343, 7, 6, 6),
    'AV1 profile10 pending mapping': (0x64767643, 10, 6, 1),
    'new profile11': (0x64767743, 11, 6, 0),
    'profile20': (0x64767643, 20, 6, 0),
    'enhancement hvcE': (0x68766345, 8, 6, 1),
    'enhancement avcE': (0x61766345, 9, 6, 2),
    'wrong profile8 mapping': (0x64766343, 8, 6, 1),
    'wrong compatibility': (0x64767643, 8, 6, 2),
    'unknown level': (0x64767643, 8, 0, 1),
  }.entries) {
    test('Dolby ${item.key} remains unsupported', () async {
      final v = item.value;
      await expectLater(
        inspect(
          fixture(
            track: dolbyTrack(
              type: v.$1,
              profile: v.$2,
              level: v.$3,
              compatibility: v.$4,
            ),
          ),
        ),
        throwsA(mkvError('mapping_unsupported')),
      );
    });
  }

  test(
    'accepts supported Dolby5/9 and explicit bounded block-ID association',
    () async {
      for (final profile in [5, 9]) {
        final result = await inspect(
          fixture(
            track: dolbyTrack(
              type: profile == 5 ? 0x64766343 : 0x64767643,
              profile: profile,
              compatibility: profile == 5 ? 0 : 2,
              value: 2,
              max: 2,
            ),
          ),
        );
        final mapping = result.tracks.single.blockAdditionMappings.single;
        expect(mapping.value, 2);
        expect(mapping.dolbyVisionFields['profile'], profile);
        expect(mapping.perBlockAssociationVerified, isFalse);
      }
    },
  );
  for (final v in [(1, 2), (3, 2), (2, null)]) {
    test('rejects unresolved Dolby block-ID binding $v', () async {
      await expectLater(
        inspect(
          fixture(
            track: dolbyTrack(value: v.$1, max: v.$2),
          ),
        ),
        throwsA(mkvError('mapping_association')),
      );
    });
  }

  for (final item in <String, Uint8List>{
    'unknown Segment size': Uint8List.fromList([
      ...ebmlHeader(),
      0x18,
      0x53,
      0x80,
      0x67,
      0xff,
    ]),
    'unknown eight-byte Segment size': Uint8List.fromList([
      ...ebmlHeader(),
      0x18,
      0x53,
      0x80,
      0x67,
      1,
      ...List.filled(7, 255),
    ]),
    'invalid ID then valid Segment': Uint8List.fromList([
      ...ebmlHeader(),
      0,
      ...element(0x18538067, []),
    ]),
    'reserved ID': Uint8List.fromList([...ebmlHeader(), 255, 0x80]),
    'overlong ID': Uint8List.fromList([...ebmlHeader(), 0x40, 1, 0x80]),
    'parent overrun': Uint8List.fromList([
      ...ebmlHeader(),
      0x18,
      0x53,
      0x80,
      0x67,
      0x81,
      0xae,
    ]),
    'truncated Segment body': Uint8List.sublistView(
      fixture(),
      0,
      fixture().length - 1,
    ),
    'trailing second Segment': Uint8List.fromList([
      ...fixture(),
      ...element(0x18538067, []),
    ]),
  }.entries) {
    test('strict framing refuses ${item.key} without resync', () async {
      await expectLater(
        inspect(item.value),
        throwsA(isA<VideoSaveMatroskaException>()),
      );
    });
  }
  test(
    'finds duplicate Tracks and unknown top-level metadata after Cluster',
    () async {
      await expectLater(
        inspect(fixture(afterTracks: element(0x1654ae6b, avcTrack()))),
        throwsA(mkvError('duplicate')),
      );
      await expectLater(
        inspect(fixture(afterTracks: element(0x1043a770, []))),
        throwsA(mkvError('unsupported_element')),
      );
    },
  );
  test(
    'limits allocation, elements, seeks, cumulative metadata and nesting',
    () async {
      for (final budget in [
        (1, 1024 * 1024, 65536),
        (65536, 1, 65536),
        (65536, 1024 * 1024, 1),
      ]) {
        await expectLater(
          VideoSaveMatroskaInspection.read(
            BytesRASource(fixture()),
            checkCurrent: () {},
            maxElements: budget.$1,
            maxMetadataBytes: budget.$2,
            maxSeeks: budget.$3,
          ),
          throwsA(mkvError('limit')),
        );
      }
      await expectLater(
        inspect(
          fixture(track: videoTrack('V_MPEG4/ISO/AVC', List.filled(65537, 1))),
        ),
        throwsA(mkvError('limit')),
      );
      var nested = [...text(0x45a3, 'A'), ...text(0x4487, 'B')];
      for (var i = 0; i < 13; i++) {
        nested = [...text(0x45a3, 'A'), ...element(0x67c8, nested)];
      }
      await expectLater(
        inspect(
          fixture(
            afterTracks: element(
              0x1254c367,
              element(0x7373, element(0x67c8, nested)),
            ),
          ),
        ),
        throwsA(mkvError('limit')),
      );
    },
  );
  test(
    'skips a large finite Cluster without reading or retaining payload',
    () async {
      final source = ObservedSource(fixture(clusterSize: 1024 * 1024));
      final result = await VideoSaveMatroskaInspection.read(
        source,
        checkCurrent: () {},
      );
      expect(result.skippedClusters, 1);
      expect(source.readBytes, lessThan(1024));
      expect(source.maxRead, lessThanOrEqualTo(64));
      expect(source.closed, isFalse);
    },
  );
  test('rejects a changed source length after metadata traversal', () async {
    await expectLater(
      VideoSaveMatroskaInspection.read(
        ObservedSource(fixture(), changeLength: true),
        checkCurrent: () {},
      ),
      throwsA(mkvError('changed')),
    );
  });
  test(
    'revocation during an awaited read rejects the late result permanently',
    () async {
      final entered = Completer<void>(), settle = Completer<void>();
      final source = ObservedSource(
        fixture(),
        entered: entered,
        settle: settle,
      );
      var current = true;
      final result = VideoSaveMatroskaInspection.read(
        source,
        checkCurrent: () {
          if (!current) throw StateError('account revoked');
        },
      );
      final assertion = expectLater(
        result,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'account revoked',
          ),
        ),
      );
      await entered.future;
      current = false;
      settle.complete();
      await assertion;
      expect(source.reads, 1);
      expect(source.closed, isFalse);
    },
  );
  test(
    'accepts non-minimal finite size VINT and checks SeekHead actual target',
    () async {
      List<int> seek(int position) => element(
        0x114d9b74,
        element(0x4dbb, [
          ...element(0x53ab, [0x16, 0x54, 0xae, 0x6b]),
          ...u(0x53ac, position),
        ]),
      );
      final head = seek(0);
      final body = [
        ...seek(head.length),
        ...element(0x1654ae6b, avcTrack()),
        ...element(0x1f43b675, [7, 7]),
      ];
      final result = await inspect(
        Uint8List.fromList([
          ...ebmlHeader(),
          ...element(0x18538067, body, fixedWidth: 8),
        ]),
      );
      expect(result.tracks.single.number, 1);
      expect(result.seekIndexesVerified, isFalse);
      await expectLater(
        inspect(
          Uint8List.fromList([
            ...ebmlHeader(),
            ...element(0x18538067, [
              ...head,
              ...element(0x1654ae6b, avcTrack()),
              ...element(0x1f43b675, []),
            ]),
          ]),
        ),
        throwsA(mkvError('seek_association')),
      );
    },
  );
  test(
    'requires unique track numbers and UIDs even after the first track',
    () async {
      await expectLater(
        inspect(fixture(track: [...avcTrack(), ...avcTrack()])),
        throwsA(mkvError('duplicate')),
      );
      await expectLater(
        inspect(fixture(track: [...avcTrack(), ...avcTrack(number: 2)])),
        throwsA(mkvError('duplicate')),
      );
      final valid = await inspect(
        fixture(track: [...avcTrack(), ...avcTrack(number: 2, uid: 124)]),
      );
      expect(valid.tracks.map((t) => t.number), [1, 2]);
    },
  );
  test(
    'retains FLAC private header and EAC3 missing private data as different facts',
    () async {
      final flac = [
        0x66,
        0x4c,
        0x61,
        0x43,
        0x80,
        0,
        0,
        34,
        ...List.filled(34, 0),
      ];
      for (final value in [('A_FLAC', flac), ('A_EAC3', null)]) {
        final track = element(0xae, [
          ...u(0xd7, 1),
          ...u(0x73c5, 5),
          ...u(0x83, 2),
          ...text(0x86, value.$1),
          if (value.$2 != null) ...element(0x63a2, value.$2!),
          ...element(0xe1, [...f(0xb5, 48000, 4), ...u(0x9f, 2)]),
        ]);
        final result = (await inspect(fixture(track: track))).tracks.single;
        expect(result.codecPrivate?.bytes, value.$2);
        expect(result.codecPrivateVerified, isFalse);
      }
    },
  );
  test(
    'fails closed on unsupported EBML header, tag child, cue track or CRC framing',
    () async {
      final document = fixture();
      final changed = Uint8List.fromList(document);
      final index = changed.indexOf(
        0x6d,
      ); // First byte of ASCII DocType, not a UTF8 character offset.
      changed[index] = 0x77;
      await expectLater(
        inspect(changed),
        throwsA(mkvError('header_unsupported')),
      );
      await expectLater(
        inspect(
          fixture(
            afterTracks: element(
              0x1254c367,
              element(0x7373, element(0x67c8, u(0x45a3, 0))),
            ),
          ),
        ),
        throwsA(mkvError('required_metadata')),
      );
      await expectLater(
        inspect(
          fixture(
            afterTracks: element(
              0x1c53bb6b,
              element(0xbb, [
                ...u(0xb3, 0),
                ...element(0xb7, [...u(0xf7, 99), ...u(0xf1, 0)]),
              ]),
            ),
          ),
        ),
        throwsA(mkvError('seek_association')),
      );
      await expectLater(
        inspect(
          fixture(
            track: avcTrack(
              extra: [
                ...element(0xbf, [0, 0, 0, 0]),
              ],
            ),
          ),
        ),
        throwsA(mkvError('malformed')),
      );
    },
  );
  test(
    'sanitizes source IO failures and does not close caller-owned source',
    () async {
      final source = FailLengthSource(fixture());
      await expectLater(
        VideoSaveMatroskaInspection.read(source, checkCurrent: () {}),
        throwsA(mkvError('malformed')),
      );
      expect(source.closed, isFalse);
    },
  );
}

Future<VideoSaveMatroskaInspection> inspect(Uint8List bytes) =>
    VideoSaveMatroskaInspection.read(BytesRASource(bytes), checkCurrent: () {});
Matcher mkvError(String code) =>
    isA<VideoSaveMatroskaException>().having((e) => e.code, 'code', code);
List<int> colourTrack(List<int> fields) => avcTrack(
  video: [...u(0xb0, 160), ...u(0xba, 90), ...element(0x55b0, fields)],
);
List<int> dolbyTrack({
  int type = 0x64767643,
  int profile = 8,
  int level = 6,
  int compatibility = 1,
  int? value,
  int? max,
}) {
  final bytes = List<int>.filled(24, 0)
    ..[0] = 1
    ..[2] = profile << 1
    ..[3] = (level << 3) | 5
    ..[4] = compatibility << 4;
  return videoTrack(
    profile == 9 ? 'V_MPEG4/ISO/AVC' : 'V_MPEGH/ISO/HEVC',
    profile == 9 ? [1, ...List.filled(6, 0)] : [1, ...List.filled(22, 0)],
    extra: [
      if (max != null) ...u(0x55ee, max),
      ...element(0x41e4, [
        if (value != null) ...u(0x41f0, value),
        ...u(0x41e7, type),
        ...element(0x41ed, bytes),
      ]),
    ],
  );
}

class ObservedSource extends BytesRASource {
  ObservedSource(
    super.bytes, {
    this.changeLength = false,
    this.entered,
    this.settle,
  });
  final bool changeLength;
  final Completer<void>? entered, settle;
  int readBytes = 0, maxRead = 0, reads = 0, lengthReads = 0;
  bool closed = false;
  @override
  Future<int> length() async =>
      await super.length() + (changeLength && ++lengthReads > 1 ? 1 : 0);
  @override
  Future<Uint8List> read(int count) async {
    reads++;
    readBytes += count;
    if (count > maxRead) maxRead = count;
    final bytes = await super.read(count);
    if (reads == 1 && entered != null) {
      entered!.complete();
      await settle!.future;
    }
    return bytes;
  }

  @override
  Future<void> close() async {
    closed = true;
    await super.close();
  }
}

class FailLengthSource extends ObservedSource {
  FailLengthSource(super.bytes);
  @override
  Future<int> length() async => throw Exception('input-derived private path');
}

List<int> videoTrack(String codec, List<int> private, {List<int>? extra}) =>
    element(0xae, [
      ...u(0xd7, 1),
      ...u(0x73c5, 123),
      ...u(0x83, 1),
      ...text(0x86, codec),
      ...element(0x63a2, private),
      ...element(0xe0, [...u(0xb0, 160), ...u(0xba, 90)]),
      ...?extra,
    ]);

List<int> f(int id, double value, int width) {
  final data = ByteData(width);
  if (width == 4) {
    data.setFloat32(0, value);
  } else {
    data.setFloat64(0, value);
  }
  return element(id, data.buffer.asUint8List());
}

Uint8List fixture({
  List<int>? track,
  List<int>? beforeTracks,
  List<int>? afterTracks,
  int clusterSize = 32,
}) => Uint8List.fromList([
  ...ebmlHeader(),
  ...element(0x18538067, [
    ...?beforeTracks,
    ...element(0x1654ae6b, track ?? avcTrack()),
    ...element(0x1f43b675, List.filled(clusterSize, 7)),
    ...?afterTracks,
  ]),
]);

List<int> ebmlHeader() => element(0x1a45dfa3, [
  ...u(0x4286, 1),
  ...u(0x42f7, 1),
  ...u(0x42f2, 4),
  ...u(0x42f3, 8),
  ...text(0x4282, 'matroska'),
  ...u(0x4287, 4),
  ...u(0x4285, 2),
]);
List<int> avcTrack({
  List<int>? video,
  List<int>? extra,
  int type = 1,
  int number = 1,
  int uid = 123,
}) => element(0xae, [
  ...u(0xd7, number),
  ...u(0x73c5, uid),
  ...u(0x83, type),
  ...text(0x86, 'V_MPEG4/ISO/AVC'),
  ...element(0x63a2, [1, 100, 0, 40, 255, 225, 0]),
  ...element(0xe0, video ?? [...u(0xb0, 160), ...u(0xba, 90)]),
  ...?extra,
]);
List<int> text(int id, String value) => element(id, utf8.encode(value));
List<int> u(int id, int value) {
  final bytes = <int>[];
  do {
    bytes.insert(0, value & 255);
    value >>= 8;
  } while (value != 0);
  return element(id, bytes);
}

List<int> element(int id, List<int> bytes, {int? fixedWidth}) {
  final ids = <int>[];
  do {
    ids.insert(0, id & 255);
    id >>= 8;
  } while (id != 0);
  var width = fixedWidth ?? 1;
  while (bytes.length >= (1 << (7 * width)) - 1) {
    width++;
  }
  var size = (1 << (7 * width)) | bytes.length;
  final sizes = <int>[];
  for (var i = 0; i < width; i++) {
    sizes.insert(0, size & 255);
    size >>= 8;
  }
  return [...ids, ...sizes, ...bytes];
}
