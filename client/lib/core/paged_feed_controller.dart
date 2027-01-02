import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../plugins/plugin_runtime.dart';

/// Shared 1.5-viewport lookahead rule for paginated media feeds.
bool shouldPrefetchNextPage(
  ScrollMetrics metrics, {
  double viewportMultiple = 1.5,
}) {
  if (!metrics.hasContentDimensions || metrics.viewportDimension <= 0) {
    return false;
  }
  return metrics.extentAfter <= metrics.viewportDimension * viewportMultiple;
}

/// One normalized page returned by a feed loader.
@immutable
class PagedFeedPage<T> {
  const PagedFeedPage({
    required this.items,
    this.nextCursor,
    this.metadata = const {},
  });

  final List<T> items;
  final Object? nextCursor;
  final Map<String, dynamic> metadata;
}

/// Reusable cursor-based pagination state machine for host media feeds.
///
/// Centralizes cancellation, generation guards, cursor-loop protection, item
/// deduplication, consecutive empty-page throttling, and keep-previous-data
/// error retention so feature screens do not reimplement ad-hoc paging loops.
class PagedMediaFeedController<T> extends ChangeNotifier {
  PagedMediaFeedController({
    required this.fetchPage,
    this.keyOf,
    this.excludedKeys = const {},
    this.maxEmptyPages = 3,
  });

  final Future<PagedFeedPage<T>> Function(
    Object? cursor,
    PluginCancellation cancellation,
  )
  fetchPage;
  final String? Function(T item)? keyOf;
  final Set<String> excludedKeys;
  final int maxEmptyPages;

  final List<T> _items = <T>[];
  final Set<String> _knownKeys = <String>{};
  final Set<String> _seenCursors = <String>{};
  PluginCancellation _cancellation = PluginCancellation();
  int _generation = 0;
  int _emptyPages = 0;
  Object? _cursor;
  Object? _error;
  Map<String, dynamic> _metadata = const {};
  bool _loading = false;
  bool _refreshing = false;
  bool _requested = false;
  bool _disposed = false;

  List<T> get items => List.unmodifiable(_items);
  Object? get cursor => _cursor;
  Object? get error => _error;
  Map<String, dynamic> get metadata => Map.unmodifiable(_metadata);
  bool get loading => _loading;
  bool get refreshing => _refreshing;
  bool get loadingMore => _loading && !_refreshing && _requested;
  bool get hasRequested => _requested;
  bool get hasMore => _cursor != null;
  int get emptyPages => _emptyPages;
  bool get pausedOnEmptyPages =>
      _cursor != null && _emptyPages >= maxEmptyPages;
  bool get canAutoLoad =>
      !_loading &&
      _error == null &&
      (!_requested || _cursor != null) &&
      _emptyPages < maxEmptyPages;

  void _notifySafe() {
    if (!_disposed) notifyListeners();
  }

  String _encodeCursor(Object value) {
    try {
      return jsonEncode(value);
    } catch (_) {
      return value.toString();
    }
  }

  void _cancelInFlight() {
    ++_generation;
    _cancellation.cancel(reason: PluginCancellationReason.selectionChanged);
    _cancellation = PluginCancellation();
  }

  /// Clears all loaded items, cursors, and errors and cancels in-flight reads.
  void reset({bool notify = true}) {
    _cancelInFlight();
    _items.clear();
    _knownKeys.clear();
    _seenCursors.clear();
    _cursor = null;
    _error = null;
    _metadata = const {};
    _emptyPages = 0;
    _loading = false;
    _refreshing = false;
    _requested = false;
    if (notify) _notifySafe();
  }

  /// Allows callers to resume paging after hitting [maxEmptyPages].
  void resumeFromEmptyPages() {
    _emptyPages = 0;
    _error = null;
  }

  /// Loads the first page while keeping existing [items] visible on screen
  /// when [keepPrevious] is true (e.g. pull-to-refresh).
  Future<void> refresh({bool keepPrevious = true}) async {
    if (keepPrevious && _items.isEmpty) {
      return loadNext(resetBefore: false);
    }
    _cancelInFlight();
    final generation = _generation;
    final token = _cancellation;
    if (!keepPrevious) {
      _items.clear();
      _knownKeys.clear();
      _seenCursors.clear();
      _cursor = null;
      _metadata = const {};
    }
    _error = null;
    _loading = true;
    _refreshing = true;
    _requested = true;
    _notifySafe();

    try {
      final page = await fetchPage(null, token);
      if (_disposed || token.isCancelled || generation != _generation) return;
      final nextItems = <T>[];
      final nextKeys = <String>{};
      for (final item in page.items) {
        final key = keyOf?.call(item);
        if (key != null &&
            (key.isEmpty || excludedKeys.contains(key) || !nextKeys.add(key))) {
          continue;
        }
        nextItems.add(item);
      }
      _items
        ..clear()
        ..addAll(nextItems);
      _knownKeys
        ..clear()
        ..addAll(nextKeys);
      _seenCursors.clear();
      _metadata = Map<String, dynamic>.from(page.metadata);
      _emptyPages = nextItems.isEmpty ? 1 : 0;
      _cursor = page.nextCursor;
      _error = null;
    } catch (error) {
      if (_disposed || token.isCancelled || generation != _generation) return;
      _error = error;
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        _refreshing = false;
        _notifySafe();
      }
    }
  }

  /// Loads the next cursor page (or the initial page if not yet requested).
  Future<void> loadNext({bool resetBefore = false}) async {
    if (resetBefore) {
      reset(notify: false);
    }
    if (_loading) return;
    if (_requested && _cursor == null && _error == null) return;
    final currentCursor = _cursor;
    final generation = _generation;
    final token = _cancellation;
    _loading = true;
    _refreshing = false;
    _requested = true;
    _error = null;
    _notifySafe();

    try {
      final page = await fetchPage(currentCursor, token);
      if (_disposed || token.isCancelled || generation != _generation) return;
      if (currentCursor != null) {
        _seenCursors.add(_encodeCursor(currentCursor));
      }
      final added = <T>[];
      for (final item in page.items) {
        final key = keyOf?.call(item);
        if (key != null &&
            (key.isEmpty ||
                excludedKeys.contains(key) ||
                !_knownKeys.add(key))) {
          continue;
        }
        added.add(item);
      }
      _items.addAll(added);
      _metadata = Map<String, dynamic>.from(page.metadata);
      _emptyPages = added.isEmpty ? _emptyPages + 1 : 0;
      final next = page.nextCursor;
      _cursor = next != null && !_seenCursors.contains(_encodeCursor(next))
          ? next
          : null;
      _error = null;
    } catch (error) {
      if (_disposed || token.isCancelled || generation != _generation) return;
      _error = error;
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        _notifySafe();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelInFlight();
    super.dispose();
  }
}
