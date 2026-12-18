// ISO field/table layouts adapted from Eyevinn/mp4ff, mp4/*.go at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
// Uses the existing bounded BSD-licensed ISO reader. No media payload is read.
import 'dart:async';
import 'dart:typed_data';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'video_save_iso_audio.dart';
import 'video_save_iso_audio_extensions.dart';
import 'video_save_iso_auxiliary.dart';
import 'video_save_iso_descriptions.dart';
import 'video_save_iso_index.dart';
import 'video_save_iso_structure.dart';
import 'video_save_iso_video_config.dart';

/// Observed sample metadata, not permission to save or publish a source work.
class VideoSaveIsoSample {
  const VideoSaveIsoSample._(
    this.trackId,
    this.index,
    this.descriptionIndex,
    this.offset,
    this.size,
    this.dts,
    this.pts,
    this.duration,
    this.isSync,
  );
  final int trackId, index, descriptionIndex, offset, size, dts, pts, duration;
  final bool isSync;
}

class VideoSaveIsoInspectedTrack {
  const VideoSaveIsoInspectedTrack._({
    required this.id,
    required this.kind,
    required this.codecs,
    required this.width,
    required this.height,
    required this.timescale,
    required this.sampleCount,
    required this.durationTicks,
    required this.payloadBytes,
    required this.presentationStartTicks,
    required this.presentationDurationTicks,
    required this.presentationTimescale,
    this.roundedOpenEndedDurationMilliseconds,
    required this.mediaOffsetTicks,
    required this.configurationHashes,
    required this.recoveryRuns,
    required this.sampleRate,
    required this.channels,
    required this.videoConfiguration,
    required this.aacConfiguration,
    required this.flacConfiguration,
    required this.eac3Configuration,
  });
  final int id,
      width,
      height,
      timescale,
      sampleCount,
      durationTicks,
      payloadBytes;
  final int presentationStartTicks,
      presentationDurationTicks,
      presentationTimescale,
      mediaOffsetTicks;

  /// Movie duration for an open-ended audio edit with matching
  /// millisecond movie, track and fragment declarations.
  final int? roundedOpenEndedDurationMilliseconds;
  final int? sampleRate, channels;
  final SourceMediaKind kind;
  final String codecs;
  final Map<String, String> configurationHashes;

  /// Effective same-track AAC recovery membership, normalized by merging
  /// adjacent runs with equal distance. Null retains no-group membership;
  /// distance zero remains an explicit group. Unused descriptions are omitted.
  final Map<String, List<({int count, int? distance})>> recoveryRuns;
  final VideoSaveIsoVideoConfig? videoConfiguration;
  final VideoSaveAacConfiguration? aacConfiguration;
  final VideoSaveIsoFlacConfiguration? flacConfiguration;
  final VideoSaveIsoEac3Configuration? eac3Configuration;

  /// Declared configuration depth. AAC/EAC3 compressed bit depth stays unknown;
  /// this is not an observation of decoded output or device support.
  int? get bitDepth =>
      videoConfiguration?.bitDepthLuma ?? flacConfiguration?.bitsPerSample;
  int? get nalLengthBytes => videoConfiguration?.nalLengthBytes;
  String get expectedNativeCodec {
    if (videoConfiguration != null) {
      return videoConfiguration!.expectedNativeCodec;
    }
    if (aacConfiguration != null) return 'aac';
    if (flacConfiguration != null) return 'flac';
    if (eac3Configuration != null) return 'eac3';
    throw StateError('Inspected track has no codec configuration');
  }
}

/// Whole-container declarations and exact sample extents. Source permission,
/// immutable object binding, native codec/packet validation and mux/publication
/// remain caller requirements. A callback may observe samples before a later
/// failure; only successful completion returns the aggregate inspection.
class VideoSaveIsoFileInspection {
  const VideoSaveIsoFileInspection._(this.tracks);
  final List<VideoSaveIsoInspectedTrack> tracks;

  static Future<VideoSaveIsoFileInspection> read(
    VideoSaveIsoBoxReader reader, {
    FutureOr<void> Function(VideoSaveIsoSample sample)? onSample,
  }) async => _FileInspector(reader, onSample).read();

  /// Reads the settled output of the app's bounded FFmpeg MP4 mux.
  static Future<VideoSaveIsoFileInspection> readOwnedMp4MuxOutput(
    VideoSaveIsoBoxReader reader, {
    FutureOr<void> Function(VideoSaveIsoSample sample)? onSample,
  }) => _FileInspector(reader, onSample, ownedMp4MuxOutput: true).read();
}

const _maxExact = 9007199254740991;
const _maxSamples = 16777216;
const _maxChunks = 262144;

Never _fail(String code) => throw VideoSaveIsoException(code);
int _bodySize(VideoSaveIsoBox box) =>
    box.headerOffset + box.boxSize - box.dataOffset;
int _u64(ByteData data, int offset) {
  final high = data.getUint32(offset);
  if (high > 0x1fffff) _fail('file_bounds');
  return high * 4294967296 + data.getUint32(offset + 4);
}

int _i64(ByteData data, int offset) {
  final value = data.getInt64(offset);
  if (value.abs() > _maxExact) _fail('file_bounds');
  return value;
}

class _Span {
  const _Span(this.start, this.end);
  final int start, end;
}

class _Clock {
  const _Clock(this.scale, this.duration);
  final int scale, duration;
}

class _Edit {
  const _Edit(this.leading, this.duration, this.mediaTime, this.shift);
  final int leading, duration, mediaTime, shift;

  bool get openEnded => duration == 0;
  int get presentation => leading + duration;

  bool fits(_Clock movie, _TrackState track, int minPts, int maxPts) =>
      presentation == track.movieDuration &&
      mediaTime >= minPts &&
      BigInt.from(mediaTime) * BigInt.from(movie.scale) +
              BigInt.from(duration) * BigInt.from(track.clock.scale) <=
          BigInt.from(maxPts) * BigInt.from(movie.scale);
}

class _Codec {
  const _Codec(
    this.name,
    this.width,
    this.height,
    this.hashes, {
    this.sampleRate,
    this.channels,
    this.video,
    this.aac,
    this.flac,
    this.eac3,
  });
  final String name;
  final int width, height;
  final Map<String, String> hashes;
  final int? sampleRate, channels;
  final VideoSaveIsoVideoConfig? video;
  final VideoSaveAacConfiguration? aac;
  final VideoSaveIsoFlacConfiguration? flac;
  final VideoSaveIsoEac3Configuration? eac3;
}

class _Defaults {
  const _Defaults(this.description, this.duration, this.size, this.flags);
  final int description, duration, size, flags;
}

