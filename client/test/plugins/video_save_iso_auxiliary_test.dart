import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:wowgallery/plugins/video_save_iso_structure.dart';
import 'package:wowgallery/plugins/video_save_iso_auxiliary.dart';

void main() {
  groupCases();
  indexCases();
  test(
    'fragment seek metadata preserves v1 clocks and all three index widths',
    () async {
      final tfra = box('tfra', [
        ...u32(0x01000000),
        ...u32(7),
        ...u32(0x1b),
        ...u32(1),
        ...u64(1000000000000),
        ...u64(0),
        1,
        2,
        1,
        2,
        3,
        1,
        2,
        3,
        4,
      ]);
      final bytes = Uint8List.fromList([
        ...box('moof', []),
        ...mfra([tfra]),
      ]);
      final reader = await source(bytes);
      final owned = (await reader.children(start: 0, end: bytes.length)).last;
      final index = await VideoSaveIsoFragmentSeekIndex.read(reader, owned);
      expect(index.parentSize, 73);
      expect(index.tracks.single.trackId, 7);
      final row = index.tracks.single.entries.single;
      expect(
        [
          row.time,
          row.moofOffset,
          row.trafNumber,
          row.trunNumber,
          row.sampleNumber,
        ],
        [1000000000000, 0, 258, 66051, 16909060],
      );
    },
  );
  test(
    'native AAC style roll metadata retains its signed distance and explicit sample run',
    () async {
      final sgpd = box('sgpd', [
        ...u32(0x01000000),
        ...'roll'.codeUnits,
        ...u32(2),
        ...u32(1),
        255,
        255,
      ]);
      final sbgp = box('sbgp', [
        ...u32(0),
        ...'roll'.codeUnits,
        ...u32(1),
        ...u32(128),
        ...u32(1),
      ]);
      final reader = await source([...sgpd, ...sbgp]);
      final boxes = await reader.children(
        start: 0,
        end: sgpd.length + sbgp.length,
      );
      final descriptions = await VideoSaveIsoRecoveryDescriptions.read(
        reader,
        boxes[0],
      );
      final runs = await VideoSaveIsoRecoveryRuns.read(reader, boxes[1]);
      expect(descriptions.groupingType, 'roll');
      expect(descriptions.distances, [-1]);
      expect(runs.groupingType, 'roll');
      expect(runs.runs.single.sampleCount, 128);
      expect(runs.runs.single.descriptionIndex, 1);
    },
  );
}

