import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'plugin_runtime.dart';
import 'saved_search.dart';
import '../core/host_strings.dart';

typedef SearchRequest =
    Future<Map<String, dynamic>> Function(
      String instanceId,
      Map<String, dynamic> parameters,
      PluginCancellation cancellation,
    );

class SourceSearchProvider {
  const SourceSearchProvider(this.instance, this.description);
  final SourceInstance instance;
  final SourceDescription description;
}

enum SearchGroupStatus {
  idle,
  queued,
  loading,
  success,
  empty,
  failed,
  permission,
}

class SearchGroup {
  SearchGroup(this.provider, this.object);
  SourceSearchProvider provider;
  final String object;
  String get id => provider.instance.id;
  String? get entry =>
      provider.description.searchEntry(object, conditions['entry']);
  SearchGroupStatus status = SearchGroupStatus.queued;
  SourcePage? page;

  /// Authority of the loaded cards, including any cursor used for appending.
  String? previewContext;
  Object? error;
  Map<String, dynamic> conditions = {};
  Map<String, dynamic> loadedConditions = {};
  String? queryOverride;
  bool savedConfiguration = false, blocked = false;
  int revision = 0;
  Map<String, dynamic> parameters(String query) => {
    ...provider.description.capabilities.controls('search', entry).defaults,
    ...Map<String, dynamic>.of(conditions)..remove('entry'),
    ...?provider.description.search.target(object)?.parameters,
    'filters': provider.description.capabilities
        .controls('search', entry)
        .remoteValues({
          ...conditions,
          ...?provider.description.search.target(object)?.parameters,
        }),
    if (entry != null) 'entry': entry,
    'query': query,
    'searchObject': object,
  };
  bool get pending =>
      status == SearchGroupStatus.loading || status == SearchGroupStatus.queued;
}

class _SearchJob {
  _SearchJob(
    this.group,
    this.generation,
    this.revision,
    this.parameters,
    this.append,
    this.context,
  );
  final SearchGroup group;
  final int generation, revision;
  final Map<String, dynamic> parameters;
  final bool append;
  final String? context;
  final cancellation = PluginCancellation();
}

/// A bounded queue owns the entire registry call, including metadata and auth waits.
class GlobalSearchController extends ChangeNotifier {
  GlobalSearchController(this.request, {this.previewContextFor});
  final SearchRequest request;
  final String Function(String id)? previewContextFor;
  final _queue = Queue<_SearchJob>();
  final _active = <String, _SearchJob>{};
  final List<SearchGroup> _groups = [];
  List<SearchGroup> get groups => List.unmodifiable(_groups);
  String query = '', object = 'works';
  int _generation = 0;
  bool _disposed = false, submitted = false;
  int get completed => _groups.where((g) => !g.pending).length;

  /// Restore all conditions before any job can be enqueued.
  void prepareSaved(SavedSearch scheme, List<SourceSearchProvider> sources) {
    _generation++;
    _queue.clear();
    _invalidatedConditions.clear();
    for (final job in _active.values) {
      job.cancellation.cancel();
    }
    query = scheme.query;
    object = scheme.object;
    submitted = false;
    _groups.clear();
    for (final config in scheme.sources) {
      final provider = sources
          .where(
            (p) => p.instance.id == config.instanceId && p.instance.enabled,
          )
          .firstOrNull;
      if (provider == null) continue;
      final group = SearchGroup(provider, object)
        ..conditions = Map.from(config.conditions)
        ..queryOverride = config.queryOverride
        ..savedConfiguration = true
        ..status = SearchGroupStatus.idle;
      _groups.add(group);
      final controls = provider.description.capabilities.controls(
        'search',
        group.entry,
      );
      group.loadedConditions = {
        for (final item in group.conditions.entries)
          if (controls.isLoadedChange(item.key, item.value))
            item.key: item.value,
      };
      group.conditions.removeWhere(
        (key, value) => controls.isLoadedChange(key, value),
      );
      _validateSaved(group);
    }
    notifyListeners();
  }

