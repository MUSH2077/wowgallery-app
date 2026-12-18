part of 'source_plugin_sdk.dart';

/// One exact, account-resolved selection. Never persist transport resources.
class SourceDashMedia {
  factory SourceDashMedia.fromJson(Map<String, dynamic> json) {
    if (json['kind'] != 'dash') {
      throw const FormatException('Expected a DASH source');
    }
    final duration = _dashPositiveInt(json['durationMs']);
    final variant = _dashToken(json['variantId'], 128);
    final video = SourceDashTrack.fromJson(jsonMap(json['video']));
    final audio = json['audio'] == null
        ? null
        : SourceDashTrack.fromJson(jsonMap(json['audio']));
    if (!video.resource.mimeType.startsWith('video/') ||
        audio != null && !audio.resource.mimeType.startsWith('audio/') ||
        audio == null && json['hasAudio'] != false ||
        audio != null && json['hasAudio'] == false) {
      throw const FormatException(
        'DASH track roles or audio presence are invalid',
      );
    }
    return SourceDashMedia._(
      Duration(milliseconds: duration),
      variant,
      video,
      audio,
    );
  }

  SourceDashMedia._(this.duration, this.variantId, this.video, this.audio);

  final Duration duration;
  final String variantId;
  final SourceDashTrack video;
  final SourceDashTrack? audio;
}

/// SegmentBase describes ranges within one authorized, seekable track file.
class SourceDashTrack {
  factory SourceDashTrack.fromJson(Map<String, dynamic> json) {
    final id = _dashToken(json['id'], 128);
    final codecs = _dashToken(json['codecs'], 64);
    final bandwidth = _dashPositiveInt(json['bandwidth']);
    final resource = _dashResource(jsonMap(json['resource']));
    final rawBackups = json['backupResources'];
    if (rawBackups != null && (rawBackups is! List || rawBackups.length > 8)) {
      throw const FormatException('Invalid DASH backup resources');
    }
    final backups = <MediaResource>[], locators = <String>{resource.locator};
    for (final value in (rawBackups as List?) ?? const []) {
      if (value is! Map)
        throw const FormatException('Invalid DASH backup resource');
      final backup = _dashResource(jsonMap(value));
      if (backup.mimeType != resource.mimeType ||
          !locators.add(backup.locator)) {
        throw const FormatException(
          'DASH backup identity or MIME type conflicts',
        );
      }
      backups.add(backup);
    }
    final initializationRange = _dashRange(json['initializationRange']);
    final indexRange = _dashRange(json['indexRange']);
    final initial = initializationRange.split('-').map(int.parse).toList();
    final index = indexRange.split('-').map(int.parse).toList();
    if (initial.first != 0 || index.first <= initial.last) {
      throw const FormatException(
        'DASH initialization and index ranges overlap',
      );
    }
    final isVideo = resource.mimeType.startsWith('video/');
    final profile = json['profileId'];
    if (profile != null && !isVideo) {
      throw const FormatException('Video profiles cannot identify DASH audio');
    }
    final width = json['width'] == null
        ? null
        : _dashPositiveInt(json['width']);
    final height = json['height'] == null
        ? null
        : _dashPositiveInt(json['height']);
    if (isVideo && (width == null || height == null)) {
      throw const FormatException('DASH video dimensions are required');
    }
    final frameRate = json['frameRate'];
    if (frameRate != null &&
        (frameRate is! String ||
            !RegExp(r'^[1-9][0-9]{0,5}(/[1-9][0-9]{0,5})?$')
                .hasMatch(frameRate))) {
      throw const FormatException('Invalid DASH frame rate');
    }
    final hdr = json.containsKey('hdrType') ? json['hdrType'] : 'sdr';
    if (hdr != null && !{'sdr', 'hdr10', 'hlg', 'dolbyVision'}.contains(hdr)) {
      throw const FormatException('Invalid DASH dynamic range');
    }
    return SourceDashTrack._(
      id,
      resource,
      List.unmodifiable(backups),
      codecs,
      bandwidth,
      initializationRange,
      indexRange,
      width,
      height,
      frameRate as String?,
      json['sampleRate'] == null ? null : _dashPositiveInt(json['sampleRate']),
      json['channels'] == null ? null : _dashPositiveInt(json['channels']),
      hdr as String?,
      profile == null ? null : _dashToken(profile, 128),
    );
  }

  SourceDashTrack._(
    this.id,
    this.resource,
    this.backupResources,
    this.codecs,
    this.bandwidth,
    this.initializationRange,
    this.indexRange,
    this.width,
    this.height,
    this.frameRate,
    this.sampleRate,
    this.channels,
    this.hdrType,
    this.profileId,
  );

  final String id, codecs, initializationRange, indexRange;
  final String? hdrType, profileId;
  final MediaResource resource;
  final List<MediaResource> backupResources;
  final int bandwidth;
  final int? width, height, sampleRate, channels;
  final String? frameRate;
}

MediaResource _dashResource(Map<String, dynamic> raw) {
  final locator = raw['locator'];
  final uri = locator is String ? Uri.tryParse(locator) : null;
  if (raw['kind'] != 'http' ||
      !{
        'video/mp4',
        'audio/mp4',
        'video/webm',
        'audio/webm',
      }.contains(raw['mimeType']) ||
      uri == null ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const FormatException('Invalid DASH track resource');
  }
  return MediaResource.fromJson(raw);
}

int _dashPositiveInt(Object? value) {
  if (value is! int || value <= 0 || value > 9007199254740991) {
    throw const FormatException('DASH number must be a positive safe integer');
  }
  return value;
}

String _dashToken(Object? value, int maximum) {
  if (value is! String ||
      value.length > maximum ||
      !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(value)) {
    throw const FormatException('Invalid DASH identifier or codec');
  }
  return value;
}

String _dashRange(Object? value) {
  if (value is! String ||
      !RegExp(r'^[0-9]{1,16}-[0-9]{1,16}$').hasMatch(value)) {
    throw const FormatException('Invalid DASH byte range');
  }
  final values = value.split('-').map(int.parse).toList();
  if (values.first > values.last || values.last > 9007199254740991) {
    throw const FormatException('Invalid DASH byte range');
  }
  return value;
}