void groupCases() {
  test(
    'owned extended grouping headers retain their actual data offset',
    () async {
      final bytes = wideBox('sgpd', rollDescriptions().sublist(8));
      final (reader, boxes) = await openBoxes(bytes);
      expect(
        (await VideoSaveIsoRecoveryDescriptions.read(
          reader,
          boxes.single,
        )).distances,
        [-1],
      );
    },
  );
  for (final version in [0, 1]) {
    test(
      'roll v$version preserves signed bounds and zero no-group runs',
      () async {
        final desc = box('sgpd', [
          ...u32(version << 24),
          ...'prol'.codeUnits,
          if (version == 1) ...u32(0),
          ...u32(3),
          for (final value in [0x8000, 0, 0x7fff]) ...[
            if (version == 1) ...u32(2),
            value >> 8,
            value & 255,
          ],
        ]);
        final runs = box('sbgp', [
          ...u32(version << 24),
          ...'prol'.codeUnits,
          if (version == 1) ...u32(0),
          ...u32(2),
          ...u32(10),
          ...u32(0),
          ...u32(0xffffffff),
          ...u32(3),
        ]);
        final (reader, boxes) = await openBoxes([...desc, ...runs]);
        final descriptions = await VideoSaveIsoRecoveryDescriptions.read(
          reader,
          boxes[0],
        );
        final grouping = await VideoSaveIsoRecoveryRuns.read(reader, boxes[1]);
        expect(descriptions.distances, [-32768, 0, 32767]);
        expect(grouping.runs.first.descriptionIndex, 0);
        expect(grouping.sampleCount, 4294967305);
        expect(() => descriptions.distances.add(1), throwsUnsupportedError);
        expect(() => grouping.runs.clear(), throwsUnsupportedError);
      },
    );
  }
  for (final type in ['sgpd', 'sbgp']) {
    test(
      '$type seig marker refuses encryption even without usable entries',
      () async {
        final bytes = box(type, [...u32(0), ...'seig'.codeUnits, ...u32(0)]);
        await expectLater(readGroup(bytes), throwsA(isoError('encrypted')));
      },
    );
    for (final mutation in [
      'unknown group',
      'unknown version',
      'flags',
      'count bomb',
      'truncated row',
      'tail',
    ]) {
      test('$type refuses $mutation', () async {
        final valid = type == 'sgpd' ? rollDescriptions() : rollRuns();
        final bytes = Uint8List.fromList(valid);
        if (mutation == 'unknown group') {
          bytes.setRange(12, 16, 'abcd'.codeUnits);
        }
        if (mutation == 'unknown version') bytes[8] = 2;
        if (mutation == 'flags') bytes[11] = 1;
        if (mutation == 'count bomb') {
          ByteData.sublistView(
            bytes,
          ).setUint32(type == 'sgpd' ? 20 : 16, 0xffffffff);
        }
        if (mutation == 'truncated row') {
          await groupRefuses(box(type, bytes.sublist(8, bytes.length - 1)));
          return;
        }
        if (mutation == 'tail') {
          await groupRefuses(box(type, [...bytes.sublist(8), 0]));
          return;
        }
        await groupRefuses(bytes);
      });
    }
  }
  for (final length in [0, 1, 3, 0xffffffff]) {
    test(
      'roll v1 per-entry length $length cannot skip unknown structure',
      () async {
        await groupRefuses(
          box('sgpd', [
            ...u32(0x01000000),
            ...'roll'.codeUnits,
            ...u32(0),
            ...u32(1),
            ...u32(length),
            255,
            255,
          ]),
        );
      },
    );
  }
  test(
    'unknown default lengths, version-one parameters and fragment-local indexes refuse',
    () async {
      final desc = rollDescriptions();
      ByteData.sublistView(desc).setUint32(16, 3);
      await groupRefuses(desc);
      await groupRefuses(
        box('sbgp', [
          ...u32(0x01000000),
          ...'roll'.codeUnits,
          ...u32(1),
          ...u32(1),
          ...u32(128),
          ...u32(1),
        ]),
      );
      for (final index in [65536, 65537, 0xffffffff]) {
        final runs = rollRuns();
        ByteData.sublistView(runs).setUint32(24, index);
        await groupRefuses(runs);
      }
      final runs = rollRuns();
      ByteData.sublistView(runs).setUint32(20, 0);
      await groupRefuses(runs);
    },
  );
  test(
    'large run tables use bounded batches and the shared metadata budget',
    () async {
      final bytes = box('sbgp', [
        ...u32(0),
        ...'roll'.codeUnits,
        ...u32(8193),
        for (var i = 0; i < 8193; i++) ...[...u32(1), ...u32(1)],
      ]);
      final input = TrackingSource(bytes);
      final reader = await VideoSaveIsoBoxReader.open(
        input,
        checkCurrent: () {},
      );
      final owned = (await reader.children(start: 0, end: bytes.length)).single;
      final parsed = await VideoSaveIsoRecoveryRuns.read(reader, owned);
      expect(parsed.runs.length, 8193);
      expect(parsed.sampleCount, 8193);
      expect(input.largestRead, lessThanOrEqualTo(65536));
      expect(input.reads, lessThan(32));
      final limited = await VideoSaveIsoBoxReader.open(
        BytesRASource(bytes),
        checkCurrent: () {},
        maxFieldBytes: 1024,
      );
      final limitedBox = (await limited.children(
        start: 0,
        end: bytes.length,
      )).single;
      await expectLater(
        VideoSaveIsoRecoveryRuns.read(limited, limitedBox),
        throwsA(isoError('limit')),
      );
    },
  );
  test('a revoked row read cannot return a partial recovery table', () async {
    var current = true;
    final bytes = rollRuns(), input = TrackingSource(rollRuns());
    final reader = await VideoSaveIsoBoxReader.open(
      input,
      checkCurrent: () {
        if (!current) throw StateError('revoked');
      },
    );
    final owned = (await reader.children(start: 0, end: bytes.length)).single;
    input.afterRead = () {
      if (input.lastReadEnd == bytes.length) current = false;
    };
    await expectLater(
      VideoSaveIsoRecoveryRuns.read(reader, owned),
      throwsStateError,
    );
  });
}

