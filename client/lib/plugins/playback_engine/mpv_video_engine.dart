import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart';

import '../video_playback.dart';

bool _mediaKitInitialized = false;

/// Lazily initializes `media_kit` / `libmpv` once when the fallback engine
/// or diagnostics probe is actually invoked.
void ensureMpvInitialized() {
  if (_mediaKitInitialized) return;
  MediaKit.ensureInitialized();
  _mediaKitInitialized = true;
}

typedef _MpvClientApiVersionNative = ffi.Uint32 Function();
typedef _MpvClientApiVersionDart = int Function();

/// Result of probing the native `libmpv.so` library and `media_kit` [Player].
class MpvProbeResult {
  const MpvProbeResult({
    required this.available,
    required this.playerLifecyclePassed,
    this.apiVersion,
    this.elapsedMs = 0,
    this.error,
  });

  final bool available;
  final String? apiVersion;
  final bool playerLifecyclePassed;
  final int elapsedMs;
  final String? error;
}

/// Safe runtime probe verifying native `libmpv.so` loading and `Player`
/// lifecycle on the current device without crashing unsupported hosts.
class MpvRuntimeProbe {
  const MpvRuntimeProbe._();

  static Future<MpvProbeResult> probe() async {
    final stopwatch = Stopwatch()..start();
    String? apiVersion;
    var libraryLoaded = false;

    try {
      if (Platform.isAndroid) {
        final lib = ffi.DynamicLibrary.open('libmpv.so');
        libraryLoaded = true;
        try {
          final fn = lib
              .lookupFunction<
                _MpvClientApiVersionNative,
                _MpvClientApiVersionDart
              >('mpv_client_api_version');
          final raw = fn();
          final major = raw >> 16;
          final minor = raw & 0xffff;
          apiVersion = '$major.$minor';
        } catch (_) {
          apiVersion = 'loaded (symbol unavailable)';
        }
      }

      ensureMpvInitialized();
      final player = Player(
        configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn),
      );
      try {
        await player.dispose();
      } catch (_) {
        rethrow;
      }

      stopwatch.stop();
      return MpvProbeResult(
        available:
            libraryLoaded ||
            Platform.isIOS ||
            Platform.isMacOS ||
            Platform.isLinux ||
            Platform.isWindows,
        apiVersion: apiVersion,
        playerLifecyclePassed: true,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } catch (error) {
      stopwatch.stop();
      return MpvProbeResult(
        available: libraryLoaded,
        apiVersion: apiVersion,
        playerLifecyclePassed: false,
        elapsedMs: stopwatch.elapsedMilliseconds,
        error: error.toString(),
      );
    }
  }
}

