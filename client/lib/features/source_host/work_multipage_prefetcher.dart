import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_cache.dart';
import '../../core/network/system_proxy.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart' show sourceThumbnailHint;

/// The same admission boundary guards pending work and pixels in the deck.
typedef WorkPreviewBinding = ({
  String session,
  String proxy,
  bool masked,
  bool available,
});

WorkPreviewBinding workPreviewBinding(SourceRegistry registry, String id) {
  final instance = registry.store.metadata(id);
  return (
    session: registry.browseSessionContext(id),
    proxy: SystemProxyManager.instance.contextKey,
    masked: registry.gallery.display(id)['restrictedMask'] == true,
    available:
        instance != null &&
        instance.enabled &&
        registry.packages.isEnabled(instance.pluginId) &&
        !registry.accountNeedsLogin(id),
  );
}

bool isRestrictedPreviewWork(SourceRegistry registry, SourceWork work) {
  final rating = work.rating?.toLowerCase();
  return rating != null &&
      !const {'safe', 'general', 'g', 's', 'all'}.contains(rating) &&
      registry.gallery.display(work.instanceId)['restrictedMask'] == true;
}

int workPreviewPageCount(SourceWork work) =>
    math.max(work.pageCount, work.assets.length);

bool needsWorkPreviewDetail(SourceWork work) =>
    (!work.mediaComplete || work.assets.length < work.pageCount) &&
    (work.knownPageCount == null || work.knownPageCount! > 1);

/// A single navigation may adopt a deck read. The route never grants access
/// based on its serialized preview, only on the original registry response.
class WorkPreviewTransfer with WidgetsBindingObserver {
  WorkPreviewTransfer._(this._registry, this._entry) {
    WidgetsBinding.instance.addObserver(this);
    // A rejected navigation has no destination to dispose the borrowed files.
    _unclaimed = Timer(const Duration(seconds: 5), dispose);
  }
  final SourceRegistry _registry;
  final _PrefetchEntry _entry;
  Timer? _unclaimed;
  bool _disposed = false;

  bool get _current =>
      !_disposed &&
      !_entry.detail.isCancelled &&
      _entry.binding == workPreviewBinding(_registry, _entry.work.instanceId) &&
      !isRestrictedPreviewWork(_registry, _entry.work);

  /// Only the first mount in this same account, package and proxy can adopt it.
  bool claim(SourceRegistry registry, WorkRef ref) {
    if (_unclaimed == null ||
        !_current ||
        !identical(_registry, registry) ||
        _entry.work.instanceId != ref.instanceId ||
        _entry.work.id != ref.id) {
      return false;
    }
    _unclaimed!.cancel();
    _unclaimed = null;
    return true;
  }

  Future<SourceWork?> takeDetail() async {
    final read = _entry.read;
    _entry.read = null;
    if (read == null || !_current) return null;
    final result = await read;
    if (!_current ||
        result.id != _entry.work.id ||
        result.instanceId != _entry.work.instanceId ||
        !result.mediaComplete ||
        result.assets.length < result.pageCount) {
      return null;
    }
    return result;
  }

  ImageProvider? thumbnail(String id) =>
      _current ? _entry.thumbnails[id] : null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) dispose();
  }

  void dispose() {
    if (_disposed) return;
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _unclaimed?.cancel();
    _unclaimed = null;
    _entry.detail.cancel();
    _entry.read = null;
    _entry.releaseFiles();
  }
}

