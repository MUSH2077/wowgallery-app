// SIDX field decoding adapted from Eyevinn/mp4ff, mp4/sidx.go at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// See docs/third_party/mp4ff_segment_index.md for attribution and local changes.
import 'dart:typed_data';

import 'video_save_iso_structure.dart';

/// Index metadata only, never proof of complete, clear or downloadable media.
class VideoSaveIsoSegmentIndex {
  const VideoSaveIsoSegmentIndex._(
    this.referenceId,
    this.timescale,
    this.earliestPresentationTime,
    this.duration,
    this.references,
  );

  final int referenceId, timescale, earliestPresentationTime, duration;
  final List<VideoSaveIsoSegmentReference> references;

  static Future<VideoSaveIsoSegmentIndex> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
  ) async {
    if (box.type != 'sidx') {
      throw const VideoSaveIsoException('index_structure');
    }
    final fullBox = ByteData.sublistView(
      await reader.fields(box, offset: 0, count: 4),
    );
    final version = fullBox.getUint8(0);
    if (version > 1 || (fullBox.getUint32(0) & 0xffffff) != 0) {
      throw const VideoSaveIsoException('index_unsupported');
    }
    final headerSize = version == 0 ? 24 : 32;
    final header = ByteData.sublistView(
      await reader.fields(box, offset: 0, count: headerSize),
    );
    final referenceId = header.getUint32(4);
    final timescale = header.getUint32(8);
    final earliest = version == 0 ? header.getUint32(12) : _uint64(header, 12);
    final firstOffset = version == 0
        ? header.getUint32(16)
        : _uint64(header, 20);
    final count = header.getUint16(headerSize - 2);
    if (count > 16384) throw const VideoSaveIsoException('limit');
    if (header.getUint32(0) != fullBox.getUint32(0) ||
        timescale == 0 ||
        header.getUint16(headerSize - 4) != 0 ||
        box.headerOffset + box.boxSize - box.dataOffset !=
            headerSize + count * 12) {
      throw const VideoSaveIsoException('index_structure');
    }
    final boxEnd = box.headerOffset + box.boxSize;
    if (firstOffset > reader.length - boxEnd) {
      throw const VideoSaveIsoException('index_bounds');
    }
    var cursor = boxEnd + firstOffset;
    var duration = 0;
    final references = <VideoSaveIsoSegmentReference>[];
    for (var index = 0; index < count;) {
      final remaining = count - index;
      final batch = remaining < 1024 ? remaining : 1024;
      final entries = ByteData.sublistView(
        await reader.fields(
          box,
          offset: headerSize + index * 12,
          count: batch * 12,
        ),
      );
      for (var offset = 0; offset < batch * 12; offset += 12) {
        final work = entries.getUint32(offset);
        if (work >> 31 != 0) {
          throw const VideoSaveIsoException('index_unsupported');
        }
        final size = work & 0x7fffffff;
        final segmentDuration = entries.getUint32(offset + 4);
        if (size == 0 || size > reader.length - cursor) {
          throw const VideoSaveIsoException('index_bounds');
        }
        final next = cursor + size;
        duration += segmentDuration;
        if (duration > _maxExactInteger - earliest) {
          throw const VideoSaveIsoException('index_bounds');
        }
        final sap = entries.getUint32(offset + 8);
        references.add(
          VideoSaveIsoSegmentReference._(
            cursor,
            next,
            segmentDuration,
            sap >> 31 != 0,
            (sap >> 28) & 7,
            sap & 0x0fffffff,
          ),
        );
        cursor = next;
      }
      index += batch;
    }
    return VideoSaveIsoSegmentIndex._(
      referenceId,
      timescale,
      earliest,
      duration,
      List.unmodifiable(references),
    );
  }

  static const _maxExactInteger = 9007199254740991;
  static int _uint64(ByteData input, int offset) {
    final high = input.getUint32(offset);
    if (high > 0x1fffff) throw const VideoSaveIsoException('index_bounds');
    return high * 4294967296 + input.getUint32(offset + 4);
  }
}

class VideoSaveIsoSegmentReference {
  const VideoSaveIsoSegmentReference._(
    this.start,
    this.end,
    this.duration,
    this.startsWithSap,
    this.sapType,
    this.sapDeltaTime,
  );

  /// Half-open byte extent, in the actual source object.
  final int start, end;

  /// Duration and SAP delta use the index's exact integer timescale.
  final int duration, sapType, sapDeltaTime;
  final bool startsWithSap;
}
