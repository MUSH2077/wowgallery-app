import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:wowgallery/plugins/video_save_iso_descriptions.dart';
import 'package:wowgallery/plugins/video_save_iso_index.dart';
import 'package:wowgallery/plugins/video_save_iso_structure.dart';

void main() {
  test('track descriptions use their own data reference table', () async {
    final bytes = isoFixtureBox('minf', [
      ...isoFixtureBox('dinf', dataReferenceFixture()),
      ...isoFixtureBox('stbl', sampleDescriptionFixture()),
    ]);
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(bytes),
      checkCurrent: () {},
    );
    final minf = (await reader.children(start: 0, end: reader.length)).single;
    final descriptions = await VideoSaveIsoTrackDescriptions.read(reader, minf);
    expect(descriptions, hasLength(1));
    expect(descriptions.single.type, 'avc1');
    expect(descriptions.single.dataReferenceIndex, 1);
    expect(descriptions.single.children.single.type, 'avcC');
    expect(descriptions.single.entry.type, 'avc1');
    expect(
      (await reader.fields(descriptions.single.entry, offset: 6, count: 2)),
      [0, 1],
    );
    expect(() => descriptions.clear(), throwsUnsupportedError);
  });
  test(
    'track descriptions cannot borrow a neighboring reference table',
    () async {
      final own = isoFixtureBox('minf', [
        ...isoFixtureBox('dinf', dataReferenceFixture()),
        ...isoFixtureBox(
          'stbl',
          sampleDescriptionFixture(dataReferenceIndex: 2),
        ),
      ]);
      final neighboringReferences = isoFixtureBox('dref', [
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        2,
        ...isoFixtureBox('url ', [0, 0, 0, 1]),
        ...isoFixtureBox('url ', [0, 0, 0, 1]),
      ]);
      final neighbor = isoFixtureBox('minf', [
        ...isoFixtureBox('dinf', neighboringReferences),
        ...isoFixtureBox('stbl', sampleDescriptionFixture()),
      ]);
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(Uint8List.fromList([...own, ...neighbor])),
        checkCurrent: () {},
      );
      final containers = await reader.children(start: 0, end: reader.length);
      await expectLater(
        VideoSaveIsoTrackDescriptions.read(reader, containers.first),
        throwsA(isoError('data_reference_index')),
      );
    },
  );
  test('track descriptions refuse an empty description table', () async {
    final bytes = isoFixtureBox('minf', [
      ...isoFixtureBox('dinf', dataReferenceFixture()),
      ...isoFixtureBox('stbl', isoFixtureBox('stsd', [0, 0, 0, 0, 0, 0, 0, 0])),
    ]);
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(bytes),
      checkCurrent: () {},
    );
    final minf = (await reader.children(start: 0, end: reader.length)).single;
    await expectLater(
      VideoSaveIsoTrackDescriptions.read(reader, minf),
      throwsA(isoError('track_structure')),
    );
  });
  test('track descriptions refuse reference index zero', () async {
    final bytes = trackDescriptionFixture(
      descriptions: sampleDescriptionFixture(dataReferenceIndex: 0),
    );
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(bytes),
      checkCurrent: () {},
    );
    final minf = (await reader.children(start: 0, end: reader.length)).single;
    await expectLater(
      VideoSaveIsoTrackDescriptions.read(reader, minf),
      throwsA(isoError('data_reference_index')),
    );
  });
  test('track descriptions refuse an empty reference table', () async {
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(
        trackDescriptionFixture(references: dataReferenceFixture(count: 0)),
      ),
      checkCurrent: () {},
    );
    final minf = (await reader.children(start: 0, end: reader.length)).single;
    await expectLater(
      VideoSaveIsoTrackDescriptions.read(reader, minf),
      throwsA(isoError('data_reference_index')),
    );
  });
  test('track descriptions inspect an invalid later reference index', () async {
    final first = sampleDescriptionFixture();
    final later = sampleDescriptionFixture(dataReferenceIndex: 2);
    final descriptions = isoFixtureBox('stsd', [
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      2,
      ...first.sublist(16),
      ...later.sublist(16),
    ]);
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(trackDescriptionFixture(descriptions: descriptions)),
      checkCurrent: () {},
    );
    final minf = (await reader.children(start: 0, end: reader.length)).single;
    await expectLater(
      VideoSaveIsoTrackDescriptions.read(reader, minf),
      throwsA(isoError('data_reference_index')),
    );
  });
  test(
    'track descriptions accept index two in their own two-entry table',
    () async {
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(
          trackDescriptionFixture(
            descriptions: sampleDescriptionFixture(dataReferenceIndex: 2),
            references: dataReferenceFixture(count: 2),
          ),
        ),
        checkCurrent: () {},
      );
      final minf = (await reader.children(start: 0, end: reader.length)).single;
      final descriptions = await VideoSaveIsoTrackDescriptions.read(
        reader,
        minf,
      );
      expect(descriptions.single.dataReferenceIndex, 2);
    },
  );
  for (final failure in [
    'duplicate-information',
    'duplicate-description',
    'missing-reference',
    'missing-description',
  ]) {
    test('track descriptions refuse $failure containers', () async {
      final information = isoFixtureBox('dinf', [
        if (failure != 'missing-reference') ...dataReferenceFixture(),
      ]);
      final table = isoFixtureBox('stbl', [
        if (failure != 'missing-description') ...sampleDescriptionFixture(),
        if (failure == 'duplicate-description') ...sampleDescriptionFixture(),
      ]);
      final bytes = isoFixtureBox('minf', [
        ...information,
        ...table,
        if (failure == 'duplicate-information') ...information,
      ]);
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final minf = (await reader.children(start: 0, end: reader.length)).single;
      await expectLater(
        VideoSaveIsoTrackDescriptions.read(reader, minf),
        throwsA(isoError('track_structure')),
      );
    });
  }
  test(
    'track descriptions refuse a foreign media-information container',
    () async {
      final bytes = trackDescriptionFixture();
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final foreign = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final minf = (await foreign.children(
        start: 0,
        end: foreign.length,
      )).single;
      await expectLater(
        VideoSaveIsoTrackDescriptions.read(reader, minf),
        throwsA(isoError('foreign')),
      );
    },
  );
  test(
    'track descriptions preserve revocation before adopting their reference',
    () async {
      final revoked = StateError('track description source revoked');
      var armed = false, current = true;
      late final CountingBytesSource source;
      source = CountingBytesSource(
        trackDescriptionFixture(),
        onRead: () {
          if (armed &&
              source.reads.last.first == 40 &&
              source.reads.last.last == 4) {
            current = false;
          }
        },
      );
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {
          if (!current) throw revoked;
        },
      );
      final minf = (await reader.children(start: 0, end: reader.length)).single;
      armed = true;
      await expectLater(
        VideoSaveIsoTrackDescriptions.read(reader, minf),
        throwsA(same(revoked)),
      );
      expect(
        source.reads.any((read) => read.first == 40 && read.last == 4),
        isTrue,
      );
    },
  );
  test('owned child inspection stays inside its actual parent', () async {
    final bytes = isoFixtureBox('minf', [
      ...isoFixtureBox('dinf', dataReferenceFixture()),
    ]);
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(bytes),
      checkCurrent: () {},
    );
    final parent = (await reader.children(start: 0, end: reader.length)).single;
    final children = await reader.childrenOf(parent);
    expect(children, hasLength(1));
    expect(children.single.type, 'dinf');
    expect(children.single.headerOffset, 8);
    final entries = await reader.childrenOf(children.single);
    expect(entries.single.type, 'dref');
    expect(entries.single.headerOffset, 16);
    expect(() => children.clear(), throwsUnsupportedError);
  });
  test(
    'owned child inspection refuses copied and foreign parent metadata',
    () async {
      final bytes = isoFixtureBox('minf', [
        ...isoFixtureBox('dinf', dataReferenceFixture()),
      ]);
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final foreignReader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final owned = (await reader.children(
        start: 0,
        end: reader.length,
      )).single;
      final foreign = (await foreignReader.children(
        start: 0,
        end: foreignReader.length,
      )).single;
      final copied = VideoSaveIsoBox(
        owned.type,
        owned.headerOffset,
        owned.boxSize,
        owned.dataOffset,
      );
      for (final parent in [copied, foreign]) {
        await expectLater(
          reader.childrenOf(parent),
          throwsA(isoError('foreign')),
        );
      }
    },
  );
  test('owned child inspection skips only its bounded fixed fields', () async {
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(dataReferenceFixture()),
      checkCurrent: () {},
    );
    final parent = (await reader.children(start: 0, end: reader.length)).single;
    final children = await reader.childrenOf(parent, offset: 8);
    expect(children.single.type, 'url ');
    expect(children.single.headerOffset, 16);
    expect(await reader.childrenOf(parent, offset: 20), isEmpty);
  });
  for (final offset in [-8, 21]) {
    test('owned child inspection refuses out-of-body offset $offset', () async {
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(dataReferenceFixture()),
        checkCurrent: () {},
      );
      final parent = (await reader.children(
        start: 0,
        end: reader.length,
      )).single;
      await expectLater(
        reader.childrenOf(parent, offset: offset),
        throwsA(isoError('bounds')),
      );
    });
  }
  test(
    'sample description retains actual child bounds and data reference',
    () async {
      final source = CountingBytesSource(sampleDescriptionFixture());
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final stsd = (await reader.children(start: 0, end: reader.length)).single;
      final descriptions = await VideoSaveIsoSampleDescriptions.read(
        reader,
        stsd,
      );
      expect(descriptions, hasLength(1));
      final entry = descriptions.single;
      expect(entry.type, 'avc1');
      expect(entry.dataReferenceIndex, 1);
      expect(entry.children.map((box) => box.type), ['avcC']);
      expect(entry.children.single.headerOffset, 102);
      expect(await reader.fields(entry.children.single, offset: 0, count: 4), [
        1,
        100,
        0,
        31,
      ]);
      expect(() => descriptions.clear(), throwsUnsupportedError);
      expect(() => entry.children.clear(), throwsUnsupportedError);
      expect(source.reads.every((read) => read.last <= 78), isTrue);
    },
  );
  test(
    'sample descriptions refuse an encryption marker after a clear entry',
    () async {
      final original = sampleDescriptionFixture();
      final laterEntry = Uint8List.fromList(original.sublist(16));
      laterEntry.setRange(4, 8, 'encv'.codeUnits);
      final bytes = Uint8List.fromList([...original, ...laterEntry]);
      ByteData.sublistView(bytes)
        ..setUint32(0, bytes.length)
        ..setUint32(12, 2);
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final stsd = (await reader.children(start: 0, end: reader.length)).single;
      await expectLater(
        VideoSaveIsoSampleDescriptions.read(reader, stsd),
        throwsA(isoError('encrypted')),
      );
    },
  );
  test('sample descriptions accept version-zero AAC entry framing', () async {
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(audioSampleDescriptionFixture()),
      checkCurrent: () {},
    );
    final stsd = (await reader.children(start: 0, end: reader.length)).single;
    final descriptions = await VideoSaveIsoSampleDescriptions.read(
      reader,
      stsd,
    );
    expect(descriptions, hasLength(1));
    expect(descriptions.single.type, 'mp4a');
    expect(descriptions.single.dataReferenceIndex, 1);
    expect(descriptions.single.children.single.type, 'esds');
    expect(descriptions.single.children.single.headerOffset, 52);
  });
  for (final type in [
    'avc3',
    'hvc1',
    'hev1',
    'av01',
    'dva1',
    'dvav',
    'dvh1',
    'dvhe',
    'dav1',
  ]) {
    test(
      'sample description retains the owned $type visual entry framing only',
      () async {
        final bytes = sampleDescriptionFixture()
          ..setRange(20, 24, type.codeUnits);
        final reader = await VideoSaveIsoBoxReader.open(
          BytesRASource(bytes),
          checkCurrent: () {},
        );
        final box = (await reader.children(
          start: 0,
          end: reader.length,
        )).single;
        final entry = (await VideoSaveIsoSampleDescriptions.read(
          reader,
          box,
        )).single;
        expect(entry.entry.type, type);
        expect(entry.children.single.headerOffset, 102);
        expect(await reader.fields(entry.entry, offset: 6, count: 2), [0, 1]);
      },
    );
  }
  for (final type in ['fLaC', 'ec-3']) {
    test(
      'sample description retains the owned $type version-zero audio framing only',
      () async {
        final bytes = audioSampleDescriptionFixture()
          ..setRange(20, 24, type.codeUnits);
        final reader = await VideoSaveIsoBoxReader.open(
          BytesRASource(bytes),
          checkCurrent: () {},
        );
        final box = (await reader.children(
          start: 0,
          end: reader.length,
        )).single;
        final entry = (await VideoSaveIsoSampleDescriptions.read(
          reader,
          box,
        )).single;
        expect(entry.entry.type, type);
        expect(entry.children.single.headerOffset, 52);
      },
    );
  }
  for (final offset in [24, 34, 36, 44, 46]) {
    test(
      'audio description refuses nonzero reserved field at $offset',
      () async {
        final bytes = audioSampleDescriptionFixture()..[offset] = 1;
        final reader = await VideoSaveIsoBoxReader.open(
          BytesRASource(bytes),
          checkCurrent: () {},
        );
        final box = (await reader.children(
          start: 0,
          end: reader.length,
        )).single;
        await expectLater(
          VideoSaveIsoSampleDescriptions.read(reader, box),
          throwsA(isoError('description_unsupported')),
        );
      },
    );
  }
  test(
    'sample description child offsets include an extended entry header',
    () async {
      final original = sampleDescriptionFixture();
      final large = ByteData(16)
        ..setUint32(0, 1)
        ..setUint32(4, 0x61766331)
        ..setUint64(8, original.length - 16 + 8);
      final bytes = Uint8List.fromList([
        ...original.sublist(0, 16),
        ...large.buffer.asUint8List(),
        ...original.sublist(24),
      ]);
      ByteData.sublistView(bytes).setUint32(0, bytes.length);
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final stsd = (await reader.children(start: 0, end: reader.length)).single;
      final result = await VideoSaveIsoSampleDescriptions.read(reader, stsd);
      expect(result.single.dataReferenceIndex, 1);
      expect(result.single.children.single.headerOffset, 110);
    },
  );
  for (final failure in ['version', 'flags', 'count', 'codec', 'short-entry']) {
    test(
      'sample description refuses $failure instead of returning metadata',
      () async {
        var bytes = sampleDescriptionFixture();
        final data = ByteData.sublistView(bytes);
        switch (failure) {
          case 'version':
            data.setUint8(8, 1);
          case 'flags':
            data.setUint8(11, 1);
          case 'count':
            data.setUint32(12, 2);
          case 'codec':
            bytes.setRange(20, 24, 'zzzz'.codeUnits);
          case 'short-entry':
            bytes = Uint8List.fromList(bytes.sublist(0, 101));
            ByteData.sublistView(bytes)
              ..setUint32(0, 101)
              ..setUint32(16, 85);
        }
        final reader = await VideoSaveIsoBoxReader.open(
          BytesRASource(bytes),
          checkCurrent: () {},
        );
        final stsd = (await reader.children(
          start: 0,
          end: reader.length,
        )).single;
        await expectLater(
          VideoSaveIsoSampleDescriptions.read(reader, stsd),
          throwsA(
            isoError(
              failure == 'short-entry'
                  ? 'bounds'
                  : failure == 'count'
                  ? 'description_structure'
                  : 'description_unsupported',
            ),
          ),
        );
      },
    );
  }
  for (final version in [1, 2]) {
    test(
      'sample description refuses unsupported audio extension $version',
      () async {
        final bytes = audioSampleDescriptionFixture();
        ByteData.sublistView(bytes).setUint16(32, version);
        final reader = await VideoSaveIsoBoxReader.open(
          BytesRASource(bytes),
          checkCurrent: () {},
        );
        final stsd = (await reader.children(
          start: 0,
          end: reader.length,
        )).single;
        await expectLater(
          VideoSaveIsoSampleDescriptions.read(reader, stsd),
          throwsA(isoError('description_unsupported')),
        );
      },
    );
  }
  test(
    'sample descriptions consume the existing shared field budget',
    () async {
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(sampleDescriptionFixture()),
        checkCurrent: () {},
        maxFieldBytes: 85,
      );
      final stsd = (await reader.children(start: 0, end: reader.length)).single;
      await expectLater(
        VideoSaveIsoSampleDescriptions.read(reader, stsd),
        throwsA(isoError('limit')),
      );
    },
  );
  test(
    'sample descriptions preserve revocation during an awaited entry read',
    () async {
      final revoked = StateError('descriptor source revoked');
      var armed = false, current = true;
      late final CountingBytesSource gated;
      gated = CountingBytesSource(
        sampleDescriptionFixture(),
        onRead: () {
          if (armed && gated.reads.last.last == 78) current = false;
        },
      );
      final reader = await VideoSaveIsoBoxReader.open(
        gated,
        checkCurrent: () {
          if (!current) throw revoked;
        },
      );
      final stsd = (await reader.children(start: 0, end: reader.length)).single;
      armed = true;
      await expectLater(
        VideoSaveIsoSampleDescriptions.read(reader, stsd),
        throwsA(same(revoked)),
      );
      expect(gated.reads.any((read) => read.last == 78), isTrue);
    },
  );
  test(
    'data references retain explicitly self-contained entry framing',
    () async {
      final bytes = dataReferenceFixture();
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: reader.length)).single;
      final references = await VideoSaveIsoDataReferences.read(reader, box);
      expect(references, hasLength(1));
      expect(references.single.type, 'url ');
      expect(references.single.headerOffset, 16);
      expect(references.single.dataOffset, 24);
      expect(() => references.clear(), throwsUnsupportedError);
    },
  );
  test('data references refuse an external entry after a local one', () async {
    final bytes = isoFixtureBox('dref', [
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      2,
      ...isoFixtureBox('url ', [0, 0, 0, 1]),
      ...isoFixtureBox('url ', [
        0,
        0,
        0,
        0,
        ...'https://example.invalid/media.mp4\x00'.codeUnits,
      ]),
    ]);
    final source = CountingBytesSource(bytes);
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
    );
    final box = (await reader.children(start: 0, end: reader.length)).single;
    await expectLater(
      VideoSaveIsoDataReferences.read(reader, box),
      throwsA(isoError('data_reference_unsupported')),
    );
    expect(source.reads.every((read) => read.last <= 8), isTrue);
  });
  for (final failure in [
    'table-version',
    'table-flags',
    'count',
    'empty-flag',
    'entry-version',
    'extra-flag',
    'alias',
    'location',
  ]) {
    test('data references refuse $failure without positive evidence', () async {
      var bytes = dataReferenceFixture();
      final data = ByteData.sublistView(bytes);
      switch (failure) {
        case 'table-version':
          data.setUint8(8, 1);
        case 'table-flags':
          data.setUint8(11, 1);
        case 'count':
          data.setUint32(12, 2);
        case 'empty-flag':
          data.setUint32(24, 0);
        case 'entry-version':
          data.setUint32(24, 0x01000001);
        case 'extra-flag':
          data.setUint32(24, 3);
        case 'alias':
          bytes.setRange(20, 24, 'alis'.codeUnits);
        case 'location':
          bytes = Uint8List.fromList([...bytes, 0]);
          ByteData.sublistView(bytes)
            ..setUint32(0, 29)
            ..setUint32(16, 13);
      }
      final reader = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: reader.length)).single;
      await expectLater(
        VideoSaveIsoDataReferences.read(reader, box),
        throwsA(
          isoError(
            failure == 'count'
                ? 'data_reference_structure'
                : 'data_reference_unsupported',
          ),
        ),
      );
    });
  }
  test('data reference table offsets include an extended header', () async {
    final original = dataReferenceFixture();
    final header = ByteData(16)
      ..setUint32(0, 1)
      ..setUint32(4, 0x64726566)
      ..setUint64(8, 36);
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(
        Uint8List.fromList([
          ...header.buffer.asUint8List(),
          ...original.sublist(8),
        ]),
      ),
      checkCurrent: () {},
    );
    final box = (await reader.children(start: 0, end: reader.length)).single;
    final references = await VideoSaveIsoDataReferences.read(reader, box);
    expect(references.single.headerOffset, 24);
    expect(references.single.dataOffset, 32);
  });
  test('data references consume the shared metadata budget', () async {
    final reader = await VideoSaveIsoBoxReader.open(
      BytesRASource(dataReferenceFixture()),
      checkCurrent: () {},
      maxFieldBytes: 11,
    );
    final box = (await reader.children(start: 0, end: reader.length)).single;
    await expectLater(
      VideoSaveIsoDataReferences.read(reader, box),
      throwsA(isoError('limit')),
    );
  });
  test('data references preserve revocation during the marker read', () async {
    final revoked = StateError('data reference source revoked');
    var armed = false, current = true;
    late final CountingBytesSource source;
    source = CountingBytesSource(
      dataReferenceFixture(),
      onRead: () {
        if (armed &&
            source.reads.last.first == 24 &&
            source.reads.last.last == 4) {
          current = false;
        }
      },
    );
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {
        if (!current) throw revoked;
      },
    );
    final box = (await reader.children(start: 0, end: reader.length)).single;
    armed = true;
    await expectLater(
      VideoSaveIsoDataReferences.read(reader, box),
      throwsA(same(revoked)),
    );
    expect(
      source.reads.any((read) => read.first == 24 && read.last == 4),
      isTrue,
    );
  });
  test(
    'segment index returns actual byte extents and exact clock units',
    () async {
      final source = BytesRASource(indexFixture());
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: 56)).single;
      final index = await VideoSaveIsoSegmentIndex.read(reader, box);
      expect(
        [index.referenceId, index.timescale, index.earliestPresentationTime],
        [7, 1000, 0],
      );
      expect(
        index.references.map(
          (r) => [
            r.start,
            r.end,
            r.duration,
            r.startsWithSap,
            r.sapType,
            r.sapDeltaTime,
          ],
        ),
        [
          [60, 76, 1000, true, 1, 0],
          [76, 100, 2000, true, 0, 0],
        ],
      );
      expect(index.duration, 3000);
      expect(() => index.references.clear(), throwsUnsupportedError);
    },
  );
  test('version-one index preserves 64-bit times and offsets', () async {
    final bytes = indexVersionOneFixture();
    final index = await readIndex(bytes);
    expect(index.earliestPresentationTime, 4294967419);
    expect(index.references.map((r) => [r.start, r.end]), [
      [68, 84],
      [84, 108],
    ]);
    expect(index.duration, 3000);
  });
  test(
    'an empty index retains zero coverage rather than inventing a segment',
    () async {
      final bytes = indexFixture();
      ByteData.sublistView(bytes)
        ..setUint32(0, 32)
        ..setUint32(24, 0)
        ..setUint16(30, 0);
      final index = await readIndex(Uint8List.sublistView(bytes, 0, 32));
      expect(index.references, isEmpty);
      expect(index.duration, 0);
    },
  );
  final invalidIndexes = <String, (String, void Function(ByteData))>{
    'unknown version': ('index_unsupported', (d) => d.setUint8(8, 2)),
    'unknown flags': ('index_unsupported', (d) => d.setUint8(11, 1)),
    'zero clock': ('index_structure', (d) => d.setUint32(16, 0)),
    'reserved value': ('index_structure', (d) => d.setUint16(28, 1)),
    'missing table entry': ('index_structure', (d) => d.setUint16(30, 3)),
    'unclaimed table entry': ('index_structure', (d) => d.setUint16(30, 1)),
    'unexpected trailing field': ('index_structure', (d) => d.setUint32(0, 60)),
    'excessive count': ('limit', (d) => d.setUint16(30, 16385)),
    'hierarchical reference': (
      'index_unsupported',
      (d) => d.setUint32(32, 0x80000010),
    ),
    'empty reference': ('index_bounds', (d) => d.setUint32(32, 0)),
    'reference beyond object': ('index_bounds', (d) => d.setUint32(44, 25)),
    'offset beyond object': ('index_bounds', (d) => d.setUint32(24, 100)),
    'different box type': (
      'index_structure',
      (d) => d.setUint32(4, 0x66726565),
    ),
  };
  for (final invalid in invalidIndexes.entries) {
    test('segment index refuses ${invalid.key}', () async {
      final bytes = indexFixture();
      invalid.value.$2(ByteData.sublistView(bytes));
      await expectLater(readIndex(bytes), throwsA(isoError(invalid.value.$1)));
    });
  }
  for (final offset in [20, 28]) {
    test('unsafe 64-bit index value at $offset is refused', () async {
      final bytes = indexVersionOneFixture();
      ByteData.sublistView(bytes).setUint32(offset, 0x200000);
      await expectLater(readIndex(bytes), throwsA(isoError('index_bounds')));
    });
  }
  test('overflowing presentation end is refused without rounding', () async {
    final bytes = indexVersionOneFixture();
    ByteData.sublistView(bytes).setUint64(20, 9007199254740990);
    await expectLater(readIndex(bytes), throwsA(isoError('index_bounds')));
  });
  test(
    'large index tables use bounded reads without reading media payload',
    () async {
      const count = 1025, boxSize = 32 + count * 12;
      final bytes = Uint8List(boxSize + count);
      final data = ByteData.sublistView(bytes)
        ..setUint32(0, boxSize)
        ..setUint32(4, 0x73696478)
        ..setUint32(12, 7)
        ..setUint32(16, 30000)
        ..setUint16(30, count);
      for (var i = 0; i < count; i++) {
        data
          ..setUint32(32 + i * 12, 1)
          ..setUint32(36 + i * 12, 3);
      }
      final source = CountingBytesSource(bytes);
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: boxSize)).single;
      final index = await VideoSaveIsoSegmentIndex.read(reader, box);
      expect(index.references, hasLength(count));
      expect(index.references.first.start, boxSize);
      expect(index.references.last.end, bytes.length);
      expect(index.duration, 3075);
      expect(index.timescale, 30000);
      expect(
        source.reads.every((r) => r[1] <= 12288 && r[0] + r[1] <= boxSize),
        isTrue,
      );
    },
  );
  test('segment index shares the reader metadata budget', () async {
    final source = CountingBytesSource(indexFixture());
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
      maxFieldBytes: 28,
    );
    final box = (await reader.children(start: 0, end: 56)).single;
    await expectLater(
      VideoSaveIsoSegmentIndex.read(reader, box),
      throwsA(isoError('limit')),
    );
    expect(source.reads.every((r) => r[0] + r[1] <= 32), isTrue);
  });
  test('a cancelled index read returns no metadata', () async {
    var current = true, active = false;
    final source = CountingBytesSource(
      indexFixture(),
      onRead: () {
        if (active) current = false;
      },
    );
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {
        if (!current) throw StateError('fixture_revoked');
      },
    );
    final box = (await reader.children(start: 0, end: 56)).single;
    active = true;
    await expectLater(
      VideoSaveIsoSegmentIndex.read(reader, box),
      throwsStateError,
    );
  });
  test(
    'metadata fields are read inside an owned box without changing input',
    () async {
      final source = BytesRASource(
        Uint8List.fromList([
          0,
          0,
          0,
          16,
          102,
          116,
          121,
          112,
          105,
          115,
          111,
          109,
          0,
          0,
          0,
          0,
        ]),
      );
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: 16)).single;
      final brand = await reader.fields(box, offset: 0, count: 4);
      expect(brand, [105, 115, 111, 109]);
      brand[0] = 0;
      expect(await reader.fields(box, offset: 0, count: 4), [
        105,
        115,
        111,
        109,
      ]);
    },
  );
  test('foreign and copied boxes cannot access a reader source', () async {
    final source = CountingBytesSource(fieldFixture());
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
    );
    final box = (await reader.children(start: 0, end: 16)).single;
    final other = await VideoSaveIsoBoxReader.open(
      BytesRASource(fieldFixture()),
      checkCurrent: () {},
    );
    final foreign = (await other.children(start: 0, end: 16)).single;
    final copy = VideoSaveIsoBox(
      box.type,
      box.headerOffset,
      box.boxSize,
      box.dataOffset,
    );
    final reads = source.reads.length;
    for (final unowned in [foreign, copy]) {
      await expectLater(
        reader.fields(unowned, offset: 0, count: 1),
        throwsA(isoError('foreign')),
      );
    }
    expect(source.reads, hasLength(reads));
    expect(await reader.fields(box, offset: 0, count: 4), [1, 2, 3, 4]);
  });
  for (final range in [(-1, 1), (0, -1), (9, 0), (7, 2)]) {
    test('field range $range cannot read a header or sibling', () async {
      final source = CountingBytesSource(fieldFixture());
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: 16)).single;
      final reads = source.reads.length;
      await expectLater(
        reader.fields(box, offset: range.$1, count: range.$2),
        throwsA(isoError('bounds')),
      );
      expect(source.reads, hasLength(reads));
      await expectLater(
        reader.fields(box, offset: 0, count: 1),
        throwsA(isoError('closed')),
      );
    });
  }
  test(
    'oversized field reads stop before allocating or reading the body',
    () async {
      final bytes = Uint8List(65545);
      ByteData.sublistView(bytes)
        ..setUint32(0, bytes.length)
        ..setUint32(4, 0x66747970);
      final source = CountingBytesSource(bytes);
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: bytes.length)).single;
      final reads = source.reads.length;
      await expectLater(
        reader.fields(box, offset: 0, count: 65537),
        throwsA(isoError('limit')),
      );
      expect(source.reads, hasLength(reads));
    },
  );
  test('repeated fields share one bounded metadata budget', () async {
    final source = CountingBytesSource(fieldFixture());
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
      maxFieldBytes: 3,
    );
    final box = (await reader.children(start: 0, end: 16)).single;
    expect(await reader.fields(box, offset: 0, count: 2), [1, 2]);
    final reads = source.reads.length;
    await expectLater(
      reader.fields(box, offset: 2, count: 2),
      throwsA(isoError('limit')),
    );
    expect(source.reads, hasLength(reads));
  });
  for (final point in ['read', 'seek', 'length']) {
    test('field revocation during $point cannot return bytes', () async {
      var active = false, current = true;
      void revoke() {
        if (active) current = false;
      }

      final source = CountingBytesSource(
        fieldFixture(),
        onRead: point == 'read' ? revoke : null,
        onSeek: point == 'seek' ? revoke : null,
        onLength: point == 'length' ? revoke : null,
      );
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {
          if (!current) throw StateError('fixture_revoked');
        },
      );
      final box = (await reader.children(start: 0, end: 16)).single;
      active = true;
      await expectLater(
        reader.fields(box, offset: 0, count: 1),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'fixture_revoked',
          ),
        ),
      );
    });
  }
  test('a field read cannot return after the object length changes', () async {
    var active = false;
    late final CountingBytesSource source;
    source = CountingBytesSource(
      fieldFixture(),
      onRead: () {
        if (active) source.reportedLength = 17;
      },
    );
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
    );
    final box = (await reader.children(start: 0, end: 16)).single;
    active = true;
    await expectLater(
      reader.fields(box, offset: 0, count: 1),
      throwsA(isoError('changed')),
    );
  });
  test('queued fields serialize their source cursor', () async {
    final source = GatedFieldSource(fieldFixture());
    addTearDown(() {
      if (!source.gate.isCompleted) source.gate.complete();
    });
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
    );
    final box = (await reader.children(start: 0, end: 16)).single;
    source.active = true;
    final first = reader.fields(box, offset: 0, count: 4);
    await source.started.future.timeout(const Duration(seconds: 2));
    var secondDone = false;
    final second = reader.fields(box, offset: 4, count: 4).then((bytes) {
      secondDone = true;
      return bytes;
    });
    await Future<void>.delayed(Duration.zero);
    expect(secondDone, isFalse);
    source.gate.complete();
    expect(await first, [1, 2, 3, 4]);
    expect(await second, [5, 6, 7, 8]);
  });
  test(
    'revocation rejects both a suspended field and its queued successor',
    () async {
      var current = true;
      final source = GatedFieldSource(fieldFixture());
      addTearDown(() {
        if (!source.gate.isCompleted) source.gate.complete();
      });
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {
          if (!current) throw StateError('fixture_revoked');
        },
      );
      final box = (await reader.children(start: 0, end: 16)).single;
      source.active = true;
      final first = expectLater(
        reader.fields(box, offset: 0, count: 4),
        throwsStateError,
      );
      await source.started.future.timeout(const Duration(seconds: 2));
      final reads = source.reads.length;
      final second = expectLater(
        reader.fields(box, offset: 4, count: 4),
        throwsStateError,
      );
      current = false;
      source.gate.complete();
      await Future.wait([first, second]);
      expect(source.reads, hasLength(reads));
    },
  );
  test(
    'a size change before returning invalidates the structural result',
    () async {
      late final CountingBytesSource source;
      source = CountingBytesSource(
        Uint8List.fromList([
          0,
          0,
          0,
          16,
          109,
          100,
          97,
          116,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
        ]),
        onRead: () => source.reportedLength = 24,
      );
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      await expectLater(
        reader.children(start: 0, end: 16),
        throwsA(
          isA<VideoSaveIsoException>().having((e) => e.code, 'code', 'changed'),
        ),
      );
    },
  );
  test('concurrent parent reads serialize the shared source cursor', () async {
    final source = GatedBytesSource(
      Uint8List.fromList([
        0,
        0,
        0,
        8,
        102,
        114,
        101,
        101,
        0,
        0,
        0,
        8,
        109,
        100,
        97,
        116,
      ]),
    );
    addTearDown(() {
      if (!source.gate.isCompleted) source.gate.complete();
    });
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
    );
    final first = reader.children(start: 0, end: 8);
    var secondDone = false;
    final second = reader.children(start: 8, end: 16).then((result) {
      secondDone = true;
      return result;
    });
    await source.started.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(Duration.zero);
    expect(source.reads, hasLength(1));
    expect(secondDone, isFalse);
    source.gate.complete();
    expect((await first).single.type, 'free');
    expect((await second).single.type, 'mdat');
  });
  test(
    'bounded ISO reader returns actual box extents without reading payload',
    () async {
      final source = CountingBytesSource(
        Uint8List.fromList([
          0,
          0,
          0,
          16,
          102,
          116,
          121,
          112,
          105,
          115,
          111,
          109,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          8,
          109,
          100,
          97,
          116,
        ]),
      );
      addTearDown(source.close);
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final boxes = await reader.children(start: 0, end: 24);
      expect(
        boxes
            .map((b) => [b.type, b.headerOffset, b.boxSize, b.dataOffset])
            .toList(),
        [
          ['ftyp', 0, 16, 8],
          ['mdat', 16, 8, 24],
        ],
      );
      expect(source.reads, isNotEmpty);
      expect(
        source.reads.every(
          (r) => r[0] + r[1] <= 8 || r[0] >= 16 && r[0] + r[1] <= 24,
        ),
        isTrue,
      );
      expect(
        source.reads.fold<int>(0, (sum, r) => sum + r[1]),
        lessThanOrEqualTo(32),
      );
    },
  );
  test(
    'size-zero boxes end at their parent rather than the file end',
    () async {
      final source = CountingBytesSource(
        Uint8List.fromList([
          0,
          0,
          0,
          24,
          109,
          111,
          111,
          118,
          0,
          0,
          0,
          0,
          102,
          114,
          101,
          101,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          8,
          109,
          100,
          97,
          116,
        ]),
      );
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final child = (await reader.children(start: 8, end: 24)).single;
      expect(
        [child.type, child.headerOffset, child.boxSize, child.dataOffset],
        ['free', 8, 16, 16],
      );
      expect((await reader.children(start: 24, end: 32)).single.type, 'mdat');
    },
  );
  test(
    'large media boxes require only their bounded extended header',
    () async {
      final source = HeaderOnlySource();
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {},
      );
      final box = (await reader.children(start: 0, end: source.size)).single;
      expect(
        [box.type, box.boxSize, box.dataOffset],
        ['mdat', 5 * 1024 * 1024 * 1024, 16],
      );
      expect(source.bytesRead, 16);
    },
  );
  for (final entry in <String, List<int>>{
    'undersized': [0, 0, 0, 2, 102, 114, 101, 101],
    'past-file': [0, 0, 0, 64, 102, 114, 101, 101],
    'truncated-header': [0, 0, 0],
    'trailing-fragment': [0, 0, 0, 8, 109, 100, 97, 116, 0, 0, 0],
    'undersized-large': [
      0,
      0,
      0,
      1,
      102,
      114,
      101,
      101,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      8,
    ],
  }.entries) {
    test(
      'malformed ${entry.key} cannot be accepted or skipped after failure',
      () async {
        final source = BytesRASource(Uint8List.fromList(entry.value));
        final reader = await VideoSaveIsoBoxReader.open(
          source,
          checkCurrent: () {},
        );
        await expectLater(
          reader.children(start: 0, end: entry.value.length),
          throwsA(isA<VideoSaveIsoException>()),
        );
        await expectLater(
          reader.children(start: 0, end: 0),
          throwsA(
            isA<VideoSaveIsoException>().having(
              (e) => e.code,
              'code',
              'closed',
            ),
          ),
        );
      },
    );
  }
  test('a child cannot extend into a sibling outside the parent', () async {
    final source = BytesRASource(
      Uint8List.fromList([
        0,
        0,
        0,
        16,
        102,
        114,
        101,
        101,
        0,
        0,
        0,
        8,
        109,
        100,
        97,
        116,
      ]),
    );
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
    );
    await expectLater(
      reader.children(start: 0, end: 8),
      throwsA(isA<VideoSaveIsoException>()),
    );
  });
  test('box limits stop before an excessive header is read', () async {
    final source = CountingBytesSource(
      Uint8List.fromList([
        for (var i = 0; i < 3; i++) ...[0, 0, 0, 8, 102, 114, 101, 101],
      ]),
    );
    final reader = await VideoSaveIsoBoxReader.open(
      source,
      checkCurrent: () {},
      maxBoxes: 2,
    );
    await expectLater(
      reader.children(start: 0, end: 24),
      throwsA(
        isA<VideoSaveIsoException>().having((e) => e.code, 'code', 'limit'),
      ),
    );
    expect(source.reads.every((r) => r[0] + r[1] <= 16), isTrue);
  });
  for (final point in ['read', 'seek']) {
    test('revocation during $point cannot become successful EOF', () async {
      var current = true;
      final source = CountingBytesSource(
        Uint8List.fromList([0, 0, 0, 8, 102, 114, 101, 101]),
        onRead: point == 'read' ? () => current = false : null,
        onSeek: point == 'seek' ? () => current = false : null,
      );
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: () {
          if (!current) throw StateError('fixture_revoked');
        },
      );
      await expectLater(
        reader.children(start: 0, end: 8),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'fixture_revoked',
          ),
        ),
      );
    });
  }
}

