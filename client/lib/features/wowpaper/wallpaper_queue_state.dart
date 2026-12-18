import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const wallpaperChannel = MethodChannel('io.wowgallery.wowgallery/wallpaper');

const wallpaperOutcomeLabels = {
  'applied': 'hWallpaperApplied',
  'hot_reloaded': 'hWallpaperQueueTimelineUpdated',
  'confirmed': 'hWallpaperApplied',
  'failed': 'hWallpaperFailed',
  'missing': 'hWallpaperUnavailable',
  'busy': 'hWallpaperQueueBusy',
  'charging': 'hWallpaperQueueWaitingCharge',
  'locked': 'hWallpaperQueueWaitingUnlock',
  'live': 'hWallpaperQueueLive',
  'paused_live': 'hWallpaperQueuePausedLive',
};

/// Immutable model of a single clip instance on the wallpaper timeline.
/// Each clip owns an independent [id] and framing/appearance parameters while
/// referencing a deduplicated on-device media copy via [asset] / [path].
@immutable
class WallpaperClip {
  const WallpaperClip({
    required this.id,
    required this.asset,
    required this.title,
    required this.path,
    required this.video,
    required this.start,
    required this.end,
    required this.limit,
    this.scale = 1.0,
    this.offsetX = 0.0,
    this.offsetY = 0.0,
    this.rotationDeg = 0.0,
    this.dim = 0.0,
    this.blurBackdrop = true,
    this.fitMode = 'cover',
    this.playbackSpeed = 1.0,
    this.transition = 'fade',
  });

  factory WallpaperClip.fromJson(Map<String, dynamic> row) {
    final id = row['id'] as String;
    final video = row['video'] == true;
    final limit =
        (row['sourceDurationMs'] as num?)?.toInt() ?? (video ? 30000 : 300000);
    final start = (row['startMs'] as num?)?.toInt() ?? 0;
    final end =
        (row['endMs'] as num?)?.toInt() ??
        (video ? math.min(30000, limit) : 5000);
    return WallpaperClip(
      id: id,
      asset: (row['asset'] as String?)?.isNotEmpty == true
          ? row['asset'] as String
          : id,
      title: row['title'] as String? ?? '',
      path: row['previewPath'] as String?,
      video: video,
      start: start,
      end: end,
      limit: limit,
      scale: ((row['scale'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 6.0),
      offsetX: ((row['offsetX'] as num?)?.toDouble() ?? 0.0).clamp(-2.0, 2.0),
      offsetY: ((row['offsetY'] as num?)?.toDouble() ?? 0.0).clamp(-2.0, 2.0),
      rotationDeg: ((row['rotationDeg'] as num?)?.toDouble() ?? 0.0).clamp(
        -360.0,
        360.0,
      ),
      dim: ((row['dim'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 0.75),
      blurBackdrop: row['blurBackdrop'] as bool? ?? true,
      fitMode: row['fitMode'] == 'contain' ? 'contain' : 'cover',
      playbackSpeed: ((row['playbackSpeed'] as num?)?.toDouble() ?? 1.0).clamp(
        0.25,
        2.0,
      ),
      transition: row['transition'] == 'none' ? 'none' : 'fade',
    );
  }

  final String id;
  final String asset;
  final String title;
  final String? path;
  final bool video;
  final int start;
  final int end;
  final int limit;
  final double scale;
  final double offsetX;
  final double offsetY;
  final double rotationDeg;
  final double dim;
  final bool blurBackdrop;
  final String fitMode;
  final double playbackSpeed;
  final String transition;

  int get duration => math.max(1, end - start);

  bool get hasCustomFraming =>
      (scale - 1.0).abs() > 0.005 ||
      offsetX.abs() > 0.002 ||
      offsetY.abs() > 0.002 ||
      rotationDeg.abs() > 0.1 ||
      fitMode != 'cover';

  WallpaperClip copyWith({
    String? title,
    String? path,
    String? asset,
    int? start,
    int? end,
    double? scale,
    double? offsetX,
    double? offsetY,
    double? rotationDeg,
    double? dim,
    bool? blurBackdrop,
    String? fitMode,
    double? playbackSpeed,
    String? transition,
  }) => WallpaperClip(
    id: id,
    asset: asset ?? this.asset,
    title: title ?? this.title,
    path: path ?? this.path,
    video: video,
    start: start ?? this.start,
    end: end ?? this.end,
    limit: limit,
    scale: (scale ?? this.scale).clamp(0.5, 6.0),
    offsetX: (offsetX ?? this.offsetX).clamp(-2.0, 2.0),
    offsetY: (offsetY ?? this.offsetY).clamp(-2.0, 2.0),
    rotationDeg: (rotationDeg ?? this.rotationDeg).clamp(-360.0, 360.0),
    dim: (dim ?? this.dim).clamp(0.0, 0.75),
    blurBackdrop: blurBackdrop ?? this.blurBackdrop,
    fitMode: fitMode ?? this.fitMode,
    playbackSpeed: (playbackSpeed ?? this.playbackSpeed).clamp(0.25, 2.0),
    transition: transition ?? this.transition,
  );

  Map<String, Object?> toUpdateArgs() => {
    'id': id,
    'startMs': start,
    'endMs': end,
    'scale': scale,
    'offsetX': offsetX,
    'offsetY': offsetY,
    'rotationDeg': rotationDeg,
    'dim': dim,
    'blurBackdrop': blurBackdrop,
    'fitMode': fitMode,
    'playbackSpeed': playbackSpeed,
    'transition': transition,
  };

  ({int start, int end}) trim({required bool leading, required int delta}) {
    final minimum = math.min(500, limit);
    return leading
        ? (start: (start + delta).clamp(0, end - minimum), end: end)
        : (start: start, end: (end + delta).clamp(start + minimum, limit));
  }
}

Future<Map<String, dynamic>> readWallpaperQueue(
  String method, [
  Map<String, Object?>? arguments,
]) async {
  final response = await wallpaperChannel.invokeMethod<String>(
    method,
    arguments,
  );
  if (response == null) {
    throw const FormatException('Missing wallpaper queue state');
  }
  return jsonDecode(response) as Map<String, dynamic>;
}

List<Map<String, dynamic>> wallpaperQueueRows(
  Map<String, dynamic>? state,
  String key,
) => (state?[key] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();

String wallpaperQueueTime(BuildContext context, int epoch) {
  final localizations = MaterialLocalizations.of(context);
  final date = DateTime.fromMillisecondsSinceEpoch(epoch);
  return '${localizations.formatCompactDate(date)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
}

/// Computes the portrait phone screen aspect ratio matching the current device.
double phoneWallpaperAspectRatio(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  if (size.width <= 0 || size.height <= 0) return 9 / 19.5;
  final short = math.min(size.width, size.height);
  final long = math.max(size.width, size.height);
  return (short / long).clamp(0.42, 0.65);
}
