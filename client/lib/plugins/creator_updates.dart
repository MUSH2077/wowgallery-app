import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../core/network/system_proxy.dart';
import '../core/preferences.dart';
import '../library/creator_update_store.dart';
import '../library/host_database.dart';
import '../library/mixed_feed_cache.dart';
import 'creator_library.dart';
import 'creator_update_channel.dart';
import 'host_bridge.dart';
import 'mixed_creator_controller.dart';
import 'plugin_runtime.dart';
import 'source_registry.dart';

class ReminderPolicy {
  const ReminderPolicy({
    this.hours = 3,
    this.paused = false,
    this.wifi = false,
    this.start = 23,
    this.end = 8,
  });
  final int hours, start, end;
  final bool paused, wifi;
  static const periods = [1, 3, 6, 12, 24];
  bool quiet(DateTime time) => start < end
      ? time.hour >= start && time.hour < end
      : start > end && (time.hour >= start || time.hour < end);
  factory ReminderPolicy.decode(String? value) {
    final map = jsonMap(jsonDecode(value ?? '{}'));
    return ReminderPolicy(
      hours: periods.contains(map['hours']) ? map['hours'] as int : 3,
      paused: map['paused'] == true,
      wifi: map['wifi'] == true,
      start: map['start'] as int? ?? 23,
      end: map['end'] as int? ?? 8,
    );
  }
  String encode() => jsonEncode({
    'hours': hours,
    'paused': paused,
    'wifi': wifi,
    'start': start,
    'end': end,
  });
}

typedef CreatorOption = ({
  UpdateTarget target,
  CreatorAccount account,
  CreatorWorkStream entry,
  String source,
});
typedef _ReadJob = ({List<CreatorOption> options, UpdateHead? head});

/// The screen, mixed timeline and worker all consume the same live heads.
/// Only the worker or an explicit refresh may request streams outside the feed.
class CreatorUpdates extends ChangeNotifier {
  CreatorUpdates(
    this.registry,
    this.library,
    this.store, {
    this.platformFlag = CreatorUpdateChannel.flag,
  });
  final Future<bool> Function(String method) platformFlag;
  final SourceRegistry registry;
  final CreatorLibraryStore library;
  final CreatorUpdateStore store;
  static final _attached = Expando<CreatorUpdates>();
  static CreatorUpdates? of(SourceRegistry registry) => _attached[registry];
  final _channel = CreatorUpdateChannel.bridge;
  var policy = const ReminderPolicy();
  Map<String, bool> _rules = {};
  Map<String, bool> get rules => _rules;
  final _enabled = <String>{};
  set rules(Map<String, bool> value) {
    _rules = value;
    _enabled.clear();
    for (final entry in value.entries) {
      if (!entry.value) continue;
      final rule = jsonDecode(entry.key) as List;
      _enabled.add((jsonDecode(rule.first as String) as List).first as String);
    }
  }

  List<CreatorMessage> messages = const [];
  final problems = <String, String>{};
  final gaps = <String, CreatorOption>{};
  bool allowed = false, busy = false, disposed = false;
  int finished = 0, total = 0, _generation = 0, _reloadVersion = 0;
  int? lastChecked;
  int _deliveryRevision = 0;
  int get unread => messages.where((m) => m.unread).length;
  bool get active => rules.containsValue(true) && !policy.paused;
  bool enabledFor(String creator) => _enabled.contains(creator);
  bool _worker = false;
  void cancelWorker() {
    if (_worker) cancel();
  }

  final _reads = <String, Future<void>>{};
  PluginCancellation? _cancel;
  StreamSubscription<int>? _activation;
  Timer? _debounce, _reconcileTimer;
  Set<String> _bindings = {};
  String _configuration = '';
  bool get _foreground =>
      !registry.backgroundReader &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void _emit() {
    if (!disposed) notifyListeners();
  }

  Future<void> start() async {
    await store.initialize(worker: registry.backgroundReader);
    policy = ReminderPolicy.decode(await store.state('policy'));
    rules = await store.rules();
    lastChecked = int.tryParse(await store.state('last') ?? '');
    allowed = await platformFlag('allowed');
    if (registry.backgroundReader || disposed) return;
    _attached[registry] = this;
    _configuration = _signature();
    _bindings = _owners;
    library.addListener(_libraryChanged);
    registry.store.addListener(_sourceChanged);
    registry.creatorAccessChanges.addListener(_accessChanged);
    registry.gallery.presentation.addListener(_refreshLater);
    _activation = registry.packages.activationChanges.listen((_) => _changed());
    await reconcile();
    if (_foreground && active) unawaited(checkDue());
  }

