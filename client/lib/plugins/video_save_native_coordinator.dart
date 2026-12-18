import 'dart:async';

/// FFmpeg's native log level is process-global, including command `-v` options.
/// All host FFmpeg/FFprobe adapters must use this coordinator in the one owning
/// isolate. It does not coordinate other isolates or third-party native calls.
class VideoSaveNativeCoordinator {
  static Future<void> _tail = Future<void>.value();

  static Future<VideoSaveNativeLease> acquire({
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    final previous = _tail;
    final released = Completer<void>();
    _tail = released.future;
    final revoked = Completer<void>();
    final watch = Timer.periodic(const Duration(milliseconds: 100), (_) {
      try {
        checkCurrent();
      } catch (error, stack) {
        if (!revoked.isCompleted) revoked.completeError(error, stack);
      }
    });
    try {
      await Future.any([previous, revoked.future]);
      checkCurrent();
      return VideoSaveNativeLease._(released);
    } catch (_) {
      // Reject this queued caller promptly, while its placeholder remains
      // behind the actual active owner. Later work must never skip that owner.
      unawaited(
        previous.then((_) {
          if (!released.isCompleted) released.complete();
        }),
      );
      rethrow;
    } finally {
      watch.cancel();
    }
  }
}

class VideoSaveNativeLease {
  VideoSaveNativeLease._(this._released);
  final Completer<void> _released;

  /// The adapter has confirmed that no execution call was submitted. Creating
  /// a session record alone never starts FFmpeg/FFprobe in the pinned wrapper.
  void neverSubmitted() {
    if (!_released.isCompleted) _released.complete();
  }

  /// Call only after native completion with a known exit code. Cancellation
  /// acknowledgement, a timeout, or a failed platform reply is not settlement.
  /// An unknown execution retains this lease until actual completion is known;
  /// later jobs remain blocked rather than resetting another session's logs.
  void nativeSettled() {
    if (!_released.isCompleted) _released.complete();
  }
}
