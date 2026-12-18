import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'lossless_video_mux.dart';

/// A durable format choice, containing no URLs, credentials or access grant.
/// Execution must obtain a new guarded catalog and independent saving proof.
class VideoSaveSelection {
  factory VideoSaveSelection.fromSelection(SourceMediaSelection selection) =>
      VideoSaveSelection.fromJson({
        'schema': 1,
        'ref': {
          'instanceId': selection.catalog.ref.work.instanceId,
          'workId': selection.catalog.ref.work.id,
          'id': selection.catalog.ref.id,
        },
        'video': selection.video.toJson(),
        'audio': selection.audio?.toJson(),
        'durationMs': selection.catalog.duration?.inMilliseconds,
      });

  factory VideoSaveSelection.fromJson(Map<String, dynamic> json) {
    if (json['schema'] != 1 ||
        json.length != 5 ||
        !json.containsKey('audio') ||
        json['ref'] is! Map ||
        json['video'] is! Map ||
        json['audio'] != null && json['audio'] is! Map) {
      throw const FormatException('Invalid saved video selection');
    }
    final reference = jsonMap(json['ref']);
    final duration = json['durationMs'];
    if (reference.length != 3 ||
        ['instanceId', 'workId', 'id'].any(
          (key) =>
              reference[key] is! String ||
              !RegExp(
                r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,1023}$',
              ).hasMatch(reference[key] as String),
        ) ||
        duration is! int ||
        duration <= 0 ||
        duration > 9007199254740991) {
      throw const FormatException(
        'Complete video reference and duration required',
      );
    }
    SourceMediaFormat format(dynamic value, SourceMediaKind kind) {
      final raw = jsonMap(value);
      final parsed = SourceMediaFormat.fromJson(raw);
      // Keep the persistence boundary limited to the SDK metadata vocabulary.
      if (parsed.kind != kind ||
          parsed.codecs == null ||
          raw.keys.any((key) => !parsed.toJson().containsKey(key))) {
        throw const FormatException('Invalid saved video track');
      }
      return parsed;
    }

    final video = format(json['video'], SourceMediaKind.video);
    final audio = json['audio'] == null
        ? null
        : format(json['audio'], SourceMediaKind.audio);
    // The preview and execution share the exact existing stream-copy policy.
    VideoMuxJob.containerFor(video.codecs!, audio?.codecs);
    return VideoSaveSelection._(
      AssetRef(
        WorkRef(reference['instanceId'], reference['workId']),
        reference['id'],
      ),
      video,
      audio,
      Duration(milliseconds: duration),
    );
  }

  const VideoSaveSelection._(this.ref, this.video, this.audio, this.duration);
  final AssetRef ref;
  final SourceMediaFormat video;
  final SourceMediaFormat? audio;
  final Duration duration;

  String get container =>
      VideoMuxJob.containerFor(video.codecs!, audio?.codecs);
  String get mimeType => container == 'mkv' ? 'video/x-matroska' : 'video/mp4';
  String get variantId =>
      'dash-${sha256.convert(utf8.encode(jsonEncode(toJson())))}';

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'ref': {
      'instanceId': ref.work.instanceId,
      'workId': ref.work.id,
      'id': ref.id,
    },
    'video': video.toJson(),
    'audio': audio?.toJson(),
    'durationMs': duration.inMilliseconds,
  };

  /// A matching fresh catalog is required; a remembered ID alone is insufficient.
  SourceMediaSelection choose(SourceMediaCatalog catalog) {
    if (catalog.ref.work.instanceId != ref.work.instanceId ||
        catalog.ref.work.id != ref.work.id ||
        catalog.ref.id != ref.id ||
        catalog.duration != duration ||
        audio != null && catalog.hasAudio == false) {
      throw const FormatException('Saved video target changed');
    }
    final selected = SourceMediaSelection.choose(
      catalog,
      videoId: video.id,
      audioId: audio?.id,
    );
    if (jsonEncode(selected.video.toJson()) != jsonEncode(video.toJson()) ||
        jsonEncode(selected.audio?.toJson()) != jsonEncode(audio?.toJson())) {
      throw const FormatException('Saved video formats changed');
    }
    return selected;
  }
}
