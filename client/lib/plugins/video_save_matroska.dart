// Copyright (C) 2016 The Android Open Source Project
// Copyright (C) 2019 The Android Open Source Project
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
// EBML primitives and field dispatch adapted from Media3 1.9.2 at
// 630c1af455a16b8eb1ab36f49d82d9db799d7f5e. Local changes: asynchronous bounded
// owned reads, strict parents/unknown rejection, raw metadata, streamed
// no-lacing Block/BlockGroup observations and no resync or payload conversion.
// See docs/third_party/media3_matroska.md and media3_matroska.LICENSE.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:random_access_source/random_access_source.dart';

class VideoSaveMatroskaException implements Exception {
  const VideoSaveMatroskaException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveMatroskaException($code)';
}

class VideoSaveMatroskaBinary {
  VideoSaveMatroskaBinary._(List<int> value)
    : bytes = List.unmodifiable(value),
      sha256Hex = sha256.convert(value).toString();
  final List<int> bytes;
  final String sha256Hex;
}

class VideoSaveMatroskaFloat {
  VideoSaveMatroskaFloat._(Uint8List bytes)
    : width = bytes.length,
      rawBits = _unsigned(bytes),
      value = bytes.length == 4
          ? ByteData.sublistView(bytes).getFloat32(0)
          : ByteData.sublistView(bytes).getFloat64(0);
  final int width;
  final BigInt rawBits;
  final double value;
}

class VideoSaveMatroskaMapping {
  VideoSaveMatroskaMapping._(
    this.value,
    this.name,
    this.type,
    this.extraData,
    Map<String, int> dolby,
  ) : dolbyVisionFields = Map.unmodifiable(dolby);
  final int? value;
  final String? name;
  final int type;
  final VideoSaveMatroskaBinary extraData;
  final Map<String, int> dolbyVisionFields;
  bool get perBlockAssociationVerified => false;
}

class VideoSaveMatroskaTrack {
  VideoSaveMatroskaTrack._({
    required this.number,
    required this.uid,
    required this.type,
    required this.codecId,
    required this.codecPrivate,
    required Map<String, int> videoFields,
    Map<String, int>? colourFields,
    Map<String, VideoSaveMatroskaFloat>? masteringFields,
    Map<String, int> trackFields = const {},
    Map<String, String> textFields = const {},
    Map<String, int> audioFields = const {},
    Map<String, VideoSaveMatroskaFloat> audioFloatFields = const {},
    List<VideoSaveMatroskaMapping> mappings = const [],
  }) : videoFields = Map.unmodifiable(videoFields),
       trackFields = Map.unmodifiable(trackFields),
       textFields = Map.unmodifiable(textFields),
       audioFields = Map.unmodifiable(audioFields),
       audioFloatFields = Map.unmodifiable(audioFloatFields),
       colourFields = colourFields == null
           ? null
           : Map.unmodifiable(colourFields),
       masteringFields = masteringFields == null
           ? null
           : Map.unmodifiable(masteringFields),
       blockAdditionMappings = List.unmodifiable(mappings);
  final int number, type;
  final BigInt uid;
  final String codecId;
  final VideoSaveMatroskaBinary? codecPrivate;
  final Map<String, int> videoFields;
  final Map<String, int> trackFields, audioFields;
  final Map<String, String> textFields;
  final Map<String, VideoSaveMatroskaFloat> audioFloatFields;
  final Map<String, int>? colourFields;
  final Map<String, VideoSaveMatroskaFloat>? masteringFields;
  final List<VideoSaveMatroskaMapping> blockAdditionMappings;
  bool get codecPrivateVerified => false;
}

/// Raw storage observations only. PTS is not CodecDelay-adjusted; duration is
/// never synthesized from DefaultDuration, neighboring frames or native DTS.
class VideoSaveMatroskaSample {
  VideoSaveMatroskaSample._({
    required this.trackNumber,
    required this.index,
    required this.outerBlockIdOffset,
    required this.blockIdOffset,
    required this.sizeVintOffset,
    required this.blockPayloadOffset,
    required this.framePayloadOffset,
    required this.frameSize,
    required this.clusterTimestampTicks,
    required this.relativeTimestampTicks,
    required this.timestampScaleNanoseconds,
    required this.keyframe,
    required this.isSimpleBlock,
    this.blockDurationTicks,
    this.discardPaddingNanoseconds,
    List<BigInt> references = const [],
  }) : referenceBlockTicks = List.unmodifiable(references);
  final int trackNumber, index;

  /// Cue outer element, inner Block ID, native packet position and actual frame
  /// payload are intentionally distinct. The pinned FFmpeg reports the Block
  /// payload start, before its track VINT, timecode and flags.
  final int outerBlockIdOffset, blockIdOffset, sizeVintOffset;
  final int blockPayloadOffset, framePayloadOffset, frameSize;
  final int clusterTimestampTicks, relativeTimestampTicks;
  final int timestampScaleNanoseconds;
  final bool keyframe, isSimpleBlock;
  final int? blockDurationTicks;
  final BigInt? discardPaddingNanoseconds;
  final List<BigInt> referenceBlockTicks;
  BigInt get presentationTimestampTicks =>
      BigInt.from(clusterTimestampTicks) + BigInt.from(relativeTimestampTicks);
}

