// Sample-description and data-reference framing adapted from mp4ff stsd.go and
// visualsampleentry.go / audiosamplentry.go / dref.go / url.go at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
// See docs/third_party/mp4ff_sample_descriptions.md for local restrictions.
import 'dart:typed_data';

import 'video_save_iso_structure.dart';

/// Bounded description framing only, not codec, encryption, sample or saving
/// proof. In particular, every reference still needs its actual dref checked.
class VideoSaveIsoSampleDescription {
  const VideoSaveIsoSampleDescription._(
    this.type,
    this.entry,
    this.dataReferenceIndex,
    this.children,
  );
  final String type;
  final VideoSaveIsoBox entry;
  final int dataReferenceIndex;
  final List<VideoSaveIsoBox> children;
}

class VideoSaveIsoSampleDescriptions {
  static const videoTypes = {
    'avc1',
    'avc3',
    'hvc1',
    'hev1',
    'av01',
    'dva1',
    'dvav',
    'dvh1',
    'dvhe',
    'dav1',
  };
  static const audioTypes = {'mp4a', 'fLaC', 'ec-3'};
  static Future<List<VideoSaveIsoSampleDescription>> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
  ) async {
    final entries = await _readCountedEntries(
      reader,
      box,
      type: 'stsd',
      errorPrefix: 'description',
    );
    final result = <VideoSaveIsoSampleDescription>[];
    for (final entry in entries) {
      if (entry.type == 'encv' || entry.type == 'enca') {
        throw const VideoSaveIsoException('encrypted');
      }
      final audio = audioTypes.contains(entry.type);
      if (!videoTypes.contains(entry.type) && !audio) {
        throw const VideoSaveIsoException('description_unsupported');
      }
      final fixedBytes = audio ? 28 : 78;
      final fields = ByteData.sublistView(
        await reader.fields(entry, offset: 0, count: fixedBytes),
      );
      if (audio &&
          ([
            0,
            1,
            2,
            3,
            4,
            5,
            8,
            9,
            10,
            11,
            12,
            13,
            14,
            15,
            20,
            21,
            22,
            23,
          ].any((offset) => fields.getUint8(offset) != 0))) {
        // QuickTime versions 1/2 have different extension layouts. They must
        // not be parsed at the ISO/version-zero child offset. Its remaining
        // reserved fields cannot smuggle a different audio framing either.
        throw const VideoSaveIsoException('description_unsupported');
      }
      final children = await reader.childrenOf(entry, offset: fixedBytes);
      result.add(
        VideoSaveIsoSampleDescription._(
          entry.type,
          entry,
          fields.getUint16(6),
          children,
        ),
      );
    }
    return List.unmodifiable(result);
  }
}

/// Data-reference framing only. Matching each sample-description index to its
/// actual track and proving whole-media coverage are separate requirements.
class VideoSaveIsoDataReferences {
  static Future<List<VideoSaveIsoBox>> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
  ) async {
    final entries = await _readCountedEntries(
      reader,
      box,
      type: 'dref',
      errorPrefix: 'data_reference',
    );
    for (final entry in entries) {
      if (entry.type != 'url ' ||
          entry.headerOffset + entry.boxSize - entry.dataOffset != 4) {
        throw const VideoSaveIsoException('data_reference_unsupported');
      }
      final flags = ByteData.sublistView(
        await reader.fields(entry, offset: 0, count: 4),
      );
      // Require version zero and exactly the explicit self-contained marker.
      // An empty location without that flag, aliases and unknown layouts do
      // not supply the same evidence. Never read or follow their strings.
      if (flags.getUint32(0) != 1) {
        throw const VideoSaveIsoException('data_reference_unsupported');
      }
    }
    return entries;
  }
}

/// Description and reference metadata from one actual media-information
/// container. This does not establish sample, encryption or timeline coverage.
class VideoSaveIsoTrackDescriptions {
  static Future<List<VideoSaveIsoSampleDescription>> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox minf,
  ) async {
    if (minf.type != 'minf') {
      throw const VideoSaveIsoException('track_structure');
    }
    final children = await reader.childrenOf(minf);
    final samples = await reader.childrenOf(_singleBox(children, 'stbl'));
    final information = await reader.childrenOf(_singleBox(children, 'dinf'));
    final descriptions = await VideoSaveIsoSampleDescriptions.read(
      reader,
      _singleBox(samples, 'stsd'),
    );
    if (descriptions.isEmpty) {
      throw const VideoSaveIsoException('track_structure');
    }
    final references = await VideoSaveIsoDataReferences.read(
      reader,
      _singleBox(information, 'dref'),
    );
    for (final description in descriptions) {
      if (description.dataReferenceIndex < 1 ||
          description.dataReferenceIndex > references.length) {
        throw const VideoSaveIsoException('data_reference_index');
      }
    }
    return descriptions;
  }

  static VideoSaveIsoBox _singleBox(List<VideoSaveIsoBox> boxes, String type) {
    final matches = boxes.where((box) => box.type == type).toList();
    if (matches.length != 1) {
      throw const VideoSaveIsoException('track_structure');
    }
    return matches.single;
  }
}

Future<List<VideoSaveIsoBox>> _readCountedEntries(
  VideoSaveIsoBoxReader reader,
  VideoSaveIsoBox box, {
  required String type,
  required String errorPrefix,
}) async {
  if (box.type != type) {
    throw VideoSaveIsoException('${errorPrefix}_structure');
  }
  final header = ByteData.sublistView(
    await reader.fields(box, offset: 0, count: 8),
  );
  if (header.getUint32(0) != 0) {
    throw VideoSaveIsoException('${errorPrefix}_unsupported');
  }
  final entries = await reader.childrenOf(box, offset: 8);
  if (entries.length != header.getUint32(4)) {
    throw VideoSaveIsoException('${errorPrefix}_structure');
  }
  return entries;
}