class _TrackState {
  _TrackState(
    this.id,
    this.kind,
    this.clock,
    this.movieDuration,
    this.edit,
    this.codec,
    this.descriptionCount,
    this.table,
  );
  final int id, movieDuration, descriptionCount;
  final SourceMediaKind kind;
  final _Clock clock;
  final _Edit? edit;
  final _Codec codec;
  final List<VideoSaveIsoBox> table;
  int nextDts = 0,
      count = 0,
      payload = 0,
      minPts = _maxExact,
      maxPts = -_maxExact;
}

class _FragmentObservation {
  const _FragmentObservation(
    this.start,
    this.end,
    this.mediaStart,
    this.clocks,
  );
  final int start, end, mediaStart;
  final Map<int, _FragmentClock> clocks;
}

typedef _FragmentClock = ({
  int firstDts,
  int endDts,
  int minPts,
  bool startsWithSync,
});

class _SeekTarget {
  const _SeekTarget(this.trackId, this.time);
  final int trackId, time;
}

class _FileInspector {
  _FileInspector(this.reader, this.onSample, {this.ownedMp4MuxOutput = false});
  final bool ownedMp4MuxOutput;
  final VideoSaveIsoBoxReader reader;
  final FutureOr<void> Function(VideoSaveIsoSample)? onSample;
  final spans = <_Span>[];
  final trackIds = <int>{};
  final pendingSeeks = <(int, int, int, int), _SeekTarget>{};

  static const protected = {
    'encv',
    'enca',
    'sinf',
    'schm',
    'schi',
    'tenc',
    'senc',
    'pssh',
    'saiz',
    'saio',
    'ipro',
    'drmi',
    'drms',
  };
  void allow(List<VideoSaveIsoBox> boxes, Set<String> types) {
    for (final box in boxes) {
      if (protected.contains(box.type)) _fail('encrypted');
      if (!types.contains(box.type)) _fail('file_unsupported');
    }
  }

  VideoSaveIsoBox one(List<VideoSaveIsoBox> boxes, String type) {
    final found = boxes.where((box) => box.type == type).toList();
    if (found.length != 1) _fail('file_structure');
    return found.single;
  }

  VideoSaveIsoBox? optional(List<VideoSaveIsoBox> boxes, String type) {
    final found = boxes.where((box) => box.type == type).toList();
    if (found.length > 1) _fail('file_structure');
    return found.isEmpty ? null : found.single;
  }

  Future<ByteData> fields(
    VideoSaveIsoBox box,
    int count, {
    int offset = 0,
  }) async => ByteData.sublistView(
    await reader.fields(box, offset: offset, count: count),
  );
  Future<ByteData> full(
    VideoSaveIsoBox box,
    int size, {
    int version = 0,
    int flags = 0,
  }) async {
    if (_bodySize(box) != size) _fail('file_structure');
    final data = await fields(box, size);
    if (data.getUint8(0) != version || data.getUint32(0) & 0xffffff != flags) {
      _fail('file_unsupported');
    }
    return data;
  }

  Future<VideoSaveIsoFileInspection> read() async {
    final roots = await reader.children(start: 0, end: reader.length);
    final fragmented = roots.any((box) => box.type == 'moof');
    allow(roots, {
      'ftyp',
      'moov',
      'mdat',
      'free',
      'skip',
      'wide',
      if (fragmented) ...{'moof', 'sidx', 'styp', 'mfra'},
    });
    final ftyp = one(roots, 'ftyp');
    if (_bodySize(ftyp) > 4096) _fail('limit');
    if (_bodySize(ftyp) < 8 || _bodySize(ftyp) % 4 != 0) {
      _fail('file_structure');
    }
    final brand = String.fromCharCodes(
      await reader.fields(ftyp, offset: 0, count: 4),
    );
    if (!{
      'isom',
      'iso2',
      'iso4',
      'iso5',
      'iso6',
      'mp41',
      'mp42',
      'M4A ',
      'dash',
      'cmfc',
      'cmfs',
    }.contains(brand)) {
      _fail('file_unsupported');
    }
    final moov = one(roots, 'moov');
    if (_bodySize(moov) > 16 * 1024 * 1024) _fail('limit');
    for (final styp in roots.where((box) => box.type == 'styp')) {
      if (_bodySize(styp) > 4096) _fail('limit');
      if (_bodySize(styp) < 8 || _bodySize(styp) % 4 != 0) {
        _fail('file_structure');
      }
    }
    final movie = await reader.childrenOf(moov);
    allow(movie, {'mvhd', 'trak', 'udta', if (fragmented) 'mvex'});
    final clock = await mediaClock(
      one(movie, 'mvhd'),
      movie: true,
      allowZero: fragmented,
    );
    final udta = optional(movie, 'udta');
    if (udta != null) await metadata(udta);
    final trackBoxes = movie.where((box) => box.type == 'trak').toList();
    if (trackBoxes.isEmpty || trackBoxes.length > 16) _fail('file_structure');
    final tracks = <VideoSaveIsoInspectedTrack>[];
    if (fragmented) {
      tracks.addAll(await fragments(roots, movie, clock, trackBoxes));
    } else {
      for (final box in trackBoxes) {
        tracks.add(await track(box, clock));
      }
    }
    final media = roots.where((box) => box.type == 'mdat').toList();
    if (media.isEmpty) _fail('file_coverage');
    spans.sort((a, b) => a.start.compareTo(b.start));
    var index = 0;
    for (final box in media) {
      var cursor = box.dataOffset;
      final end = box.headerOffset + box.boxSize;
      while (index < spans.length && spans[index].start < end) {
        final span = spans[index++];
        if (span.start != cursor || span.end > end || span.end <= span.start) {
          _fail('file_coverage');
        }
        cursor = span.end;
      }
      if (cursor != end) _fail('file_coverage');
    }
    if (index != spans.length) _fail('file_coverage');
    await reader.verifyLength();
    return VideoSaveIsoFileInspection._(List.unmodifiable(tracks));
  }

  Future<void> metadata(VideoSaveIsoBox udta) async {
    if (_bodySize(udta) > 1024 * 1024) _fail('limit');
    final children = await reader.childrenOf(udta);
    allow(children, {'meta'});
    final meta = optional(children, 'meta');
    if (meta == null) return;
    if ((await fields(meta, 4)).getUint32(0) != 0) _fail('file_unsupported');
    final entries = await reader.childrenOf(meta, offset: 4);
    allow(entries, {'hdlr', 'ilst'});
    final handler = one(entries, 'hdlr');
    if (_bodySize(handler) > 4096) _fail('limit');
    if (_bodySize(handler) < 24 ||
        (await fields(handler, 4)).getUint32(0) != 0) {
      _fail('file_unsupported');
    }
    final ilst = optional(entries, 'ilst');
    if (ilst == null) return;
    final tags = await reader.childrenOf(ilst);
    allow(tags, {
      '©too',
      '©nam',
      '©ART',
      '©alb',
      '©cmt',
      '©day',
      '©gen',
      'aART',
      'desc',
      'ldes',
      'cprt',
      'covr',
      'trkn',
      'disk',
      'tmpo',
      'cpil',
      'pgap',
      'stik',
      'rtng',
    });
    for (final tag in tags) {
      final data = await reader.childrenOf(tag);
      allow(data, {'data'});
      one(data, 'data');
    }
  }