/// Successful finite framing traversal, not source/codec/clear-media authority.
/// A callback can observe samples before a later failure invalidates the walk.
class VideoSaveMatroskaSampleWalk {
  const VideoSaveMatroskaSampleWalk._(
    this.inspection,
    this.sampleCount,
    this.clusterCount,
  );
  final VideoSaveMatroskaInspection inspection;
  final int sampleCount, clusterCount;
}

/// Metadata framing only. The caller exclusively owns a sealed local source,
/// its lifetime, full-file hashes and packet/codec reconciliation. No URL,
/// plugin path, complete-media/encryption or publication grant is accepted.
class VideoSaveMatroskaInspection {
  VideoSaveMatroskaInspection._(
    this.length,
    List<VideoSaveMatroskaTrack> tracks,
    this.skippedClusters,
    Map<String, int> segmentFields,
    Map<String, VideoSaveMatroskaFloat> segmentFloatFields,
  ) : tracks = List.unmodifiable(tracks),
      segmentFields = Map.unmodifiable(segmentFields),
      segmentFloatFields = Map.unmodifiable(segmentFloatFields);
  final int length, skippedClusters;
  final List<VideoSaveMatroskaTrack> tracks;
  final Map<String, int> segmentFields;
  final Map<String, VideoSaveMatroskaFloat> segmentFloatFields;
  bool get completeMediaVerified => false;
  bool get seekIndexesVerified => false;

  static Future<VideoSaveMatroskaInspection> read(
    RandomAccessSource source, {
    required void Function() checkCurrent,
    int maxElements = 65536,
    int maxMetadataBytes = 1024 * 1024,
    int maxSeeks = 65536,
  }) => _read(
    source,
    checkCurrent: checkCurrent,
    maxElements: maxElements,
    maxMetadataBytes: maxMetadataBytes,
    maxSeeks: maxSeeks,
  );

  /// Reuses the metadata reader and walks supported frame headers without
  /// reading payload. The caller may hash the observed bounded frame extent.
  static Future<VideoSaveMatroskaSampleWalk> walkSamples(
    RandomAccessSource source, {
    required void Function() checkCurrent,
    required FutureOr<void> Function(VideoSaveMatroskaSample) onSample,
    int maxElements = 65536,
    int maxMetadataBytes = 1024 * 1024,
    int maxSeeks = 65536,
    int maxSamples = 1048576,
    int maxSampleElements = 8388608,
    int maxSampleHeaderBytes = 64 * 1024 * 1024,
    int maxSampleSeeks = 33554432,
  }) async {
    final walk = _SampleWalk(
      onSample,
      maxSamples,
      maxSampleElements,
      maxSampleHeaderBytes,
      maxSampleSeeks,
    );
    if (maxSamples < 1 ||
        maxSamples > 1048576 ||
        maxSampleElements < 1 ||
        maxSampleElements > 8388608 ||
        maxSampleHeaderBytes < 1 ||
        maxSampleHeaderBytes > 128 * 1024 * 1024 ||
        maxSampleSeeks < 1 ||
        maxSampleSeeks > 33554432) {
      _fail('limit');
    }
    final inspection = await _read(
      source,
      checkCurrent: checkCurrent,
      maxElements: maxElements,
      maxMetadataBytes: maxMetadataBytes,
      maxSeeks: maxSeeks,
      walk: walk,
    );
    return VideoSaveMatroskaSampleWalk._(
      inspection,
      walk.samples,
      walk.clusters,
    );
  }

  static Future<VideoSaveMatroskaInspection> _read(
    RandomAccessSource source, {
    required void Function() checkCurrent,
    required int maxElements,
    required int maxMetadataBytes,
    required int maxSeeks,
    _SampleWalk? walk,
  }) async {
    Object? revoked;
    void guard() {
      if (revoked != null) throw revoked!;
      try {
        checkCurrent();
      } catch (error) {
        revoked = error;
        rethrow;
      }
    }

    guard();
    if (maxElements < 1 ||
        maxElements > 65536 ||
        maxMetadataBytes < 1 ||
        maxMetadataBytes > 8 * 1024 * 1024 ||
        maxSeeks < 1 ||
        maxSeeks > 262144) {
      _fail('limit');
    }
    try {
      final length = await source.length();
      guard();
      if (length < 1 || length > 9007199254740991) _fail('bounds');
      final reader = _Reader(
        source,
        guard,
        length,
        maxElements,
        maxMetadataBytes,
        maxSeeks,
        walk,
      );
      final result = await reader.inspect();
      guard();
      final actual = await source.length();
      guard();
      if (actual != length) _fail('changed');
      return result;
    } catch (error) {
      guard();
      if (error is VideoSaveMatroskaException) rethrow;
      if (error is Exception) _fail('malformed');
      rethrow;
    }
  }
}

class _Element {
  const _Element(this.id, this.offset, this.end, this.start, this.sizeOffset);
  final int id, offset, end, start, sizeOffset;
  int get size => end - offset;
}

class _SampleWalk {
  _SampleWalk(
    this.onSample,
    this.maxSamples,
    this.maxElements,
    this.maxBytes,
    this.maxSeeks,
  );
  final FutureOr<void> Function(VideoSaveMatroskaSample) onSample;
  final int maxSamples, maxElements, maxBytes, maxSeeks;
  int samples = 0, elements = 0, bytes = 0, seeks = 0, clusters = 0;
  final ordinals = <int, int>{};
}

