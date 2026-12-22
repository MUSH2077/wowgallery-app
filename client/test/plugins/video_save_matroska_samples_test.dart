import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:wowgallery/plugins/video_save_matroska.dart';

import 'video_save_matroska_test.dart'
    show avcTrack, videoTrack, ebmlHeader, element, u, ObservedSource, mkvError;

void main() {
  boundaryCases();
  streamingCases();
  test(
    'submits a complete BlockGroup with raw timing and signed padding',
    () async {
      final result = await VideoSaveMatroskaInspection.walkSamples(
        BytesRASource(
          Uint8List.fromList([
            ...ebmlHeader(),
            ...element(0x18538067, [
              ...element(0x1549a966, u(0x2ad7b1, 1000000)),
              ...element(
                0x1654ae6b,
                avcTrack(
                  extra: [
                    ...u(0x9c, 0),
                    ...u(0x23e383, 16666666),
                    ...u(0x56aa, 2000),
                    ...u(0x56bb, 0),
                  ],
                ),
              ),
              ...element(0x1f43b675, [
                ...u(0xe7, 100),
                ...element(0xa0, [
                  ...element(0xa1, [0x81, 0xff, 0xfe, 0, 0x12, 0x34]),
                  ...u(0x9b, 33),
                  ...element(0xfb, [7]),
                  ...element(0x75a2, [0xfb]),
                ]),
              ]),
            ]),
          ]),
        ),
        checkCurrent: () {},
        onSample: (sample) {
          expect(sample.outerBlockIdOffset, 136);
          expect(sample.blockIdOffset, 138);
          expect(sample.sizeVintOffset, 139);
          expect(sample.blockPayloadOffset, 140);
          expect(sample.framePayloadOffset, 144);
          expect(sample.frameSize, 2);
          expect(sample.presentationTimestampTicks, BigInt.from(98));
          expect(sample.blockDurationTicks, 33);
          expect(sample.discardPaddingNanoseconds, BigInt.from(-5));
          expect(sample.referenceBlockTicks, [BigInt.from(7)]);
          expect(sample.keyframe, isFalse);
          expect(sample.isSimpleBlock, isFalse);
        },
      );
      expect(result.sampleCount, 1);
      final declarations = result.inspection.tracks.single.trackFields;
      expect(declarations['DefaultDuration'], 16666666);
      expect(declarations['CodecDelay'], 2000);
      expect(declarations['SeekPreRoll'], 0);
    },
  );

  test(
    'walks a no-lacing block with distinct native and frame positions',
    () async {
      // Owned finite Segment: literal positions below are byte offsets in this
      // 129-byte layout, not a claim that the tiny payload is a decodable frame.
      final source = BytesRASource(
        Uint8List.fromList([
          ...ebmlHeader(),
          ...element(0x18538067, [
            ...element(0x1549a966, u(0x2ad7b1, 1000000)),
            ...element(0x1654ae6b, avcTrack(extra: u(0x9c, 0))),
            ...element(0x1f43b675, [
              ...u(0xe7, 100),
              ...element(0xa3, [0x81, 0, 5, 0x80, 0x65, 0x88, 0x99]),
            ]),
          ]),
        ]),
      );
      var observed = 0;
      final result = await VideoSaveMatroskaInspection.walkSamples(
        source,
        checkCurrent: () {},
        onSample: (sample) async {
          observed++;
          expect(sample.trackNumber, 1);
          expect(sample.blockIdOffset, 120);
          expect(sample.sizeVintOffset, 121);
          expect(sample.blockPayloadOffset, 122);
          expect(sample.framePayloadOffset, 126);
          expect(sample.frameSize, 3);
          expect(sample.presentationTimestampTicks, BigInt.from(105));
          expect(sample.timestampScaleNanoseconds, 1000000);
          expect(sample.keyframe, isTrue);
          expect(sample.blockDurationTicks, isNull);
          expect(sample.discardPaddingNanoseconds, isNull);
        },
      );
      expect(observed, 1);
      expect(result.sampleCount, 1);
      expect(result.clusterCount, 1);
      expect(result.inspection.length, 129);
      expect(result.inspection.skippedClusters, 0);
      expect(result.inspection.completeMediaVerified, isFalse);
    },
  );
}