  Future<_Clock> mediaClock(
    VideoSaveIsoBox box, {
    bool movie = false,
    bool allowZero = false,
  }) async {
    final prefix = await fields(box, 4);
    final version = prefix.getUint8(0);
    if (version > 1) _fail('file_unsupported');
    final data = await full(
      box,
      movie ? (version == 0 ? 100 : 112) : (version == 0 ? 24 : 36),
      version: version,
    );
    final scale = data.getUint32(version == 0 ? 12 : 20);
    final duration = version == 0 ? data.getUint32(16) : _u64(data, 24);
    if (scale == 0 || !allowZero && duration == 0) _fail('file_clock');
    return _Clock(scale, duration);
  }

  Future<_Edit?> edit(
    List<VideoSaveIsoBox> boxes,
    int movieScale,
    int mediaScale, {
    required bool fragmented,
    required SourceMediaKind kind,
  }) async {
    final edts = optional(boxes, 'edts');
    if (edts == null) return null;
    final children = await reader.childrenOf(edts);
    allow(children, {'elst'});
    final elst = one(children, 'elst');
    final h = await fields(elst, 8);
    final version = h.getUint8(0);
    final count = h.getUint32(4);
    if (version > 1 || count < 1 || count > 2) {
      _fail('file_unsupported');
    }
    final width = version == 0 ? 12 : 20;
    final fieldWidth = version == 0 ? 4 : 8;
    final data = await full(elst, 8 + count * width, version: version);
    (int, int) row(int start) {
      final media = start + fieldWidth;
      if (data.getUint32(media + fieldWidth) != 0x10000) {
        _fail('file_unsupported');
      }
      return version == 0
          ? (data.getUint32(start), data.getInt32(media))
          : (_u64(data, start), _i64(data, media));
    }

    var leading = 0;
    var (duration, mediaTime) = row(8);
    if (count == 2) {
      if (duration == 0 || mediaTime != -1) _fail('file_unsupported');
      leading = duration;
      (duration, mediaTime) = row(8 + width);
    }
    if (mediaTime < 0 ||
        duration == 0 &&
            (!fragmented ||
                count != 1 ||
                mediaTime != 0 && kind != SourceMediaKind.video)) {
      _fail('file_unsupported');
    }
    if (leading > _maxExact - duration) _fail('file_bounds');
    final scale = BigInt.from(movieScale);
    final lead = BigInt.from(leading) * BigInt.from(mediaScale);
    final mediaLead = lead ~/ scale;
    if (lead.remainder(scale) != BigInt.zero) _fail('file_clock');
    if (mediaLead > BigInt.from(_maxExact)) _fail('file_bounds');
    return _Edit(leading, duration, mediaTime, mediaTime - mediaLead.toInt());
  }

  Future<_Codec> codec(VideoSaveIsoSampleDescription description) async {
    if (VideoSaveIsoSampleDescriptions.audioTypes.contains(description.type)) {
      final types = <String>{};
      for (final child in description.children) {
        if (!types.add(child.type)) _fail('codec_structure');
        if (child.type == 'btrt') {
          if (_bodySize(child) != 12) _fail('codec_structure');
          await fields(child, 12);
        }
      }
    }
    if (description.type == 'mp4a') {
      allow(description.children, {'esds', 'btrt'});
      final esds = one(description.children, 'esds');
      if (_bodySize(esds) > 4096) _fail('limit');
      final aac = VideoSaveAacConfiguration.readEsds(
        await reader.fields(esds, offset: 0, count: _bodySize(esds)),
      );
      return _Codec(
        aac.codecs,
        0,
        0,
        Map.unmodifiable({'asc': aac.configurationSha256}),
        sampleRate: aac.sampleRate,
        channels: aac.channels,
        aac: aac,
      );
    }
    if (description.type == 'fLaC') {
      allow(description.children, {'dfLa', 'btrt'});
      final flac = await VideoSaveIsoAudioExtensions.readFlac(
        reader,
        one(description.children, 'dfLa'),
      );
      return _Codec(
        'fLaC',
        0,
        0,
        Map.unmodifiable({'dfLa': flac.configurationSha256}),
        sampleRate: flac.sampleRate,
        channels: flac.channels,
        flac: flac,
      );
    }
    if (description.type == 'ec-3') {
      allow(description.children, {'dec3', 'btrt'});
      final eac3 = await VideoSaveIsoAudioExtensions.readEac3(
        reader,
        one(description.children, 'dec3'),
      );
      if (eac3.requiresExternalMixing) _fail('file_unsupported');
      return _Codec(
        'ec-3',
        0,
        0,
        Map.unmodifiable({'dec3': eac3.configurationSha256}),
        sampleRate: eac3.sampleRate,
        channels: eac3.substreams.length == 1
            ? eac3.substreams.single.bedChannelCount
            : null,
        eac3: eac3,
      );
    }
    if (!VideoSaveIsoSampleDescriptions.videoTypes.contains(description.type)) {
      _fail('file_unsupported');
    }
    final video = await VideoSaveIsoVideoConfig.read(reader, description.entry);
    return _Codec(
      video.codecIdentity,
      video.width,
      video.height,
      video.configurationHashes,
      video: video,
    );
  }