class _Frame {
  const _Frame(
    this.element,
    this.track,
    this.payload,
    this.relative,
    this.keyframe,
    this.simple,
  );
  final _Element element;
  final int track, payload, relative;
  final bool keyframe, simple;
}

class _Reader {
  _Reader(
    this.source,
    this.check,
    this.length,
    this.maxElements,
    this.maxBytes,
    this.maxSeeks,
    this.walk,
  );
  final RandomAccessSource source;
  final void Function() check;
  final int length, maxElements, maxBytes, maxSeeks;
  final _SampleWalk? walk;
  bool sampleFraming = false;
  int elements = 0, bytes = 0, seeks = 0, clusters = 0;
  int segmentSize = 0;
  final cueTrackNumbers = <int>{};

  Future<Uint8List> at(int offset, int count) async {
    check();
    if (offset < 0 ||
        count < 0 ||
        count > 65536 ||
        offset > length ||
        count > length - offset) {
      _fail('bounds');
    }
    final w = sampleFraming ? walk : null;
    if (w != null) {
      if (++w.seeks > w.maxSeeks || count > w.maxBytes - w.bytes) {
        _fail('limit');
      }
      w.bytes += count;
    } else {
      if (++seeks > maxSeeks || count > maxBytes - bytes) _fail('limit');
      bytes += count;
    }
    await source.mustSeek(offset);
    check();
    final position = await source.position();
    check();
    if (position != offset) _fail('bounds');
    final result = await source.read(count);
    check();
    if (result.length != count) _fail('malformed');
    return Uint8List.fromList(result);
  }

  Future<(BigInt, int)> vint(
    int offset,
    int end, {
    required bool id,
    bool trackNumber = false,
  }) async {
    if (offset >= end) _fail('bounds');
    final first = (await at(offset, 1)).single;
    var width = 1, mask = 128;
    while (width <= 8 && first & mask == 0) {
      width++;
      mask >>= 1;
    }
    if (width > (id ? 4 : 8) || width > end - offset) _fail('malformed');
    final data = await at(offset, width);
    var value = _unsigned(data);
    final marker = BigInt.one << (7 * width);
    final payload = value - marker;
    final max = marker - BigInt.one;
    if (id) {
      if (payload == BigInt.zero ||
          payload == max ||
          width > 1 &&
              payload < (BigInt.one << (7 * (width - 1))) - BigInt.one) {
        _fail('malformed');
      }
    } else {
      value = payload;
      if (!trackNumber && value == max) _fail('unknown_size_unsupported');
    }
    return (value, width);
  }

  Future<_Element> header(int offset, int end) async {
    check();
    if (sampleFraming && walk != null) {
      if (++walk!.elements > walk!.maxElements) _fail('limit');
    } else if (++elements > maxElements) {
      _fail('limit');
    }
    final id = await vint(offset, end, id: true);
    final size = await vint(offset + id.$2, end, id: false);
    final dataOffset = offset + id.$2 + size.$2;
    if (size.$1 > BigInt.from(end - dataOffset)) _fail('bounds');
    return _Element(
      id.$1.toInt(),
      dataOffset,
      dataOffset + size.$1.toInt(),
      offset,
      offset + id.$2,
    );
  }

  Future<void> children(
    _Element parent,
    int depth,
    Future<void> Function(_Element) onChild,
  ) async {
    if (depth > 12) _fail('limit');
    var crcSeen = false;
    for (var cursor = parent.offset; cursor < parent.end;) {
      check();
      final child = await header(cursor, parent.end);
      if (child.id == 0xec) {
        // Void is defined opaque padding, not an unknown semantic element.
      } else if (child.id == 0xbf) {
        if (child.size != 4 || crcSeen || cursor != parent.offset) {
          _fail('malformed');
        }
        crcSeen = true;
        await at(
          child.offset,
          4,
        ); // Presence/framing only; no CRC-validity claim.
      } else {
        await onChild(child);
      }
      cursor = child.end;
    }
    check();
  }

  Future<BigInt> unsigned(_Element element) async {
    if (element.size < 1 || element.size > 8) _fail('malformed');
    return _unsigned(await at(element.offset, element.size));
  }

  Future<BigInt> signed(_Element element) async {
    if (element.size < 1 || element.size > 8) _fail('malformed');
    final data = await at(element.offset, element.size);
    final value = _unsigned(data);
    return data.first & 0x80 == 0
        ? value
        : value - (BigInt.one << (8 * data.length));
  }

  Future<int> integer(_Element element) async {
    final value = await unsigned(element);
    if (value > BigInt.from(9007199254740991)) _fail('unsupported_value');
    return value.toInt();
  }

  Future<String> string(_Element element, {int max = 4096}) async {
    if (element.size < 1 || element.size > max) _fail('limit');
    final data = await at(element.offset, element.size);
    var end = data.length;
    while (end > 0 && data[end - 1] == 0) {
      end--;
    }
    if (data.take(end).contains(0)) _fail('malformed');
    return utf8.decode(data.sublist(0, end));
  }

  Future<VideoSaveMatroskaBinary> binary(_Element element) async {
    if (element.size < 1 || element.size > 65536) _fail('limit');
    return VideoSaveMatroskaBinary._(await at(element.offset, element.size));
  }

