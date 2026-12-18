enum GalleryContinuationState { ready, ended, paused, failed }

/// Shared by lists and their route-local detail/viewer snapshots.
class GalleryContinuation {
  const GalleryContinuation(this.state, {this.error});
  final GalleryContinuationState state;
  final Object? error;
}