  Future<_TrackState> loadTrack(
    VideoSaveIsoBox box,
    int movieScale, {
    bool fragmented = false,
  }) async {
    final children = await reader.childrenOf(box);
    allow(children, {'tkhd', 'mdia', 'edts', 'udta'});
    final tkhd = one(children, 'tkhd');
    final prefix = await fields(tkhd, 4);
    final version = prefix.getUint8(0), flags = prefix.getUint32(0) & 0xffffff;
    if (version > 1 || flags & ~15 != 0) _fail('file_unsupported');
    final header = await full(
      tkhd,
      version == 0 ? 84 : 96,
      version: version,
      flags: flags,
    );
    final id = header.getUint32(version == 0 ? 12 : 20);
    final duration = version == 0 ? header.getUint32(20) : _u64(header, 28);
    if (id == 0 || !trackIds.add(id) || !fragmented && duration == 0) {
      _fail('file_structure');
    }
    final mdia = await reader.childrenOf(one(children, 'mdia'));
    allow(mdia, {'mdhd', 'hdlr', 'minf'});
    final clock = await mediaClock(one(mdia, 'mdhd'), allowZero: fragmented);
    if (_bodySize(one(mdia, 'hdlr')) > 4096) _fail('limit');
    final handler = await fields(one(mdia, 'hdlr'), 24);
    if (handler.getUint32(0) != 0 ||
        handler.getUint32(4) != 0 ||
        !{0x76696465, 0x736f756e}.contains(handler.getUint32(8))) {
      _fail('file_unsupported');
    }
    final kind = handler.getUint32(8) == 0x76696465
        ? SourceMediaKind.video
        : SourceMediaKind.audio;
    final minf = one(mdia, 'minf');
    final information = await reader.childrenOf(minf);
    allow(information, {
      kind == SourceMediaKind.video ? 'vmhd' : 'smhd',
      'dinf',
      'stbl',
    });
    if (kind == SourceMediaKind.video) {
      await full(one(information, 'vmhd'), 12, flags: 1);
    } else {
      await full(one(information, 'smhd'), 8);
    }
    allow(await reader.childrenOf(one(information, 'dinf')), {'dref'});
    final descriptions = await VideoSaveIsoTrackDescriptions.read(reader, minf);
    final table = await reader.childrenOf(one(information, 'stbl'));
    allow(table, {
      'stsd',
      'stts',
      'ctts',
      'stsc',
      'stsz',
      'stco',
      'co64',
      'stss',
      'sgpd',
      'sbgp',
    });
    final codecs = <_Codec>[];
    for (var i = 0; i < descriptions.length; i++) {
      if ((kind == SourceMediaKind.video) !=
          VideoSaveIsoSampleDescriptions.videoTypes.contains(
            descriptions[i].type,
          )) {
        _fail('codec_structure');
      }
      final parsed = await codec(descriptions[i]);
      codecs.add(parsed);
    }
    if (codecs.any(
      (c) =>
          c.name != codecs.first.name ||
          c.width != codecs.first.width ||
          c.height != codecs.first.height ||
          c.sampleRate != codecs.first.sampleRate ||
          c.channels != codecs.first.channels ||
          c.hashes.length != codecs.first.hashes.length ||
          c.hashes.entries.any(
            (entry) => codecs.first.hashes[entry.key] != entry.value,
          ),
    )) {
      _fail('file_unsupported');
    }
    // Hybrid files require a separate join of their initial sample tables.
    // Never discard those declarations when a movie also has fragments.
    if (fragmented) {
      await recoveryGroups(table, 0, codecs.first, fragmented: true);
      for (final type in ['stts', 'stsc']) {
        final rows = await _Rows.open(
          reader,
          one(table, type),
          type == 'stts' ? 8 : 12,
        );
        if (rows.count != 0) _fail('file_unsupported');
      }
      final size = await full(one(table, 'stsz'), 12);
      if (size.getUint32(4) != 0 || size.getUint32(8) != 0) {
        _fail('file_unsupported');
      }
      final stco = optional(table, 'stco'), co64 = optional(table, 'co64');
      if ((stco == null) == (co64 == null)) _fail('file_structure');
      final offsets = await full(stco ?? co64!, 8);
      if (offsets.getUint32(4) != 0) _fail('file_unsupported');
      for (final type in ['ctts', 'stss']) {
        final extra = optional(table, type);
        if (extra != null) {
          final value = await full(extra, 8);
          if (value.getUint32(4) != 0) _fail('file_unsupported');
        }
      }
    }
    final udta = optional(children, 'udta');
    if (udta != null) await metadata(udta);
    return _TrackState(
      id,
      kind,
      clock,
      duration,
      await edit(
        children,
        movieScale,
        clock.scale,
        fragmented: fragmented,
        kind: kind,
      ),
      codecs.first,
      descriptions.length,
      table,
    );
  }

