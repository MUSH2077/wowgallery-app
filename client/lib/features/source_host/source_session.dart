import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import 'primary_navigation.dart';

final sourceSessionObserverProvider = Provider(
  (ref) => SourceSessionRouteObserver(),
);

final sourceSessionProvider = FutureProvider.autoDispose
    .family<SourceSessionController, String>((ref, id) async {
      var disposed = false;
      SourceSessionController? session;
      final observer = ref.watch(sourceSessionObserverProvider);
      ref.onDispose(() {
        disposed = true;
        if (session != null) observer.sessions.remove(session);
        session?.dispose();
      });
      final registry = await ref.watch(sourceRegistryProvider.future);
      if (disposed) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      session = SourceSessionController(registry, id);
      observer.sessions.add(session);
      return session;
    }, dependencies: [sourceRegistryProvider]);

/// Retains data, not page widgets, for the lifetime of the selected source.
class SourceSessionHost extends ConsumerStatefulWidget {
  const SourceSessionHost(this.instanceId, this.child, {super.key});
  final String instanceId;
  final Widget child;

  @override
  ConsumerState<SourceSessionHost> createState() => _SourceSessionHostState();
}

class _SourceSessionHostState extends ConsumerState<SourceSessionHost> {
  bool _selectionScheduled = false;

  void _selectVisibleInstance() {
    if (_selectionScheduled) return;
    _selectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _selectionScheduled = false;
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      ref.read(sourceSessionObserverProvider).selectInstance(widget.instanceId);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(sourceSessionProvider(widget.instanceId));
    if (ModalRoute.isCurrentOf(context) != false) _selectVisibleInstance();
    return widget.child;
  }
}

/// Lets covered pages recover only when they become visible after invalidation.
class SourceSessionRouteObserver extends NavigatorObserver {
  final Set<SourceSessionController> sessions = {};
  String? _selected;
  void selectInstance(String id) {
    if (_selected == id) return;
    _selected = id;
    for (final session in sessions) {
      if (session.instanceId != id) {
        session.retire(isStillRetired: () => _selected != session.instanceId);
      }
    }
  }

  void _changed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final session in sessions.toList()) {
        session.routeChanged();
      }
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _changed();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed();
}

/// Account/configuration invalidation also clears routes underneath settings.
mixin SourceSessionPageGuard<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  SourceSessionController? _guardSession;
  int _guardVersion = 0;
  bool _guardNeedsReload = false;
  String get sessionInstanceId;
  void clearSourceContent();
  Future<void> reloadSourceContent();

  Future<int> bindSourceSession() async {
    final session = await ref.read(
      sourceSessionProvider(sessionInstanceId).future,
    );
    if (!mounted) return -1;
    if (_guardSession == null) {
      session.syncSessionContext();
    }
    _guardSession?.removeListener(_guardChanged);
    _guardSession = session;
    _guardVersion = session.version;
    _guardNeedsReload = false;
    session.addListener(_guardChanged);
    return _guardVersion;
  }

  bool sourceResponseCurrent(int version) =>
      mounted && version == _guardSession?.version;

  void watchSourceSession() =>
      ref.watch(sourceSessionProvider(sessionInstanceId));

  void _guardChanged() {
    if (!mounted) return;
    if (_guardVersion != _guardSession?.version) {
      _guardVersion = _guardSession!.version;
      _guardNeedsReload = true;
      clearSourceContent();
    } else if (_guardNeedsReload && PrimaryPageScope.isActive(context)) {
      _guardNeedsReload = false;
      reloadSourceContent();
    }
  }

  @override
  void dispose() {
    _guardSession?.removeListener(_guardChanged);
    super.dispose();
  }
}

class SourceBrowseSnapshot {
  SourceBrowseSnapshot(
    this.query,
    this.operation,
    this.entry,
    this.refreshOn, {
    this.previewContext,
  });
  final String query, operation;
  final String? entry;
  final Set<String> refreshOn;
  final String? previewContext;
  Map<String, dynamic> data = {};
  Map<String, dynamic> lastPage = {};
  Map<String, dynamic> navigation = {};
  int pages = 0;
  int emptyPages = 0;
  bool stale = false;
  Object? error;
  bool failedMore = false;
  bool primary = false;
  bool get loaded => pages > 0;
}

class _BrowseRequest {
  _BrowseRequest(this.key, this.cancellation, this.future);
  final String key;
  final PluginCancellation cancellation;
  final Future<SourceBrowseSnapshot> future;
}

class SourceSessionController extends ChangeNotifier {
  SourceSessionController(this.registry, this.instanceId) {
    _context = registry.browseSessionContext(instanceId);
    _mutation = registry.gallery.mutation(instanceId)['version'] as int? ?? 0;
    registry.store.addListener(_changed);
    registry.gallery.addListener(_changed);
  }
  final SourceRegistry registry;
  final String instanceId;
  final _pages = <String, SourceBrowseSnapshot>{};
  final _requests = <String, _BrowseRequest>{};
  late String _context;
  int _version = 0, _mutation = 0;
  bool _disposed = false;
  int get version => _version;
  void syncSessionContext() {
    if (_disposed) return;
    final nextContext = registry.browseSessionContext(instanceId);
    if (nextContext != _context) {
      _context = nextContext;
      _clear();
    }
  }