  bool _validateSaved(SearchGroup group) {
    if (!group.savedConfiguration) return true;
    final empty = (group.queryOverride ?? query).trim().isEmpty;
    try {
      group.blocked =
          empty ||
          !SavedSearchSource.fromRuntime(
            instanceId: group.id,
            description: group.provider.description,
            object: group.object,
            conditions: {...group.conditions, ...group.loadedConditions},
          ).supports(group.provider.description, group.object);
    } on FormatException {
      group.blocked = true;
    }
    if (group.blocked) {
      group.error = PluginExecutionException(
        ht(empty ? 'hSavedSearchRequired' : 'hSavedSearchNeedsAdjustment'),
        code: 'input',
      );
      group.status = SearchGroupStatus.failed;
    }
    return !group.blocked;
  }

  void runPrepared() {
    _generation++;
    _queue.clear();
    for (final job in _active.values) {
      job.cancellation.cancel();
    }
    submitted = true;
    for (final group in _groups) {
      group.revision++;
      group.page = null;
      group.previewContext = null;
      group.error = null;
      if (_validateSaved(group)) _enqueue(group, false);
    }
    _pump();
    notifyListeners();
  }

  /// A single-source editor can change plugin conditions before its first request.
  void prepare(
    String text,
    String target,
    SourceSearchProvider source, {
    Map<String, dynamic> conditions = const {},
  }) {
    _generation++;
    _queue.clear();
    for (final job in _active.values) {
      job.cancellation.cancel();
    }
    query = text.trim();
    object = target;
    submitted = false;
    _groups
      ..clear()
      ..add(
        SearchGroup(source, target)
          ..conditions = Map.from(conditions)
          ..status = SearchGroupStatus.idle,
      );
    notifyListeners();
  }

  void submit(String text, String target, List<SourceSearchProvider> sources) {
    _generation++;
    _queue.clear();
    for (final job in _active.values) {
      job.cancellation.cancel();
    }
    _groups.clear();
    query = text.trim();
    object = target;
    submitted = query.isNotEmpty;
    if (submitted) {
      select(sources);
    } else {
      notifyListeners();
    }
  }

  void select(List<SourceSearchProvider> sources) {
    final eligible = sources
        .where(
          (s) => s.instance.enabled && s.description.search.supports(object),
        )
        .toList();
    final ids = eligible.map((s) => s.instance.id).toSet();
    for (final group in _groups.where((g) => !ids.contains(g.id))) {
      group.revision++;
      _active[group.id]?.cancellation.cancel();
    }
    _queue.removeWhere((job) => !ids.contains(job.group.id));
    final previous = {for (final group in _groups) group.id: group};
    _groups.clear();
    for (final source in eligible) {
      final existing = previous[source.instance.id];
      final group = existing ?? SearchGroup(source, object);
      _groups.add(group);
      if (existing == null && submitted) _enqueue(group, false);
    }
    _pump();
    notifyListeners();
  }

  final Set<String> _invalidatedConditions = {};
  void updateLoadedConditions(String id, Map<String, dynamic> conditions) {
    final group = _groups.firstWhere((g) => g.id == id);
    group.loadedConditions = Map.from(conditions);
    notifyListeners();
  }

  void updateConditions(String id, Map<String, dynamic> conditions) {
    final group = _groups.firstWhere((g) => g.id == id);
    final invalidated = _invalidatedConditions.remove(id);
    if (mapEquals(group.conditions, conditions) && !invalidated) return;
    group.conditions = Map.from(conditions);
    retry(id);
  }

  /// Invalidate an in-flight snapshot while a text condition is debounced.
  void cancelConditionsRequest(String id) {
    final group = _groups.firstWhere((g) => g.id == id);
    group.revision++;
    _invalidatedConditions.add(id);
    _active[id]?.cancellation.cancel();
    _queue.removeWhere((job) => job.group.id == id);
  }

  void replaceProvider(SourceSearchProvider provider) {
    final group = _groups
        .where((g) => g.id == provider.instance.id)
        .firstOrNull;
    if (group != null) group.provider = provider;
  }

  void changeQuery(String id, String value) {
    final group = _groups.firstWhere((g) => g.id == id);
    if (value.trim().isEmpty) return;
    submitted = true;
    group.queryOverride = value.trim();
    retry(id);
  }

  void invalidate(String id, Object error) {
    final group = _groups.where((g) => g.id == id).firstOrNull;
    if (group == null) return;
    group.revision++;
    group.page = null;
    group.previewContext = null;
    group.error = error;
    group.status = SearchGroupStatus.permission;
    _active[id]?.cancellation.cancel();
    _queue.removeWhere((job) => job.group.id == id);
    notifyListeners();
  }