  Future<VideoSaveMatroskaFloat> floating(_Element element) async {
    if (element.size != 4 && element.size != 8) _fail('malformed');
    final value = VideoSaveMatroskaFloat._(
      await at(element.offset, element.size),
    );
    if (!value.value.isFinite) _fail('unsupported_value');
    return value;
  }

  void unique(Set<int> seen, int id) {
    if (!seen.add(id)) _fail('duplicate');
  }

  Future<VideoSaveMatroskaInspection> inspect() async {
    final ebml = await header(0, length);
    if (ebml.id != 0x1a45dfa3) _fail('header');
    final values = <int, int>{}, seen = <int>{};
    String? docType;
    await children(ebml, 1, (e) async {
      unique(seen, e.id);
      if (e.id == 0x4282) {
        docType = await string(e, max: 16);
      } else if ({
        0x4286,
        0x42f7,
        0x42f2,
        0x42f3,
        0x4287,
        0x4285,
      }.contains(e.id)) {
        values[e.id] = await integer(e);
      } else {
        _fail('unsupported_element');
      }
    });
    if (docType != 'matroska' ||
        values[0x4286] != 1 ||
        values[0x42f7] != 1 ||
        values[0x42f2] != 4 ||
        values[0x42f3] != 8 ||
        !{2, 3, 4}.contains(values[0x4287]) ||
        !{1, 2}.contains(values[0x4285])) {
      _fail('header_unsupported');
    }
    final segment = await header(ebml.end, length);
    if (segment.id != 0x18538067 || segment.end != length) _fail('bounds');
    segmentSize = segment.size;
    final tracks = <VideoSaveMatroskaTrack>[], topSeen = <int>{};
    final info = <String, int>{},
        infoFloats = <String, VideoSaveMatroskaFloat>{};
    final positions = <int, int>{}, seekTargets = <(int, int)>[];
    await children(segment, 1, (e) async {
      if (e.id == 0x1f43b675) {
        clusters++;
        if (walk != null) {
          if (tracks.isEmpty || !info.containsKey('TimestampScale')) {
            _fail('sample_metadata_order');
          }
          for (final track in tracks) {
            if (track.trackFields['FlagLacing'] != 0) {
              _fail('lacing_unsupported');
            }
            if ((track.trackFields['MaxBlockAdditionID'] ?? 0) != 0 ||
                track.blockAdditionMappings.any((m) => m.value != null)) {
              _fail('mapping_unsupported');
            }
          }
          await readCluster(e, tracks, info['TimestampScale']!);
        }
        return;
      }
      unique(topSeen, e.id);
      positions[e.start - segment.offset] = e.id;
      if (e.id == 0x1549a966) {
        final seen = <int>{};
        await children(e, 2, (v) async {
          unique(seen, v.id);
          switch (v.id) {
            case 0x2ad7b1:
              final n = await integer(v);
              if (n < 1) _fail('unsupported_value');
              info['TimestampScale'] = n;
            case 0x4489:
              final n = await floating(v);
              if (n.value < 0) _fail('unsupported_value');
              infoFloats['Duration'] = n;
            case 0x4d80 || 0x5741 || 0x7ba9:
              await string(v);
            case 0x73a4:
              if (v.size != 16) _fail('malformed');
              await at(v.offset, 16);
            case 0x4461:
              if (v.size != 8) _fail('malformed');
              await at(v.offset, 8);
            default:
              _fail('unsupported_element');
          }
        });
      } else if (e.id == 0x114d9b74) {
        await children(e, 2, (entry) async {
          if (entry.id != 0x4dbb || seekTargets.length >= 64) {
            _fail('unsupported_element');
          }
          final seen = <int>{};
          int? id, position;
          await children(entry, 3, (v) async {
            unique(seen, v.id);
            if (v.id == 0x53ab) {
              if (v.size < 1 || v.size > 4) _fail('malformed');
              id = _unsigned(await at(v.offset, v.size)).toInt();
              if (!{
                0x1549a966,
                0x1654ae6b,
                0x1c53bb6b,
                0x1254c367,
              }.contains(id)) {
                _fail('unsupported_element');
              }
            } else if (v.id == 0x53ac) {
              position = await integer(v);
            } else {
              _fail('unsupported_element');
            }
          });
          if (id == null || position == null || position! >= segmentSize) {
            _fail('bounds');
          }
          seekTargets.add((id!, position!));
        });
      } else if (e.id == 0x1c53bb6b) {
        await readCues(e);
      } else if (e.id == 0x1254c367) {
        await readTags(e, 2);
      } else if (e.id == 0x1654ae6b) {
        await children(e, 2, (entry) async {
          if (entry.id != 0xae) _fail('unsupported_element');
          if (tracks.length >= 8) _fail('limit');
          final track = await readTrack(entry);
          if (tracks.any(
            (t) => t.number == track.number || t.uid == track.uid,
          )) {
            _fail('duplicate');
          }
          tracks.add(track);
        });
      } else {
        _fail('unsupported_element');
      }
    });
    if (tracks.isEmpty || clusters == 0) _fail('required_metadata');
    for (final target in seekTargets) {
      if (positions[target.$2] != target.$1) _fail('seek_association');
    }
    if (cueTrackNumbers.any((n) => !tracks.any((t) => t.number == n))) {
      _fail('seek_association');
    }
    return VideoSaveMatroskaInspection._(
      length,
      tracks,
      walk == null ? clusters : 0,
      info,
      infoFloats,
    );
  }