Uint8List trackDescriptionFixture({
  Uint8List? descriptions,
  Uint8List? references,
}) => isoFixtureBox('minf', [
  ...isoFixtureBox('dinf', references ?? dataReferenceFixture()),
  ...isoFixtureBox('stbl', descriptions ?? sampleDescriptionFixture()),
]);

Uint8List dataReferenceFixture({int count = 1}) {
  final header = ByteData(8)..setUint32(4, count);
  return isoFixtureBox('dref', [
    ...header.buffer.asUint8List(),
    for (var index = 0; index < count; index++)
      ...isoFixtureBox('url ', [0, 0, 0, 1]),
  ]);
}

Uint8List isoFixtureBox(String type, List<int> payload) {
  final result = Uint8List(payload.length + 8);
  ByteData.sublistView(result).setUint32(0, result.length);
  result.setRange(4, 8, type.codeUnits);
  result.setRange(8, result.length, payload);
  return result;
}

// The avcC payload is opaque metadata here, not a playable H.264 fixture.
Uint8List sampleDescriptionFixture({int dataReferenceIndex = 1}) {
  final visual = ByteData(78)
    ..setUint16(6, dataReferenceIndex)
    ..setUint16(24, 640)
    ..setUint16(26, 360)
    ..setUint32(28, 72 << 16)
    ..setUint32(32, 72 << 16)
    ..setUint16(40, 1)
    ..setUint16(74, 24)
    ..setUint16(76, 65535);
  return isoFixtureBox('stsd', [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    ...isoFixtureBox('avc1', [
      ...visual.buffer.asUint8List(),
      ...isoFixtureBox('avcC', [1, 100, 0, 31]),
    ]),
  ]);
}