  String _signature() => jsonEncode([
    for (final id in registry.store.instances.map((s) => s.id))
      registry.browseSessionContext(id),
  ]);
  void _sourceChanged() {
    final next = _signature();
    if (next == _configuration) return;
    _configuration = next;
    _changed();
  }

  void _libraryChanged() {
    final next = _owners;
    if (next.length == _bindings.length && next.containsAll(_bindings)) return;
    _bindings = next;
    _changed();
  }

  void _accessChanged() {
    final event = registry.creatorAccessChanges.value!;
    _configuration = _signature();
    if (event.revoke) {
      unawaited(
        store.revoke(event.instance).catchError((Object _) {
          problems[event.instance] = 'storage';
        }),
      );
    }
    // A failed source invalidates its own guarded reads in SourceRegistry.
    // Keep checking the other instances when just one login expires.
    _changed(stopAll: registry.accountAccessFailure(event.instance) == null);
  }

  void _changed({bool stopAll = true}) {
    _deliveryRevision++;
    _reloadVersion++;
    if (stopAll) {
      _generation++;
      cancel();
    }
    messages = const [];
    _emit();
    gaps.clear();
    unawaited(CreatorUpdateChannel.clear());
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer(
      const Duration(milliseconds: 180),
      () => unawaited(reconcile()),
    );
  }

