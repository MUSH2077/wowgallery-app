part of 'source_plugin_sdk.dart';

/// Format metadata for selection and capability checks, without a media locator.
class SourceMediaFormat {
  factory SourceMediaFormat.fromJson(Map<String, dynamic> json) {
    final role = json['kind'];
    if (!const {'video', 'audio'}.contains(role)) {
      throw const FormatException('Invalid media format role');
    }
    final video = role == 'video';
    final profile = json['profileId'];
    if (!video && profile != null) {
      throw const FormatException(
        'Video profiles cannot identify audio tracks',
      );
    }
    final mime = json['mimeType'];
    if (mime != null &&
        (mime is! String ||
            !const {
              'video/mp4',
              'video/webm',
              'audio/mp4',
              'audio/webm',
            }.contains(mime) ||
            !mime.startsWith(video ? 'video/' : 'audio/'))) {
      throw const FormatException('Invalid media format MIME type');
    }
    final hdr = json['hdrType'];
    if (hdr != null &&
        (!video ||
            !const {'sdr', 'hdr10', 'hlg', 'dolbyVision'}.contains(hdr))) {
      throw const FormatException('Invalid media format dynamic range');
    }
    for (final key
        in video
            ? const ['sampleRate', 'channels']
            : const ['width', 'height', 'frameRate']) {
      if (json[key] != null)
        throw const FormatException('Media format roles conflict');
    }
    int? number(String key, {int maximum = 2147483647}) {
      if (json[key] == null) return null;
      final value = _dashPositiveInt(json[key]);
      if (value > maximum)
        throw const FormatException('Media format number is too large');
      return value;
    }

    final rate = json['frameRate'];
    if (rate != null &&
        (rate is! String ||
            !RegExp(
              r'^(?:[1-9][0-9]{0,5}(?:/[1-9][0-9]{0,5})?|(?:0|[1-9][0-9]{0,5})\.[0-9]{1,6})$',
            ).hasMatch(rate) ||
            !rate.contains('/') && double.parse(rate) <= 0)) {
      throw const FormatException('Invalid media format frame rate');
    }
    return SourceMediaFormat._(
      id: _dashToken(json['id'], 128),
      kind: video ? SourceMediaKind.video : SourceMediaKind.audio,
      profileId: profile == null ? null : _dashToken(profile, 128),
      mimeType: mime as String?,
      codecs: json['codecs'] == null ? null : _dashToken(json['codecs'], 64),
      width: number('width'),
      height: number('height'),
      bitRate: number('bitRate', maximum: 9007199254740991),
      frameRate: rate as String?,
      hdrType: hdr as String?,
      sampleRate: number('sampleRate'),
      channels: number('channels'),
    );
  }

  const SourceMediaFormat._({
    required this.id,
    required this.kind,
    this.profileId,
    this.mimeType,
    this.codecs,
    this.width,
    this.height,
    this.bitRate,
    this.frameRate,
    this.hdrType,
    this.sampleRate,
    this.channels,
  });
  final String id;
  final SourceMediaKind kind;
  final String? mimeType, codecs, frameRate, hdrType, profileId;
  final int? width, height, bitRate, sampleRate, channels;

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind == SourceMediaKind.video ? 'video' : 'audio',
    if (profileId != null) 'profileId': profileId,
    if (mimeType != null) 'mimeType': mimeType,
    if (codecs != null) 'codecs': codecs,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (bitRate != null) 'bitRate': bitRate,
    if (frameRate != null) 'frameRate': frameRate,
    if (hdrType != null) 'hdrType': hdrType,
    if (sampleRate != null) 'sampleRate': sampleRate,
    if (channels != null) 'channels': channels,
  };
}

/// An advertised request option, not proof of available tracks or access.
class SourceMediaProfile {
  factory SourceMediaProfile.fromJson(Map<String, dynamic> json) {
    final label = json['label'];
    if (label is! String ||
        label.trim().isEmpty ||
        label.length > 256 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(label)) {
      throw const FormatException('Invalid media profile label');
    }
    return SourceMediaProfile._(_dashToken(json['id'], 128), label);
  }
  const SourceMediaProfile._(this.id, this.label);
  final String id, label;
  Map<String, dynamic> toJson() => {'id': id, 'label': label};
}

enum SourceMediaDurationUnit { seconds, milliseconds }

enum SourceMediaDurationSource { selectedAsset, playbackResponse }

/// Integer-unit precision without a known source rounding rule. This does not
/// define an error interval or a tolerance for comparison with media samples.
enum SourceMediaDurationQuantization { wholeUnitUnknownRounding }