  Future<void> readCluster(
    _Element parent,
    List<VideoSaveMatroskaTrack> tracks,
    int scale,
  ) async {
    sampleFraming = true;
    final before = walk!.samples;
    int? timestamp;
    try {
      await children(parent, 2, (e) async {
        if (e.id == 0xe7) {
          if (timestamp != null || walk!.samples != before) _fail('duplicate');
          timestamp = await integer(e);
        } else if (e.id == 0xa3) {
          if (timestamp == null) _fail('required_metadata');
          final block = await readBlock(e, tracks, simple: true);
          await emitSample(block, e.start, timestamp!, scale);
        } else if (e.id == 0xa0) {
          if (timestamp == null) _fail('required_metadata');
          await readGroup(e, tracks, timestamp!, scale);
        } else {
          _fail('unsupported_element');
        }
      });
      if (timestamp == null || walk!.samples == before) {
        _fail('required_metadata');
      }
      walk!.clusters++;
    } finally {
      sampleFraming = false;
    }
  }

  Future<void> readGroup(
    _Element group,
    List<VideoSaveMatroskaTrack> tracks,
    int timestamp,
    int scale,
  ) async {
    _Frame? frame;
    int? duration;
    BigInt? discard;
    final references = <BigInt>[], seen = <int>{};
    await children(group, 3, (e) async {
      unique(seen, e.id);
      switch (e.id) {
        case 0xa1:
          frame = await readBlock(e, tracks, simple: false);
        case 0x9b:
          duration = await integer(e);
        case 0xfb:
          references.add(await signed(e));
        case 0x75a2:
          discard = await signed(e);
        case 0x75a1:
          _fail('block_additions_unsupported');
        default:
          _fail('unsupported_element');
      }
    });
    if (frame == null) _fail('required_metadata');
    await emitSample(
      frame!,
      group.start,
      timestamp,
      scale,
      keyframe: references.isEmpty,
      duration: duration,
      discard: discard,
      references: references,
    );
  }

  Future<_Frame> readBlock(
    _Element block,
    List<VideoSaveMatroskaTrack> tracks, {
    required bool simple,
  }) async {
    final track = await vint(
      block.offset,
      block.end,
      id: false,
      trackNumber: true,
    );
    if (track.$1 < BigInt.one ||
        track.$1 > BigInt.from(65535) ||
        !tracks.any((t) => BigInt.from(t.number) == track.$1)) {
      _fail('sample_track');
    }
    final start = block.offset + track.$2;
    if (block.end - start <= 3) _fail('bounds');
    final header = ByteData.sublistView(await at(start, 3));
    final flags = header.getUint8(2);
    if (flags & 6 != 0) _fail('lacing_unsupported');
    if (flags & (simple ? 0x7f : 0xff) != 0) _fail('block_flags_unsupported');
    return _Frame(
      block,
      track.$1.toInt(),
      start + 3,
      header.getInt16(0),
      simple && flags & 0x80 != 0,
      simple,
    );
  }

  Future<void> emitSample(
    _Frame frame,
    int outer,
    int timestamp,
    int scale, {
    bool? keyframe,
    int? duration,
    BigInt? discard,
    List<BigInt> references = const [],
  }) async {
    final w = walk!;
    if (w.samples >= w.maxSamples) _fail('limit');
    final index = w.ordinals[frame.track] ?? 0;
    final sample = VideoSaveMatroskaSample._(
      trackNumber: frame.track,
      index: index,
      outerBlockIdOffset: outer,
      blockIdOffset: frame.element.start,
      sizeVintOffset: frame.element.sizeOffset,
      blockPayloadOffset: frame.element.offset,
      framePayloadOffset: frame.payload,
      frameSize: frame.element.end - frame.payload,
      clusterTimestampTicks: timestamp,
      relativeTimestampTicks: frame.relative,
      timestampScaleNanoseconds: scale,
      keyframe: keyframe ?? frame.keyframe,
      isSimpleBlock: frame.simple,
      blockDurationTicks: duration,
      discardPaddingNanoseconds: discard,
      references: references,
    );
    check();
    await w.onSample(sample);
    check();
    w.ordinals[frame.track] = index + 1;
    w.samples++;
  }

  Future<void> readCues(_Element parent) async {
    await children(parent, 2, (point) async {
      if (point.id != 0xbb) _fail('unsupported_element');
      var timeSeen = false;
      final pointTracks = <int>{};
      await children(point, 3, (e) async {
        if (e.id == 0xb3) {
          if (timeSeen) _fail('duplicate');
          timeSeen = true;
          await integer(e);
        } else if (e.id == 0xb7) {
          final values = <int, int>{};
          await children(e, 4, (v) async {
            if (!{0xf7, 0xf1, 0xf0, 0xb2, 0x5378, 0xea}.contains(v.id)) {
              _fail('unsupported_element');
            }
            if (values.containsKey(v.id)) _fail('duplicate');
            values[v.id] = await integer(v);
          });
          final track = values[0xf7], position = values[0xf1];
          if (track == null ||
              track < 1 ||
              track > 65535 ||
              position == null ||
              position >= segmentSize ||
              (values[0x5378] ?? 1) < 1 ||
              (values[0xea] ?? 0) != 0) {
            _fail('unsupported_value');
          }
          if (!pointTracks.add(track)) _fail('duplicate');
          cueTrackNumbers.add(track);
          if (pointTracks.length > 8 || cueTrackNumbers.length > 8) {
            _fail('limit');
          }
        } else {
          _fail('unsupported_element');
        }
      });
      if (!timeSeen || pointTracks.isEmpty) _fail('required_metadata');
    });
  }