  void retire({bool Function()? isStillRetired}) {
    _clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && (isStillRetired?.call() ?? true)) {
        notifyListeners();
      }
    });
  }

  static String queryKey(String operation, Map<String, dynamic> parameters) {
    dynamic ordered(dynamic value) {
      if (value is Map) {
        return {
          for (final key in value.keys.toList()..sort())
            key: ordered(value[key]),
        };
      }
      if (value is List) return value.map(ordered).toList();
      return value;
    }

    return jsonEncode([
      operation,
      ordered(
        {...parameters}
          ..remove('destination')
          ..remove('cursor'),
      ),
    ]);
  }

  SourceBrowseSnapshot? page(String key, String query) {
    _changed();
    final page = _pages[key];
    if (page != null) {
      _pages.remove(key);
      _pages[key] = page;
    }
    return page?.query == query ? page : null;
  }

  Future<SourceBrowseSnapshot>? pending(String key, String query) =>
      _pages[key]?.query == query ? _requests[key]?.future : null;

  void _trimAuxiliaryPages() {
    final keys = _pages.keys.where((key) => !_pages[key]!.primary).toList();
    for (final key in keys.take((keys.length - 16).clamp(0, keys.length))) {
      _requests.remove(key)?.cancellation.cancel();
      _pages.remove(key);
    }
  }

  void saveNavigation(
    String key,
    String query,
    Map<String, dynamic> navigation,
  ) {
    final page = this.page(key, query);
    if (page != null) page.navigation = {...navigation};
  }

  void _clear() {
    ++_version;
    for (final request in _requests.values) {
      request.cancellation.cancel();
    }
    _requests.clear();
    _pages.clear();
  }

  void _changed() {
    if (_disposed) return;
    final context = registry.browseSessionContext(instanceId);
    if (context != _context) {
      _context = context;
      _clear();
      notifyListeners();
      final version = _version;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed &&
            version == _version &&
            registry.cachedDescription(instanceId) != null &&
            !registry.accountNeedsLogin(instanceId)) {
          notifyListeners();
        }
      });
    }
    final mutation = registry.gallery.mutation(instanceId);
    final version = mutation['version'] as int? ?? 0;
    if (version == _mutation) return;
    _mutation = version;
    for (final entry in _pages.entries) {
      final page = entry.value;
      final dependencies = mutation['dependencies'] as List? ?? const [];
      if (dependencies.contains(page.operation) ||
          dependencies.contains(page.entry) ||
          page.refreshOn.contains(mutation['operation'])) {
        page.stale = true;
        _requests.remove(entry.key)?.cancellation.cancel();
      }
    }
  }

  void routeChanged() {
    if (!_disposed) {
      _changed();
      notifyListeners();
    }
  }

  Future<SourceBrowseSnapshot> load(
    String key,
    String operation,
    Map<String, dynamic> parameters, {
    required Set<String> refreshOn,
    bool more = false,
    bool primary = false,
  }) {
    _changed();
    if (_disposed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    final query = queryKey(operation, parameters);
    var page = _pages[key];
    if (page?.query != query) {
      _requests.remove(key)?.cancellation.cancel();
      page = SourceBrowseSnapshot(
        query,
        operation,
        parameters['entry'] as String?,
        refreshOn,
        previewContext: _context,
      );
      _pages[key] = page;
    }
    final target = page!;
    target.primary = primary;
    _trimAuxiliaryPages();
    final requestKey = jsonEncode([query, more, parameters['cursor']]);
    final pending = _requests[key];
    if (pending?.key == requestKey) return pending!.future;
    pending?.cancellation.cancel();
    final cancellation = PluginCancellation();
    final version = _version;
    final mutation = _mutation;
    late final _BrowseRequest request;
    final future = () async {
      try {
        final result = await cancellation.wait(
          registry.call(
            instanceId,
            operation,
            parameters,
            cancellation: cancellation,
          ),
        );
        _changed();
        cancellation.check();
        if (_disposed ||
            version != _version ||
            !identical(_pages[key], target)) {
          throw const PluginExecutionException(
            '账号已变化，请重新加载',
            code: 'auth_changed',
          );
        }
        final data = more ? {...target.data, ...result} : {...result};
        data['cursor'] = result['cursor'];
        if (more) {
          for (final list in [
            'items',
            'creators',
            'collections',
            'comments',
            'tags',
            'records',
          ]) {
            final values = [
              ...jsonMaps(target.data[list]),
              ...jsonMaps(result[list]),
            ];
            if (list == 'items' ||
                list == 'creators' ||
                list == 'collections') {
              final known = <String>{};
              data[list] = values.where((v) {
                // Older packages may identify a collection only by route parameters.
                final id = v['id'];
                if (list == 'collections' && (id == null || id == '')) {
                  return true;
                }
                return known.add('$id');
              }).toList();
            } else {
              data[list] = values;
            }
          }
        }
        target.data = data;
        target.lastPage = result;
        target.pages = more ? target.pages + 1 : 1;
        target.error = null;
        target.stale = mutation != _mutation;
        if (!more) {
          target.emptyPages = 0;
          target.navigation = {
            ...target.navigation,
            'offset': 0,
            'loadedPages': 1,
          };
        }
        return target;
      } catch (error) {
        if (!_disposed &&
            version == _version &&
            identical(_pages[key], target)) {
          if (error is PluginExecutionException &&
              [
                'auth',
                'auth_changed',
                'permission',
                'forbidden',
                'disabled',
              ].contains(error.code)) {
            _clear();
            notifyListeners();
          } else {
            target.error = error;
            target.failedMore = more;
          }
        }
        rethrow;
      } finally {
        if (identical(_requests[key], request)) _requests.remove(key);
      }
    }();
    request = _BrowseRequest(requestKey, cancellation, future);
    _requests[key] = request;
    return future;
  }

  @override
  void dispose() {
    _disposed = true;
    registry.store.removeListener(_changed);
    registry.gallery.removeListener(_changed);
    _clear();
    super.dispose();
  }
}