  Future<List<VideoSaveIsoInspectedTrack>> fragments(
    List<VideoSaveIsoBox> roots,
    List<VideoSaveIsoBox> movie,
    _Clock movieClock,
    List<VideoSaveIsoBox> trackBoxes,
  ) async {
    final states = <int, _TrackState>{};
    for (final box in trackBoxes) {
      final state = await loadTrack(box, movieClock.scale, fragmented: true);
      states[state.id] = state;
    }
    final mfra = optional(roots, 'mfra');
    if (mfra != null) {
      final index = await VideoSaveIsoFragmentSeekIndex.read(reader, mfra);
      for (final track in index.tracks) {
        if (!states.containsKey(track.trackId)) _fail('index_structure');
        for (final entry in track.entries) {
          reader.checkCurrent();
          final key = (
            entry.moofOffset,
            entry.trafNumber,
            entry.trunNumber,
            entry.sampleNumber,
          );
          if (pendingSeeks.containsKey(key)) _fail('index_structure');
          pendingSeeks[key] = _SeekTarget(track.trackId, entry.time);
        }
      }
    }
    final extensions = await reader.childrenOf(one(movie, 'mvex'));
    allow(extensions, {'mehd', 'trex'});
    final fragmentHeader = optional(extensions, 'mehd');
    if (fragmentHeader != null) {
      final version = (await fields(fragmentHeader, 4)).getUint8(0);
      if (version > 1) _fail('file_unsupported');
      final data = await full(
        fragmentHeader,
        version == 0 ? 8 : 12,
        version: version,
      );
      final duration = version == 0 ? data.getUint32(4) : _u64(data, 4);
      if (duration != movieClock.duration) _fail('file_clock');
    }
    final defaults = <int, _Defaults>{};
    for (final box in extensions.where((box) => box.type == 'trex')) {
      final data = await full(box, 24);
      final id = data.getUint32(4);
      if (!states.containsKey(id) || defaults.containsKey(id)) {
        _fail('file_structure');
      }
      final value = _Defaults(
        data.getUint32(8),
        data.getUint32(12),
        data.getUint32(16),
        data.getUint32(20),
      );
      if (value.description < 1 ||
          value.description > states[id]!.descriptionCount) {
        _fail('file_samples');
      }
      defaults[id] = value;
    }
    if (defaults.length != states.length) _fail('file_structure');
    final observations = <_FragmentObservation>[];
    int? previousSequence;
    for (final moof in roots.where((box) => box.type == 'moof')) {
      final children = await reader.childrenOf(moof);
      allow(children, {'mfhd', 'traf'});
      final sequence = (await full(one(children, 'mfhd'), 8)).getUint32(4);
      if (previousSequence != null && sequence <= previousSequence) {
        _fail('file_structure');
      }
      previousSequence = sequence;
      final trafs = children.where((box) => box.type == 'traf').toList();
      if (trafs.isEmpty) _fail('file_structure');
      var inheritedBase = moof.headerOffset,
          end = moof.headerOffset + moof.boxSize,
          mediaStart = moof.headerOffset;
      final clocks = <int, _FragmentClock>{};
      var trafNumber = 0;
      for (final traf in trafs) {
        trafNumber++;
        final boxes = await reader.childrenOf(traf);
        allow(boxes, {'tfhd', 'tfdt', 'trun'});
        final tfhd = one(boxes, 'tfhd');
        final header = await fields(tfhd, 8);
        final flags = header.getUint32(0) & 0xffffff;
        if (header.getUint8(0) != 0 ||
            flags & ~0x03003b != 0 ||
            flags & 0x010000 != 0 ||
            flags & 1 != 0 && flags & 0x020000 != 0) {
          _fail('file_unsupported');
        }
        final id = header.getUint32(4),
            state = states[id],
            original = defaults[id];
        if (state == null || original == null) _fail('file_structure');
        final length =
            8 +
            (flags & 1 != 0 ? 8 : 0) +
            [2, 8, 16, 32].where((bit) => flags & bit != 0).length * 4;
        final data = await full(tfhd, length, flags: flags);
        var cursor = 8;
        var base = flags & 0x020000 != 0 ? moof.headerOffset : inheritedBase;
        if (flags & 1 != 0) {
          base = _u64(data, cursor);
          cursor += 8;
        }
        int value(int flag, int fallback) {
          if (flags & flag == 0) return fallback;
          final v = data.getUint32(cursor);
          cursor += 4;
          return v;
        }

        final effective = _Defaults(
          value(2, original.description),
          value(8, original.duration),
          value(16, original.size),
          value(32, original.flags),
        );
        if (effective.description < 1 ||
            effective.description > state.descriptionCount ||
            base > reader.length) {
          _fail('file_samples');
        }
        final tfdt = one(boxes, 'tfdt');
        final dv = (await fields(tfdt, 4)).getUint8(0);
        if (dv > 1) _fail('file_unsupported');
        final decode = await full(tfdt, dv == 0 ? 8 : 12, version: dv);
        final first = dv == 0 ? decode.getUint32(4) : _u64(decode, 4);
        if (first != state.nextDts) _fail('file_clock');
        final runs = boxes.where((box) => box.type == 'trun').toList();
        if (runs.isEmpty) _fail('file_structure');
        var runEnd = base, minimumPts = _maxExact;
        var startsWithSync = false;
        var trunNumber = 0;
        for (final run in runs) {
          trunNumber++;
          final observed = await fragmentRun(
            run,
            state,
            effective,
            base,
            runEnd,
            moofOffset: moof.headerOffset,
            trafNumber: trafNumber,
            trunNumber: trunNumber,
          );
          runEnd = observed.end;
          if (observed.minPts < minimumPts) minimumPts = observed.minPts;
          if (observed.start < mediaStart) mediaStart = observed.start;
          if (trunNumber == 1) startsWithSync = observed.startsWithSync;
          if (runEnd > end) end = runEnd;
        }
        if (clocks.containsKey(id)) _fail('file_unsupported');
        clocks[id] = (
          firstDts: first,
          endDts: state.nextDts,
          minPts: minimumPts,
          startsWithSync: startsWithSync,
        );
        inheritedBase = runEnd;
        if (runEnd > end) end = runEnd;
      }
      observations.add(
        _FragmentObservation(moof.headerOffset, end, mediaStart, clocks),
      );
    }
    if (pendingSeeks.isNotEmpty) _fail('index_structure');
    for (final state in states.values) {
      final edit = state.edit;
      // An open-ended edit must start at the first presented sample, so the
      // timestamp shift cannot clip samples from the complete track.
      if (edit != null && edit.openEnded && state.minPts != edit.mediaTime) {
        _fail(edit.mediaTime == 0 ? 'file_clock' : 'file_unsupported');
      }
    }
    final indexed = <int, Set<int>>{};
    final starts = roots.map((box) => box.headerOffset).toSet();
    final ends = roots.map((box) => box.headerOffset + box.boxSize).toSet();
    for (final box in roots.where((box) => box.type == 'sidx')) {
      final index = await VideoSaveIsoSegmentIndex.read(reader, box);
      final state = states[index.referenceId];
      if (state == null || index.references.isEmpty) _fail('file_structure');
      final edit = state.edit;
      final leadingEdit = edit != null && edit.leading > 0;
      final shift = edit != null && (leadingEdit || edit.openEnded)
          ? edit.shift
          : 0;
      final mediaScale = BigInt.from(state.clock.scale);
      final indexScale = BigInt.from(index.timescale);
      var matchesPresentation = true;
      var matchesDecode =
          (leadingEdit || shift != 0) && state.kind == SourceMediaKind.video;
      int? decodeAnchor;
      var expected = index.earliestPresentationTime;
      for (final reference in index.references) {
        if (!starts.contains(reference.start) ||
            !ends.contains(reference.end)) {
          _fail('index_bounds');
        }
        final parts = observations
            .where(
              (o) =>
                  o.start >= reference.start &&
                  o.mediaStart >= reference.start &&
                  o.end <= reference.end &&
                  o.clocks.containsKey(state.id),
            )
            .toList();
        if (parts.isEmpty) _fail('index_bounds');
        var duration = 0;
        for (final part in parts) {
          if (!(indexed[state.id] ??= <int>{}).add(part.start)) {
            _fail('index_structure');
          }
          final clock = part.clocks[state.id]!;
          duration += clock.endDts - clock.firstDts;
        }
        if (BigInt.from(duration) * indexScale !=
            BigInt.from(reference.duration) * mediaScale) {
          _fail('file_clock');
        }
        final clock = parts.first.clocks[state.id]!;
        final presentation = clock.minPts - shift;
        final indexedTime = BigInt.from(expected) * mediaScale;
        final presentationMatches =
            BigInt.from(presentation) * indexScale == indexedTime;
        matchesPresentation &= presentationMatches;
        // Some edited DASH video indexes anchor at the first presentation
        // point and then advance by decode time. Packet PTS still comes from
        // trun. Qualify this index only across whole independent fragments.
        if (decodeAnchor == null) {
          if (!presentationMatches) _fail('file_clock');
          decodeAnchor = presentation - clock.firstDts;
        }
        matchesDecode =
            matchesDecode &&
            parts.length == 1 &&
            parts.single.start == reference.start &&
            parts.single.end == reference.end &&
            clock.startsWithSync &&
            reference.startsWithSap &&
            reference.sapType == 1 &&
            reference.sapDeltaTime == 0 &&
            BigInt.from(clock.firstDts + decodeAnchor) * indexScale ==
                indexedTime;
        if (!matchesPresentation && !matchesDecode) {
          _fail('file_clock');
        }
        expected += reference.duration;
      }
    }
    for (final entry in indexed.entries) {
      if (observations
          .where((o) => o.clocks.containsKey(entry.key))
          .any((o) => !entry.value.contains(o.start))) {
        _fail('index_structure');
      }
    }
    final result = <VideoSaveIsoInspectedTrack>[];
    for (final state in states.values) {
      if (state.count == 0 ||
          state.clock.duration != 0 && state.clock.duration != state.nextDts) {
        _fail('file_clock');
      }
      final observed = state.maxPts - state.minPts;
      final edit = state.edit;
      final openEnded = edit?.openEnded ?? false;
      final presentation = state.movieDuration;
      final useSampleSpan = presentation == 0 || openEnded;
      if (presentation != 0) {
        if (edit != null &&
            !openEnded &&
            !edit.fits(movieClock, state, state.minPts, state.maxPts)) {
          _fail('file_clock');
        }
        if (edit == null || openEnded) {
          final duration =
              BigInt.from(observed) * BigInt.from(movieClock.scale);
          final scale = BigInt.from(state.clock.scale);
          if (BigInt.from(presentation) < duration ~/ scale ||
              BigInt.from(presentation) >
                  (duration + scale - BigInt.one) ~/ scale) {
            _fail('file_clock');
          }
        }
        if (movieClock.duration != 0 && presentation > movieClock.duration) {
          _fail('file_clock');
        }
      }
      if (presentation == 0 && edit != null && !openEnded) _fail('file_clock');
      result.add(
        VideoSaveIsoInspectedTrack._(
          id: state.id,
          kind: state.kind,
          codecs: state.codec.name,
          width: state.codec.width,
          height: state.codec.height,
          timescale: state.clock.scale,
          sampleCount: state.count,
          durationTicks: state.nextDts,
          payloadBytes: state.payload,
          presentationStartTicks: edit?.leading ?? 0,
          presentationDurationTicks: useSampleSpan ? observed : presentation,
          presentationTimescale: useSampleSpan
              ? state.clock.scale
              : movieClock.scale,
          roundedOpenEndedDurationMilliseconds:
              openEnded &&
                  state.kind == SourceMediaKind.audio &&
                  movieClock.scale == 1000 &&
                  fragmentHeader != null &&
                  presentation > 0 &&
                  presentation == movieClock.duration
              ? presentation
              : null,
          mediaOffsetTicks: edit?.shift ?? 0,
          configurationHashes: state.codec.hashes,
          recoveryRuns: const {},
          sampleRate: state.codec.sampleRate,
          channels: state.codec.channels,
          videoConfiguration: state.codec.video,
          aacConfiguration: state.codec.aac,
          flacConfiguration: state.codec.flac,
          eac3Configuration: state.codec.eac3,
        ),
      );
    }
    return result;
  }

