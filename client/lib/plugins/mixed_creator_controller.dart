import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' hide mergeSort;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../library/mixed_feed_cache.dart';
import '../library/creator_update_store.dart' show creatorOverlap;
import 'creator_library.dart';
import 'gallery_continuation.dart';
import 'work_cover.dart';
import 'plugin_runtime.dart';

typedef CreatorFeedRequest =
    Future<Map<String, dynamic>> Function(
      String instance,
      String operation,
      Map<String, dynamic> parameters,
      PluginCancellation cancellation,
    );

String mixedWorkKey(WorkRef ref) => jsonEncode(ref.toJson());

DateTime? mixedPublishedTime(SourceWork work) =>
    work.data['timestampKind'] == 'unknown'
    ? null
    : DateTime.tryParse('${work.data['postedAt']}');

/// Each batch belongs to one instance and browse session. Ignore cancelled
/// streams and return only snapshots still authorized after the final await.
typedef ReadCreatorFeedCache =
    Future<Map<CreatorFeedStream, MixedFeedSnapshot>> Function(
      List<CreatorFeedStream> batch,
      bool Function(CreatorFeedStream) current,
    );
typedef WriteCreatorFeedCache =
    Future<void> Function(
      CreatorFeedStream stream,
      List<SourceWork> works,
      bool head,
      bool Function() current,
    );

enum MixedAccountState {
  excluded,
  unbound,
  unsupported,
  unavailable,
  optedOut,
  waiting,
  loading,
  failed,
  empty,
  displayed,
  pending,
}

class MixedAccountCoverage {
  const MixedAccountCoverage(
    this.creatorId,
    this.account,
    this.state, {
    this.entries = 0,
    this.loaded = 0,
    this.checked = false,
  });
  final String creatorId;
  final CreatorAccount account;
  final MixedAccountState state;
  final int entries, loaded;
  final bool checked;
}

class MixedFeedCoverage {
  MixedFeedCoverage(Iterable<MixedAccountCoverage> accounts)
    : accounts = List.unmodifiable(accounts);
  final List<MixedAccountCoverage> accounts;
  int get participatingAccounts => accounts.where((a) => a.entries > 0).length;
  // Keep authors in the denominator while their source is being prepared.
  late final Map<String, bool> _checkedByAuthor = _groupByAuthor();
  Map<String, bool> _groupByAuthor() {
    final checks = <String, bool>{};
    for (final a in accounts) {
      if (a.entries == 0 &&
          a.state != MixedAccountState.waiting &&
          a.state != MixedAccountState.failed) {
        continue;
      }
      checks[a.creatorId] = (checks[a.creatorId] ?? true) && a.checked;
    }
    return checks;
  }

  int get participatingAuthors => _checkedByAuthor.length;
  int get checkedAuthors => _checkedByAuthor.values.where((v) => v).length;
  int get loadedEntries => accounts.fold(0, (total, a) => total + a.loaded);
  int get entries => accounts.fold(0, (total, a) => total + a.entries);
  int count(MixedAccountState state) =>
      accounts.where((a) => a.state == state).length;
}

class CreatorFeedBinding {
  CreatorFeedBinding(
    this.creatorId,
    this.account,
    this.streams, {
    this.epoch = 0,
    this.context = '',
    this.cacheOnly = false,
    this.notice,
    this.reason,
  });
  final String creatorId;
  final CreatorAccount account;
  final List<CreatorWorkStream> streams;
  final int epoch;
  final String context;
  final bool cacheOnly;
  final Object? notice;
  final MixedAccountState? reason;
  late final String key = jsonEncode([creatorId, account.id]);
  bool _sameAccount(CreatorFeedBinding other) =>
      key == other.key &&
      epoch == other.epoch &&
      context == other.context &&
      (identical(account, other.account) ||
          const DeepCollectionEquality().equals(
            account.toJson(),
            other.account.toJson(),
          ));

  static bool _sameStream(CreatorWorkStream a, CreatorWorkStream b) =>
      identical(a, b) ||
      a.id == b.id &&
          a.operation == b.operation &&
          a.label == b.label &&
          a.timestampKind == b.timestampKind &&
          const DeepCollectionEquality().equals(a.parameters, b.parameters);

  bool _matches(CreatorFeedBinding other) {
    if (identical(this, other)) return true;
    if (!_sameAccount(other) ||
        cacheOnly != other.cacheOnly ||
        reason != other.reason ||
        notice?.toString() != other.notice?.toString() ||
        streams.length != other.streams.length) {
      return false;
    }
    for (var i = 0; i < streams.length; i++) {
      if (!_sameStream(streams[i], other.streams[i])) return false;
    }
    return true;
  }
}

class CreatorFeedStream {
  CreatorFeedStream(this.binding, this.entry);
  CreatorFeedBinding binding;
  final CreatorWorkStream entry;
  Object? cursor, error;
  String? warning;
  bool started = false, done = false, busy = false, refreshPending = false;
  bool refreshBuffered = false;
  bool cacheChecked = false, restoring = false, hydrated = false;
  DateTime? headAt, headAttemptedAt, latestPostedAt;
  List<String> headKeys = const [], pendingHeadOverlap = const [];
  int emptyPages = 0;
  bool get paused => !done && emptyPages >= 3;
  bool get needsFirstPage => !started || refreshPending;
  bool repairRequested = false;
  bool get needsCoverage =>
      refreshPending || (!started && (!hydrated || repairRequested));
  bool get eligible =>
      !binding.cacheOnly &&
      (!done || refreshPending) &&
      !busy &&
      !restoring &&
      !refreshBuffered &&
      error == null &&
      !paused;
}

class _CreatorFeedJob {
  _CreatorFeedJob(this.stream, this.generation, {this.publish = false})
    : refresh = stream.refreshPending;
  final CreatorFeedStream stream;
  final int generation;
  final bool publish;
  final bool refresh;
  bool explicit = false;
  final cancellation = PluginCancellation();
  final queued = Stopwatch()..start();
}

class _CreatorPreparation {
  _CreatorPreparation(this.instance, this.action, this.cancellation);
  final String instance;
  final Future<SourceDescription> Function() action;
  final PluginCancellation cancellation;
  final done = Completer<SourceDescription>();
}