void boundaryCases() {
  test(
    'preserves track-wide Dolby mapping but refuses per-block mapping',
    () async {
      final configuration = List<int>.filled(24, 0)
        ..[0] = 1
        ..[2] = 16
        ..[3] = 53
        ..[4] = 16;
      List<int> track({required bool explicitValue}) => videoTrack(
        'V_MPEGH/ISO/HEVC',
        [1, ...List.filled(22, 0)],
        extra: [
          ...u(0x9c, 0),
          ...u(0x55ee, explicitValue ? 2 : 0),
          ...element(0x41e4, [
            if (explicitValue) ...u(0x41f0, 2),
            ...u(0x41e7, 0x64767643),
            ...element(0x41ed, configuration),
          ]),
        ],
      );
      final supported = await walk(
        sampleFile(track: track(explicitValue: false)),
      );
      expect(
        supported.inspection.tracks.single.blockAdditionMappings.single.value,
        isNull,
      );
      expect(
        supported
            .inspection
            .tracks
            .single
            .blockAdditionMappings
            .single
            .perBlockAssociationVerified,
        isFalse,
      );
      await expectLater(
        walk(sampleFile(track: track(explicitValue: true))),
        throwsA(mkvError('mapping_unsupported')),
      );
    },
  );
  test(
    'keeps absent sample duration despite a track DefaultDuration',
    () async {
      VideoSaveMatroskaSample? observed;
      await walk(
        sampleFile(
          track: avcTrack(extra: [...u(0x9c, 0), ...u(0x23e383, 16666666)]),
        ),
        onSample: (sample) => observed = sample,
      );
      expect(observed!.blockDurationTicks, isNull);
      expect(observed!.discardPaddingNanoseconds, isNull);
      expect(observed!.referenceBlockTicks, isEmpty);
    },
  );
  test('uses absence of ReferenceBlock for group key declaration', () async {
    VideoSaveMatroskaSample? observed;
    await walk(
      sampleFile(
        blocks: element(0xa0, [
          ...element(0xa1, [0x81, 0, 0, 0, 1]),
          ...u(0x9b, 33),
        ]),
      ),
      onSample: (sample) => observed = sample,
    );
    expect(observed!.keyframe, isTrue);
    expect(observed!.isSimpleBlock, isFalse);
  });
  for (final flags in [1, 2, 4, 6, 8, 0x10, 0x40, 0x81]) {
    test('rejects unsupported fixed-writer block flags $flags', () async {
      var count = 0;
      await expectLater(
        walk(
          sampleFile(blocks: simple(flags: flags)),
          onSample: (_) => count++,
        ),
        throwsA(
          mkvError(
            flags & 6 != 0 ? 'lacing_unsupported' : 'block_flags_unsupported',
          ),
        ),
      );
      expect(count, 0);
    });
  }
  final block = element(0xa1, [0x81, 0, 0, 0, 1]);
  for (final entry in <(String, List<int>, String)>[
    (
      'additional mapping',
      [...block, ...element(0x75a1, [])],
      'block_additions_unsupported',
    ),
    (
      'codec state',
      [
        ...block,
        ...element(0xa4, [1]),
      ],
      'unsupported_element',
    ),
    ('duplicate block', [...block, ...block], 'duplicate'),
    (
      'duplicate duration',
      [...block, ...u(0x9b, 1), ...u(0x9b, 2)],
      'duplicate',
    ),
    (
      'duplicate reference',
      [
        ...block,
        ...element(0xfb, [1]),
        ...element(0xfb, [2]),
      ],
      'duplicate',
    ),
    ('missing block', u(0x9b, 1), 'required_metadata'),
    ('wrong block parent', simple(), 'unsupported_element'),
    (
      'group key bit',
      element(0xa1, [0x81, 0, 0, 0x80, 1]),
      'block_flags_unsupported',
    ),
  ]) {
    test(
      'refuses ${entry.$1} before submitting a partial BlockGroup',
      () async {
        var count = 0;
        await expectLater(
          walk(
            sampleFile(blocks: element(0xa0, entry.$2)),
            onSample: (_) => count++,
          ),
          throwsA(mkvError(entry.$3)),
        );
        expect(count, 0);
      },
    );
  }

  test(
    'requires explicit no-lacing track and timestamp scale declarations',
    () async {
      await expectLater(
        walk(sampleFile(track: avcTrack())),
        throwsA(mkvError('lacing_unsupported')),
      );
      await expectLater(
        walk(sampleFile(info: [])),
        throwsA(mkvError('sample_metadata_order')),
      );
      await expectLater(
        walk(sampleFile(track: avcTrack(extra: u(0x9c, 1)))),
        throwsA(mkvError('lacing_unsupported')),
      );
    },
  );
  test(
    'rejects missing cluster timestamp, unknown track and crossed parent',
    () async {
      await expectLater(
        walk(sampleFile(timestamp: [])),
        throwsA(mkvError('required_metadata')),
      );
      await expectLater(
        walk(sampleFile(blocks: simple(trackVint: [0x82]))),
        throwsA(mkvError('sample_track')),
      );
      await expectLater(
        walk(sampleFile(blocks: [0xa3, 0xfe, 0x81, 0, 0, 0x80, 1])),
        throwsA(mkvError('bounds')),
      );
      await expectLater(
        walk(sampleFile(blocks: [0xa3, 0xff, 0x81, 0, 0, 0x80, 1])),
        throwsA(mkvError('unknown_size_unsupported')),
      );
    },
  );
  test(
    'accepts the all-ones track VINT as track127 rather than unknown size',
    () async {
      final result = await walk(
        sampleFile(
          track: avcTrack(number: 127, extra: u(0x9c, 0)),
          blocks: simple(trackVint: [0xff]),
        ),
      );
      expect(result.sampleCount, 1);
    },
  );
  test(
    'preserves signed64 reference and discard and raw negative PTS',
    () async {
      VideoSaveMatroskaSample? observed;
      await walk(
        sampleFile(
          timestamp: u(0xe7, 0),
          blocks: element(0xa0, [
            ...element(0x75a2, [0x80, 0, 0, 0, 0, 0, 0, 0]),
            ...element(0xfb, [0x7f, 255, 255, 255, 255, 255, 255, 255]),
            ...u(0x9b, 0),
            ...element(0xa1, [0x81, 0x80, 0, 0, 1]),
          ]),
        ),
        onSample: (sample) => observed = sample,
      );
      expect(observed!.presentationTimestampTicks, BigInt.from(-32768));
      expect(observed!.discardPaddingNanoseconds, -(BigInt.one << 63));
      expect(observed!.referenceBlockTicks, [(BigInt.one << 63) - BigInt.one]);
      expect(observed!.blockDurationTicks, 0);
      expect(
        () => observed!.referenceBlockTicks.clear(),
        throwsUnsupportedError,
      );
    },
  );
}

