// Auxiliary field layouts adapted from Eyevinn/mp4ff, mp4/*.go, at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
// See docs/third_party/mp4ff_iso_auxiliary.md for the strict local subset.
import 'dart:math' as math;
import 'dart:typed_data';

import 'video_save_iso_structure.dart';

/// Recovery descriptions only. Callers bind their own same-track sgpd/sbgp
/// pair, all samples and actual codec recovery semantics before using them.
class VideoSaveIsoRecoveryDescriptions {
  VideoSaveIsoRecoveryDescriptions._(this.groupingType, List<int> distances)
    : distances = List.unmodifiable(distances);
  final String groupingType;
  final List<int> distances;

  static Future<VideoSaveIsoRecoveryDescriptions> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox sgpd,
  ) async {
    if (sgpd.type != 'sgpd') _fail('auxiliary_structure');
    final (version, group) = await _groupHeader(reader, sgpd);
    final header = await reader.fields(
      sgpd,
      offset: 8,
      count: version == 0 ? 4 : 8,
    );
    final data = ByteData.sublistView(header);
    final defaultLength = version == 0 ? 2 : data.getUint32(0);
    if (defaultLength != 0 && defaultLength != 2) {
      _fail('auxiliary_unsupported');
    }
    final count = data.getUint32(version == 0 ? 0 : 4);
    final width = defaultLength == 0 ? 6 : 2, offset = version == 0 ? 12 : 16;
    final distances = <int>[];
    await _rows(reader, sgpd, offset, width, count, (row) {
      if (defaultLength == 0 && row.getUint32(0) != 2) {
        _fail('auxiliary_structure');
      }
      distances.add(row.getInt16(defaultLength == 0 ? 4 : 0));
    });
    await reader.verifyLength();
    reader.checkCurrent();
    return VideoSaveIsoRecoveryDescriptions._(group, distances);
  }
}

class VideoSaveIsoRecoveryRun {
  const VideoSaveIsoRecoveryRun._(this.sampleCount, this.descriptionIndex);
  final int sampleCount, descriptionIndex;
}

/// Flat recovery-run declarations. Index zero retains its no-group meaning;
/// fragment-local namespaces are unsupported rather than rebound to a neighbor.
class VideoSaveIsoRecoveryRuns {
  VideoSaveIsoRecoveryRuns._(
    this.groupingType,
    List<VideoSaveIsoRecoveryRun> runs,
  ) : runs = List.unmodifiable(runs);
  final String groupingType;
  final List<VideoSaveIsoRecoveryRun> runs;
  int get sampleCount => runs.fold(0, (sum, run) => sum + run.sampleCount);

  static Future<VideoSaveIsoRecoveryRuns> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox sbgp,
  ) async {
    if (sbgp.type != 'sbgp') _fail('auxiliary_structure');
    final (version, group) = await _groupHeader(reader, sbgp);
    final header = ByteData.sublistView(
      await reader.fields(sbgp, offset: 8, count: version == 0 ? 4 : 8),
    );
    if (version == 1 && header.getUint32(0) != 0) {
      _fail('auxiliary_unsupported');
    }
    final count = header.getUint32(version == 0 ? 0 : 4),
        runs = <VideoSaveIsoRecoveryRun>[];
    await _rows(reader, sbgp, version == 0 ? 12 : 16, 8, count, (row) {
      final sampleCount = row.getUint32(0), index = row.getUint32(4);
      if (sampleCount == 0) _fail('auxiliary_structure');
      if (index > 65535) _fail('auxiliary_unsupported');
      runs.add(VideoSaveIsoRecoveryRun._(sampleCount, index));
    });
    await reader.verifyLength();
    reader.checkCurrent();
    return VideoSaveIsoRecoveryRuns._(group, runs);
  }
}

/// A declared presentation-time seek target, not proof that the target exists,
/// is a sync sample, or that the index covers the complete track.
class VideoSaveIsoFragmentSeekEntry {
  const VideoSaveIsoFragmentSeekEntry._(
    this.time,
    this.moofOffset,
    this.trafNumber,
    this.trunNumber,
    this.sampleNumber,
  );
  final int time, moofOffset, trafNumber, trunNumber, sampleNumber;
}

class VideoSaveIsoTrackSeekIndex {
  VideoSaveIsoTrackSeekIndex._(
    this.trackId,
    List<VideoSaveIsoFragmentSeekEntry> entries,
  ) : entries = List.unmodifiable(entries);
  final int trackId;
  final List<VideoSaveIsoFragmentSeekEntry> entries;
}

/// Owned mfra metadata with an exact terminal mfro size declaration. The
/// caller reconciles every target against actual moof/traf/trun/sample metadata.
class VideoSaveIsoFragmentSeekIndex {
  VideoSaveIsoFragmentSeekIndex._(
    this.parentSize,
    List<VideoSaveIsoTrackSeekIndex> tracks,
  ) : tracks = List.unmodifiable(tracks);
  final int parentSize;
  final List<VideoSaveIsoTrackSeekIndex> tracks;