  Future<void> readTags(_Element parent, int depth) async {
    final seen = <int>{};
    var childrenSeen = 0;
    await children(parent, depth, (e) async {
      final master = switch (parent.id) {
        0x1254c367 => e.id == 0x7373,
        0x7373 => e.id == 0x63c0 || e.id == 0x67c8,
        0x67c8 => e.id == 0x67c8,
        _ => false,
      };
      if (master) {
        if (e.id == 0x63c0) unique(seen, e.id);
        childrenSeen++;
        await readTags(e, depth + 1);
      } else {
        if (parent.id == 0x63c0) {
          if (e.id == 0x63c5) {
            await unsigned(e);
          } else if (e.id == 0x68ca) {
            unique(seen, e.id);
            await integer(e);
          } else if (e.id == 0x63ca) {
            unique(seen, e.id);
            await string(e, max: 64);
          } else {
            _fail('unsupported_element');
          }
        } else if (parent.id == 0x67c8) {
          unique(seen, e.id);
          if ({0x45a3, 0x447a, 0x447b, 0x4487}.contains(e.id)) {
            await string(e);
          } else if (e.id == 0x4485) {
            await binary(e);
          } else if (e.id == 0x4484) {
            if (await integer(e) > 1) _fail('unsupported_value');
          } else {
            _fail('unsupported_element');
          }
        } else {
          _fail('unsupported_element');
        }
      }
    });
    if (parent.id == 0x67c8 &&
        (!seen.contains(0x45a3) ||
            seen.contains(0x4487) && seen.contains(0x4485) ||
            !seen.contains(0x4487) &&
                !seen.contains(0x4485) &&
                childrenSeen == 0)) {
      _fail('required_metadata');
    }
    if ((parent.id == 0x1254c367 || parent.id == 0x7373) && childrenSeen == 0) {
      _fail('required_metadata');
    }
  }