/// Background reads are bounded by both concurrency and the retained LRU.
class WorkMultiPagePrefetcher extends ChangeNotifier
    with WidgetsBindingObserver {
  WorkMultiPagePrefetcher(this.registry) {
    WidgetsBinding.instance.addObserver(this);
    _packages = registry.packages.activationChanges.listen((_) {
      if (!_disposed) _packageGeneration.value++;
    });
    changes = Listenable.merge([
      registry.store,
      registry.gallery,
      registry.browsingPolicy,
      _packageGeneration,
      SystemProxyManager.instance.changes,
    ])..addListener(_invalidate);
  }

  final SourceRegistry registry;
  final _packageGeneration = ValueNotifier<int>(0);
  late final StreamSubscription<int> _packages;
  late final Listenable changes;
  final _entries = <(String, String), _PrefetchEntry>{};
  final _details = ListQueue<_PrefetchEntry>();
  final _images =
      ListQueue<(_PrefetchEntry, String, Future<void> Function())>();
  int _runningDetails = 0;
  int _runningImages = 0;
  bool _disposed = false;

  SourceWork resolved(SourceWork work) {
    final entry = _entries[(work.instanceId, work.id)];
    return entry != null && _current(entry) ? entry.work : work;
  }

  File? warmedFile(SourceWork work, String id) {
    final entry = _entries[(work.instanceId, work.id)];
    return entry != null && _current(entry) ? entry.warmed[id] : null;
  }

  bool get disposed => _disposed;

  /// Remove this work from the deck's cancellation group before popping it.
  /// Only image detail routes participate. Video has its own playback handoff.
  WorkPreviewTransfer? transfer(SourceWork work) {
    final key = (work.instanceId, work.id);
    final entry = _entries[key];
    if (entry == null ||
        (entry.read == null && entry.thumbnails.isEmpty) ||
        !_current(entry) ||
        !identical(entry.work, work) ||
        isRestrictedPreviewWork(registry, work) ||
        work.assets.isEmpty ||
        !work.mediaItems.every((m) => m.imageSupported)) {
      return null;
    }
    _entries.remove(key);
    _stopWarming(entry);
    return WorkPreviewTransfer._(registry, entry);
  }

  bool _current(_PrefetchEntry entry) =>
      !_disposed &&
      !entry.detail.isCancelled &&
      entry.binding == workPreviewBinding(registry, entry.work.instanceId);

  /// Reveal permission is supplied by the current route. Callers must clear
  /// the cache when that route leaves so a later preview starts locked again.
  void request(
    SourceWork work, {
    required BuildContext context,
    required int Function(SourceWork, int) cacheWidth,
    bool priority = false,
    bool revealed = false,
    int start = 0,
  }) {
    if (_disposed || !context.mounted) return;
    final binding = workPreviewBinding(registry, work.instanceId);
    if (!binding.available ||
        (isRestrictedPreviewWork(registry, work) && !revealed)) {
      return;
    }
    if (!needsWorkPreviewDetail(work) && workPreviewPageCount(work) <= 1) {
      return;
    }
    final key = (work.instanceId, work.id);
    var entry = _entries.remove(key);
    if (entry != null && !_current(entry)) {
      _cancel(entry);
      entry = null;
    }
    entry ??= _PrefetchEntry(work, binding);
    _entries[key] = entry;
    while (_entries.length > 32) {
      _cancel(_entries.remove(_entries.keys.first)!);
    }
    final target = entry;
    void warm() {
      if (!_current(target) ||
          !context.mounted ||
          (!revealed && isRestrictedPreviewWork(registry, target.work))) {
        return;
      }
      final assets = target.work.assets;
      final preferred = <(_PrefetchEntry, String, Future<void> Function())>[];
      for (var i = start; i < math.min(assets.length, start + 3); i++) {
        final asset = assets[i];
        final id = SourceMediaItem.fromJson(asset).id;
        if (id.isEmpty) continue;
        final warmed = target.warmed.remove(id);
        if (warmed != null) {
          target.warmed[id] = warmed;
          continue;
        }
        if (target.images.containsKey(id)) {
          if (priority) {
            final pending = _images
                .where((job) => identical(job.$1, target) && job.$2 == id)
                .firstOrNull;
            if (pending != null) {
              _images.remove(pending);
              preferred.add(pending);
            }
          }
          continue;
        }
        final hint = sourceThumbnailHint(asset);
        if (hint == null && !SourceMediaItem.fromJson(asset).imageSupported) {
          continue;
        }
        final width = cacheWidth(target.work, i);
        final cancel = target.images[id] = CancelToken();
        Future<void> load() async {
          try {
            final file = await registry.media(
              AssetRef(target.work.ref, id, quality: 'thumbnail'),
              hint: hint,
              cancellation: cancel,
            );
            if (!_current(target) || !context.mounted || cancel.isCancelled) {
              return;
            }
            target.leases[id] = registry.retainMedia(file);
            var decoded = true;
            final provider = ResizeImage.resizeIfNeeded(
              width,
              null,
              FileImage(file),
            );
            await precacheImage(
              provider,
              context,
              onError: (_, _) => decoded = false,
            );
            if (decoded && _current(target) && !cancel.isCancelled) {
              target.warmed[id] = file;
              target.thumbnails[id] = provider;
              while (target.warmed.length > 8) {
                final oldest = target.warmed.keys.first;
                target.warmed.remove(oldest);
                target.thumbnails.remove(oldest);
                target.leases.remove(oldest)?.release();
                target.images.remove(oldest);
              }
              notifyListeners();
            }
          } catch (_) {
            // A warm miss falls through to the normal image loader.
          } finally {
            if (!target.warmed.containsKey(id)) {
              target.images.remove(id);
              target.leases.remove(id)?.release();
            }
          }
        }

        final job = (target, id, load);
        if (priority) {
          preferred.add(job);
        } else {
          _images.addLast(job);
        }
      }
      for (final job in preferred.reversed) {
        _images.addFirst(job);
      }
      _drain();
    }

    if (!target.detailStarted && needsWorkPreviewDetail(target.work)) {
      target.afterDetail = warm;
      _details.remove(target);
      if (priority) {
        _details.addFirst(target);
      } else {
        _details.addLast(target);
      }
    } else if (target.detailSettled || !needsWorkPreviewDetail(target.work)) {
      warm();
    } else {
      target.afterDetail = warm;
    }
    _drain();
  }

  void _drain() {
    while (!_disposed && _runningDetails < 3 && _details.isNotEmpty) {
      final entry = _details.removeFirst();
      if (!_current(entry)) continue;
      entry.detailStarted = true;
      _runningDetails++;
      unawaited(_hydrate(entry));
    }
    while (!_disposed && _runningImages < 4 && _images.isNotEmpty) {
      final (entry, _, load) = _images.removeFirst();
      if (!_current(entry)) continue;
      _runningImages++;
      unawaited(
        load().whenComplete(() {
          _runningImages--;
          _drain();
        }),
      );
    }
  }

  Future<void> _hydrate(_PrefetchEntry entry) async {
    final ref = entry.work.ref;
    try {
      final read = registry.getWork(ref, cancellation: entry.detail);
      entry.read = read;
      final work = await read;
      if (!_current(entry) ||
          work.id != ref.id ||
          work.instanceId != ref.instanceId) {
        return;
      }
      entry.work = work;
      if (_entries[(ref.instanceId, ref.id)] == entry) notifyListeners();
    } catch (_) {
      entry.read = null;
      // An unavailable detail keeps the cover usable.
    } finally {
      _runningDetails--;
      entry.detailSettled = true;
      final warm = entry.afterDetail;
      entry.afterDetail = null;
      if (_current(entry)) warm?.call();
      _drain();
    }
  }

  void _cancel(_PrefetchEntry entry) {
    entry.detail.cancel();
    _stopWarming(entry);
    entry.releaseFiles();
  }

  void _stopWarming(_PrefetchEntry entry) {
    entry.afterDetail = null;
    _details.remove(entry);
    _images.removeWhere((job) => identical(job.$1, entry));
    for (final token in entry.images.values) {
      token.cancel();
    }
    entry.images.clear();
  }

  void _invalidate() {
    final stale = _entries.keys
        .where((key) => !_current(_entries[key]!))
        .toList();
    for (final key in stale) {
      _cancel(_entries.remove(key)!);
    }
  }

  void cancelAll() {
    for (final entry in _entries.values) {
      _cancel(entry);
    }
    _entries.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) cancelAll();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    changes.removeListener(_invalidate);
    unawaited(_packages.cancel());
    _packageGeneration.dispose();
    cancelAll();
    super.dispose();
  }
}

class _PrefetchEntry {
  _PrefetchEntry(this.work, this.binding);

  SourceWork work;
  final WorkPreviewBinding binding;
  final detail = PluginCancellation();
  final images = <String, CancelToken>{};
  final leases = <String, CacheLease>{};
  final warmed = <String, File>{};
  final thumbnails = <String, ImageProvider>{};
  Future<SourceWork>? read;
  void releaseFiles() {
    for (final lease in leases.values) {
      lease.release();
    }
    leases.clear();
    warmed.clear();
    thumbnails.clear();
  }

  bool detailStarted = false;
  bool detailSettled = false;
  VoidCallback? afterDetail;
}