void indexCases() {
  test(
    'extended mfra, tfra and mfro headers use exact owned framing and parent size',
    () async {
      final tfra = wideBox('tfra', seekTrack().sublist(8));
      final expected = 16 + tfra.length + 24;
      final bytes = wideBox('mfra', [
        ...tfra,
        ...wideBox('mfro', [...u32(0), ...u32(expected)]),
      ]);
      final index = await readIndex(bytes);
      expect(index.parentSize, 83);
      expect(index.tracks.single.entries.single.sampleNumber, 1);
    },
  );
  test(
    'mfra enforces a global row budget across tracks before adopting another table',
    () async {
      List<int> manyTrack(int id) => box('tfra', [
        ...u32(0),
        ...u32(id),
        ...u32(0),
        ...u32(32768),
        for (var i = 0; i < 32768; i++) ...[...u32(0), ...u32(0), 1, 1, 1],
      ]);
      await expectLater(
        readIndex(mfra([manyTrack(1), manyTrack(2)])),
        throwsA(isoError('limit')),
      );
    },
  );
  for (final version in [0, 1]) {
    test(
      'tfra version $version retains all 1..4 byte number fields exactly',
      () async {
        const values = [0x12, 0x1234, 0x123456, 0x12345678];
        for (var width = 1; width <= 4; width++) {
          final value = values[width - 1],
              lengths = ((width - 1) << 4) | ((width - 1) << 2) | (width - 1);
          final tfra = box('tfra', [
            ...u32(version << 24),
            ...u32(9),
            ...u32(lengths),
            ...u32(1),
            ...(version == 0 ? u32(123) : u64(9007199254740991)),
            ...(version == 0 ? u32(0) : u64(0)),
            for (var i = 0; i < 3; i++) ...u32(value).sublist(4 - width),
          ]);
          final index = await readIndex(mfra([tfra]));
          final row = index.tracks.single.entries.single;
          expect(row.time, version == 0 ? 123 : 9007199254740991);
          expect(
            [row.trafNumber, row.trunNumber, row.sampleNumber],
            [value, value, value],
          );
          expect(() => index.tracks.clear(), throwsUnsupportedError);
          expect(
            () => index.tracks.single.entries.clear(),
            throwsUnsupportedError,
          );
        }
      },
    );
  }
  for (final mutation in [
    'version',
    'flags',
    'track zero',
    'reserved length',
    'count bomb',
    'traf zero',
    'trun zero',
    'sample zero',
    'offset beyond file',
  ]) {
    test('tfra refuses $mutation', () async {
      final tfra = seekTrack();
      final fields = ByteData.sublistView(tfra);
      if (mutation == 'version') tfra[8] = 2;
      if (mutation == 'flags') tfra[11] = 1;
      if (mutation == 'track zero') fields.setUint32(12, 0);
      if (mutation == 'reserved length') fields.setUint32(16, 64);
      if (mutation == 'count bomb') fields.setUint32(20, 65536);
      if (mutation == 'traf zero') tfra[32] = 0;
      if (mutation == 'trun zero') tfra[33] = 0;
      if (mutation == 'sample zero') tfra[34] = 0;
      if (mutation == 'offset beyond file') fields.setUint32(28, 100000);
      await indexRefuses(mfra([tfra]));
    });
  }
  test(
    'tfra v1 rejects clocks outside the shared exact integer range',
    () async {
      await indexRefuses(
        mfra([
          box('tfra', [
            ...u32(0x01000000),
            ...u32(1),
            ...u32(0),
            ...u32(1),
            ...u64(9007199254740992),
            ...u64(0),
            1,
            1,
            1,
          ]),
        ]),
      );
    },
  );
  test(
    'tfra exact row count refuses every truncated prefix and any extra tail',
    () async {
      final raw = seekTrack().sublist(8);
      for (var i = 0; i < raw.length; i++) {
        await indexRefuses(mfra([box('tfra', raw.sublist(0, i))]));
      }
      await indexRefuses(
        mfra([
          box('tfra', [...raw, 0]),
        ]),
      );
    },
  );
  test(
    'mfra requires one last exact-size mfro and unique declared tracks',
    () async {
      await indexRefuses(box('mfra', [...seekTrack()]));
      await indexRefuses(mfra([seekTrack(), seekTrack()]));
      await indexRefuses(mfra([seekTrack(), box('free', [])]));
      await indexRefuses(
        mfra([
          seekTrack(),
          box('mfro', [...u32(0), ...u32(0)]),
        ]),
      );
      final size = mfra([seekTrack()]);
      ByteData.sublistView(size).setUint32(size.length - 4, size.length - 1);
      await indexRefuses(size);
      final flags = mfra([seekTrack()]);
      flags[flags.length - 5] = 1;
      await indexRefuses(flags);
    },
  );
  test(
    'copied mfra and grouping metadata cannot borrow a reader owner',
    () async {
      final bytes = mfra([seekTrack()]);
      final (reader, boxes) = await openBoxes(bytes);
      final real = boxes.single;
      await expectLater(
        VideoSaveIsoFragmentSeekIndex.read(
          reader,
          VideoSaveIsoBox(real.type, 0, bytes.length, 8),
        ),
        throwsA(isoError('foreign')),
      );
      final (groupReader, groups) = await openBoxes(rollRuns());
      final run = groups.single;
      await expectLater(
        VideoSaveIsoRecoveryRuns.read(
          groupReader,
          VideoSaveIsoBox(
            run.type,
            run.headerOffset,
            run.boxSize,
            run.dataOffset,
          ),
        ),
        throwsA(isoError('foreign')),
      );
    },
  );
}