  static Future<VideoSaveIsoFragmentSeekIndex> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox mfra,
  ) async {
    reader.checkCurrent();
    if (mfra.type != 'mfra') _fail('auxiliary_structure');
    final children = await reader.childrenOf(mfra);
    if (children.length < 2 ||
        children.length > 1025 ||
        children.last.type != 'mfro') {
      _fail('auxiliary_structure');
    }
    final tracks = <VideoSaveIsoTrackSeekIndex>[], ids = <int>{};
    var count = 0, offsets = 0;
    for (final child in children) {
      reader.checkCurrent();
      if (child.type == 'mfro') {
        if (++offsets != 1 ||
            !identical(child, children.last) ||
            _bodySize(child) != 8) {
          _fail('auxiliary_structure');
        }
        final fields = ByteData.sublistView(
          await reader.fields(child, offset: 0, count: 8),
        );
        if (fields.getUint32(0) != 0 || fields.getUint32(4) != mfra.boxSize) {
          _fail('auxiliary_structure');
        }
      } else if (child.type == 'tfra') {
        final track = await _tfra(reader, child, _maxEntries - count);
        if (!ids.add(track.trackId)) _fail('auxiliary_structure');
        count += track.entries.length;
        tracks.add(track);
      } else {
        _fail('auxiliary_unsupported');
      }
    }
    if (offsets != 1 || tracks.isEmpty) _fail('auxiliary_structure');
    await reader.verifyLength();
    reader.checkCurrent();
    return VideoSaveIsoFragmentSeekIndex._(mfra.boxSize, tracks);
  }
}

Future<VideoSaveIsoTrackSeekIndex> _tfra(
  VideoSaveIsoBoxReader reader,
  VideoSaveIsoBox box,
  int remaining,
) async {
  final header = ByteData.sublistView(
    await reader.fields(box, offset: 0, count: 16),
  );
  final version = header.getUint8(0),
      trackId = header.getUint32(4),
      lengths = header.getUint32(8),
      count = header.getUint32(12);
  if (version > 1 || header.getUint32(0) & 0xffffff != 0) {
    _fail('auxiliary_unsupported');
  }
  if (trackId == 0 || lengths & 0xffffffc0 != 0) _fail('auxiliary_structure');
  if (count > remaining) _fail('limit');
  final trafWidth = ((lengths >> 4) & 3) + 1,
      trunWidth = ((lengths >> 2) & 3) + 1,
      sampleWidth = (lengths & 3) + 1;
  final clockBytes = version == 0 ? 4 : 8;
  final width = clockBytes * 2 + trafWidth + trunWidth + sampleWidth,
      entries = <VideoSaveIsoFragmentSeekEntry>[];
  await _rows(reader, box, 16, width, count, (row) {
    final time = version == 0 ? row.getUint32(0) : _u64(row, 0);
    final offset = version == 0
        ? row.getUint32(clockBytes)
        : _u64(row, clockBytes);
    final traf = _uint(row, clockBytes * 2, trafWidth);
    final trun = _uint(row, clockBytes * 2 + trafWidth, trunWidth);
    final sample = _uint(
      row,
      clockBytes * 2 + trafWidth + trunWidth,
      sampleWidth,
    );
    if (offset > reader.length - 8 || traf == 0 || trun == 0 || sample == 0) {
      _fail('auxiliary_structure');
    }
    entries.add(
      VideoSaveIsoFragmentSeekEntry._(time, offset, traf, trun, sample),
    );
  });
  return VideoSaveIsoTrackSeekIndex._(trackId, entries);
}

int _u64(ByteData data, int offset) {
  final high = data.getUint32(offset);
  if (high > 0x1fffff) _fail('auxiliary_bounds');
  return high * 4294967296 + data.getUint32(offset + 4);
}

int _uint(ByteData data, int offset, int width) {
  var value = 0;
  for (var i = 0; i < width; i++) {
    value = value * 256 + data.getUint8(offset + i);
  }
  return value;
}

const _maxEntries = 65535;
Never _fail(String code) => throw VideoSaveIsoException(code);
int _bodySize(VideoSaveIsoBox box) =>
    box.headerOffset + box.boxSize - box.dataOffset;

Future<(int, String)> _groupHeader(
  VideoSaveIsoBoxReader reader,
  VideoSaveIsoBox box,
) async {
  final bytes = await reader.fields(box, offset: 0, count: 8);
  final data = ByteData.sublistView(bytes),
      group = String.fromCharCodes(bytes.sublist(4, 8));
  if (group == 'seig') _fail('encrypted');
  if (group != 'roll' && group != 'prol') _fail('auxiliary_unsupported');
  final version = data.getUint8(0);
  if (version > 1 || data.getUint32(0) & 0xffffff != 0) {
    _fail('auxiliary_unsupported');
  }
  reader.checkCurrent();
  return (version, group);
}

/// Batch complete rows within the existing reader's 64 KiB read cap and shared
/// metadata budget; counts and exact extents are checked before any row loop.
Future<void> _rows(
  VideoSaveIsoBoxReader reader,
  VideoSaveIsoBox box,
  int offset,
  int width,
  int count,
  void Function(ByteData) consume,
) async {
  reader.checkCurrent();
  if (count > _maxEntries) _fail('limit');
  if (_bodySize(box) != offset + width * count) _fail('auxiliary_structure');
  for (var first = 0; first < count;) {
    final rows = math.min(count - first, 65536 ~/ width);
    final bytes = await reader.fields(
      box,
      offset: offset + first * width,
      count: rows * width,
    );
    for (var i = 0; i < rows; i++) {
      reader.checkCurrent();
      consume(ByteData.sublistView(bytes, i * width, (i + 1) * width));
    }
    first += rows;
  }
  reader.checkCurrent();
}