/// One source's duration statement, kept in its original unit and precision.
/// Independent statements may disagree; neither proves a complete media file.
class SourceMediaDurationObservation {
  factory SourceMediaDurationObservation.fromJson(Map<String, dynamic> json) {
    if (json.length != 4 ||
        json.keys.any(
          (key) =>
              !const {'value', 'unit', 'source', 'quantization'}.contains(key),
        )) {
      throw const FormatException('Invalid duration observation field');
    }
    final value = json['value'];
    if (value is! int || value <= 0 || value > 9007199254740991) {
      throw const FormatException('Invalid duration observation value');
    }
    T choice<T extends Enum>(List<T> choices, String key) {
      for (final candidate in choices) {
        if (candidate.name == json[key]) return candidate;
      }
      throw const FormatException('Unknown duration observation declaration');
    }

    return SourceMediaDurationObservation._(
      value,
      choice(SourceMediaDurationUnit.values, 'unit'),
      choice(SourceMediaDurationSource.values, 'source'),
      choice(SourceMediaDurationQuantization.values, 'quantization'),
    );
  }

  const SourceMediaDurationObservation._(
    this.value,
    this.unit,
    this.source,
    this.quantization,
  );
  final int value;
  final SourceMediaDurationUnit unit;
  final SourceMediaDurationSource source;
  final SourceMediaDurationQuantization quantization;

  Map<String, dynamic> toJson() => {
    'value': value,
    'unit': unit.name,
    'source': source.name,
    'quantization': quantization.name,
  };
}

/// Original-site saving observations, without media locators or authority.
/// Preview exclusion may follow an explicit source rule; it never rewrites a
/// missing raw preview flag. Complete local track verification is still required.
class SourceMediaSaving {
  factory SourceMediaSaving.fromJson(Map<String, dynamic> json) {
    if (json.keys.any(
      (key) => !const {
        'downloadAllowed',
        'previewExcluded',
        'assetDuration',
        'playbackDuration',
      }.contains(key),
    )) {
      throw const FormatException('Invalid saving observation field');
    }
    bool? flag(String key) {
      final value = json[key];
      if (value != null && value is! bool) {
        throw const FormatException('Invalid saving observation flag');
      }
      return value as bool?;
    }

    SourceMediaDurationObservation? duration(
      String key,
      SourceMediaDurationSource source,
    ) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! Map || raw.keys.any((key) => key is! String)) {
        throw const FormatException('Invalid duration observation');
      }
      final result = SourceMediaDurationObservation.fromJson(jsonMap(raw));
      if (result.source != source) {
        throw const FormatException('Duration observation source conflicts');
      }
      return result;
    }

    return SourceMediaSaving._(
      flag('downloadAllowed'),
      flag('previewExcluded'),
      duration('assetDuration', SourceMediaDurationSource.selectedAsset),
      duration('playbackDuration', SourceMediaDurationSource.playbackResponse),
    );
  }

  const SourceMediaSaving._(
    this.downloadAllowed,
    this.previewExcluded,
    this.assetDuration,
    this.playbackDuration,
  );
  final bool? downloadAllowed, previewExcluded;
  final SourceMediaDurationObservation? assetDuration, playbackDuration;
  Map<String, dynamic> toJson() => {
    if (downloadAllowed != null) 'downloadAllowed': downloadAllowed,
    if (previewExcluded != null) 'previewExcluded': previewExcluded,
    if (assetDuration != null) 'assetDuration': assetDuration!.toJson(),
    if (playbackDuration != null)
      'playbackDuration': playbackDuration!.toJson(),
  };
}

/// Actual format offers bound to a caller-owned stable reference.
/// Source flags describe the response; they are not playback or saving grants.
class SourceMediaCatalog {
  factory SourceMediaCatalog.fromJson(
    Map<String, dynamic> json, {
    required AssetRef ref,
    String? requestedProfileId,
  }) {
    final expected = AssetRef(
      WorkRef(ref.work.instanceId, ref.work.id),
      ref.id,
      quality: ref.quality,
      variantId: ref.variantId,
    );
    for (final id in [
      expected.work.instanceId,
      expected.work.id,
      expected.id,
    ]) {
      if (id.isEmpty ||
          id.length > 4096 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(id)) {
        throw const FormatException('Invalid media catalog reference');
      }
    }
    if (json['workId'] != expected.work.id ||
        json['assetId'] != expected.id ||
        json['_error'] != null) {
      throw const FormatException(
        'Media catalog does not match the requested asset',
      );
    }
    List<SourceMediaFormat> formats(
      String key,
      SourceMediaKind kind,
      int limit,
    ) {
      final raw = json[key];
      if (raw is! List ||
          raw.length > limit ||
          kind == SourceMediaKind.video && raw.isEmpty) {
        throw const FormatException('Invalid media catalog track list');
      }
      final result = <SourceMediaFormat>[], seen = <String>{};
      for (final value in raw) {
        if (value is! Map || value.keys.any((key) => key is! String)) {
          throw const FormatException('Invalid media catalog track');
        }
        final format = SourceMediaFormat.fromJson(jsonMap(value));
        if (format.kind != kind || !seen.add(format.id)) {
          throw const FormatException(
            'Media catalog track identity or role conflicts',
          );
        }
        result.add(format);
      }
      return List.unmodifiable(result);
    }

    bool? flag(String key) {
      final value = json[key];
      if (value != null && value is! bool) {
        throw const FormatException('Invalid media catalog source flag');
      }
      return value as bool?;
    }

    final video = formats('videoFormats', SourceMediaKind.video, 128);
    final audio = formats('audioFormats', SourceMediaKind.audio, 64);
    final rawProfiles = json['profiles'];
    if (rawProfiles != null &&
        (rawProfiles is! List || rawProfiles.length > 64)) {
      throw const FormatException('Invalid media profiles');
    }
    final profiles = <SourceMediaProfile>[], seenProfiles = <String>{};
    for (final value in (rawProfiles as List?) ?? const []) {
      if (value is! Map || value.keys.any((key) => key is! String)) {
        throw const FormatException('Invalid media profile');
      }
      final profile = SourceMediaProfile.fromJson(jsonMap(value));
      if (!seenProfiles.add(profile.id))
        throw const FormatException('Duplicate media profile');
      profiles.add(profile);
    }
    final hasAudio = flag('hasAudio');
    if (hasAudio == false && audio.isNotEmpty) {
      throw const FormatException('Media catalog audio presence conflicts');
    }
    final saving = json['saving'];
    if (saving != null &&
        (saving is! Map || saving.keys.any((key) => key is! String))) {
      throw const FormatException('Invalid media saving observations');
    }
    return SourceMediaCatalog._(
      expected,
      video,
      audio,
      List.unmodifiable(profiles),
      requestedProfileId == null ? null : _dashToken(requestedProfileId, 128),
      json['durationMs'] == null
          ? null
          : Duration(milliseconds: _dashPositiveInt(json['durationMs'])),
      hasAudio,
      flag('sourcePreview'),
      flag('sourceEncrypted'),
      saving == null ? null : SourceMediaSaving.fromJson(jsonMap(saving)),
    );
  }

