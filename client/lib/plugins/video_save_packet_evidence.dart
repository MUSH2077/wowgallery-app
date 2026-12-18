import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'video_save_packet_report.dart';

/// Ordered compressed-packet identity. This does not validate a decoder, source
/// permissions, encryption, timestamps or producer EOF. Callers must consume
/// and verify the entire native report and bind it to the inspected owned file.
class VideoSavePacketEvidence {
  const VideoSavePacketEvidence._(
    this.packetCount,
    this.payloadBytes,
    this.payloadSequenceSha256,
  );
  final int packetCount, payloadBytes;
  final String payloadSequenceSha256;
}

/// Keeps a constant-size digest rather than retaining every packet or payload.
/// Length framing preserves packet boundaries as well as packet order.
class VideoSavePacketAccumulator {
  VideoSavePacketAccumulator({
    required this.expectedPackets,
    required this.streamIndex,
    required this.checkCurrent,
  }) {
    if (expectedPackets < 1 ||
        expectedPackets > 16777216 ||
        streamIndex < 0 ||
        streamIndex > 1024) {
      throw const VideoSavePacketException('limit');
    }
  }
  final int expectedPackets, streamIndex;
  final void Function() checkCurrent;
  final _capture = _DigestCapture();
  late final ByteConversionSink _hash = crypto.sha256.startChunkedConversion(
    _capture,
  );
  int _count = 0, _bytes = 0;
  bool _closed = false;

  void _check() {
    checkCurrent();
    if (_closed) throw const VideoSavePacketException('closed');
  }

  Never _fail(String code) {
    _closed = true;
    throw VideoSavePacketException(code);
  }

  void add(VideoSavePacket packet) {
    _check();
    if (_count >= expectedPackets || packet.streamIndex != streamIndex) {
      _fail('packet_count_or_stream');
    }
    if (packet.isCorrupt ||
        packet.sizeBytes < 1 ||
        packet.sizeBytes > 9007199254740991 - _bytes) {
      _fail('packet_bounds');
    }
    final size = ByteData(8)..setUint64(0, packet.sizeBytes);
    _hash.add(size.buffer.asUint8List());
    _hash.add(packet.reportedPayloadSha256.codeUnits);
    _count++;
    _bytes += packet.sizeBytes;
    checkCurrent();
  }

  VideoSavePacketEvidence finish() {
    _check();
    if (_count != expectedPackets) _fail('packet_count_or_stream');
    _closed = true;
    _hash.close();
    checkCurrent();
    return VideoSavePacketEvidence._(
      _count,
      _bytes,
      _capture.digest!.toString(),
    );
  }
}

class _DigestCapture implements Sink<crypto.Digest> {
  crypto.Digest? digest;
  @override
  void add(crypto.Digest data) => digest = data;
  @override
  void close() {}
}