  void _refreshLater() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 180),
      () => unawaited(reload()),
    );
  }

  @override
  void dispose() {
    disposed = true;
    _generation++;
    cancel();
    _debounce?.cancel();
    _reconcileTimer?.cancel();
    if (_attached[registry] == this) {
      _attached[registry] = null;
      library.removeListener(_libraryChanged);
      registry.store.removeListener(_sourceChanged);
      registry.creatorAccessChanges.removeListener(_accessChanged);
      registry.gallery.presentation.removeListener(_refreshLater);
    }
    unawaited(_activation?.cancel());
    super.dispose();
  }

  Iterable<LibraryCreator> get _creators =>
      library.items.where((c) => !library.isInRecycleBin(c));
  bool _usable(CreatorAccount a) =>
      a.bound &&
      !const {'auth', 'conflict', 'identity_changed'}.contains(a.status);
  String _binding(CreatorAccount a) =>
      jsonEncode([a.id, a.identityKey, a.creatorId]);
  Set<String> get _owners => {
    for (final c in _creators)
      for (final a in c.accounts)
        if (_usable(a)) jsonEncode([c.id, _binding(a), a.instanceId]),
  };

  Future<void> reconcile() async {
    if (disposed) return;
    final generation = _generation;
    try {
      await store.pruneBindings(_owners);
      await store.expire(DateTime.now());
      final current = await store.rules();
      final scopes = <String, String?>{};
      for (final rule in current.keys.toList()) {
        final tuple = jsonDecode(rule) as List;
        final id = (jsonDecode(tuple.first as String) as List).last as String;
        if (!scopes.containsKey(id)) scopes[id] = await _scope(id);
        if (tuple[1] != scopes[id]) current.remove(rule);
      }
      final permission = await platformFlag('allowed');
      if (disposed || generation != _generation) return;
      rules = current;
      allowed = permission;
      final enable = allowed && active;
      if (!enable || await store.state('permission') == 'off') {
        await store.disarm();
        await CreatorUpdateChannel.clear();
      }
      await store.saveState('permission', permission ? 'on' : 'off');
      if (disposed || generation != _generation) return;
      await CreatorUpdateChannel.schedule(enable ? policy.hours : 0);
      final incomplete = await store.gapKeys();
      if (incomplete.isNotEmpty) {
        final streams = await options(null, includeForeground: true);
        if (!_valid(generation)) return;
        for (final option in streams) {
          if (incomplete.contains(option.target.key)) {
            gaps[option.target.key] = option;
          }
        }
      }
      gaps.removeWhere((key, _) => !incomplete.contains(key));
      await reload();
    } catch (e) {
      problems[''] = 'storage';
      _emit();
    }
  }

  Future<String?> _scope(String id) async {
    final m = registry.store.metadata(id);
    if (m == null ||
        !m.enabled ||
        m.role != SourcePluginRole.content ||
        !registry.packages.isEnabled(m.pluginId) ||
        registry.accountAccessFailure(id) != null) {
      return null;
    }
    final guard = registry.guardCreatorRead(id);
    final secrets = registry.store.secrets;
    final uid = await secrets.read(id, 'userId');
    if (!guard()) return null;
    // Stable verified IDs allow guarded token renewal without a second baseline.
    // Without an identity proof, prefer a fresh scope to leaking an old account.
    final result = await secrets.browsingCacheScope(
      id,
      uid?.isNotEmpty == true
          ? const ['userId']
          : SourceHostBridge.credentialFields,
      [
        'creator-inbox-v1',
        id,
        m.pluginId,
        m.configurationJson,
        registry.favoriteCoverEpoch(id),
      ],
    );
    return guard() ? result : null;
  }

  Future<bool> current(CreatorMessage message) async {
    final generation = _generation;
    final c = library.find(message.creator);
    return !disposed &&
        c != null &&
        !library.isInRecycleBin(c) &&
        !registry.hidden(message.work) &&
        await _scope(message.work.instanceId) == message.scope &&
        _valid(generation);
  }

  Future<List<CreatorMessage>> _visible(List<CreatorMessage> entries) async {
    final scopes = <String, String?>{};
    final result = <CreatorMessage>[];
    for (final message in entries) {
      final instance = message.work.instanceId;
      if (!scopes.containsKey(instance)) {
        scopes[instance] = await _scope(instance);
      }
      final c = library.find(message.creator);
      if (scopes[instance] == message.scope &&
          c != null &&
          !library.isInRecycleBin(c) &&
          !registry.hidden(message.work)) {
        result.add(message);
      }
    }
    return result;
  }

  Future<void> reload() async {
    final version = ++_reloadVersion, generation = _generation;
    List<CreatorMessage> entries;
    try {
      entries = await _visible(await store.messages());
    } catch (_) {
      if (!_valid(generation) || version != _reloadVersion) return;
      problems[''] = 'storage';
      entries = const [];
    }
    if (disposed || generation != _generation || version != _reloadVersion) {
      return;
    }
    messages = entries;
    _emit();
  }

  Future<void> read(Iterable<CreatorMessage> entries) async {
    final ids = entries.map((v) => v.sequence).toList();
    if (ids.isEmpty) return;
    _deliveryRevision++;
    await store.read(through: ids.reduce((a, b) => a > b ? a : b), ids: ids);
    await CreatorUpdateChannel.clear();
    await reload();
  }

  Future<void> savePolicy(ReminderPolicy next) async {
    await store.saveState('policy', next.encode());
    policy = next;
    _generation++;
    cancel();
    await reconcile();
    if (active) unawaited(checkDue());
  }

  UpdateTarget _target(
    String author,
    CreatorAccount account,
    CreatorWorkStream stream,
    String scope,
  ) => UpdateTarget(
    instance: account.instanceId,
    scope: scope,
    creator: author,
    binding: _binding(account),
    stream: mixedFeedStreamKey(account.instanceId, account.creatorId, stream),
    kind: stream.timestampKind,
  );

  /// No network requests are made to enumerate choices. Older plugins and
  /// metered modes can still contribute through foreground browsing.
  Future<List<CreatorOption>> options(
    Set<String>? authors, {
    bool includeForeground = false,
  }) async {
    final specs = <String, SourceDescription?>{};
    final scopes = <String, String?>{};
    final result = <CreatorOption>[];
    for (final c in _creators) {
      if (authors != null && !authors.contains(c.id)) continue;
      for (final a in c.accounts) {
        if (!_usable(a)) continue;
        final id = a.instanceId;
        try {
          if (!scopes.containsKey(id)) scopes[id] = await _scope(id);
          final scope = scopes[id];
          if (scope == null) continue;
          if (!specs.containsKey(id)) {
            specs[id] = await registry.localSpecification(id);
          }
          final spec = specs[id]!;
          for (final stream in spec.creatorStreams) {
            // Scheduled checks remain limited to reviewed read operations.
            if (!const {
              'creatorWorks',
              'creatorVideos',
            }.contains(stream.operation)) {
              continue;
            }
            if (!stream.backgroundCheck && !includeForeground) continue;
            result.add((
              target: _target(c.id, a, stream, scope),
              account: a,
              entry: stream,
              source: registry.store.metadata(id)!.name,
            ));
          }
        } catch (e) {
          problems[id] = _error(e);
        }
      }
    }
    return result;
  }

  Future<void> configure(
    List<CreatorOption> choices,
    Set<String> selected,
  ) async {
    final generation = _generation;
    final live = (await options(
      choices.map((v) => v.target.creator).toSet(),
    )).map((v) => v.target.rule).toSet();
    if (live.length != choices.length ||
        !live.containsAll(choices.map((v) => v.target.rule)) ||
        generation != _generation) {
      throw StateError('Bindings changed');
    }
    cancel();
    await store.setRules(
      choices.map((v) => v.target).toList(),
      selected,
      () => !disposed && generation == _generation,
    );
    _generation++;
    if (selected.isNotEmpty && !allowed) {
      await platformFlag('request');
    }
    await reconcile();
    if (selected.isEmpty) await CreatorUpdateChannel.clear();
    if (active && allowed) {
      unawaited(
        checkDue(
          force: choices
              .where((v) => selected.contains(v.target.rule))
              .map((v) => v.target.key)
              .toSet(),
        ),
      );
    }
  }

  void cancel() => _cancel?.cancel();
  String _error(Object e) =>
      e is PluginExecutionException ? e.code : 'unavailable';
  bool _valid(int generation) => !disposed && generation == _generation;

  /// Capture before the live request starts. A stale feed cannot commit into
  /// a newly bound author, and hydration and scroll pagination never call this.
  void Function(SourcePage) observe(CreatorFeedStream stream) {
    final a = stream.binding.account,
        id = a.instanceId,
        generation = _generation;
    final guard = registry.guardCreatorRead(id);
    final author = stream.binding.creatorId;
    final started = DateTime.now();
    final context = stream.binding.context;
    bool current() =>
        _valid(generation) &&
        guard() &&
        registry.browseSessionContext(id) == context &&
        library
                .find(author)
                ?.accounts
                .any((v) => v.id == a.id && _binding(v) == _binding(a)) ==
            true &&
        !library.isInRecycleBin(library.find(author)!);
    return (page) {
      unawaited(() async {
        try {
          if (!current() || page.warning != null) return;
          final scope = await _scope(id);
          if (scope == null || !current()) return;
          final target = _target(author, a, stream.entry, scope);
          final head = await store.head(target);
          if (head != null && head.checked >= started.millisecondsSinceEpoch) {
            return;
          }
          final added = await store.accept(
            [target],
            page,
            version: head?.version ?? 0,
            now: DateTime.now(),
            batch: started.millisecondsSinceEpoch ~/ 60000 * 60000,
            background: false,
            visible: (w) => !registry.hidden(w),
            current: current,
          );
          if (added > 0 && current()) _refreshLater();
          if (current() &&
              (await store.head(target))?.gap == true &&
              current()) {
            gaps[target.key] = (
              target: target,
              account: a,
              entry: stream.entry,
              source: registry.store.metadata(id)!.name,
            );
            _emit();
          }
        } catch (e) {
          if (current()) problems[id] = _error(e);
        }
      }());
    };
  }

  Future<void> _check(
    _ReadJob job,
    PluginCancellation token,
    int generation,
    int batch, {
    required bool background,
    required int pages,
    required bool reset,
  }) async {
    final option = job.options.first;
    final a = option.account, id = a.instanceId, target = option.target;
    final guard = registry.guardCreatorRead(id);
    bool current() => _valid(generation) && !token.isCancelled && guard();
    final works = <SourceWork>[];
    final cursors = <String>{};
    if (await _scope(id) != target.scope || !current()) return;
    Object? cursor;
    for (var n = 0; n < pages; n++) {
      token.check();
      if (!current()) return;
      if (_worker && !await platformFlag('allowed')) {
        token.cancel();
        return;
      }
      if (!current()) return;
      final raw = await registry.call(id, option.entry.operation, {
        ...option.entry.parameters,
        'id': a.creatorId,
        if (cursor != null) 'cursor': cursor,
      }, cancellation: token);
      if (!current()) return;
      if (raw['items'] is! List) throw StateError('Missing creator list');
      final page = SourcePage.fromJson(id, raw);
      if (page.warningMetadata.isNotEmpty ||
          page.works.length != (raw['items'] as List).length ||
          page.works.isEmpty && page.cursor != null) {
        throw StateError('Incomplete page');
      }
      works.addAll(page.works);
      cursor = page.cursor;
      if (reset ||
          cursor == null ||
          job.head == null ||
          creatorOverlap(works.map((v) => v.id).toList(), job.head!.ids) >= 0) {
        break;
      }
      if (!cursors.add(jsonEncode(cursor))) throw StateError('Repeated cursor');
    }
    if (!current() || await _scope(id) != target.scope) return;
    final page = SourcePage.fromJson(id, {
      'items': works.map((w) => w.data).toList(),
      'cursor': cursor,
    });
    await store.accept(
      job.options.map((v) => v.target).toList(),
      page,
      version: job.head?.version ?? 0,
      now: DateTime.now(),
      batch: batch,
      background: background,
      visible: (w) => !registry.hidden(w),
      current: current,
      reset: reset,
    );
    if (!current()) return;
    if ((await store.head(target))?.gap == true) {
      gaps[target.key] = option;
    } else {
      gaps.remove(target.key);
    }
  }

  Future<bool> checkDue({
    bool manual = false,
    int? run,
    bool background = false,
    Set<String>? force,
    CreatorOption? gap,
    bool reset = false,
  }) async {
    if (disposed || busy || !manual && (!active || registry.dataSaver())) {
      return false;
    }
    final generation = _generation;
    final token = _cancel = PluginCancellation();
    final timer = manual
        ? null
        : Timer(const Duration(seconds: 120), token.cancel);
    busy = true;
    _worker = background;
    total = finished = 0;
    problems.clear();
    _emit();
    try {
      if (!manual &&
          (policy.wifi && !await platformFlag('wifi') ||
              !await platformFlag('allowed'))) {
        return false;
      }
      final now = DateTime.now();
      final batch = now.millisecondsSinceEpoch;
      final list = await options(
        manual ? null : _enabled,
        includeForeground: manual,
      );
      final groups = <String, List<CreatorOption>>{};
      for (final choice in list) {
        final target = choice.target;
        if (gap != null && gap.target.key != target.key) continue;
        if (!manual && rules[target.rule] != true) continue;
        groups.putIfAbsent(target.key, () => []).add(choice);
      }
      final jobs = <_ReadJob>[];
      for (final entry in groups.entries) {
        if (token.isCancelled || !_valid(generation)) return false;
        final target = entry.value.first.target;
        final head = await store.head(target);
        if (head?.gap == true) gaps[entry.key] = entry.value.first;
        if (!manual) {
          final retry =
              int.tryParse(
                await store.state('retry:${target.instance}') ?? '',
              ) ??
              0;
          if (retry > batch) {
            problems[target.instance] =
                await store.state('error:${target.instance}') ?? 'unavailable';
            continue;
          }
          if (force?.contains(entry.key) != true &&
              head != null &&
              batch - head.checked <
                  Duration(hours: policy.hours).inMilliseconds) {
            continue;
          }
        }
        jobs.add((options: entry.value, head: head));
      }
      jobs.sort(
        (a, b) => (a.head?.checked ?? 0).compareTo(b.head?.checked ?? 0),
      );
      total = jobs.length;
      final sites = <String>{}, failed = <String>{};
      var started = 0;
      Future<void> execute() async {
        while (!token.isCancelled &&
            _valid(generation) &&
            (manual || started < 20)) {
          final index = jobs.indexWhere((v) {
            final id = v.options.first.target.instance;
            return !sites.contains(id) && !failed.contains(id);
          });
          if (index < 0) return;
          final job = jobs.removeAt(index),
              target = job.options.first.target,
              id = target.instance;
          sites.add(id);
          started++;
          try {
            final task = _reads.putIfAbsent(
              target.key,
              () => _check(
                job,
                token,
                generation,
                run ?? batch,
                background: background && !_foreground,
                pages: gap == null ? 3 : 10,
                reset: reset,
              ),
            );
            await task;
            if (!token.isCancelled && _valid(generation)) {
              await store.saveState('retry:$id', '0');
              await store.saveState('attempts:$id', '0');
            }
          } catch (e) {
            if (!token.isCancelled && _valid(generation)) {
              failed.add(id);
              final code = problems[id] = _error(e);
              await store.saveState('error:$id', code);
              final attempts =
                  int.tryParse(await store.state('attempts:$id') ?? '') ?? 0;
              final minutes = const [30, 120, 360, 1440][attempts.clamp(0, 3)];
              final blocked = const {
                'auth',
                'permission',
                'forbidden',
                'verification_required',
              }.contains(code);
              await store.saveState(
                'retry:$id',
                '${blocked ? 8640000000000000 : batch + Duration(minutes: minutes).inMilliseconds}',
              );
              await store.saveState('attempts:$id', '${attempts + 1}');
            }
          } finally {
            sites.remove(id);
            _reads.remove(target.key);
            finished++;
            _emit();
          }
        }
      }

      await Future.wait([execute(), execute()]);
      if (!_valid(generation) || token.isCancelled) return false;
      if (started > failed.length) {
        lastChecked = batch;
        await store.saveState('last', '$batch');
      }
      if (background && !_foreground) await _deliver(generation, run ?? batch);
      if (!registry.backgroundReader) await reload();
      return jobs.any((v) => !failed.contains(v.options.first.target.instance));
    } catch (e) {
      if (!token.isCancelled) problems[''] = _error(e);
      return false;
    } finally {
      timer?.cancel();
      busy = false;
      _worker = false;
      _cancel = null;
      _emit();
    }
  }

  Future<void> _deliver(int generation, int batch) async {
    if (!active || policy.quiet(DateTime.now()) || !_valid(generation)) return;
    final snapshot = _deliveryRevision;
    final pending = await _visible(await store.pending());
    if (pending.isEmpty ||
        !_valid(generation) ||
        _foreground ||
        !await platformFlag('allowed')) {
      return;
    }
    final through = pending
        .map((m) => m.sequence)
        .reduce((a, b) => a > b ? a : b);
    final authors = pending.map((m) => m.creator).toSet().length;
    final previous = int.tryParse(await store.state('alert') ?? '0') ?? 0;
    final sameRun = await store.state('alertRun') == '$batch';
    await store.saveState('alert', '$through');
    await store.saveState('alertRun', '$batch');
    if (!_valid(generation) || _foreground || snapshot != _deliveryRevision) {
      return;
    }
    final zh = registry.uiLocale?.call().startsWith('zh') == true;
    final sent = await _channel.invokeMethod<bool>('post', {
      'silent': sameRun || previous >= through,
      'title': zh ? '作者更新' : 'Creator updates',
      'text': zh
          ? '$authors 位作者有 ${pending.length} 个作品更新'
          : '$authors creators · ${pending.length} new works',
    });
    if (sent == true) await store.delivered(through);
  }
}