  Future<VideoSaveMatroskaTrack> readTrack(_Element parent) async {
    final values = <int, int>{}, video = <String, int>{}, seen = <int>{};
    final trackFields = <String, int>{},
        textFields = <String, String>{},
        audio = <String, int>{};
    final audioFloats = <String, VideoSaveMatroskaFloat>{},
        mappings = <VideoSaveMatroskaMapping>[];
    Map<String, int>? colour;
    Map<String, VideoSaveMatroskaFloat>? mastering;
    BigInt? uid;
    String? codec;
    VideoSaveMatroskaBinary? private;
    await children(parent, 3, (e) async {
      if (e.id == 0x6d80) _fail('content_encodings_unsupported');
      if (e.id == 0x41e4) {
        if (mappings.length >= 2) _fail('limit');
        mappings.add(await readMapping(e));
        return;
      }
      unique(seen, e.id);
      if ({0xd7, 0x83}.contains(e.id)) {
        values[e.id] = await integer(e);
      } else if (e.id == 0x73c5) {
        uid = await unsigned(e);
      } else if (e.id == 0x86) {
        codec = await string(e, max: 64);
      } else if (e.id == 0x63a2) {
        private = await binary(e);
      } else if (_trackFields.containsKey(e.id)) {
        final n = await integer(e);
        if (({0xb9, 0x88, 0x55aa, 0x9c}.contains(e.id) && n > 1) ||
            e.id == 0x55ee && n > 2147483647 ||
            e.id == 0x23e383 && n == 0) {
          _fail('unsupported_value');
        }
        trackFields[_trackFields[e.id]!] = n;
      } else if (_trackStrings.containsKey(e.id)) {
        textFields[_trackStrings[e.id]!] = await string(e);
      } else if (e.id == 0xe1) {
        final aSeen = <int>{};
        await children(e, 4, (a) async {
          unique(aSeen, a.id);
          if (a.id == 0xb5 || a.id == 0x78b5) {
            final value = await floating(a);
            if (value.value <= 0 || value.value > 768000) {
              _fail('unsupported_value');
            }
            audioFloats[a.id == 0xb5
                    ? 'SamplingFrequency'
                    : 'OutputSamplingFrequency'] =
                value;
          } else if (a.id == 0x9f || a.id == 0x6264) {
            final n = await integer(a);
            if (n < 1 || n > (a.id == 0x9f ? 32 : 64)) {
              _fail('unsupported_value');
            }
            audio[a.id == 0x9f ? 'Channels' : 'BitDepth'] = n;
          } else {
            _fail('unsupported_element');
          }
        });
      } else if (e.id == 0xe0) {
        final vSeen = <int>{};
        await children(e, 4, (v) async {
          unique(vSeen, v.id);
          if (v.id == 0x55b0) {
            final parsed = await readColour(v);
            colour = parsed.$1;
            mastering = parsed.$2;
          } else {
            final name = _videoFields[v.id];
            if (name == null) _fail('unsupported_element');
            final n = await integer(v);
            if (!_videoValue(v.id, n)) _fail('unsupported_value');
            video[name] = n;
          }
        });
      } else {
        _fail('unsupported_element');
      }
    });
    final type = values[0x83];
    if (values[0xd7] == null ||
        values[0xd7]! < 1 ||
        values[0xd7]! > 65535 ||
        uid == null ||
        uid! <= BigInt.zero ||
        codec == null) {
      _fail('required_metadata');
    }
    if (type != 1 && type != 2) _fail('track_type_unsupported');
    const videoCodecs = {'V_MPEG4/ISO/AVC', 'V_MPEGH/ISO/HEVC', 'V_AV1'};
    const audioCodecs = {'A_AAC', 'A_FLAC', 'A_EAC3'};
    if (!(type == 1 ? videoCodecs : audioCodecs).contains(codec)) {
      _fail('codec_unsupported');
    }
    if (type == 1) {
      if (!seen.contains(0xe0) ||
          seen.contains(0xe1) ||
          video['PixelWidth'] == null ||
          video['PixelHeight'] == null) {
        _fail('required_metadata');
      }
      if ((video['PixelCropLeft'] ?? 0) + (video['PixelCropRight'] ?? 0) >=
              video['PixelWidth']! ||
          (video['PixelCropTop'] ?? 0) + (video['PixelCropBottom'] ?? 0) >=
              video['PixelHeight']! ||
          video['FlagInterlaced'] == 2 &&
              !{null, 0, 2}.contains(video['FieldOrder']) ||
          video['FlagInterlaced'] == 1 && video['FieldOrder'] == 0) {
        _fail('unsupported_value');
      }
    } else if (!seen.contains(0xe1) ||
        seen.contains(0xe0) ||
        audioFloats['SamplingFrequency'] == null ||
        audio['Channels'] == null ||
        mappings.isNotEmpty) {
      _fail('required_metadata');
    }
    final blob = private?.bytes;
    final framed = switch (codec) {
      'V_MPEG4/ISO/AVC' => blob != null && blob.length >= 7 && blob[0] == 1,
      'V_MPEGH/ISO/HEVC' => blob != null && blob.length >= 23 && blob[0] == 1,
      'V_AV1' => blob != null && blob.length >= 4 && blob[0] == 0x81,
      'A_AAC' => blob != null && blob.length >= 2,
      'A_FLAC' =>
        blob != null &&
            blob.length >= 42 &&
            blob[0] == 0x66 &&
            blob[1] == 0x4c &&
            blob[2] == 0x61 &&
            blob[3] == 0x43 &&
            blob[4] & 127 == 0 &&
            blob[5] == 0 &&
            blob[6] == 0 &&
            blob[7] == 34,
      'A_EAC3' => blob == null,
      _ => false,
    };
    if (!framed) _fail('codec_private_unsupported');
    final ids = <int>{}, types = <int>{};
    if (mappings.length > 1) _fail('mapping_unsupported');
    final max = trackFields['MaxBlockAdditionID'];
    for (final mapping in mappings) {
      if (!types.add(mapping.type)) _fail('duplicate');
      final id = mapping.value;
      if (id != null && (id < 2 || max == null || id > max || !ids.add(id))) {
        _fail('mapping_association');
      }
      final profile = mapping.dolbyVisionFields['profile'];
      if (profile == 9
          ? codec != 'V_MPEG4/ISO/AVC'
          : codec != 'V_MPEGH/ISO/HEVC') {
        _fail('mapping_association');
      }
    }
    if ((max ?? 0) > 0 && mappings.isEmpty) _fail('mapping_association');
    return VideoSaveMatroskaTrack._(
      number: values[0xd7]!,
      uid: uid!,
      type: type!,
      codecId: codec!,
      codecPrivate: private,
      videoFields: video,
      colourFields: colour,
      masteringFields: mastering,
      trackFields: trackFields,
      textFields: textFields,
      audioFields: audio,
      audioFloatFields: audioFloats,
      mappings: mappings,
    );
  }

  Future<VideoSaveMatroskaMapping> readMapping(_Element parent) async {
    int? value, type;
    String? name;
    VideoSaveMatroskaBinary? extra;
    final seen = <int>{};
    await children(parent, 4, (e) async {
      unique(seen, e.id);
      switch (e.id) {
        case 0x41f0:
          value = await integer(e);
        case 0x41e7:
          type = await integer(e);
        case 0x41a4:
          name = await string(e, max: 128);
          if (name!.codeUnits.any((n) => n < 32 || n > 126)) {
            _fail('unsupported_value');
          }
        case 0x41ed:
          if (e.size != 24) _fail('mapping_unsupported');
          extra = await binary(e);
        default:
          _fail('unsupported_element');
      }
    });
    if (type != 0x64766343 && type != 0x64767643) _fail('mapping_unsupported');
    final b = extra?.bytes;
    if (b == null || b.length != 24) _fail('mapping_unsupported');
    final profile = b[2] >> 1,
        level = ((b[2] & 1) << 5) | (b[3] >> 3),
        compat = b[4] >> 4;
    if (b[0] != 1 ||
        b[1] != 0 ||
        b[3] & 7 != 5 ||
        b[4] & 15 != 0 ||
        b.skip(5).any((n) => n != 0) ||
        level < 1 ||
        level > 13 ||
        !({
              5: {0},
              8: {1, 4},
              9: {2},
            }[profile]?.contains(compat) ??
            false) ||
        type != (profile == 5 ? 0x64766343 : 0x64767643)) {
      _fail('mapping_unsupported');
    }
    return VideoSaveMatroskaMapping._(value, name, type!, extra!, {
      'versionMajor': b[0],
      'versionMinor': b[1],
      'profile': profile,
      'level': level,
      'rpuPresent': 1,
      'baseLayerPresent': 1,
      'enhancementLayerPresent': 0,
      'compatibilityId': compat,
    });
  }