// As above, the child payload only exercises framing, not an AAC decoder.
Uint8List audioSampleDescriptionFixture() {
  final audio = ByteData(28)
    ..setUint16(6, 1)
    ..setUint16(16, 2)
    ..setUint16(18, 16)
    ..setUint32(24, 48000 << 16);
  return isoFixtureBox('stsd', [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    ...isoFixtureBox('mp4a', [
      ...audio.buffer.asUint8List(),
      ...isoFixtureBox('esds', [0, 0, 0, 0]),
    ]),
  ]);
}

Uint8List fieldFixture() => Uint8List.fromList([
  0,
  0,
  0,
  16,
  102,
  116,
  121,
  112,
  1,
  2,
  3,
  4,
  5,
  6,
  7,
  8,
]);

Uint8List indexFixture() {
  final bytes = Uint8List(100);
  ByteData.sublistView(bytes)
    ..setUint32(0, 56)
    ..setUint32(4, 0x73696478)
    ..setUint32(12, 7)
    ..setUint32(16, 1000)
    ..setUint32(24, 4)
    ..setUint16(30, 2)
    ..setUint32(32, 16)
    ..setUint32(36, 1000)
    ..setUint32(40, 0x90000000)
    ..setUint32(44, 24)
    ..setUint32(48, 2000)
    ..setUint32(52, 0x80000000);
  return bytes;
}