  Future<Map<String, List<({int count, int? distance})>>> recoveryGroups(
    List<VideoSaveIsoBox> table,
    int sampleCount,
    _Codec codec, {
    bool fragmented = false,
  }) async {
    final descriptions = <String, VideoSaveIsoRecoveryDescriptions>{};
    final runs = <String, VideoSaveIsoRecoveryRuns>{};
    for (final box in table.where(
      (b) => b.type == 'sgpd' || b.type == 'sbgp',
    )) {
      if (box.type == 'sgpd') {
        final parsed = await VideoSaveIsoRecoveryDescriptions.read(reader, box);
        if (descriptions.containsKey(parsed.groupingType)) {
          _fail('file_structure');
        }
        descriptions[parsed.groupingType] = parsed;
      } else {
        final parsed = await VideoSaveIsoRecoveryRuns.read(reader, box);
        if (runs.containsKey(parsed.groupingType)) _fail('file_structure');
        runs[parsed.groupingType] = parsed;
      }
    }
    if (descriptions.isEmpty && runs.isEmpty) return const {};
    // Only the flat AAC recovery contract is qualified here. In particular,
    // neither empty fragment tables nor a neighboring track supplies a target.
    if (fragmented || codec.aac == null) _fail('file_unsupported');
    if (descriptions.length != runs.length) _fail('file_structure');
    final normalized = <String, List<({int count, int? distance})>>{};
    for (final group in runs.entries) {
      final description = descriptions[group.key];
      if (description == null) _fail('file_structure');
      if (group.value.sampleCount != sampleCount ||
          group.value.runs.any(
            (run) => run.descriptionIndex > description.distances.length,
          )) {
        _fail('file_samples');
      }
      final values = <({int count, int? distance})>[];
      for (final run in group.value.runs) {
        reader.checkCurrent();
        final distance = run.descriptionIndex == 0
            ? null
            : description.distances[run.descriptionIndex - 1];
        if (values.isNotEmpty && values.last.distance == distance) {
          final previous = values.removeLast();
          values.add((
            count: previous.count + run.sampleCount,
            distance: distance,
          ));
        } else {
          values.add((count: run.sampleCount, distance: distance));
        }
      }
      normalized[group.key] = List.unmodifiable(values);
    }
    reader.checkCurrent();
    return Map.unmodifiable(normalized);
  }

