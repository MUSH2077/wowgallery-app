import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_android/video_player_android.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'video_playback_trace.dart';

/// Install before any controller is created. Other platform implementations and
/// test doubles keep their own behavior; the official Android engine is reused.
void installAndroidVideoStartup() {
  if (!kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      VideoPlayerPlatform.instance.runtimeType == AndroidVideoPlayer) {
    VideoPlayerPlatform.instance = AndroidVideoStartup();
  }
}

/// Reserves callbacks for one authorized Android player. Profiling may keep
/// [onSurfaceFrame] subscribed after startup until the ticket is cancelled.
VideoStartupTicket? reserveVideoStartup(
  Uri uri,
  Duration position, {
  required VoidCallback onFirstFrame,
  ValueChanged<({int? decoderDurationMs, int? decoderToRenderMs})>? onTiming,
  VoidCallback? onSurfaceFrame,
  VideoPlaybackTrace? diagnostics,
}) {
  final platform = VideoPlayerPlatform.instance;
  return platform is AndroidVideoStartup
      ? platform.reserve(
          uri,
          position,
          onFirstFrame: platform._firstFrames == null ? null : onFirstFrame,
          onTiming: onTiming,
          onSurfaceFrame: onSurfaceFrame,
          diagnostics: diagnostics,
        )
      : null;
}

/// A route-owned, one-use intent for an already authorized loopback handle.
/// It contains no upstream locator, headers, credentials, or media bytes.
class VideoStartupTicket {
  VideoStartupTicket._(
    this._owner,
    this.uri,
    this.position,
    this._onFirstFrame,
    this._onTiming,
    this._onSurfaceFrame,
    this._diagnostics,
  );
  final AndroidVideoStartup _owner;
  final Uri uri;
  final Duration position;
  final VoidCallback? _onFirstFrame;
  final ValueChanged<({int? decoderDurationMs, int? decoderToRenderMs})>?
  _onTiming;
  final VoidCallback? _onSurfaceFrame;
  final VideoPlaybackTrace? _diagnostics;
  StreamSubscription<Object?>? _firstFrame;
  bool _active = true, _applied = false, _initialized = false;
  bool _resetToStart = false;
  Object? _failure;
  bool get tracksFirstFrame => _onFirstFrame != null;

  void cancel() {
    _active = false;
    unawaited(_firstFrame?.cancel());
    _firstFrame = null;
    if (identical(_owner._pending[uri], this)) _owner._pending.remove(uri);
    _owner._starting.removeWhere((_, value) => identical(value, this));
  }
}

/// Uses only the pinned official plugin's public creation, seek and event APIs.
/// The usual post-initialization seek still synchronizes VideoPlayerValue; its
/// identical native seek is coalesced once when the early seek already applied.
class AndroidVideoStartup extends AndroidVideoPlayer {
  AndroidVideoStartup() : _firstFrames = _nativeFirstFrames;
  @visibleForTesting
  AndroidVideoStartup.test({
    super.pluginApi,
    super.playerApiProvider,
    super.videoEventStreamProvider,
    this._firstFrames,
  });
  final Stream<Object?> Function(int)? _firstFrames;
  final _pending = <Uri, VideoStartupTicket>{};
  final _starting = <int, VideoStartupTicket>{};

  static Stream<Object?> _nativeFirstFrames(int id) => EventChannel(
    'io.wowgallery.wowgallery/first_frame/$id',
  ).receiveBroadcastStream();