/// Fallback [VideoEngine] powered by `media_kit` + bundled `libmpv.so` for
/// MKV/FLV/ASS subtitles or runtime decode failures.
class MpvVideoEngine extends ChangeNotifier
    implements VideoEngine, VideoEngineStartup {
  MpvVideoEngine(
    this._uri, {
    this.externalAudioUri,
    this.externalSubtitleUri,
    this.dimensionWaitTimeout = const Duration(seconds: 12),
  });

  final Uri _uri;
  final Uri? externalAudioUri;
  final Uri? externalSubtitleUri;
  final Duration dimensionWaitTimeout;

  Player? _player;
  VideoController? _controller;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Duration _initialPosition = Duration.zero;
  bool _released = false;
  bool _openingAttempted = false;
  int _subtitleTrackCount = 0;
  String? _activeSubtitleLabel;

  /// Once open begins, failures describe this media or transport, not just
  /// whether the fallback backend could be created.
  bool get openingAttempted => _openingAttempted;

  VideoPlayerValue _value = const VideoPlayerValue.uninitialized();

  int get subtitleTrackCount => _subtitleTrackCount;
  String? get activeSubtitleLabel => _activeSubtitleLabel;

  @override
  void setInitialPosition(Duration position) => _initialPosition = position;

  @override
  VideoPlayerValue get value => _value;

  @override
  Widget get view {
    final controller = _controller;
    if (controller == null || _released) {
      return const SizedBox.shrink();
    }
    return Video(controller: controller, controls: NoVideoControls);
  }

  void _updateValue(VideoPlayerValue next) {
    if (_released) return;
    _value = next;
    notifyListeners();
  }

  void _bindStreams(Player player) {
    _subscriptions.addAll([
      player.stream.playing.listen((isPlaying) {
        _updateValue(_value.copyWith(isPlaying: isPlaying));
      }),
      player.stream.buffering.listen((isBuffering) {
        _updateValue(_value.copyWith(isBuffering: isBuffering));
      }),
      player.stream.position.listen((position) {
        _updateValue(_value.copyWith(position: position));
      }),
      player.stream.duration.listen((duration) {
        _updateValue(_value.copyWith(duration: duration));
      }),
      player.stream.width.listen((width) {
        if (width != null && width > 0) {
          _updateValue(
            _value.copyWith(
              size: Size(width.toDouble(), _value.size.height),
              isInitialized: true,
            ),
          );
        }
      }),
      player.stream.height.listen((height) {
        if (height != null && height > 0) {
          _updateValue(
            _value.copyWith(
              size: Size(_value.size.width, height.toDouble()),
              isInitialized: true,
            ),
          );
        }
      }),
      player.stream.tracks.listen((tracks) {
        final realSubs = tracks.subtitle
            .where((t) => t.id != 'auto' && t.id != 'no')
            .toList();
        _subtitleTrackCount = realSubs.length;
        if (realSubs.isNotEmpty && _activeSubtitleLabel == null) {
          final first = realSubs.first;
          _activeSubtitleLabel =
              first.title ?? first.language ?? 'Subtitle #${first.id}';
        }
        if (!_released) notifyListeners();
      }),
      player.stream.track.listen((track) {
        final sub = track.subtitle;
        if (sub.id != 'no' && sub.id != 'auto') {
          _activeSubtitleLabel =
              sub.title ?? sub.language ?? 'Subtitle #${sub.id}';
          if (!_released) notifyListeners();
        }
      }),
      player.stream.completed.listen((isCompleted) {
        _updateValue(_value.copyWith(isCompleted: isCompleted));
      }),
      player.stream.volume.listen((vol) {
        _updateValue(_value.copyWith(volume: (vol / 100.0).clamp(0.0, 1.0)));
      }),
      player.stream.rate.listen((rate) {
        _updateValue(_value.copyWith(playbackSpeed: rate));
      }),
      player.stream.error.listen((err) {
        if (err.isNotEmpty) {
          _updateValue(_value.copyWith(errorDescription: err));
        }
      }),
    ]);
  }

  Future<Size> _awaitVideoSize(Player player) async {
    Size current() => Size(
      (player.state.width ?? _value.size.width).toDouble(),
      (player.state.height ?? _value.size.height).toDouble(),
    );

    final initial = current();
    if (initial.width > 0 && initial.height > 0) return initial;

    final completer = Completer<Size>();
    void check() {
      if (completer.isCompleted) return;
      final size = current();
      if (size.width > 0 && size.height > 0) {
        completer.complete(size);
      }
    }

    final subW = player.stream.width.listen((_) => check());
    final subH = player.stream.height.listen((_) => check());
    final subParams = player.stream.videoParams.listen((params) {
      if (completer.isCompleted) return;
      final w = params.dw ?? params.w;
      final h = params.dh ?? params.h;
      if (w != null && h != null && w > 0 && h > 0) {
        completer.complete(Size(w.toDouble(), h.toDouble()));
      }
    });
    final subErr = player.stream.error.listen((err) {
      if (!completer.isCompleted &&
          err.isNotEmpty &&
          (err.contains('Failed to open') ||
              err.contains('unrecognized file format'))) {
        completer.completeError(StateError('libmpv open failed: $err'));
      }
    });

    try {
      return await completer.future.timeout(
        dimensionWaitTimeout,
        onTimeout: current,
      );
    } finally {
      await subW.cancel();
      await subH.cancel();
      await subParams.cancel();
      await subErr.cancel();
    }
  }

  @override
  Future<void> initialize() async {
    if (_released) return;
    ensureMpvInitialized();
    final player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn),
    );
    _player = player;
    _controller = VideoController(player);
    _bindStreams(player);

    _openingAttempted = true;
    await player.open(Media(_uri.toString()), play: false);
    if (_released) return;

    if (externalAudioUri != null) {
      await player.setAudioTrack(AudioTrack.uri(externalAudioUri.toString()));
    }
    if (externalSubtitleUri != null) {
      await player.setSubtitleTrack(
        SubtitleTrack.uri(externalSubtitleUri.toString()),
      );
    }

    final size = await _awaitVideoSize(player);
    if (_released) return;

    if (_initialPosition > Duration.zero) {
      await player.seek(_initialPosition);
    }
    _updateValue(
      _value.copyWith(
        isInitialized: true,
        position: _initialPosition,
        duration: player.state.duration,
        size: size,
        volume: (player.state.volume / 100.0).clamp(0.0, 1.0),
        playbackSpeed: player.state.rate,
      ),
    );
  }

  @override
  Future<void> play() async {
    await _player?.play();
  }

  @override
  Future<void> pause() async {
    await _player?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player?.seek(position);
  }

  @override
  Future<void> speed(double value) async {
    await _player?.setRate(value);
  }

  @override
  Future<void> volume(double value) async {
    await _player?.setVolume((value * 100.0).clamp(0.0, 100.0));
  }

  @override
  Future<void> looping(bool value) async {
    await _player?.setPlaylistMode(
      value ? PlaylistMode.single : PlaylistMode.none,
    );
    _updateValue(_value.copyWith(isLooping: value));
  }

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    final player = _player;
    _player = null;
    _controller = null;
    if (player != null) {
      await player.dispose();
    }
  }
}