Uint8List indexVersionOneFixture() {
  final zero = indexFixture();
  final bytes = Uint8List(108);
  bytes.setRange(0, 20, zero);
  ByteData.sublistView(bytes)
    ..setUint32(0, 64)
    ..setUint8(8, 1)
    ..setUint64(20, 4294967419)
    ..setUint64(28, 4);
  bytes.setRange(36, 64, zero, 28);
  return bytes;
}

Future<VideoSaveIsoSegmentIndex> readIndex(Uint8List bytes) async {
  final reader = await VideoSaveIsoBoxReader.open(
    BytesRASource(bytes),
    checkCurrent: () {},
  );
  final box = (await reader.children(
    start: 0,
    end: ByteData.sublistView(bytes).getUint32(0),
  )).single;
  return VideoSaveIsoSegmentIndex.read(reader, box);
}

Matcher isoError(String code) =>
    isA<VideoSaveIsoException>().having((error) => error.code, 'code', code);

class CountingBytesSource extends BytesRASource {
  CountingBytesSource(super.bytes, {this.onRead, this.onSeek, this.onLength});
  final void Function()? onRead, onSeek, onLength;
  int? reportedLength;
  final reads = <List<int>>[];
  @override
  Future<int> length() async {
    final value = reportedLength ?? await super.length();
    onLength?.call();
    return value;
  }