/// Secondary Flutter engine callback. Only existing data is eligible for checks.
Future<void> runCreatorUpdateWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = CreatorUpdateChannel.bridge;
  var cancelled = false;
  CreatorUpdates? active;
  channel.setMethodCallHandler((call) async {
    if (call.method == 'cancel') {
      cancelled = true;
      active?.cancel();
      return null;
    }
    if (call.method != 'check' || cancelled) return false;
    final support = await getApplicationSupportDirectory();
    final file = File('${support.path}/host-library/gallery.sqlite');
    if (!await file.exists() || cancelled) return false;
    final prefs = await SharedPreferences.getInstance();
    final settings = loadLocalAppPreferences(prefs);
    if (settings.dataSaver) return false;
    await SystemProxyManager.instance.initializeWorker(
      ProxyConfiguration(
        mode: settings.proxyMode,
        manual: SystemProxySettings(
          host: settings.manualProxyHost,
          port: settings.manualProxyPort,
          exclusionList: settings.proxyExclusions,
        ),
      ),
    );
    if (cancelled) return false;
    final registry = await openCreatorRegistry(
      prefs,
      const FlutterSecureStorage(),
      locale: () => settings.localePreference == 'system'
          ? WidgetsBinding.instance.platformDispatcher.locale.languageCode
          : settings.localePreference,
      saver: () => settings.dataSaver,
      background: true,
    );
    final db = HostDatabase.forCreatorUpdates(file);
    try {
      await db.loadCreatorSnapshot();
      final library = CreatorLibraryStore(
        Directory('${support.path}/creator-library'),
        database: db,
      );
      await library.load();
      final updates = active = CreatorUpdates(
        registry,
        library,
        CreatorUpdateStore(db),
      );
      await updates.start();
      if (cancelled || !updates.allowed || !updates.active) return false;
      return await updates.checkDue(
        background: true,
        run: call.arguments as int?,
      );
    } finally {
      active?.dispose();
      try {
        await registry.drainCreatorRenewals();
      } finally {
        await db.close();
        await registry.disposeCache();
      }
    }
  });
  await channel.invokeMethod<void>('ready');
}

final creatorUpdatesProvider = FutureProvider<CreatorUpdates?>((ref) async {
  final registry = await ref.watch(sourceRegistryProvider.future);
  if (!registry.useHostPersistence || !ref.mounted) return null;
  final library = await registry.creatorLibrary;
  if (!ref.mounted) return null;
  final updates = CreatorUpdates(
    registry,
    library,
    CreatorUpdateStore(library.database!),
  );
  ref.onDispose(updates.dispose);
  await updates.start();
  return updates;
});