  Future<({int end, int minPts, int start, bool startsWithSync})> fragmentRun(
    VideoSaveIsoBox box,
    _TrackState state,
    _Defaults defaults,
    int base,
    int previousEnd, {
    required int moofOffset,
    required int trafNumber,
    required int trunNumber,
  }) async {
    final header = await fields(box, 8);
    final version = header.getUint8(0), flags = header.getUint32(0) & 0xffffff;
    final count = header.getUint32(4);
    if (version > 1 ||
        flags & ~0xf05 != 0 ||
        flags & 4 != 0 && flags & 0x400 != 0) {
      _fail('file_unsupported');
    }
    if (count == 0 || count > _maxSamples - state.count) _fail('file_samples');
    final prefix = 8 + (flags & 1 != 0 ? 4 : 0) + (flags & 4 != 0 ? 4 : 0);
    final width =
        [0x100, 0x200, 0x400, 0x800].where((bit) => flags & bit != 0).length *
        4;
    if (_bodySize(box) != prefix + width * count) _fail('file_structure');
    final data = await fields(box, prefix);
    var p = 8, cursor = previousEnd;
    if (flags & 1 != 0) {
      cursor = base + data.getInt32(p);
      p += 4;
    }
    final firstFlags = flags & 4 != 0 ? data.getUint32(p) : defaults.flags;
    if (cursor < 0 || cursor > reader.length) _fail('file_bounds');
    final rows = width == 0
        ? null
        : _Rows(reader, box, width, count, prefix, version);
    final start = cursor;
    var minimumPts = _maxExact;
    var startsWithSync = false;
    final shift = state.edit?.shift ?? 0;
    for (var i = 0; i < count; i++) {
      final row = await rows?.next();
      var offset = 0;
      int field(int flag, int fallback, {bool signed = false}) {
        if (flags & flag == 0) return fallback;
        final value = signed ? row!.getInt32(offset) : row!.getUint32(offset);
        offset += 4;
        return value;
      }

      final duration = field(0x100, defaults.duration),
          size = field(0x200, defaults.size);
      final sampleFlags = field(0x400, i == 0 ? firstFlags : defaults.flags);
      final composition = field(0x800, 0, signed: version == 1);
      if (sampleFlags & 0xf0000000 != 0 ||
          [20, 22, 24, 26].any((bit) => (sampleFlags >> bit) & 3 == 3)) {
        _fail('file_unsupported');
      }
      final dts = state.nextDts, pts = dts + composition;
      if (size < 1 ||
          size > 64 * 1024 * 1024 ||
          cursor > reader.length - size ||
          duration <= 0 ||
          duration > _maxExact - dts ||
          pts.abs() > _maxExact ||
          pts > _maxExact - duration ||
          (pts - shift).abs() > _maxExact - duration ||
          (dts - shift).abs() > _maxExact - duration) {
        _fail('file_bounds');
      }
      final sample = VideoSaveIsoSample._(
        state.id,
        ++state.count,
        defaults.description,
        cursor,
        size,
        dts - shift,
        pts - shift,
        duration,
        sampleFlags & 0x10000 == 0,
      );
      if (i == 0) startsWithSync = sample.isSync;
      final seek = pendingSeeks.remove((
        moofOffset,
        trafNumber,
        trunNumber,
        i + 1,
      ));
      if (seek != null) {
        if (seek.trackId != state.id || !sample.isSync) {
          _fail('index_structure');
        }
        // The supported index contract is the unchanged media timeline. A
        // negative priming/edit clamp needs independent qualification; never
        // substitute DTS or guess a shifted presentation time for a target.
        if (state.edit != null || pts < 0) _fail('file_unsupported');
        if (seek.time != pts) _fail('file_clock');
      }
      if (onSample != null) {
        reader.checkCurrent();
        await onSample!(sample);
        reader.checkCurrent();
      }
      if (state.count % 1024 == 0) {
        await Future<void>.delayed(Duration.zero);
        reader.checkCurrent();
      }
      if (pts < state.minPts) state.minPts = pts;
      if (pts < minimumPts) minimumPts = pts;
      if (pts + duration > state.maxPts) state.maxPts = pts + duration;
      cursor += size;
      state.payload += size;
      state.nextDts += duration;
    }
    if (spans.length >= _maxChunks) _fail('limit');
    spans.add(_Span(start, cursor));
    return (
      end: cursor,
      minPts: minimumPts,
      start: start,
      startsWithSync: startsWithSync,
    );
  }

  Future<VideoSaveIsoInspectedTrack> track(
    VideoSaveIsoBox box,
    _Clock movie,
  ) async {
    final state = await loadTrack(box, movie.scale);
    final id = state.id, clock = state.clock, kind = state.kind;
    final movieDuration = state.movieDuration, table = state.table;
    final sizes = await _Sizes.open(reader, one(table, 'stsz'));
    final recovery = await recoveryGroups(table, sizes.count, state.codec);
    final stco = optional(table, 'stco'), co64 = optional(table, 'co64');
    if ((stco == null) == (co64 == null)) _fail('file_structure');
    final offsets = await _Rows.open(
      reader,
      stco ?? co64!,
      co64 == null ? 4 : 8,
      limit: _maxChunks,
    );
    final chunks = await _Rows.open(
      reader,
      one(table, 'stsc'),
      12,
      limit: _maxChunks,
    );
    final times = await _Run.open(reader, one(table, 'stts'));
    final compositionBox = optional(table, 'ctts');
    final composition = compositionBox == null
        ? null
        : await _Run.open(reader, compositionBox, signedVersion: true);
    final syncBox = optional(table, 'stss');
    final sync = syncBox == null ? null : await _Rows.open(reader, syncBox, 4);
    var nextSync = (await sync?.next())?.getUint32(0);
    var previousSync = 0;
    final editInfo = state.edit;
    final shift = editInfo?.shift ?? 0;
    final legacyAvcMediaDuration =
        ownedMp4MuxOutput &&
        state.codec.video?.sampleEntryType == 'avc1' &&
        composition != null &&
        editInfo != null &&
        editInfo.leading == 0 &&
        shift > 0;
    var minimumInitialComposition = _maxExact;
    var current = await chunks.next();
    var next = await chunks.next();
    if (current == null || current.getUint32(0) != 1 || offsets.count == 0) {
      _fail('file_samples');
    }
    var sampleIndex = 0,
        dts = 0,
        payload = 0,
        minPts = _maxExact,
        maxPts = -_maxExact;
    for (var chunk = 1; chunk <= offsets.count; chunk++) {
      if (next != null && next.getUint32(0) <= chunk) {
        if (next.getUint32(0) != chunk ||
            next.getUint32(0) <= current!.getUint32(0)) {
          _fail('file_samples');
        }
        current = next;
        next = await chunks.next();
      }
      final row = current!;
      final count = row.getUint32(4), description = row.getUint32(8);
      if (count == 0 ||
          count > sizes.count - sampleIndex ||
          description < 1 ||
          description > state.descriptionCount) {
        _fail('file_samples');
      }
      final offset = (await offsets.next())!;
      var cursor = co64 == null ? offset.getUint32(0) : _u64(offset, 0);
      final start = cursor;
      for (var i = 0; i < count; i++) {
        final size = await sizes.next(), duration = await times.next();
        final compositionOffset = await composition?.next() ?? 0;
        final pts = dts + compositionOffset;
        if (legacyAvcMediaDuration &&
            dts <= shift &&
            compositionOffset < minimumInitialComposition) {
          minimumInitialComposition = compositionOffset;
        }
        if (size < 1 ||
            size > 64 * 1024 * 1024 ||
            cursor > reader.length - size ||
            duration <= 0 ||
            duration > _maxExact - dts ||
            pts.abs() > _maxExact ||
            pts > _maxExact - duration ||
            (pts - shift).abs() > _maxExact - duration ||
            (dts - shift).abs() > _maxExact - duration) {
          _fail('file_bounds');
        }
        sampleIndex++;
        if (nextSync != null &&
            (nextSync < sampleIndex ||
                nextSync > sizes.count ||
                nextSync <= previousSync)) {
          _fail('file_samples');
        }
        final isSync = sync == null || nextSync == sampleIndex;
        if (nextSync == sampleIndex) {
          previousSync = nextSync!;
          nextSync = (await sync?.next())?.getUint32(0);
        }
        final sample = VideoSaveIsoSample._(
          id,
          sampleIndex,
          description,
          cursor,
          size,
          dts - shift,
          pts - shift,
          duration,
          isSync,
        );
        if (onSample != null) {
          reader.checkCurrent();
          await onSample!(sample);
          reader.checkCurrent();
        }
        if (sampleIndex % 1024 == 0) {
          await Future<void>.delayed(Duration.zero);
          reader.checkCurrent();
        }
        if (pts < minPts) minPts = pts;
        if (pts + duration > maxPts) maxPts = pts + duration;
        cursor += size;
        payload += size;
        dts += duration;
      }
      if (spans.length >= _maxChunks) _fail('limit');
      spans.add(_Span(start, cursor));
    }
    if (sampleIndex != sizes.count ||
        next != null ||
        await chunks.next() != null ||
        nextSync != null) {
      _fail('file_samples');
    }
    // FFmpeg 8.1.2 writes mdhd from end PTS minus the smallest composition
    // offset at or before edited DTS zero. Accept that exact alternative on
    // owned output only when the edit covers the entire proved sample span.
    if (dts != clock.duration &&
        !(legacyAvcMediaDuration &&
            minPts == shift &&
            maxPts - minPts == dts &&
            clock.duration == maxPts - minimumInitialComposition &&
            BigInt.from(movieDuration) * BigInt.from(clock.scale) ==
                BigInt.from(dts) * BigInt.from(movie.scale))) {
      _fail('file_samples');
    }
    await times.finish();
    await composition?.finish();
    if (editInfo != null) {
      if (!editInfo.fits(movie, state, minPts, maxPts)) {
        _fail('file_clock');
      }
    } else {
      final duration = BigInt.from(maxPts - minPts) * BigInt.from(movie.scale);
      final scale = BigInt.from(clock.scale);
      if (BigInt.from(movieDuration) < duration ~/ scale ||
          BigInt.from(movieDuration) >
              (duration + scale - BigInt.one) ~/ scale) {
        _fail('file_clock');
      }
    }
    if (movieDuration > movie.duration) _fail('file_clock');
    return VideoSaveIsoInspectedTrack._(
      id: id,
      kind: kind,
      codecs: state.codec.name,
      width: state.codec.width,
      height: state.codec.height,
      timescale: clock.scale,
      sampleCount: sampleIndex,
      durationTicks: dts,
      payloadBytes: payload,
      presentationStartTicks: editInfo?.leading ?? 0,
      presentationDurationTicks: movieDuration,
      presentationTimescale: movie.scale,
      mediaOffsetTicks: shift,
      configurationHashes: state.codec.hashes,
      recoveryRuns: recovery,
      sampleRate: state.codec.sampleRate,
      channels: state.codec.channels,
      videoConfiguration: state.codec.video,
      aacConfiguration: state.codec.aac,
      flacConfiguration: state.codec.flac,
      eac3Configuration: state.codec.eac3,
    );
  }
}