/// Bounded foreground rounds visit every entry's first page before history.
/// Later rounds rotate one cursor per account.
class MixedCreatorController extends ChangeNotifier {
  MixedCreatorController(
    this.request, {
    required this.isVisible,
    this.visibilityRevision,
    this.automaticPublication = false,
    this.deferAutomaticPublication,
    this.readCache,
    this.writeCache,
    this.observeHead,
  });
  final bool automaticPublication;

  /// Estimated visible cards. For newest, stage first responses until a
  /// screenful is available or first-page coverage settles.
  int firstScreenSize = 1;
  bool get stableTimeline => automaticPublication && sort == 'newest';
  bool _refreshSucceeded = false;
  bool get mergingRefresh => stableTimeline && _refreshToTop;
  final bool Function()? deferAutomaticPublication;
  final ReadCreatorFeedCache? readCache;
  final WriteCreatorFeedCache? writeCache;
  final void Function(SourcePage) Function(CreatorFeedStream)? observeHead;
  final CreatorFeedRequest request;
  final bool Function(SourceWork) isVisible;

  /// Supply a stable value that changes whenever external filters change.
  /// Without it every read evaluates the live predicate, as before.
  final Object Function()? visibilityRevision;
  Object? _lastVisibility;
  final _visibleByKey = <String, bool>{};
  final _publishedTimes = <String, DateTime?>{};
  // Manual and balanced sorts historically use postedAt even if the stream
  // does not declare a reliable timestamp for the latest timeline.
  final _undeclaredTimes = <String, DateTime>{};
  DateTime? _manualTime(String key) =>
      _publishedTimes[key] ?? _undeclaredTimes[key];
  List<SourceWork>? _displayed;
  (Set<String>, Set<String>)? _accountSets;
  int? _pendingUpdates;

  void _invalidateSummary({bool displayed = false}) {
    _accountSets = null;
    _pendingUpdates = null;
    if (displayed) _displayed = null;
  }

  void _checkFilters() {
    final revision = visibilityRevision?.call();
    if (revision == null || revision != _lastVisibility) {
      _lastVisibility = revision;
      _visibleByKey.clear();
      _invalidateSummary(displayed: true);
    }
  }

  bool _visibleKey(String key) =>
      _visibleByKey.putIfAbsent(key, () => isVisible(_works[key]!));
  final _queue = Queue<_CreatorFeedJob>();
  final _active = <_CreatorFeedJob>{};
  final _throttled = <String>{};
  final _streamsByAccount = <String, List<CreatorFeedStream>>{};
  Completer<void>? _freshHead;
  final _preparationQueue = Queue<_CreatorPreparation>();
  final _preparations = <String, _CreatorPreparation>{};
  final _streams = <CreatorFeedStream>[];
  final _works = <String, SourceWork>{};
  final _workContexts = <String, String>{};
  final _owners = <String, Set<CreatorFeedStream>>{};
  final _order = <String>[];
  final _published = <String>{};
  final _unpublished = <String>{};
  final _retimed = <String>{};
  bool _latestOrder = true;
  final _replacements = <CreatorFeedStream, SourcePage>{};
  List<CreatorFeedBinding> _bindings = [];
  Completer<void>? _round;
  int _generation = 0, _offset = 0;
  final _turns = <String, int>{};
  final _roundAccounts = <String>{};
  final _retries = <CreatorFeedStream, Future<void>>{};
  bool _reading = false;
  bool _refreshToTop = false;
  int refreshVersion = 0;
  int _removalVersion = 0;

  /// Retained panes must discard removed content even while offscreen.
  int get removalVersion => _removalVersion;
  bool _visible = true;
  bool _disposed = false;
  String? _lastBalancedAuthor;
  String sort = 'newest';
  List<CreatorFeedBinding> get bindings => List.unmodifiable(_bindings);
  List<CreatorFeedStream> get streams => List.unmodifiable(_streams);
  bool get busy => _round != null;
  bool get hasMore => _streams.any((s) => s.eligible);
  bool get hasUnvisited => _streams.any((s) => s.eligible && s.needsCoverage);
  Future<void>? _coverage;

  /// Returns a wait only when newly selected streams need a disk lookup.
  Future<void>? restoreCache() {
    final read = readCache;
    if (read == null) return null;
    final pending = _streams.where((s) => !s.cacheChecked).toList();
    if (pending.isEmpty) return null;
    final generation = _generation;
    // Claim all streams before yielding so overlapping source preparation
    // cannot start a second restore or advance a live cursor for these rows.
    for (final stream in pending) {
      stream.cacheChecked = stream.restoring = true;
    }
    bool current(CreatorFeedStream s) =>
        !_disposed &&
        generation == _generation &&
        !s.started &&
        (_streamsByAccount[s.binding.key]?.contains(s) ?? false);

    Future<void> restore(List<CreatorFeedStream> group) async {
      try {
        for (final chunk in group.slices(16)) {
          if (_disposed || generation != _generation) return;
          final batch = chunk.where(current).toList();
          if (batch.isEmpty) continue;
          final pages = await read(batch, current);
          for (final stream in batch) {
            final cached = pages[stream];
            if (cached == null || cached.works.isEmpty || !current(stream)) {
              continue;
            }
            final page = SourcePage.fromJson(
              stream.binding.account.instanceId,
              {'items': cached.works},
            );
            stream.hydrated = true;
            stream.headAt = cached.headAt;
            stream.headKeys = page.works.take(64).map((w) => w.id).toList();
            _storeWorks(stream, page);
            if (!stableTimeline) publishAutomatically();
          }
          // Let pending input and frames run between groups of disk hits.
          if (chunk.last != group.last) {
            await Future<void>.delayed(Duration.zero);
          }
        }
      } finally {
        for (final stream in group) {
          stream.restoring = false;
          if (generation != _generation) stream.cacheChecked = false;
        }
      }
    }

    final groups = groupBy(
      pending,
      (s) => (s.binding.account.instanceId, s.binding.context),
    );
    return Future.wait([
      for (final group in groups.values) restore(group),
    ]).then((_) {
      if (!_disposed &&
          generation == _generation &&
          stableTimeline &&
          !mergingRefresh &&
          _order.isEmpty &&
          hasPending) {
        applyPending();
      }
    });
  }

  void refreshDue(Duration interval, DateTime now) {
    for (final stream in _streams) {
      final last = stream.headAttemptedAt ?? stream.headAt;
      final error = stream.error;
      if (last == null ||
          now.difference(last) < interval ||
          stream.busy ||
          stream.restoring ||
          error is PluginExecutionException &&
              const {
                'auth',
                'auth_changed',
                'permission',
                'forbidden',
              }.contains(error.code)) {
        continue;
      }
      stream.refreshPending = true;
      stream.error = null;
      stream.emptyPages = 0;
    }
  }