void streamingCases() {
  test(
    'retains per-track file-order ordinals without assuming interleaving',
    () async {
      final observed = <(int, int)>[];
      final result = await walk(
        sampleFile(
          track: [
            ...avcTrack(extra: u(0x9c, 0)),
            ...avcTrack(number: 2, uid: 456, extra: u(0x9c, 0)),
          ],
          blocks: [
            ...simple(),
            ...simple(trackVint: [0x82]),
            ...simple(),
          ],
        ),
        onSample: (sample) => observed.add((sample.trackNumber, sample.index)),
      );
      expect(observed, [(1, 0), (2, 0), (1, 1)]);
      expect(result.sampleCount, 3);
    },
  );
  test(
    'observes only CRC framing and never treats it as media authority',
    () async {
      final result = await walk(
        sampleFile(
          timestamp: [
            ...element(0xbf, [0, 0, 0, 0]),
            ...u(0xe7, 100),
          ],
        ),
      );
      expect(result.sampleCount, 1);
      expect(result.inspection.completeMediaVerified, isFalse);
      expect(result.inspection.seekIndexesVerified, isFalse);
    },
  );
  test('skips a large frame and never reads any byte of its payload', () async {
    final source = RangeSource(
      sampleFile(blocks: simple(payload: List.filled(1024 * 1024, 7))),
    );
    VideoSaveMatroskaSample? frame;
    await VideoSaveMatroskaInspection.walkSamples(
      source,
      checkCurrent: () {},
      onSample: (sample) => frame = sample,
    );
    expect(frame!.frameSize, 1024 * 1024);
    expect(source.readBytes, lessThan(1024));
    expect(
      source.ranges.any(
        (range) =>
            range.$1 < frame!.framePayloadOffset + frame!.frameSize &&
            range.$1 + range.$2 > frame!.framePayloadOffset,
      ),
      isFalse,
    );
    expect(source.closed, isFalse);
  });
  test(
    'awaits callback backpressure and latches cancellation across the await',
    () async {
      final source = ObservedSource(
        sampleFile(blocks: [...simple(), ...simple()]),
      );
      final entered = Completer<void>(), release = Completer<void>();
      var revoked = false, count = 0;
      final failure = StateError('execution revoked');
      final future = VideoSaveMatroskaInspection.walkSamples(
        source,
        checkCurrent: () {
          if (revoked) {
            revoked = false;
            throw failure;
          }
        },
        onSample: (_) async {
          count++;
          entered.complete();
          await release.future;
        },
      );
      await entered.future;
      final reads = source.reads;
      await Future<void>.delayed(Duration.zero);
      expect(source.reads, reads);
      revoked = true;
      final result = expectLater(future, throwsA(same(failure)));
      release.complete();
      await result;
      expect(count, 1);
      expect(source.closed, isFalse);
    },
  );
  test(
    'retains metadata budgets while sample headers have independent bounds',
    () async {
      final bytes = sampleFile(blocks: [...simple(), ...simple()]);
      for (final limits in [
        (samples: 1, elements: 8388608, bytes: 67108864, seeks: 33554432),
        (samples: 1048576, elements: 1, bytes: 67108864, seeks: 33554432),
        (samples: 1048576, elements: 8388608, bytes: 1, seeks: 33554432),
        (samples: 1048576, elements: 8388608, bytes: 67108864, seeks: 1),
      ]) {
        await expectLater(
          VideoSaveMatroskaInspection.walkSamples(
            BytesRASource(bytes),
            checkCurrent: () {},
            onSample: (_) {},
            maxSamples: limits.samples,
            maxSampleElements: limits.elements,
            maxSampleHeaderBytes: limits.bytes,
            maxSampleSeeks: limits.seeks,
          ),
          throwsA(mkvError('limit')),
        );
      }
      await expectLater(
        VideoSaveMatroskaInspection.walkSamples(
          BytesRASource(bytes),
          checkCurrent: () {},
          onSample: (_) {},
          maxMetadataBytes: 1,
        ),
        throwsA(mkvError('limit')),
      );
    },
  );
  test(
    'rechecks file length and framing after already observed samples',
    () async {
      var count = 0;
      await expectLater(
        VideoSaveMatroskaInspection.walkSamples(
          ObservedSource(sampleFile(), changeLength: true),
          checkCurrent: () {},
          onSample: (_) => count++,
        ),
        throwsA(mkvError('changed')),
      );
      expect(count, 1);
      count = 0;
      await expectLater(
        walk(sampleFile(after: element(0x7ba9, [])), onSample: (_) => count++),
        throwsA(mkvError('unsupported_element')),
      );
      expect(count, 1);
    },
  );
}