  @override
  Future<Uint8List> read(int count) async {
    reads.add([await position(), count]);
    final bytes = await super.read(count);
    onRead?.call();
    return bytes;
  }

  @override
  Future<void> seekCore(int position) async {
    await super.seekCore(position);
    onSeek?.call();
  }
}

class GatedFieldSource extends CountingBytesSource {
  GatedFieldSource(super.bytes);
  var active = false;
  final started = Completer<void>(), gate = Completer<void>();
  @override
  Future<Uint8List> read(int count) async {
    final bytes = await super.read(count);
    if (active && !started.isCompleted) {
      started.complete();
      await gate.future;
    }
    return bytes;
  }
}

class GatedBytesSource extends CountingBytesSource {
  GatedBytesSource(super.bytes);
  final started = Completer<void>(), gate = Completer<void>();
  @override
  Future<Uint8List> read(int count) async {
    final bytes = await super.read(count);
    if (!started.isCompleted) {
      started.complete();
      await gate.future;
    }
    return bytes;
  }
}

/// A sparse read-only source that fails if the decoder reads any media payload.
class HeaderOnlySource extends RandomAccessSource {
  final size = 5 * 1024 * 1024 * 1024;
  int cursor = 0, bytesRead = 0;
  late final header =
      (ByteData(16)
            ..setUint32(0, 1)
            ..setUint32(4, 0x6d646174)
            ..setUint64(8, size))
          .buffer
          .asUint8List();
  @override
  Future<int> length() async => size;
  @override
  Future<int> position() async => cursor;
  @override
  Future<void> seekCore(int value) async {
    cursor = value;
  }

  @override
  Future<Uint8List> read(int count) async {
    if (cursor + count > header.length) throw StateError('payload_read');
    final bytes = Uint8List.sublistView(header, cursor, cursor + count);
    cursor += count;
    bytesRead += count;
    return bytes;
  }

  @override
  Future<int> readByte() async => (await read(1)).single;
  @override
  Future<int> readInto(List<int> buffer, int offset, int count) async =>
      throw StateError('unused');
  @override
  Future<Uint8List> readToEnd() async => throw StateError('unbounded_read');
  @override
  Future<void> close() async {}
}