  /// Complete only the selected entries' first pages, using existing rounds.
  /// Visibility, current intent and data-saver policy are checked every round.
  Future<void> coverFirstPages({required bool Function() shouldContinue}) {
    if (_coverage case final pending?) return pending;
    late final Future<void> pending;
    pending =
        (() async {
          while (!_disposed && _visible && shouldContinue() && hasUnvisited) {
            final generation = _generation;
            await loadRound(firstPagesOnly: true);
            if (_disposed || generation != _generation) break;
          }
        })().whenComplete(() {
          if (identical(_coverage, pending)) _coverage = null;
        });
    return _coverage = pending;
  }

  /// Retain the loading state only while the owner can still supply a live
  /// head. A completed read without this work, or a rejection, exposes retry.
  bool thumbnailRecoveryPending(WorkRef ref) {
    if (_disposed || !_visible || !contains(ref)) return false;
    return _owners[mixedWorkKey(ref)]?.any(
          (s) =>
              s.hydrated &&
              !s.started &&
              s.error == null &&
              s.binding.reason == null &&
              !s.paused,
        ) ??
        false;
  }

  /// A refreshed page may fill a restored card before the widget tree
  /// rebuilds. Never supply an asset outside the published, authorized feed.
  Map<String, dynamic>? publishedAsset(AssetRef ref) {
    if (_disposed ||
        !_visible ||
        !_published.contains(mixedWorkKey(ref.work)) ||
        !contains(ref.work)) {
      return null;
    }
    final work = _works[mixedWorkKey(ref.work)];
    final cover = work?.declaredMangaCover;
    if (cover != null && cover['id'] == ref.id) return cover;
    return work?.assets
        .where((asset) => asset['id']?.toString() == ref.id)
        .firstOrNull;
  }

  /// A restored page contains no signed URLs. Recover at most once per
  /// stream, through the normal source queue and its authorization checks.
  bool recoverThumbnail(WorkRef ref) {
    if (_disposed || !_visible || !contains(ref)) return false;
    final owners = _owners[mixedWorkKey(ref)];
    if (owners == null) return false;
    for (final s in owners) {
      if (!s.hydrated ||
          s.started ||
          s.repairRequested ||
          s.error != null ||
          s.busy ||
          s.binding.reason != null) {
        continue;
      }
      s.repairRequested = true;
      return true;
    }
    return false;
  }

  bool get mayHaveMore => _streams.any((s) => !s.done);

  (Set<String>, Set<String>) _classifyOwners() {
    final visible = <String>{}, pending = <String>{};
    for (final entry in _owners.entries) {
      if (_visibleKey(entry.key)) {
        final accounts = _published.contains(entry.key) ? visible : pending;
        for (final owner in entry.value) {
          accounts.add(owner.binding.key);
        }
      }
    }
    for (final replacement in _replacements.entries) {
      if (replacement.value.works.any(
        (work) => _valid(work) && isVisible(work),
      )) {
        pending.add(replacement.key.binding.key);
      }
    }
    return (visible, pending);
  }

  MixedFeedCoverage coverage(
    Iterable<LibraryCreator> creators, {
    required bool Function(String, CreatorAccount) included,
  }) {
    final byKey = {for (final b in _bindings) b.key: b};
    _checkFilters();
    final (visible, pending) = _accountSets ??= _classifyOwners();
    return MixedFeedCoverage([
      for (final c in creators)
        for (final a in c.accounts)
          () {
            final key = jsonEncode([c.id, a.id]);
            final b = byKey[key];
            final streams =
                _streamsByAccount[key] ?? const <CreatorFeedStream>[];
            final state = !included(c.id, a)
                ? MixedAccountState.excluded
                : !a.bound
                ? MixedAccountState.unbound
                : b?.reason != null
                ? b!.reason!
                : b?.notice != null
                ? MixedAccountState.failed
                : streams.any((s) => s.error != null)
                ? MixedAccountState.failed
                : visible.contains(key)
                ? MixedAccountState.displayed
                : pending.contains(key)
                ? MixedAccountState.pending
                : streams.any((s) => s.busy)
                ? MixedAccountState.loading
                : streams.isNotEmpty && streams.every((s) => s.started)
                ? MixedAccountState.empty
                : MixedAccountState.waiting;
            return MixedAccountCoverage(
              c.id,
              a,
              state,
              entries: streams.length,
              loaded: streams.where((s) => s.started).length,
              checked:
                  b?.reason == MixedAccountState.failed ||
                  streams.isNotEmpty &&
                      streams.every(
                        (s) => !s.busy && (s.started || s.error != null),
                      ),
            );
          }(),
    ]);
  }

  GalleryContinuation get continuation {
    if ((!stableTimeline && hasPending) || hasMore || busy) {
      return const GalleryContinuation(GalleryContinuationState.ready);
    }
    final failed = _streams.where((s) => s.error != null).firstOrNull;
    if (failed != null) {
      return GalleryContinuation(
        GalleryContinuationState.failed,
        error: failed.error,
      );
    }
    return GalleryContinuation(
      _streams.any((s) => s.paused)
          ? GalleryContinuationState.paused
          : GalleryContinuationState.ended,
    );
  }

  void beginReading() => _reading = true;

  void resumeScrolling() {
    beginReading();
    // A delayed head may not jump back to the top after reading resumes.
    if (mergingRefresh) {
      _refreshSucceeded = false;
      finishRefresh();
    }
  }

  /// A pull can settle on the first useful head. Other reads continue in
  /// the background and cannot reorder the published snapshot.
  Future<void> waitForRefreshHead() async {
    final signal = _freshHead;
    if (signal == null) return;
    await signal.future;
    if (identical(_freshHead, signal)) finishRefresh();
  }