Uint8List rollDescriptions() => box('sgpd', [
  ...u32(0x01000000),
  ...'roll'.codeUnits,
  ...u32(2),
  ...u32(1),
  255,
  255,
]);
Uint8List rollRuns() => box('sbgp', [
  ...u32(0),
  ...'roll'.codeUnits,
  ...u32(1),
  ...u32(128),
  ...u32(1),
]);
Uint8List seekTrack() => box('tfra', [
  ...u32(0),
  ...u32(7),
  ...u32(0),
  ...u32(1),
  ...u32(0),
  ...u32(0),
  1,
  1,
  1,
]);
Matcher isoError(String code) =>
    isA<VideoSaveIsoException>().having((e) => e.code, 'code', code);
Future<(VideoSaveIsoBoxReader, List<VideoSaveIsoBox>)> openBoxes(
  List<int> bytes,
) async {
  final reader = await source(bytes);
  return (reader, await reader.children(start: 0, end: bytes.length));
}

Future<void> readGroup(Uint8List bytes) async {
  final (reader, boxes) = await openBoxes(bytes);
  if (boxes.single.type == 'sgpd') {
    await VideoSaveIsoRecoveryDescriptions.read(reader, boxes.single);
  } else {
    await VideoSaveIsoRecoveryRuns.read(reader, boxes.single);
  }
}

Future<void> groupRefuses(Uint8List bytes) =>
    expectLater(readGroup(bytes), throwsA(isA<VideoSaveIsoException>()));
Future<VideoSaveIsoFragmentSeekIndex> readIndex(Uint8List bytes) async {
  final (reader, boxes) = await openBoxes(bytes);
  return VideoSaveIsoFragmentSeekIndex.read(reader, boxes.single);
}

Future<void> indexRefuses(Uint8List bytes) =>
    expectLater(readIndex(bytes), throwsA(isA<VideoSaveIsoException>()));

class TrackingSource extends BytesRASource {
  TrackingSource(super.bytes);
  int largestRead = 0, reads = 0, lastReadEnd = 0;
  void Function()? afterRead;
  @override
  Future<Uint8List> read(int count) async {
    reads++;
    if (count > largestRead) largestRead = count;
    final result = await super.read(count);
    lastReadEnd = await position();
    afterRead?.call();
    return result;
  }
}

List<int> u32(int n) => [n >> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255];
List<int> u64(int n) => [...u32(n ~/ 4294967296), ...u32(n & 0xffffffff)];
Uint8List wideBox(String type, List<int> bytes) => Uint8List.fromList([
  ...u32(1),
  ...type.codeUnits,
  ...u64(bytes.length + 16),
  ...bytes,
]);
Uint8List mfra(List<List<int>> children) => box('mfra', [
  for (final child in children) ...child,
  ...box('mfro', [
    ...u32(0),
    ...u32(8 + children.fold<int>(0, (n, child) => n + child.length) + 16),
  ]),
]);
Uint8List box(String type, List<int> bytes) =>
    Uint8List.fromList([...u32(bytes.length + 8), ...type.codeUnits, ...bytes]);
Future<VideoSaveIsoBoxReader> source(List<int> bytes) =>
    VideoSaveIsoBoxReader.open(
      BytesRASource(Uint8List.fromList(bytes)),
      checkCurrent: () {},
    );