  void retry(String id) {
    final group = _groups.firstWhere((g) => g.id == id);
    if (!_validateSaved(group)) {
      notifyListeners();
      return;
    }
    if (!submitted) {
      group.status = SearchGroupStatus.idle;
      notifyListeners();
      return;
    }
    if (!group.provider.description.search.supports(object)) {
      invalidate(
        id,
        const PluginExecutionException('当前账号不支持此搜索对象', code: 'permission'),
      );
      return;
    }
    group.revision++;
    group.page = null;
    group.previewContext = null;
    group.error = null;
    _active[id]?.cancellation.cancel();
    _queue.removeWhere((job) => job.group.id == id);
    _enqueue(group, false);
    _pump();
    notifyListeners();
  }

  void more(String id) {
    final group = _groups.firstWhere((g) => g.id == id);
    if (group.pending || group.page?.cursor == null) return;
    _enqueue(group, true);
    _pump();
    notifyListeners();
  }

  void _enqueue(SearchGroup group, bool append) {
    if (!_validateSaved(group)) return;
    final parameters = group.parameters(group.queryOverride ?? query);
    final controls = group.provider.description.capabilities.controls(
      'search',
      group.entry,
    );
    final loadedSort = controls.isLoadedChange('sort', parameters['sort']);
    parameters.removeWhere(
      (key, value) =>
          controls.isLoadedChange(key, value) ||
          loadedSort && key == 'direction',
    );
    group.status = SearchGroupStatus.queued;
    _queue.add(
      _SearchJob(
        group,
        _generation,
        group.revision,
        {...parameters, if (append) 'cursor': group.page!.cursor},
        append,
        append ? group.previewContext : previewContextFor?.call(group.id),
      ),
    );
  }

  bool _current(_SearchJob job) =>
      !_disposed &&
      job.generation == _generation &&
      job.revision == job.group.revision &&
      _groups.contains(job.group);
  void _pump() {
    while (!_disposed && _active.length < 3) {
      final next = _queue
          .where((job) => !_active.containsKey(job.group.id))
          .firstOrNull;
      if (next == null) return;
      _queue.remove(next);
      if (!_current(next)) continue;
      _active[next.group.id] = next;
      next.group.status = SearchGroupStatus.loading;
      unawaited(_execute(next));
    }
  }

  Future<void> _execute(_SearchJob job) async {
    bool changed() => job.context != previewContextFor?.call(job.group.id);
    const stale = PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    try {
      if (changed()) throw stale;
      final result = await request(
        job.group.id,
        job.parameters,
        job.cancellation,
      );
      if (!_current(job)) return;
      job.cancellation.check();
      if (changed()) throw stale;
      final page = SourcePage.fromJson(job.group.id, result);
      job.group.page = job.append ? _merge(job.group.page!, page) : page;
      job.group.previewContext = job.context;
      job.group.error = null;
      job.group.status = job.group.page!.isEmpty
          ? SearchGroupStatus.empty
          : SearchGroupStatus.success;
    } catch (error) {
      if (!_current(job)) return;
      if (changed() ||
          error is PluginExecutionException && error.code == 'auth_changed') {
        invalidate(job.group.id, stale);
        return;
      }
      job.group.error = error;
      job.group.status =
          error is PluginExecutionException &&
              ['auth', 'permission', 'disabled'].contains(error.code)
          ? SearchGroupStatus.permission
          : SearchGroupStatus.failed;
    } finally {
      _active.remove(job.group.id);
      _pump();
      if (!_disposed) notifyListeners();
    }
  }

  SourcePage _merge(SourcePage old, SourcePage next) {
    List<Map<String, dynamic>> unique(List<Map<String, dynamic>> values) {
      final seen = <String>{};
      return values
          .where((v) => seen.add('${v['id'] ?? v['name'] ?? v}'))
          .toList();
    }

    return SourcePage.fromJson(
      old.works.firstOrNull?.instanceId ??
          next.works.firstOrNull?.instanceId ??
          '',
      {
        'items': unique([
          ...old.works.map((w) => w.data),
          ...next.works.map((w) => w.data),
        ]),
        'creators': unique([...old.creators, ...next.creators]),
        'collections': unique([...old.collections, ...next.collections]),
        'records': unique([...old.records, ...next.records]),
        'cursor': next.cursor,
        ...next.warningMetadata,
      },
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _queue.clear();
    for (final job in _active.values) {
      job.cancellation.cancel();
    }
    super.dispose();
  }
}