  void _releaseHead() {
    final signal = _freshHead;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  void publishAutomatically() {
    if (deferAutomaticPublication?.call() == true) return;
    if (stableTimeline) {
      if (mergingRefresh) return;
      if (_order.isEmpty) {
        if (!busy && !hasUnvisited && hasPending) {
          applyPending();
        } else if (pendingCount >= firstScreenSize) {
          // A single fast account can return far more than a viewport. Keep
          // its unshown tail available for merging with slower authors.
          final first = _works.keys
              .where((k) => isVisible(_works[k]!))
              .toList();
          mergeSort(first, compare: _newestFirst);
          _order.addAll(first.take(firstScreenSize));
          _published.addAll(_order);
          _unpublished.removeAll(_order);
          _latestOrder = true;
          _invalidateSummary(displayed: true);
          notifyListeners();
        }
      } else if (!busy) {
        _appendHistory();
      }
      return;
    }
    applyPending(preserveOrder: sort == 'balanced' && _reading);
  }

  int _newestFirst(String a, String b) {
    final left = _publishedTimes[a];
    final right = _publishedTimes[b];
    if (left == null && right != null) return 1;
    if (left != null && right == null) return -1;
    if (left == null) return 0;
    final time = right!.compareTo(left);
    return time == 0 ? a.compareTo(b) : time;
  }

  // A slow author may fill holes anywhere in the timeline. Only a strict
  // suffix is safe to expose to the grid and its currently open viewer.
  void _appendHistory() {
    if (_order.isEmpty || mergingRefresh) return;
    final boundary = _order.last;
    final suffix = _unpublished
        .where((k) => _newestFirst(k, boundary) >= 0)
        .toList();
    mergeSort(suffix, compare: _newestFirst);
    if (suffix.isEmpty) return;
    _order.addAll(suffix);
    _published.addAll(suffix);
    _unpublished.removeAll(suffix);
    _invalidateSummary(displayed: true);
    notifyListeners();
  }

  /// Commit one user-initiated refresh. A completely failed refresh keeps
  /// both the previous snapshot and the user's current viewport.
  void finishRefresh() {
    if (!mergingRefresh || _disposed) return;
    _releaseHead();
    _freshHead = null;
    _refreshToTop = false;
    if (_refreshSucceeded) showLatest();
  }

  void showLatest() {
    _reading = false;
    refreshVersion++;
    applyPending();
  }

  void setVisible(bool value) {
    _visible = value;
    _pump();
  }

  void reset({bool latest = false}) {
    pause();
    _reading = false;
    _refreshToTop = latest;
    if (mergingRefresh) _freshHead = Completer<void>();
    _refreshSucceeded = false;
    _replacements.clear();
    _invalidateSummary();
    for (final stream in _streams) {
      stream.refreshPending = true;
      stream.refreshBuffered = false;
      stream.error = null;
      stream.emptyPages = 0;
    }
    _turns.clear();
    _offset = 0;
    notifyListeners();
  }

  int lastRoundAccounts = 0;
  int scheduledRequests = 0;
  int scheduledAccounts = 0;
  Future<SourceDescription> prepareInstance(
    String instance,
    Future<SourceDescription> Function() action,
    PluginCancellation cancellation,
  ) {
    final job = _CreatorPreparation(instance, action, cancellation);
    _preparationQueue.add(job);
    _pump();
    return job.done.future;
  }

  /// A staged tail is normal pagination and must not inflate the new-work badge.
  int get pendingUpdates {
    if (_order.isEmpty) return pendingCount;
    _checkFilters();
    return _pendingUpdates ??= _unpublished
        .where((k) => _newestFirst(k, _order.last) < 0 && _visibleKey(k))
        .length;
  }

  int get pendingCount {
    _checkFilters();
    return {
      ..._unpublished.where(_visibleKey),
      for (final page in _replacements.values)
        for (final work in page.works)
          if (_valid(work) && isVisible(work)) mixedWorkKey(work.ref),
    }.length;
  }

  bool get hasPending {
    if (_replacements.isNotEmpty) return true;
    _checkFilters();
    return _unpublished.any(_visibleKey);
  }

  void pause() {
    _releaseHead();
    _freshHead = null;
    _refreshToTop = false;
    _generation++;
    _coverage = null;
    _queue.clear();
    _roundAccounts.clear();
    for (final job in _active) {
      job.cancellation.cancel(
        reason: PluginCancellationReason.selectionChanged,
      );
    }
    for (final stream in _streams) {
      stream.busy = false;
    }
    _round?.complete();
    _round = null;
    if (!_disposed) notifyListeners();
  }

  /// The UI can hold this immutable snapshot while progress alone changes.
  /// A selection or filter change must be observed on the next read.
  List<SourceWork> get displayedWorks {
    _checkFilters();
    return _displayed ??= List.unmodifiable(
      _order.where(_visibleKey).map((key) => _works[key]!),
    );
  }

  List<SourceWork> get works => displayedWorks.toList();

  /// Original accepted stream context, with ambiguous duplicate owners denied.
  String? previewContextOf(WorkRef ref) {
    final contexts = _owners[mixedWorkKey(ref)]
        ?.map((s) => s.binding.context)
        .toSet();
    if (contexts == null || contexts.length != 1 || contexts.single.isEmpty) {
      return null;
    }
    return _workContexts[mixedWorkKey(ref)] == contexts.single
        ? contexts.single
        : null;
  }

  String? ownerOf(WorkRef ref) {
    return _owners[mixedWorkKey(ref)]?.firstOrNull?.binding.creatorId;
  }

  bool contains(WorkRef ref) =>
      _works.containsKey(mixedWorkKey(ref)) &&
      isVisible(_works[mixedWorkKey(ref)]!);

  void select(List<CreatorFeedBinding> values) {
    // A completed instance only changes its own bindings. Keep the ordered
    // comparison exact without serializing every other account's session.
    var same = values.length == _bindings.length;
    for (var i = 0; same && i < values.length; i++) {
      same = _bindings[i]._matches(values[i]);
    }
    if (same) return;
    final retained = <CreatorFeedStream>[];
    for (final binding in values) {
      final previous = _streamsByAccount[binding.key];
      if (previous != null && identical(previous.first.binding, binding)) {
        retained.addAll(previous);
        continue;
      }
      final reusable =
          previous != null && previous.first.binding._sameAccount(binding)
          ? previous
          : const <CreatorFeedStream>[];
      for (final entry in binding.streams) {
        final old = reusable.firstWhereOrNull(
          (s) => CreatorFeedBinding._sameStream(s.entry, entry),
        );
        if (old == null) {
          retained.add(CreatorFeedStream(binding, entry));
        } else {
          // Local cache declarations become live only after source validation.
          old.binding = binding;
          retained.add(old);
        }
      }
    }
    final surviving = retained.toSet();
    _pruneOwners((owner) => !surviving.contains(owner));
    _replacements.removeWhere((stream, _) => !surviving.contains(stream));
    _queue.removeWhere((job) {
      if (surviving.contains(job.stream)) return false;
      job.cancellation.cancel(
        reason: PluginCancellationReason.selectionChanged,
      );
      job.stream.busy = false;
      return true;
    });
    for (final job in _active) {
      if (!surviving.contains(job.stream)) {
        job.cancellation.cancel(
          reason: PluginCancellationReason.selectionChanged,
        );
      }
    }
    _streamsByAccount.clear();
    for (final s in retained) {
      (_streamsByAccount[s.binding.key] ??= []).add(s);
    }
    _bindings = List.from(values);
    _streams
      ..clear()
      ..addAll(retained);
    if (_bindings.isNotEmpty) _offset %= _bindings.length;
    scheduleMicrotask(_pump);
    notifyListeners();
  }

  Future<void> loadRound({
    bool keepPosition = true,
    bool firstPagesOnly = false,
    int maxAccounts = 20,
    bool allowHidden = false,
  }) {
    if (_disposed || _bindings.isEmpty) return Future.value();
    final existing = _round;
    if (allowHidden) {
      for (final job in _queue) {
        job.explicit = true;
      }
    }
    final first = _streams.any((s) => s.needsCoverage && s.eligible);
    const limit = 20;
    final visitedInstances = _bindings
        .where((b) => _roundAccounts.contains(b.key))
        .map((b) => b.account.instanceId)
        .toSet();
    final indices = List.generate(
      _bindings.length,
      (i) => (_offset + i) % _bindings.length,
    );
    // Reserve capacity for sources whose metadata is still being prepared.
    // Newly available instances use that capacity before existing instances.
    if (automaticPublication && (firstPagesOnly || first) && existing == null) {
      final priority = <String, DateTime>{};
      for (final stream in _streams.where((stream) => stream.needsCoverage)) {
        final stamp = stream.repairRequested && !stream.started
            ? DateTime.utc(9999, 12, 31)
            : stream.headAt == null && stream.headAttemptedAt == null
            ? DateTime.utc(9999)
            : stream.latestPostedAt ?? DateTime.utc(1900);
        final key = stream.binding.key;
        if (priority[key] == null || stamp.isAfter(priority[key]!)) {
          priority[key] = stamp;
        }
      }
      final unknown = DateTime.utc(1900);
      final order = {for (var i = 0; i < indices.length; i++) indices[i]: i};
      indices.sort((left, right) {
        final a = priority[_bindings[left].key] ?? unknown;
        final b = priority[_bindings[right].key] ?? unknown;
        final recent = b.compareTo(a);
        return recent == 0 ? order[left]!.compareTo(order[right]!) : recent;
      });
    }
    if (stableTimeline && existing == null && first) {
      // Do not let a large first source consume every account in the batch.
      final firstBySite = <String, int>{};
      for (final i in indices) {
        final binding = _bindings[i];
        if (_streamsByAccount[binding.key]?.any(
              (s) => s.eligible && s.needsCoverage,
            ) ==
            true) {
          firstBySite.putIfAbsent(binding.account.instanceId, () => i);
        }
      }
      final leaders = firstBySite.values.toSet();
      indices.removeWhere(leaders.contains);
      indices.insertAll(0, leaders);
    }
    if (existing != null) {
      final originalOrder = {
        for (var i = 0; i < indices.length; i++) indices[i]: i,
      };
      indices.sort((a, b) {
        final left = visitedInstances.contains(_bindings[a].account.instanceId)
            ? 1
            : 0;
        final right = visitedInstances.contains(_bindings[b].account.instanceId)
            ? 1
            : 0;
        return left == right
            ? originalOrder[a]!.compareTo(originalOrder[b]!)
            : left.compareTo(right);
      });
    }
    var count = 0;
    for (final index in indices) {
      if (_roundAccounts.length >= limit || count >= maxAccounts) break;
      final binding = _bindings[index];
      if (_roundAccounts.contains(binding.key)) continue;
      final entries =
          _streamsByAccount[binding.key] ?? const <CreatorFeedStream>[];
      final selected = <CreatorFeedStream>[];
      final firstPages = first || firstPagesOnly || existing != null;
      for (var n = 0; n < entries.length; n++) {
        final entryIndex = ((_turns[binding.key] ?? 0) + n) % entries.length;
        final entry = entries[entryIndex];
        if (entry.eligible && (!firstPages || entry.needsCoverage)) {
          selected.add(entry);
          if (!firstPages) {
            _turns[binding.key] = (entryIndex + 1) % entries.length;
            break;
          }
        }
      }
      if (selected.isEmpty) continue;
      _roundAccounts.add(binding.key);
      for (final next in selected) {
        next.busy = true;
        _queue.add(
          _CreatorFeedJob(
            next,
            _generation,
            publish: _order.isEmpty || !keepPosition || next.needsFirstPage,
          )..explicit = allowHidden,
        );
        scheduledRequests++;
      }
      count++;
      scheduledAccounts++;
      if (_roundAccounts.length == limit) {
        _offset = (index + 1) % _bindings.length;
        break;
      }
    }
    lastRoundAccounts = _roundAccounts.length;
    if (count == 0) {
      if (allowHidden) _pump();
      return existing?.future ?? Future.value();
    }
    final completer = _round ??= Completer<void>();
    _pump();
    notifyListeners();
    return completer.future;
  }

  // Prefer an idle instance. In Latest, another author can use one spare
  // slot, but dual entries for one creator must not race each other.
  _CreatorFeedJob? _nextJob() {
    _CreatorFeedJob? spare;
    for (final job in _queue) {
      if (!_visible && !job.explicit) continue;
      final account = job.stream.binding.account;
      final id = account.instanceId;
      if (_preparations.containsKey(id)) continue;
      final running = _active.where(
        (a) => a.stream.binding.account.instanceId == id,
      );
      if (running.isEmpty) return job;
      if (spare == null &&
          stableTimeline &&
          !_throttled.contains(id) &&
          running.length == 1 &&
          _current(running.first) &&
          running.first.stream.binding.account.creatorId != account.creatorId &&
          running.first.stream.binding.creatorId !=
              job.stream.binding.creatorId) {
        spare = job;
      }
    }
    return spare;
  }

  void _pump() {
    _preparationQueue.removeWhere((job) {
      if (!job.cancellation.isCancelled) return false;
      job.done.completeError(
        const PluginExecutionException('cancelled', code: 'cancelled'),
      );
      return true;
    });
    while (!_disposed && _active.length + _preparations.length < 3) {
      final next = _nextJob();
      if (next == null) {
        final prepare = _preparationQueue
            .where(
              (job) =>
                  !_active.any(
                    (v) => v.stream.binding.account.instanceId == job.instance,
                  ) &&
                  !_preparations.containsKey(job.instance),
            )
            .firstOrNull;
        if (prepare == null || !_visible) break;
        _preparationQueue.remove(prepare);
        _preparations[prepare.instance] = prepare;
        unawaited(_prepare(prepare));
        continue;
      }
      _queue.remove(next);
      _active.add(next);
      unawaited(_execute(next));
    }
    if (_queue.isEmpty && !_active.any(_current)) {
      final done = _round;
      _round = null;
      _roundAccounts.clear();
      if (done != null && stableTimeline && !_disposed) publishAutomatically();
      if (done != null && !done.isCompleted) done.complete();
    }
  }

  Future<void> _prepare(_CreatorPreparation job) async {
    final elapsed = Stopwatch()..start();
    try {
      job.cancellation.check();
      final result = await job.action();
      job.cancellation.check();
      job.done.complete(result);
    } catch (error, stack) {
      job.done.completeError(error, stack);
    } finally {
      _diagnostic(
        job.instance,
        'describe',
        'prepared',
        elapsed.elapsedMilliseconds,
      );
      _preparations.remove(job.instance);
      // Let the prepared instance enqueue its first page before filling the
      // released slot with another potentially slow preparation.
      scheduleMicrotask(_pump);
    }
  }

  bool _current(_CreatorFeedJob job) =>
      !_disposed &&
      job.generation == _generation &&
      _streams.contains(job.stream);
  Future<void> _execute(_CreatorFeedJob job) async {
    final s = job.stream, a = s.binding.account;
    final elapsed = Stopwatch()..start();
    String? failure;
    _diagnostic(
      a.instanceId,
      s.entry.operation,
      'started',
      job.queued.elapsedMilliseconds,
    );
    try {
      final head = job.refresh || !s.started;
      if (head) s.headAttemptedAt = DateTime.now();
      final observed = head ? observeHead?.call(s) : null;
      Future<SourcePage> read(Object? cursor) async {
        final raw = await request(a.instanceId, s.entry.operation, {
          ...s.entry.parameters,
          'id': a.creatorId,
          if (cursor != null) 'cursor': cursor,
        }, job.cancellation);
        job.cancellation.check();
        return SourcePage.fromJson(a.instanceId, raw);
      }

      final first = await read(head ? null : s.cursor);
      if (!_current(job)) return;
      final fresh = [...first.works];
      var cursor = first.cursor;
      var warning = first.warning;
      if (automaticPublication && job.refresh && s.headKeys.isNotEmpty) {
        // Rebuild the cursor from the new head. The old cursor may have moved.
        var scanned = 1;
        while (cursor != null &&
            scanned < 3 &&
            !_headOverlaps(fresh, s.headKeys)) {
          final next = await read(cursor);
          if (!_current(job)) return;
          if (const DeepCollectionEquality().equals(next.cursor, cursor)) break;
          fresh.addAll(next.works);
          cursor = next.cursor;
          warning ??= next.warning;
          scanned++;
        }
      }
      final page =
          fresh.length == first.works.length && identical(cursor, first.cursor)
          ? first
          : SourcePage.fromJson(a.instanceId, {
              'items': fresh.map((work) => work.data).toList(),
              'cursor': cursor,
              if (warning != null) 'warning': warning,
            });
      if (!head &&
          s.started &&
          s.cursor != null &&
          page.cursor != null &&
          const DeepCollectionEquality().equals(page.cursor, s.cursor)) {
        throw const PluginExecutionException(
          '分页游标没有推进，请更新插件或重试',
          code: 'plugin',
        );
      }
      observed?.call(page);
      s.refreshPending = false;
      s.started = true;
      s.cursor = page.cursor;
      s.done = page.cursor == null;
      s.warning = page.warning;
      s.error = null;
      if (cursor == null || _headOverlaps(fresh, s.pendingHeadOverlap)) {
        s.pendingHeadOverlap = const [];
      }
      if (job.refresh &&
          cursor != null &&
          s.headKeys.isNotEmpty &&
          !_headOverlaps(fresh, s.headKeys)) {
        s.pendingHeadOverlap = s.headKeys;
      }
      if (head) {
        s.headAt = DateTime.now();
        s.headKeys = page.works.map((w) => w.id).toList();
      }
      if (mergingRefresh) _refreshSucceeded = true;
      if (job.refresh && _refreshToTop && !stableTimeline) {
        _refreshToTop = false;
        _reading = false;
        refreshVersion++;
      }
      int added;
      if (job.refresh && _reading && !automaticPublication) {
        _replacements[s] = page;
        _invalidateSummary();
        s.refreshBuffered = true;
        added = page.works.where((w) => _valid(w) && isVisible(w)).length;
      } else {
        if (job.refresh && !automaticPublication) _removeResults({s});
        added = _storeWorks(
          s,
          page,
          updateExisting: automaticPublication && head,
        );
      }
      // Cached results do not include a server cursor. Valid duplicate pages
      // can still advance the cursor when revisiting the cached history.
      final replayingCache =
          s.hydrated &&
          page.works.any((work) => _valid(work) && isVisible(work));
      s.emptyPages = added == 0 && !replayingCache ? s.emptyPages + 1 : 0;
      if (mergingRefresh &&
          (added > 0 || page.works.any((w) => _valid(w) && isVisible(w)))) {
        _releaseHead();
      }
      if (automaticPublication) {
        publishAutomatically();
        final write = writeCache;
        if (write != null) {
          await write(
            s,
            page.works.where(_valid).toList(),
            head,
            () => _current(job) && !job.cancellation.isCancelled,
          );
        }
      } else if (job.publish && !_reading) {
        applyPending();
      }
    } catch (error) {
      failure = error is PluginExecutionException ? error.code : 'parse';
      if (_current(job)) {
        if (failure == 'rate_limit') _throttled.add(a.instanceId);
        if (error is PluginExecutionException &&
            [
              'auth',
              'auth_changed',
              'permission',
              'forbidden',
            ].contains(error.code)) {
          final denied = _streams
              .where((v) => v.binding.account.instanceId == a.instanceId)
              .toSet();
          _removeResults(denied);
          _queue.removeWhere((v) => denied.contains(v.stream));
          for (final active in _active.where(
            (v) => denied.contains(v.stream),
          )) {
            active.cancellation.cancel(
              reason: PluginCancellationReason.accountChanged,
            );
          }
          for (final stream in denied) {
            stream.error = error;
            stream.cursor = null;
            stream.started = false;
            stream.done = false;
            stream.busy = false;
            stream.refreshPending = false;
          }
        } else {
          s.error = error;
        }
      }
    } finally {
      _diagnostic(
        a.instanceId,
        s.entry.operation,
        'completed',
        elapsed.elapsedMilliseconds,
        failure,
      );
      if (_current(job)) s.busy = false;
      _active.remove(job);
      _pump();
      if (!_disposed) notifyListeners();
    }
  }

  bool _headOverlaps(List<SourceWork> pages, List<String> previous) {
    return previous.isNotEmpty &&
        creatorOverlap(pages.map((work) => work.id).toList(), previous) >= 0;
  }

  void _diagnostic(
    String source,
    String operation,
    String stage,
    int elapsedMs, [
    String? error,
  ]) {
    assert(() {
      debugPrint(
        '[MIXED_FEED] ${jsonEncode({'source': source, 'operation': operation, 'stage': stage, 'elapsedMs': elapsedMs, if (error != null) 'error': error})}',
      );
      return true;
    }());
  }

  void _removeResults(Set<CreatorFeedStream> streams) {
    for (final stream in streams) {
      stream.refreshBuffered = false;
    }
    _replacements.removeWhere((s, _) => streams.contains(s));
    _pruneOwners(streams.contains);
  }

  void _pruneOwners(bool Function(CreatorFeedStream) removed) {
    _invalidateSummary(displayed: true);
    _owners.removeWhere((key, owners) {
      owners.removeWhere(removed);
      if (owners.isNotEmpty) return false;
      _works.remove(key);
      _workContexts.remove(key);
      _visibleByKey.remove(key);
      _publishedTimes.remove(key);
      _undeclaredTimes.remove(key);
      _published.remove(key);
      _unpublished.remove(key);
      _retimed.remove(key);
      return true;
    });
    final oldLength = _order.length;
    _order.removeWhere((key) => !_published.contains(key));
    if (_order.length != oldLength) _removalVersion++;
  }

  bool _valid(SourceWork value) =>
      value.id != 'null' &&
      value.id.isNotEmpty &&
      value.mediaItems.any(
        (m) => m.previewSupported || m.kind == SourceMediaKind.video,
      );

  int _storeWorks(
    CreatorFeedStream stream,
    SourcePage page, {
    bool updateExisting = false,
  }) {
    var added = 0;
    for (final value in page.works.where(_valid)) {
      final key = mixedWorkKey(value.ref);
      if ((_owners[key] ??= <CreatorFeedStream>{}).add(stream)) {
        _accountSets = null;
      }
      final existing = _works.containsKey(key);
      if (existing && !updateExisting) continue;
      _visibleByKey.remove(key);
      _invalidateSummary(displayed: _published.contains(key));
      _workContexts[key] = stream.binding.context;
      _works[key] = SourceWork.fromJson(value.instanceId, {
        ...value.data,
        'timestampKind': stream.entry.timestampKind,
      });
      final stamp = mixedPublishedTime(_works[key]!);
      if (!existing) _unpublished.add(key);
      if (_published.contains(key) && stamp != _publishedTimes[key]) {
        _retimed.add(key);
      }
      _publishedTimes[key] = stamp;
      if (existing) _undeclaredTimes.remove(key);
      if (stream.entry.timestampKind == 'unknown') {
        final raw = DateTime.tryParse('${value.data['postedAt']}');
        if (raw != null) _undeclaredTimes[key] = raw;
      }
      if (stamp != null &&
          (stream.latestPostedAt == null ||
              stamp.isAfter(stream.latestPostedAt!))) {
        stream.latestPostedAt = stamp;
      }
      if (!existing && isVisible(value)) added++;
    }
    return added;
  }

  void retry(CreatorFeedStream stream) {
    if (!_streams.contains(stream) || _disposed) return;
    stream.error = null;
    stream.emptyPages = 0;
    notifyListeners();
  }

  Future<void> retryStream(
    CreatorFeedStream stream, {
    bool allowHidden = false,
  }) {
    if (allowHidden) {
      for (final job in _queue) {
        job.explicit = true;
      }
      _pump();
    }
    return _retries[stream] ??= _retryStream(stream, allowHidden: allowHidden)
        .whenComplete(() {
          _retries.remove(stream);
        });
  }

  Future<void> _retryStream(
    CreatorFeedStream stream, {
    required bool allowHidden,
  }) async {
    if (!_streams.contains(stream) || _disposed) return;
    if (stream.busy) {
      await _round?.future;
      return;
    }
    final generation = _generation;
    // A retry waits for its account's current round rather than replacing it.
    while (_round != null &&
        (_roundAccounts.length >= 20 ||
            _roundAccounts.contains(stream.binding.key))) {
      await _round!.future;
      if (_disposed ||
          generation != _generation ||
          !_streams.contains(stream)) {
        return;
      }
    }
    if (_disposed || generation != _generation || !_streams.contains(stream)) {
      return;
    }
    retry(stream);
    stream.busy = true;
    _roundAccounts.add(stream.binding.key);
    lastRoundAccounts = _roundAccounts.length;
    _queue.add(
      _CreatorFeedJob(
        stream,
        _generation,
        publish: _order.isEmpty || stream.refreshPending,
      )..explicit = allowHidden,
    );
    scheduledRequests++;
    scheduledAccounts++;
    final done = _round ??= Completer<void>();
    _pump();
    notifyListeners();
    await done.future;
  }

  // Look up each date once. Sorting thousands of JSON work keys otherwise
  // hashes both keys on every comparison in the publication frame.
  List<String> _sortedDated(Iterable<String> keys) {
    final dated =
        <(String, DateTime)>[
          for (final key in keys)
            if (_publishedTimes[key] case final stamp?) (key, stamp),
        ]..sort((a, b) {
          final time = b.$2.compareTo(a.$2);
          return time == 0 ? a.$1.compareTo(b.$1) : time;
        });
    return [for (final entry in dated) entry.$1];
  }

  List<String> _mergeNewest() {
    if (!_latestOrder || _order.isEmpty) {
      return _sortedDated(_works.keys)
        ..addAll(_works.keys.where((k) => _publishedTimes[k] == null));
    }
    // A refreshed head may correct an already displayed timestamp. Move that
    // key only on explicit publication, never while the viewer is reading.
    final delta = _sortedDated(_unpublished.followedBy(_retimed));
    final merged = <String>[];
    var next = 0;
    for (final key in _order) {
      if (_retimed.contains(key) || _publishedTimes[key] == null) continue;
      while (next < delta.length && _newestFirst(delta[next], key) < 0) {
        merged.add(delta[next++]);
      }
      merged.add(key);
    }
    merged.addAll(delta.skip(next));
    // Unknown dates compare equal. A previously filtered row may predate
    // the first screen, so use original insertion order for the entire tail.
    if (merged.length < _works.length) {
      merged.addAll(_works.keys.where((key) => _publishedTimes[key] == null));
    }
    return merged;
  }

  /// Explicit merges/sort changes may reorder; viewer continuation only appends.
  void applyPending({String? order, bool preserveOrder = false}) {
    if (order != null) sort = order;
    final replacements = Map.of(_replacements);
    _replacements.clear();
    _invalidateSummary();
    for (final entry in replacements.entries) {
      _removeResults({entry.key});
      _storeWorks(entry.key, entry.value);
    }
    preserveOrder = preserveOrder && sort == 'balanced';
    final keys = stableTimeline
        ? _mergeNewest()
        : (preserveOrder ? _unpublished : _works.keys).toList();
    if (sort == 'balanced') {
      final balanced = _balance(keys, continueRound: preserveOrder);
      keys
        ..clear()
        ..addAll(balanced);
    } else if (!stableTimeline && sort != 'arrival') {
      final stable = {for (var i = 0; i < keys.length; i++) keys[i]: i};
      keys.sort((a, b) {
        final left = _manualTime(a), right = _manualTime(b);
        if (left == null && right == null) {
          return stable[a]!.compareTo(stable[b]!);
        }
        if (left == null) return 1;
        if (right == null) return -1;
        final byTime = sort == 'oldest'
            ? left.compareTo(right)
            : right.compareTo(left);
        return byTime == 0 ? stable[a]!.compareTo(stable[b]!) : byTime;
      });
    }
    _latestOrder = stableTimeline;
    _retimed.clear();
    _unpublished.clear();
    if (!preserveOrder) _order.clear();
    _order.addAll(keys);
    _published
      ..clear()
      ..addAll(_order);
    _invalidateSummary(displayed: true);
    notifyListeners();
  }

  List<String> _balance(List<String> keys, {required bool continueRound}) {
    final authors = _bindings.map((b) => b.creatorId).toSet().toList();
    final rank = {for (var i = 0; i < authors.length; i++) authors[i]: i};
    final buckets = <String, List<String>>{};
    final hidden = <String>[];
    for (final key in keys) {
      if (!isVisible(_works[key]!)) {
        hidden.add(key);
        continue;
      }
      // A shared account/work contributes exactly one card. Prefer binding
      // order over response timing when several local authors own that card.
      final owners = _owners[key]!.map((s) => s.binding.creatorId);
      final owner = owners.reduce((a, b) => rank[a]! <= rank[b]! ? a : b);
      (buckets[owner] ??= []).add(key);
    }
    final stable = {for (var i = 0; i < keys.length; i++) keys[i]: i};
    final queues = <String, Queue<String>>{};
    for (final entry in buckets.entries) {
      entry.value.sort((a, b) {
        final left = _manualTime(a), right = _manualTime(b);
        if (left == null && right == null) {
          return stable[a]!.compareTo(stable[b]!);
        }
        if (left == null) return 1;
        if (right == null) return -1;
        final byTime = right.compareTo(left);
        return byTime == 0 ? stable[a]!.compareTo(stable[b]!) : byTime;
      });
      queues[entry.key] = Queue.of(entry.value);
    }
    final start = continueRound && rank.containsKey(_lastBalancedAuthor)
        ? (rank[_lastBalancedAuthor]! + 1) % authors.length
        : 0;
    final rotation = Queue<String>();
    for (var i = 0; i < authors.length; i++) {
      final author = authors[(start + i) % authors.length];
      if (queues.containsKey(author)) rotation.add(author);
    }
    if (!continueRound) _lastBalancedAuthor = null;
    final result = <String>[];
    while (rotation.isNotEmpty) {
      final author = rotation.removeFirst();
      final queue = queues[author]!;
      result.add(queue.removeFirst());
      _lastBalancedAuthor = author;
      if (queue.isNotEmpty) rotation.addLast(author);
    }
    // Retain loaded metadata for unblocking without another network request.
    return [...result, ...hidden];
  }

  Future<List<WorkRef>> loadSequence() async {
    if (!stableTimeline && hasPending) {
      applyPending(preserveOrder: sort == 'balanced');
      return works.map((w) => w.ref).toList();
    }
    if (continuation.state != GalleryContinuationState.ready) {
      return works.map((w) => w.ref).toList();
    }
    await loadRound(keepPosition: false, allowHidden: true);
    if (stableTimeline) {
      _appendHistory();
    } else {
      applyPending(preserveOrder: sort == 'balanced');
    }
    return works.map((w) => w.ref).toList();
  }

  Future<void> resumeSequence() async {
    final stream = _streams
        .where((s) => s.error != null || s.paused)
        .firstOrNull;
    if (stream != null) await retryStream(stream, allowHidden: true);
    if (stableTimeline) {
      _appendHistory();
    } else {
      applyPending(preserveOrder: sort == 'balanced');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _releaseHead();
    for (final j in _active) {
      j.cancellation.cancel(reason: PluginCancellationReason.disposed);
    }
    _queue.clear();
    for (final job in [..._preparationQueue, ..._preparations.values]) {
      job.cancellation.cancel(reason: PluginCancellationReason.disposed);
    }
    for (final job in _preparationQueue) {
      job.done.completeError(
        const PluginExecutionException('cancelled', code: 'cancelled'),
      );
    }
    _preparationQueue.clear();
    _round?.complete();
    _round = null;
    super.dispose();
  }
}
