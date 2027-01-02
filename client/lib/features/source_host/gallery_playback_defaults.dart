import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/device_media_formats.dart';
import '../../plugins/plugin_runtime.dart';

int? galleryVideoResolution(SourceMediaFormat format) {
  final width = format.width, height = format.height;
  if (width == null || height == null) return null;
  return width < height ? width : height;
}

bool _isH264(SourceMediaFormat format) {
  final codec = format.codecs?.toLowerCase() ?? '';
  return codec.startsWith('avc1.') || codec.startsWith('avc3.');
}

bool _isHevc(SourceMediaFormat format) {
  final codec = format.codecs?.toLowerCase() ?? '';
  return codec.startsWith('hev1.') || codec.startsWith('hvc1.');
}

bool _isAv1(SourceMediaFormat format) {
  final codec = format.codecs?.toLowerCase() ?? '';
  return codec.startsWith('av01.');
}

bool _isHdr(SourceMediaFormat format) =>
    format.hdrType != null && format.hdrType != 'sdr';

int _codecRank(SourceMediaFormat format, String preferredCodec) =>
    switch (preferredCodec) {
      'avc' => _isH264(format) ? 2 : 0,
      'hevc' =>
        _isHevc(format)
            ? 3
            : _isH264(format)
            ? 2
            : 0,
      'av1' =>
        _isAv1(format)
            ? 4
            : _isHevc(format)
            ? 3
            : _isH264(format)
            ? 2
            : 0,
      _ => _isH264(format) ? 1 : 0,
    };

bool _isAac(SourceMediaFormat format) =>
    format.codecs?.toLowerCase().startsWith('mp4a.40.') == true;

Future<({SourceMediaSelection? preferred, SourceMediaSelection? lower})>
chooseGalleryPlaybackDefaults(
  SourceMediaCatalog catalog, {
  required int limit,
  required bool preferAac,
  required PluginCancellation read,
  required VoidCallback check,
  bool findLower = true,
  String preferredCodec = 'auto',
  bool preferHdr = false,
}) async {
  List<SourceMediaFormat> candidatesFor({required bool enforceLimit}) =>
      catalog.videoFormats.where((format) {
        final resolution = galleryVideoResolution(format);
        return resolution != null &&
            (!enforceLimit || resolution <= limit) &&
            (preferHdr || format.hdrType == 'sdr' || format.hdrType == null) &&
            (catalog.requestedProfileId == null ||
                catalog.requestedProfileId == format.profileId) &&
            format.codecs != null;
      }).toList();

  var videos = candidatesFor(enforceLimit: true);
  final aboveLimitFallback = videos.isEmpty;
  if (aboveLimitFallback) {
    videos = candidatesFor(enforceLimit: false);
    if (videos.isEmpty) {
      videos = catalog.videoFormats
          .where((format) => galleryVideoResolution(format) != null)
          .toList();
    }
  }
  videos.sort((a, b) {
    if (aboveLimitFallback) {
      final resolution = galleryVideoResolution(
        a,
      )!.compareTo(galleryVideoResolution(b)!);
      if (resolution != 0) return resolution;
    }
    final codec = _codecRank(
      b,
      preferredCodec,
    ).compareTo(_codecRank(a, preferredCodec));
    if (codec != 0) return codec;
    if (!aboveLimitFallback) {
      final resolution = galleryVideoResolution(
        b,
      )!.compareTo(galleryVideoResolution(a)!);
      if (resolution != 0) return resolution;
    }
    if (preferHdr) {
      final hdr = (_isHdr(b) ? 1 : 0).compareTo(_isHdr(a) ? 1 : 0);
      if (hdr != 0) return hdr;
    }
    return (b.hdrType == 'sdr' ? 1 : 0).compareTo(a.hdrType == 'sdr' ? 1 : 0);
  });
  final audios =
      catalog.audioFormats.where((format) => format.codecs != null).toList()
        ..sort((a, b) {
          if (preferAac && _isAac(a) != _isAac(b)) return _isAac(a) ? -1 : 1;
          return (b.bitRate ?? 0).compareTo(a.bitRate ?? 0);
        });

  Future<bool> supported(
    SourceMediaFormat format, {
    required bool allowUnknown,
  }) async {
    final value = await read.wait(DeviceMediaFormats.queryFormat(format));
    check();
    return value.advertisedSupported == true ||
        allowUnknown && value.advertisedSupported == null;
  }

  SourceMediaFormat? first, lower, audio;
  for (final video in videos) {
    if (first != null &&
        galleryVideoResolution(video)! >= galleryVideoResolution(first)!) {
      continue;
    }
    if (!await supported(video, allowUnknown: _isH264(video))) continue;
    if (first == null) {
      first = video;
      if (!findLower) break;
    } else {
      lower = video;
      break;
    }
  }
  // If hardware codec probing rejected or returned unknown for every format
  // (e.g. HEVC/AV1-only streams), fall back to the top-ranked track so dual
  // engine playback (Media3 + libmpv fallback) can still attempt playback.
  if (first == null && videos.isNotEmpty) {
    first = videos.first;
    if (findLower) {
      for (final video in videos.skip(1)) {
        if (galleryVideoResolution(video)! < galleryVideoResolution(first)!) {
          lower = video;
          break;
        }
      }
    }
  }
  if (first == null) return (preferred: null, lower: null);
  for (final track in audios) {
    if (!await supported(track, allowUnknown: _isAac(track))) continue;
    audio = track;
    break;
  }
  if (audio == null && audios.isNotEmpty) {
    audio = audios.first;
  }
  if (audio == null && catalog.hasAudio != false) {
    return (preferred: null, lower: null);
  }

  SourceMediaSelection selection(SourceMediaFormat video) =>
      SourceMediaSelection.choose(
        catalog,
        videoId: video.id,
        audioId: audio?.id,
      );
  return (
    preferred: selection(first),
    lower: lower == null ? null : selection(lower),
  );
}
