import 'package:flutter/foundation.dart';

class AudioTrackMetadata {
  const AudioTrackMetadata({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.artworkUri,
    this.duration = Duration.zero,
  });

  final String id;
  final String title;
  final String artist;
  final String? album;
  final Uri? artworkUri;
  final Duration duration;
}

class PublicNotificationMetadata {
  const PublicNotificationMetadata({
    required this.title,
    required this.subtitle,
    this.artworkUri,
    required this.redacted,
  });

  final String title;
  final String subtitle;
  final Uri? artworkUri;
  final bool redacted;
}

/// Global audio session state with lock-screen / notification privacy mode (T-15).
class AudioSessionPrivacyController extends ChangeNotifier {
  AudioTrackMetadata? _currentTrack;
  bool _isPlaying = false;
  bool _hideMediaDetailsOnLockScreen = false;
  Duration _position = Duration.zero;

  AudioTrackMetadata? get currentTrack => _currentTrack;
  bool get isPlaying => _isPlaying;
  bool get hideMediaDetailsOnLockScreen => _hideMediaDetailsOnLockScreen;
  Duration get position => _position;

  void setHideMediaDetailsOnLockScreen(bool hide) {
    if (_hideMediaDetailsOnLockScreen == hide) return;
    _hideMediaDetailsOnLockScreen = hide;
    notifyListeners();
  }

  void setTrack(AudioTrackMetadata? track, {bool playing = true}) {
    _currentTrack = track;
    _isPlaying = track != null && playing;
    _position = Duration.zero;
    notifyListeners();
  }

  void setPlaying(bool playing) {
    if (_isPlaying == playing) return;
    _isPlaying = playing;
    notifyListeners();
  }

  void updatePosition(Duration pos) {
    _position = pos;
    notifyListeners();
  }

  /// Computes metadata safe to expose to OS lock-screen / notification surfaces.
  PublicNotificationMetadata? get publicNotificationMetadata {
    final track = _currentTrack;
    if (track == null) return null;
    if (_hideMediaDetailsOnLockScreen) {
      return const PublicNotificationMetadata(
        title: 'WowGallery 正在播放',
        subtitle: '隐私防窥已开启',
        artworkUri: null,
        redacted: true,
      );
    }
    return PublicNotificationMetadata(
      title: track.title,
      subtitle: track.artist,
      artworkUri: track.artworkUri,
      redacted: false,
    );
  }
}
