import '../../plugins/gallery_continuation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter/foundation.dart';

/// A route-local snapshot; no media URLs, credentials or persistent navigation.
class GalleryWorkSequence {
  GalleryWorkSequence(
    this.instanceId,
    Iterable<WorkRef> refs, {
    this.loadMore,
    this.isAllowed,
    this.hasMore,
    this.changes,
    this.continuation,
    this.resume,
    this.loadedRefs,
    this.loadedWorks,
  }) : refs = refs.where((r) => r.instanceId == instanceId).toList();
  GalleryWorkSequence.mixed(
    Iterable<WorkRef> refs, {
    this.loadMore,
    this.isAllowed,
    this.hasMore,
    this.changes,
    this.continuation,
    this.resume,
    this.loadedRefs,
    this.loadedWorks,
  }) : instanceId = '',
       refs = refs.toList();
  ValueChanged<Object>? returnAnchor;
  final String instanceId;
  final List<WorkRef> refs;
  final Future<List<WorkRef>> Function()? loadMore;
  final bool Function(WorkRef)? isAllowed;
  final bool Function()? hasMore;
  final Listenable? changes;
  final GalleryContinuation Function()? continuation;
  final Future<void> Function()? resume;
  final Iterable<WorkRef> Function()? loadedRefs;

  /// Borrow the current list for filtering without resolving individual works.
  final Iterable<SourceWork> Function()? loadedWorks;
  Future<List<WorkRef>>? _pending;
  GalleryContinuation? _local;
  bool exhausted = false;
  GalleryContinuation get status =>
      _local ??
      continuation?.call() ??
      GalleryContinuation(
        exhausted || loadMore == null
            ? GalleryContinuationState.ended
            : GalleryContinuationState.ready,
      );
  Future<void> retryContinuation() async {
    _local = null;
    exhausted = false;
    try {
      await resume?.call();
    } catch (error) {
      _local = GalleryContinuation(
        GalleryContinuationState.failed,
        error: error,
      );
    }
  }

  int indexOf(WorkRef ref) =>
      refs.indexWhere((v) => v.id == ref.id && v.instanceId == ref.instanceId);
  List<WorkRef> _append(Iterable<WorkRef> items) {
    String key(WorkRef ref) => '${ref.instanceId}/${ref.id}';
    final known = refs.map(key).toSet();
    final added = items
        .where(
          (v) =>
              (instanceId.isEmpty || v.instanceId == instanceId) &&
              known.add(key(v)),
        )
        .toList();
    refs.addAll(added);
    return added;
  }

  Future<WorkRef?> move(
    WorkRef current,
    int delta, {
    bool Function(WorkRef)? matches,
  }) async {
    bool accept(WorkRef ref) =>
        (matches?.call(ref) ?? true) && (isAllowed?.call(ref) ?? true);
    _append(loadedRefs?.call() ?? const []);
    final index = indexOf(current);
    if (index < 0 || delta.abs() != 1) return null;
    var next = index + delta;
    for (var attempts = 0; attempts < 3; attempts++) {
      while (next >= 0 && next < refs.length) {
        if (accept(refs[next])) return refs[next];
        next += delta;
      }
      if (next < 0 || exhausted || loadMore == null) return null;
      if (status.state != GalleryContinuationState.ready) return null;
      Future<List<WorkRef>>? request;
      try {
        request = _pending ??= loadMore!();
        final items = await request;
        final added = _append(items);
        while (next >= 0 && next < refs.length) {
          if (accept(refs[next])) return refs[next];
          next += delta;
        }
        if (added.isEmpty && continuation != null) {
          final state = continuation!().state;
          if (state == GalleryContinuationState.ended) exhausted = true;
          if (state != GalleryContinuationState.ready) return null;
          continue;
        }
        if (items.isEmpty || added.isEmpty && hasMore != null) {
          if (hasMore?.call() == true) continue;
          exhausted = true;
          return null;
        }
      } catch (error) {
        _local = GalleryContinuation(
          GalleryContinuationState.failed,
          error: error,
        );
        return null;
      } finally {
        if (identical(_pending, request)) _pending = null;
      }
    }
    // The final fetch can contain the next visible work; inspect it before
    // declaring a bounded search paused.
    while (next >= 0 && next < refs.length) {
      if (accept(refs[next])) return refs[next];
      next += delta;
    }
    if (continuation?.call().state == GalleryContinuationState.failed ||
        continuation?.call().state == GalleryContinuationState.paused) {
      return null;
    }
    _local = const GalleryContinuation(GalleryContinuationState.paused);
    return null;
  }
}
