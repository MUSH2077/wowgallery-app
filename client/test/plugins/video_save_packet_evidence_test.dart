import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_packet_report.dart';
import 'package:wowgallery/plugins/video_save_packet_evidence.dart';

const firstHash =
    '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a';
const secondHash =
    '039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81';

void main() {
  test(
    'a shortened packet stream cannot produce complete sequence evidence',
    () async {
      final packet = (await VideoSavePacketReport.read(
        Stream.value(line(firstHash, 4, 0).codeUnits),
        checkCurrent: () {},
        maxPackets: 1,
        maxBytes: 512,
      ).toList()).single;
      final accumulator = VideoSavePacketAccumulator(
        expectedPackets: 2,
        streamIndex: 0,
        checkCurrent: () {},
      );
      accumulator.add(packet);
      expect(accumulator.finish, throwsA(isA<VideoSavePacketException>()));
    },
  );
  for (final scenario in [
    ('corrupt', '__C', 0, 4),
    ('wrong stream', 'K__', 1, 4),
    ('empty payload', 'K__', 0, 0),
  ]) {
    test('sequence evidence rejects ${scenario.$1}', () async {
      final packet = (await VideoSavePacketReport.read(
        Stream.value(
          line(
            firstHash,
            scenario.$4,
            0,
            flags: scenario.$2,
            stream: scenario.$3,
          ).codeUnits,
        ),
        checkCurrent: () {},
        maxPackets: 1,
        maxBytes: 512,
      ).toList()).single;
      final accumulator = VideoSavePacketAccumulator(
        expectedPackets: 1,
        streamIndex: 0,
        checkCurrent: () {},
      );
      expect(
        () => accumulator.add(packet),
        throwsA(isA<VideoSavePacketException>()),
      );
    });
  }
  test(
    'extra packets are rejected and a finished accumulator cannot be reused',
    () async {
      final packet = (await VideoSavePacketReport.read(
        Stream.value(line(firstHash, 4, 0).codeUnits),
        checkCurrent: () {},
        maxPackets: 1,
        maxBytes: 512,
      ).toList()).single;
      final extra = VideoSavePacketAccumulator(
        expectedPackets: 1,
        streamIndex: 0,
        checkCurrent: () {},
      )..add(packet);
      expect(() => extra.add(packet), throwsA(isA<VideoSavePacketException>()));
      final complete = VideoSavePacketAccumulator(
        expectedPackets: 1,
        streamIndex: 0,
        checkCurrent: () {},
      )..add(packet);
      complete.finish();
      expect(
        complete.finish,
        throwsA(
          isA<VideoSavePacketException>().having(
            (e) => e.code,
            'code',
            'closed',
          ),
        ),
      );
    },
  );
  test(
    'a revoked account cannot finish previously accumulated packets',
    () async {
      final packet = (await VideoSavePacketReport.read(
        Stream.value(line(firstHash, 4, 0).codeUnits),
        checkCurrent: () {},
        maxPackets: 1,
        maxBytes: 512,
      ).toList()).single;
      var current = true;
      final revoked = StateError('source account changed');
      final accumulator = VideoSavePacketAccumulator(
        expectedPackets: 1,
        streamIndex: 0,
        checkCurrent: () {
          if (!current) throw revoked;
        },
      )..add(packet);
      current = false;
      expect(accumulator.finish, throwsA(same(revoked)));
    },
  );
  test(
    'packet identity preserves order and boundaries through a mux',
    () async {
      final packets = await VideoSavePacketReport.read(
        Stream.value([
          ...line(firstHash, 4, 0).codeUnits,
          ...line(secondHash, 3, 1).codeUnits,
        ]),
        checkCurrent: () {},
        maxPackets: 2,
        maxBytes: 1024,
      ).toList();
      VideoSavePacketEvidence collect(Iterable<VideoSavePacket> values) {
        final accumulator = VideoSavePacketAccumulator(
          expectedPackets: 2,
          streamIndex: 0,
          checkCurrent: () {},
        );
        for (final packet in values) {
          accumulator.add(packet);
        }
        return accumulator.finish();
      }

      final input = collect(packets);
      final output = collect(packets);
      final reordered = collect(packets.reversed);
      expect(input.packetCount, 2);
      expect(input.payloadBytes, 7);
      expect(output.payloadSequenceSha256, input.payloadSequenceSha256);
      expect(
        reordered.payloadSequenceSha256,
        isNot(input.payloadSequenceSha256),
      );
    },
  );
}

String line(
  String hash,
  int size,
  int ticks, {
  String flags = 'K__',
  int stream = 0,
}) =>
    'packet|stream_index=$stream|pts=$ticks|dts=$ticks|duration=1|size=$size|pos=${ticks * 4}|flags=$flags|data_hash=SHA256:$hash\n';