  Future<(Map<String, int>, Map<String, VideoSaveMatroskaFloat>?)> readColour(
    _Element parent,
  ) async {
    final values = <String, int>{}, seen = <int>{};
    Map<String, VideoSaveMatroskaFloat>? mastering;
    await children(parent, 5, (e) async {
      unique(seen, e.id);
      if (e.id == 0x55d0) {
        final parsed = <String, VideoSaveMatroskaFloat>{}, mSeen = <int>{};
        await children(e, 6, (m) async {
          unique(mSeen, m.id);
          final name = _masteringNames[m.id];
          if (name == null) _fail('unsupported_element');
          final value = await floating(m);
          if (value.value < 0 || m.id <= 0x55d8 && value.value > 1) {
            _fail('unsupported_value');
          }
          parsed[name] = value;
        });
        if (parsed.containsKey('LuminanceMin') &&
            parsed.containsKey('LuminanceMax') &&
            parsed['LuminanceMin']!.value > parsed['LuminanceMax']!.value) {
          _fail('unsupported_value');
        }
        mastering = parsed;
      } else {
        final name = _colourNames[e.id];
        if (name == null) _fail('unsupported_element');
        final value = await integer(e);
        final accepted = switch (e.id) {
          // Fixed-writer H.273/SMPTE ST 2128 compatibility extension for 15.
          // The pinned Matroska XML still enumerates only 0..14; 16+ stays out.
          0x55b1 => value <= 15 && value != 3,
          0x55b2 => value <= 64,
          0x55b3 || 0x55b4 || 0x55b5 || 0x55b6 => value <= 4,
          0x55b7 || 0x55b8 => value <= 2,
          0x55b9 => value <= 3,
          0x55ba => value >= 1 && value <= 18 && value != 3,
          0x55bb => (value >= 1 && value <= 12 && value != 3) || value == 22,
          0x55bc || 0x55bd => value <= 65535,
          _ => false,
        };
        if (!accepted) _fail('unsupported_value');
        values[name] = value;
      }
    });
    return (values, mastering);
  }
}

const _videoFields = {
  0xb0: 'PixelWidth',
  0xba: 'PixelHeight',
  0x54b0: 'DisplayWidth',
  0x54ba: 'DisplayHeight',
  0x54b2: 'DisplayUnit',
  0x54aa: 'PixelCropBottom',
  0x54bb: 'PixelCropTop',
  0x54cc: 'PixelCropLeft',
  0x54dd: 'PixelCropRight',
  0x9a: 'FlagInterlaced',
  0x9d: 'FieldOrder',
  0x53b8: 'StereoMode',
  0x53c0: 'AlphaMode',
};
const _trackFields = {
  0xb9: 'FlagEnabled',
  0x88: 'FlagDefault',
  0x55aa: 'FlagForced',
  0x9c: 'FlagLacing',
  0x23e383: 'DefaultDuration',
  0x56aa: 'CodecDelay',
  0x56bb: 'SeekPreRoll',
  0x55ee: 'MaxBlockAdditionID',
};
const _trackStrings = {
  0x536e: 'Name',
  0x22b59c: 'Language',
  0x22b59d: 'LanguageBCP47',
  0x258688: 'CodecName',
};
bool _videoValue(int id, int n) => switch (id) {
  0xb0 || 0xba || 0x54b0 || 0x54ba => n >= 1 && n <= 1048576,
  0x54b2 => n <= 4,
  0x9a => n <= 2,
  0x9d => {0, 1, 2, 6, 9, 14}.contains(n),
  0x53b8 => n == 0,
  0x53c0 => n == 0,
  _ => n <= 1048576,
};
const _colourNames = {
  0x55b1: 'MatrixCoefficients',
  0x55b2: 'BitsPerChannel',
  0x55b3: 'ChromaSubsamplingHorz',
  0x55b4: 'ChromaSubsamplingVert',
  0x55b5: 'CbSubsamplingHorz',
  0x55b6: 'CbSubsamplingVert',
  0x55b7: 'ChromaSitingHorz',
  0x55b8: 'ChromaSitingVert',
  0x55b9: 'Range',
  0x55ba: 'TransferCharacteristics',
  0x55bb: 'Primaries',
  0x55bc: 'MaxCLL',
  0x55bd: 'MaxFALL',
};
const _masteringNames = {
  0x55d1: 'PrimaryRChromaticityX',
  0x55d2: 'PrimaryRChromaticityY',
  0x55d3: 'PrimaryGChromaticityX',
  0x55d4: 'PrimaryGChromaticityY',
  0x55d5: 'PrimaryBChromaticityX',
  0x55d6: 'PrimaryBChromaticityY',
  0x55d7: 'WhitePointChromaticityX',
  0x55d8: 'WhitePointChromaticityY',
  0x55d9: 'LuminanceMax',
  0x55da: 'LuminanceMin',
};

BigInt _unsigned(List<int> bytes) {
  var value = BigInt.zero;
  for (final byte in bytes) {
    value = (value << 8) | BigInt.from(byte);
  }
  return value;
}

Never _fail(String code) => throw VideoSaveMatroskaException(code);