Future<VideoSaveMatroskaSampleWalk> walk(
  Uint8List bytes, {
  FutureOr<void> Function(VideoSaveMatroskaSample)? onSample,
}) => VideoSaveMatroskaInspection.walkSamples(
  BytesRASource(bytes),
  checkCurrent: () {},
  onSample: onSample ?? (_) {},
);

Uint8List sampleFile({
  List<int>? track,
  List<int>? info,
  List<int>? timestamp,
  List<int>? blocks,
  List<int> after = const [],
}) => Uint8List.fromList([
  ...ebmlHeader(),
  ...element(0x18538067, [
    ...element(0x1549a966, info ?? u(0x2ad7b1, 1000000)),
    ...element(0x1654ae6b, track ?? avcTrack(extra: u(0x9c, 0))),
    ...element(0x1f43b675, [
      ...timestamp ?? u(0xe7, 100),
      ...blocks ?? simple(),
    ]),
    ...after,
  ]),
]);

List<int> simple({
  int flags = 0x80,
  List<int> trackVint = const [0x81],
  List<int> payload = const [0x65, 0x88, 0x99],
}) => element(0xa3, [...trackVint, 0, 5, flags, ...payload]);

class RangeSource extends ObservedSource {
  RangeSource(super.bytes);
  final ranges = <(int, int)>[];
  @override
  Future<Uint8List> read(int count) async {
    ranges.add((await position(), count));
    return super.read(count);
  }
}