  const SourceMediaCatalog._(
    this.ref,
    this.videoFormats,
    this.audioFormats,
    this.profiles,
    this.requestedProfileId,
    this.duration,
    this.hasAudio,
    this.sourcePreview,
    this.sourceEncrypted,
    this.saving,
  );

  final AssetRef ref;
  final List<SourceMediaFormat> videoFormats, audioFormats;
  final List<SourceMediaProfile> profiles;
  final String? requestedProfileId;
  final Duration? duration;
  final bool? hasAudio, sourcePreview, sourceEncrypted;
  final SourceMediaSaving? saving;

  /// Allows only preliminary inspection, never publication or a saving grant.
  bool get savingInspectionAvailable =>
      saving?.downloadAllowed == true &&
      saving?.previewExcluded == true &&
      duration != null &&
      sourcePreview != true &&
      sourceEncrypted != true;

  bool? get requestedProfileAvailable {
    if (requestedProfileId == null) return null;
    if (videoFormats.any((format) => format.profileId == requestedProfileId))
      return true;
    return videoFormats.any((format) => format.profileId == null)
        ? null
        : false;
  }

  Map<String, dynamic> toJson() => {
    'workId': ref.work.id,
    'assetId': ref.id,
    'videoFormats': [for (final format in videoFormats) format.toJson()],
    'audioFormats': [for (final format in audioFormats) format.toJson()],
    if (profiles.isNotEmpty)
      'profiles': [for (final profile in profiles) profile.toJson()],
    if (duration != null) 'durationMs': duration!.inMilliseconds,
    if (hasAudio != null) 'hasAudio': hasAudio,
    if (sourcePreview != null) 'sourcePreview': sourcePreview,
    if (sourceEncrypted != null) 'sourceEncrypted': sourceEncrypted,
    if (saving != null) 'saving': saving!.toJson(),
  };
}

/// An explicit choice from a catalog, without playback or saving authority.
class SourceMediaSelection {
  factory SourceMediaSelection.choose(
    SourceMediaCatalog catalog, {
    required String videoId,
    required String? audioId,
  }) {
    SourceMediaFormat member(List<SourceMediaFormat> formats, String id) {
      for (final format in formats) {
        if (format.id == id) return format;
      }
      throw const FormatException('Selected media format is not offered');
    }

    final video = member(catalog.videoFormats, videoId);
    if (catalog.requestedProfileId != null &&
        video.profileId != catalog.requestedProfileId) {
      throw const FormatException('Requested media profile is not offered');
    }
    if (audioId == null && catalog.hasAudio != false) {
      throw const FormatException('Audio absence is not confirmed');
    }
    return SourceMediaSelection._(
      catalog,
      video,
      audioId == null ? null : member(catalog.audioFormats, audioId),
    );
  }

  factory SourceMediaSelection.fromJson(
    Map<String, dynamic> json, {
    required SourceMediaCatalog catalog,
  }) {
    final video = json['videoFormatId'], audio = json['audioFormatId'];
    if (video is! String ||
        !json.containsKey('audioFormatId') ||
        audio != null && audio is! String) {
      throw const FormatException('Invalid media format selection');
    }
    return SourceMediaSelection.choose(
      catalog,
      videoId: video,
      audioId: audio as String?,
    );
  }

  const SourceMediaSelection._(this.catalog, this.video, this.audio);

  final SourceMediaCatalog catalog;
  final SourceMediaFormat video;
  final SourceMediaFormat? audio;

  Map<String, dynamic> toJson() => {
    'videoFormatId': video.id,
    'audioFormatId': audio?.id,
  };
}
