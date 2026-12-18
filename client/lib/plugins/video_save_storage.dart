import 'package:flutter/services.dart';

class VideoSaveStorageException implements Exception {
  const VideoSaveStorageException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveStorageException($code)';
}

/// Application data volume capacity, never a file path or a saving grant.
class VideoSaveStorageState {
  const VideoSaveStorageState._(this.availableBytes, this.totalBytes);
  final int availableBytes, totalBytes;
}

class VideoSaveStorage {
  static const _channel = MethodChannel(
    'io.wowgallery.wowgallery/local_storage',
  );
  static Future<VideoSaveStorageState> query() async {
    Object? raw;
    try {
      raw = await _channel.invokeMethod<Object?>('videoSaveStorage');
    } on MissingPluginException {
      throw const VideoSaveStorageException('unsupported');
    } on PlatformException {
      throw const VideoSaveStorageException('unavailable');
    }
    if (raw is! Map || raw.length != 2) {
      throw const VideoSaveStorageException('protocol');
    }
    final available = raw['availableBytes'], total = raw['totalBytes'];
    if (available is! int ||
        total is! int ||
        available < 0 ||
        total <= 0 ||
        available > total ||
        total > 9007199254740991) {
      throw const VideoSaveStorageException('protocol');
    }
    return VideoSaveStorageState._(available, total);
  }
}