class _Rows {
  _Rows(
    this.reader,
    this.box,
    this.width,
    this.count,
    this.header,
    this.version,
  );
  final VideoSaveIsoBoxReader reader;
  final VideoSaveIsoBox box;
  final int width, count, header, version;
  int index = 0, bufferStart = 0;
  ByteData? buffer;
  static Future<_Rows> open(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
    int width, {
    int header = 8,
    int? rowCount,
    int limit = _maxSamples,
    bool signedVersion = false,
  }) async {
    final data = ByteData.sublistView(
      await reader.fields(box, offset: 0, count: header),
    );
    final version = data.getUint8(0);
    if (version > (signedVersion ? 1 : 0) ||
        data.getUint32(0) & 0xffffff != 0) {
      _fail('file_unsupported');
    }
    final count = rowCount ?? data.getUint32(4);
    if (count > limit) _fail('limit');
    if (_bodySize(box) != header + count * width) _fail('file_structure');
    return _Rows(reader, box, width, count, header, version);
  }

  Future<ByteData?> next() async {
    reader.checkCurrent();
    if (index == count) return null;
    if (buffer == null ||
        index - bufferStart >= buffer!.lengthInBytes ~/ width) {
      bufferStart = index;
      final batch = count - index < 1024 ? count - index : 1024;
      buffer = ByteData.sublistView(
        await reader.fields(
          box,
          offset: header + index * width,
          count: batch * width,
        ),
      );
    }
    final start = (index++ - bufferStart) * width;
    return ByteData.sublistView(
      buffer!.buffer.asUint8List(buffer!.offsetInBytes + start, width),
    );
  }
}

class _Sizes {
  _Sizes(this.count, this.uniform, this.rows);
  final int count, uniform;
  final _Rows? rows;
  static Future<_Sizes> open(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
  ) async {
    final data = ByteData.sublistView(
      await reader.fields(box, offset: 0, count: 12),
    );
    if (data.getUint32(0) != 0) _fail('file_unsupported');
    final size = data.getUint32(4), count = data.getUint32(8);
    if (count == 0 || count > _maxSamples) _fail('file_samples');
    if (size != 0) {
      if (_bodySize(box) != 12) _fail('file_structure');
      return _Sizes(count, size, null);
    }
    return _Sizes(
      count,
      0,
      await _Rows.open(reader, box, 4, header: 12, rowCount: count),
    );
  }

  Future<int> next() async =>
      rows == null ? uniform : (await rows!.next())!.getUint32(0);
}

class _Run {
  _Run(this.rows, this.signed);
  final _Rows rows;
  final bool signed;
  int remaining = 0, value = 0;
  static Future<_Run> open(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box, {
    bool signedVersion = false,
  }) async {
    final rows = await _Rows.open(reader, box, 8, signedVersion: signedVersion);
    return _Run(rows, signedVersion && rows.version == 1);
  }

  Future<int> next() async {
    if (remaining == 0) {
      final row = await rows.next();
      if (row == null || row.getUint32(0) == 0) _fail('file_samples');
      remaining = row.getUint32(0);
      value = signed ? row.getInt32(4) : row.getUint32(4);
    }
    remaining--;
    return value;
  }

  Future<void> finish() async {
    if (remaining != 0 || await rows.next() != null) _fail('file_samples');
  }
}
