import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_packet_report.dart';

const payloadHash =
    '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a';
const packetLine =
    'packet|stream_index=0|pts=-1024|dts=-1024|duration=1024|size=4|pos=128|flags=KD_|data_hash=SHA256:$payloadHash\n';

void main() {
  test(
    'native packet reports retain actual clocks, extents and payload hash',
    () async {
      final packets = await VideoSavePacketReport.read(
        Stream.value(utf8.encode(packetLine)),
        checkCurrent: () {},
        maxPackets: 2,
        maxBytes: 1024,
      ).toList();
      expect(packets, hasLength(1));
      final packet = packets.single;
      expect(
        [
          packet.streamIndex,
          packet.ptsTicks,
          packet.dtsTicks,
          packet.durationTicks,
          packet.sizeBytes,
          packet.positionBytes,
        ],
        [0, -1024, -1024, 1024, 4, 128],
      );
      expect(packet.flags, 'KD_');
      expect(packet.isCorrupt, isFalse);
      expect(packet.isKeyFrame, isTrue);
      expect(packet.isDiscarded, isTrue);
      expect(packet.reportedPayloadSha256, payloadHash);
    },
  );
  test('split CRLF reports preserve unknown fields and corrupt flags', () async {
    const line =
        'packet|data_hash=SHA256:$payloadHash|flags=__C|pos=N/A|size=4|duration=N/A|dts=N/A|pts=N/A|stream_index=1\r\n';
    final packets = await read(
      Stream.fromIterable(utf8.encode(line).map((byte) => [byte])),
    );
    final packet = packets.single;
    expect(packet.streamIndex, 1);
    expect([
      packet.ptsTicks,
      packet.dtsTicks,
      packet.durationTicks,
      packet.positionBytes,
    ], everyElement(isNull));
    expect(packet.isCorrupt, isTrue);
    expect(packet.isDiscarded, isFalse);
  });
  final invalid = <String, (String, String)>{
    'missing field': (
      packetLine.replaceFirst('|pos=128', ''),
      'packet_structure',
    ),
    'duplicate field': (
      packetLine.replaceFirst('dts=-1024', 'pts=-1024'),
      'packet_structure',
    ),
    'unexpected field': (
      packetLine.replaceFirst('dts=', 'uri='),
      'packet_structure',
    ),
    'unknown flags': (
      packetLine.replaceFirst('flags=KD_', 'flags=KD_X'),
      'packet_structure',
    ),
    'wrong hash algorithm': (
      packetLine.replaceFirst('SHA256:', 'SHA1:'),
      'packet_structure',
    ),
    'truncated hash': (
      packetLine.replaceFirst(payloadHash, payloadHash.substring(1)),
      'packet_structure',
    ),
    'invalid hash': (
      packetLine.replaceFirst(payloadHash, 'z' * 64),
      'packet_structure',
    ),
    'unsafe integer': (
      packetLine.replaceFirst('pts=-1024', 'pts=9007199254740992'),
      'packet_bounds',
    ),
    'fractional clock': (
      packetLine.replaceFirst('pts=-1024', 'pts=-1.5'),
      'packet_structure',
    ),
    'exponent clock': (
      packetLine.replaceFirst('pts=-1024', 'pts=1e3'),
      'packet_structure',
    ),
    'negative extent': (
      packetLine.replaceFirst('pos=128', 'pos=-1'),
      'packet_bounds',
    ),
    'missing required index': (
      packetLine.replaceFirst('stream_index=0', 'stream_index=N/A'),
      'packet_structure',
    ),
    'excessive stream index': (
      packetLine.replaceFirst('stream_index=0', 'stream_index=1025'),
      'packet_bounds',
    ),
  };
  for (final entry in invalid.entries) {
    test('packet report refuses ${entry.key}', () async {
      await expectLater(
        read(Stream.value(utf8.encode(entry.value.$1))),
        throwsA(packetError(entry.value.$2)),
      );
    });
  }
  test(
    'unterminated lines stop bounded reads before consuming a huge report',
    () async {
      var chunks = 0;
      Stream<List<int>> input() async* {
        for (var i = 0; i < 1000; i++) {
          chunks++;
          yield List.filled(128, 65);
        }
      }

      await expectLater(
        read(input(), maxBytes: 1024 * 1024),
        throwsA(packetError('limit')),
      );
      expect(chunks, lessThanOrEqualTo(5));
    },
  );
  test(
    'oversized source chunks cannot trigger an unbounded owned copy',
    () async {
      await expectLater(
        read(Stream.value(List.filled(65537, 65)), maxBytes: 100000),
        throwsA(packetError('limit')),
      );
    },
  );
  test('the total byte budget applies before a record is returned', () async {
    await expectLater(
      read(Stream.value(utf8.encode(packetLine)), maxBytes: 10),
      throwsA(packetError('limit')),
    );
  });
  test('the record budget covers the complete report', () async {
    await expectLater(
      read(Stream.value(utf8.encode(packetLine + packetLine)), maxPackets: 1),
      throwsA(packetError('limit')),
    );
  });
  test(
    'a later malformed record cannot become successful completion',
    () async {
      await expectLater(
        read(Stream.value(utf8.encode('${packetLine}broken\n'))),
        throwsA(packetError('packet_structure')),
      );
    },
  );
  test(
    'recycled producer buffers do not alter a suspended record stream',
    () async {
      final bytes = utf8.encode(
        packetLine +
            packetLine.replaceFirst('stream_index=0', 'stream_index=1'),
      );
      final iterator = StreamIterator(
        VideoSavePacketReport.read(
          Stream.value(bytes),
          checkCurrent: () {},
          maxPackets: 2,
          maxBytes: 1024,
        ),
      );
      addTearDown(iterator.cancel);
      expect(await iterator.moveNext(), isTrue);
      expect(iterator.current.streamIndex, 0);
      bytes.fillRange(0, bytes.length, 65);
      expect(await iterator.moveNext(), isTrue);
      expect(iterator.current.streamIndex, 1);
      expect(await iterator.moveNext(), isFalse);
    },
  );
  test(
    'revocation while the consumer waits prevents the next record',
    () async {
      var current = true;
      final iterator = StreamIterator(
        VideoSavePacketReport.read(
          Stream.value(utf8.encode(packetLine + packetLine)),
          checkCurrent: () {
            if (!current) throw StateError('fixture_revoked');
          },
          maxPackets: 2,
          maxBytes: 1024,
        ),
      );
      addTearDown(iterator.cancel);
      expect(await iterator.moveNext(), isTrue);
      current = false;
      await expectLater(iterator.moveNext(), throwsStateError);
    },
  );
  test('revocation during source delivery returns no records', () async {
    var current = true;
    final started = Completer<void>(), gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    Stream<List<int>> source() async* {
      started.complete();
      await gate.future;
      yield utf8.encode(packetLine);
    }

    final result = VideoSavePacketReport.read(
      source(),
      checkCurrent: () {
        if (!current) throw StateError('fixture_revoked');
      },
      maxPackets: 2,
      maxBytes: 1024,
    ).toList();
    final assertion = expectLater(result, throwsStateError);
    await started.future.timeout(const Duration(seconds: 2));
    current = false;
    gate.complete();
    await assertion;
  });
  test(
    'late revocation cannot turn the last packet into a complete proof',
    () async {
      var current = true;
      Stream<List<int>> source() async* {
        yield utf8.encode(packetLine);
        current = false;
      }

      await expectLater(
        VideoSavePacketReport.read(
          source(),
          checkCurrent: () {
            if (!current) throw StateError('fixture_revoked');
          },
          maxPackets: 2,
          maxBytes: 1024,
        ).toList(),
        throwsStateError,
      );
    },
  );
  test(
    'source exceptions are sanitized while programmer errors propagate',
    () async {
      await expectLater(
        read(Stream.error(const FormatException('fixture private input path'))),
        throwsA(packetError('unavailable')),
      );
      await expectLater(
        read(Stream.error(StateError('fixture_programmer_error'))),
        throwsStateError,
      );
    },
  );
  test('non-ASCII bytes cannot enter the configured numeric report', () async {
    await expectLater(
      read(Stream.value([0xff])),
      throwsA(packetError('packet_structure')),
    );
  });
  test('an empty report supplies no positive packet coverage', () async {
    expect(await read(const Stream.empty()), isEmpty);
  });
  for (final limits in [
    (0, 1024),
    (1, 0),
    (16777217, 1024),
    (1, 9007199254740992),
  ]) {
    test('invalid report limits $limits refuse source subscription', () async {
      var subscribed = false;
      final source = Stream<List<int>>.multi((controller) {
        subscribed = true;
        controller.close();
      });
      await expectLater(
        read(source, maxPackets: limits.$1, maxBytes: limits.$2),
        throwsA(packetError('limit')),
      );
      expect(subscribed, isFalse);
    });
  }
}

Future<List<VideoSavePacket>> read(
  Stream<List<int>> input, {
  int maxPackets = 10,
  int maxBytes = 8192,
}) => VideoSavePacketReport.read(
  input,
  checkCurrent: () {},
  maxPackets: maxPackets,
  maxBytes: maxBytes,
).toList();

Matcher packetError(String code) =>
    isA<VideoSavePacketException>().having((error) => error.code, 'code', code);