  VideoStartupTicket? reserve(
    Uri uri,
    Duration position, {
    VoidCallback? onFirstFrame,
    ValueChanged<({int? decoderDurationMs, int? decoderToRenderMs})>? onTiming,
    VoidCallback? onSurfaceFrame,
    VideoPlaybackTrace? diagnostics,
  }) {
    if ((position <= Duration.zero && onFirstFrame == null) ||
        uri.scheme != 'http' ||
        uri.host != '127.0.0.1' ||
        uri.port <= 0 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.path.length <= 1) {
      return null;
    }
    _pending[uri]?.cancel();
    final ticket = VideoStartupTicket._(
      this,
      uri,
      position,
      onFirstFrame,
      onTiming,
      onSurfaceFrame,
      diagnostics,
    );
    _pending[uri] = ticket;
    return ticket;
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final uri = Uri.tryParse(options.dataSource.uri ?? '');
    final ticket = _pending.remove(uri);
    ticket?._diagnostics?.mark('platform_create_begin');
    final id = await super.createWithOptions(options);
    ticket?._diagnostics?.mark('platform_create_returned');
    if (id == null || ticket == null || !ticket._active) return id;
    if (ticket._onFirstFrame case final onFirstFrame?) {
      final frames = _firstFrames!(id).where(
        (event) => event == true || event is Map && event['rendered'] == true,
      );
      var rendered = false;
      ticket._firstFrame =
          (ticket._onSurfaceFrame == null ? frames.take(1) : frames).listen(
            (event) {
              if (!ticket._active) return;
              if (rendered) {
                ticket._onSurfaceFrame?.call();
                return;
              }
              rendered = true;
              if (event is Map) {
                final duration = event['decoderDurationMs'];
                final elapsed = event['decoderToRenderMs'];
                ticket._onTiming?.call((
                  decoderDurationMs: duration is int ? duration : null,
                  decoderToRenderMs: elapsed is int ? elapsed : null,
                ));
              } else {
                ticket._onTiming?.call((
                  decoderDurationMs: null,
                  decoderToRenderMs: null,
                ));
              }
              onFirstFrame();
            },
            onError: (Object error) {
              // Without the native event we cannot claim the cover is safe to fade.
              debugPrint(
                'Media3 first-frame event unavailable: ${error.runtimeType}',
              );
            },
            cancelOnError: true,
          );
    }
    if (ticket.position <= Duration.zero) return id;
    _starting[id] = ticket;
    try {
      await super.seekTo(id, ticket.position);
      ticket._applied = ticket._active;
    } catch (error) {
      // Return the created ID before delivering this error. The controller can
      // then cancel its events and dispose the actual engine on init failure.
      // The controller's event contract expects a PlatformException with a
      // non-null message, including native errors without a description.
      ticket._failure = _startupError(error);
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = super.videoEventsFor(playerId);
    final ticket = _starting[playerId];
    if (ticket == null) return events;
    if (ticket._failure case final failure?) {
      return Stream<VideoEvent>.error(failure);
    }
    return events.asyncExpand((event) async* {
      if (event.eventType == VideoEventType.initialized) {
        ticket._initialized = true;
      } else if (event.eventType == VideoEventType.completed &&
          ticket._active &&
          ticket._applied &&
          !ticket._initialized &&
          !ticket._resetToStart) {
        // Stale progress beyond the actual duration can reach ENDED without
        // READY/initialized. Recover the existing start-at-zero behavior once,
        // not by resolving or opening another resource.
        ticket._resetToStart = true;
        ticket._applied = false;
        try {
          await super.seekTo(playerId, Duration.zero);
        } catch (error) {
          throw _startupError(error);
        }
        return;
      }
      yield event;
    });
  }

  @override
  Future<void> seekTo(int playerId, Duration position) {
    final ticket = _starting.remove(playerId);
    if (ticket != null &&
        ticket._active &&
        ticket._initialized &&
        ticket._applied &&
        position.inMilliseconds == ticket.position.inMilliseconds) {
      return Future.value();
    }
    return super.seekTo(playerId, position);
  }

  @override
  Future<void> dispose(int playerId) {
    _starting.remove(playerId)?.cancel();
    return super.dispose(playerId);
  }

  static PlatformException _startupError(Object error) =>
      error is PlatformException
      ? PlatformException(
          code: error.code,
          message: error.message ?? 'Video startup seek failed',
          details: error.details,
          stacktrace: error.stacktrace,
        )
      : PlatformException(
          code: 'video_startup',
          message: 'Video startup seek failed',
        );
}
