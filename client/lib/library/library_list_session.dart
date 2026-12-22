import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../plugins/local_favorites.dart';
import 'library_list_query.dart';

/// Page lifetime and result ordering for the local library. It does not own the
/// database, grant media access, or persist source navigation.
class LibraryListSession extends ChangeNotifier {
  LibraryListSession(this.store) {
    store.addListener(_changed);
  }
  final LocalFavoriteStore store;
  LibraryListQuery? _query;
  LibraryListCursor? _next;
  int _request = 0;
  bool _disposed = false;
  List<LocalFavorite> items = const [];
  int total = 0;
  int? groupTotal;
  (String, int)? _scope;
  int? _cachedCount;

  // Search, temporary source/author filters and exclusions do not redefine
  // the selected group. Cache only its count, never a second list of works.
  Future<int> _groupSize(
    LibraryListQuery query,
    int count,
    int generation,
    int request,
  ) async {
    final scope = LibraryListQuery(
      instanceId: query.instanceId,
      categories: query.categories,
      starred:
          query.categories.isEmpty && query.starred == LibraryStarFilter.include
          ? LibraryStarFilter.include
          : LibraryStarFilter.ignore,
    );
    final key = (scope.key, generation);
    final filtered =
        query.text.isNotEmpty ||
        query.author != null ||
        query.sourceId != null ||
        query.starred != scope.starred;
    var size = count;
    if (filtered) {
      if (_scope == key && _cachedCount != null) return _cachedCount!;
      final page = await store.page(scope, limit: 1);
      if (page.generation != generation) throw const StaleLibraryListCursor();
      size = page.total;
    }
    if (_current(request)) {
      _scope = key;
      _cachedCount = size;
    }
    return size;
  }

  bool loading = false, loadingMore = false, moreError = false;
  Object? error;
  bool get hasMore => _next != null;

  void select(LibraryListQuery query) {
    if (_query?.key == query.key) return;
    final clear = _query?.instanceId != query.instanceId;
    _query = query;
    unawaited(_replace(clear: clear));
  }

  void _changed() => unawaited(reload());
  Future<void> reload() => _replace();
  bool _current(int request) => !_disposed && request == _request;

  Future<void> _replace({bool clear = false}) async {
    final query = _query;
    if (_disposed || query == null) return;
    // Preserve the scrollable prefix for refreshes and filters in the same
    // scope. A different fixed source starts with its own first page.
    final target = clear ? 60 : math.max(60, items.length);
    final request = ++_request;
    if (clear) {
      items = const [];
      total = 0;
    }
    _next = null;
    groupTotal = null;
    loading = true;
    loadingMore = false;
    moreError = false;
    error = null;
    notifyListeners();
    try {
      final nextItems = <LocalFavorite>[];
      LibraryListCursor? cursor;
      var count = 0, generation = 0;
      do {
        final page = await store.page(
          query,
          after: cursor,
          limit: math.min(200, target - nextItems.length),
        );
        if (!_current(request)) return;
        nextItems.addAll(page.items);
        count = page.total;
        generation = page.generation;
        cursor = page.next;
      } while (cursor != null && nextItems.length < target);
      if (!_current(request)) return;
      if (generation != store.generation) {
        unawaited(reload());
        return;
      }
      final group = await _groupSize(query, count, generation, request);
      if (!_current(request)) return;
      if (generation != store.generation) throw const StaleLibraryListCursor();
      groupTotal = group;
      items = List.unmodifiable(nextItems);
      total = count;
      _next = cursor;
    } on StaleLibraryListCursor {
      if (_current(request)) unawaited(reload());
    } catch (failure) {
      if (_current(request)) error = failure;
    } finally {
      if (_current(request)) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore() async {
    final query = _query, cursor = _next;
    if (_disposed ||
        loading ||
        loadingMore ||
        query == null ||
        cursor == null) {
      return;
    }
    final request = _request;
    loadingMore = true;
    moreError = false;
    error = null;
    notifyListeners();
    try {
      final page = await store.page(query, after: cursor);
      if (!_current(request)) return;
      if (page.generation != store.generation) {
        unawaited(reload());
        return;
      }
      items = List.unmodifiable([...items, ...page.items]);
      total = page.total;
      _next = page.next;
    } on StaleLibraryListCursor {
      if (_current(request)) unawaited(reload());
    } catch (failure) {
      if (_current(request)) {
        error = failure;
        moreError = true;
      }
    } finally {
      if (_current(request)) {
        loadingMore = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    store.removeListener(_changed);
    super.dispose();
  }
}
