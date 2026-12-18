import 'dart:io';
import '../core/host_cache.dart';
import 'host_database.dart';
import 'library_statistics.dart';
import 'saved_media_ledger.dart';
import '../plugins/reader_progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum StorageArea {
  database,
  creatorMetadata,
  workMetadata,
  covers,
  plugins,
  temporary,
}

enum CoverOwnership { shared, unattributed }

class HostStorageLedger {
  const HostStorageLedger(
    this.physical,
    this.cacheByInstance,
    this.coversByInstance,
    this.missingCovers,
    this.attributionReadable,
    this.saved,
    this.progressCounts, {
    this.coverAttribution = const {},
    this.coversReadable = true,
  });
  final Map<StorageArea, CacheUsage> physical;
  final Map<String?, Map<CacheCategory, CacheUsage>> cacheByInstance;
  final Map<String?, CacheUsage> coversByInstance;
  final int? missingCovers;
  final bool coversReadable;
  final bool attributionReadable;
  final SavedMediaLedger saved;
  final Map<String, int> progressCounts;
  final Map<CoverOwnership, CacheUsage> coverAttribution;
  CacheUsage coversFor(String instance) =>
      coversByInstance[instance] ??
      (coversReadable
          ? const CacheUsage(0, 0)
          : const CacheUsage(null, 0, unreadable: 1));

  static Future<HostStorageLedger> measure(
    Directory support,
    HostCacheManager cache,
    HostDatabase db, {
    SharedPreferences? preferences,
    Future<CacheUsage> Function(List<String>)? statSavedMedia,
    void Function()? check,
    Stream<FileSystemEntity> Function(Directory)? coverFiles,
  }) async {
    check?.call();
    Future<CacheUsage> usage(Directory directory) =>
        directoryUsage(directory, check: check);
    final root = Directory('${support.path}/local-favorites');
    final covers = Directory('${root.path}/covers');
    final references = await db.libraryCoverReferences();
    final owners = <String, Set<String>>{};
    for (final ref in references) {
      (owners[ref.token] ??= {}).add(ref.instance);
    }
    final seen = <String>{};
    final bytes = <Object, int>{},
        counts = <Object, int>{},
        errors = <Object, int>{};
    var coversReadable = true;
    try {
      if (await covers.exists()) {
        await for (final file
            in (coverFiles?.call(covers) ?? covers.list(followLinks: false))) {
          check?.call();
          if (file is! File) continue;
          final name = file.uri.pathSegments.last;
          seen.add(name);
          final members = owners[name];
          // Shared and unreferenced physical files have no unique instance owner.
          final Object owner = members?.length == 1
              ? members!.single
              : (members == null
                    ? CoverOwnership.unattributed
                    : CoverOwnership.shared);
          counts[owner] = (counts[owner] ?? 0) + 1;
          try {
            bytes[owner] = (bytes[owner] ?? 0) + await file.length();
          } catch (_) {
            errors[owner] = (errors[owner] ?? 0) + 1;
          }
        }
      }
    } on FileSystemException {
      coversReadable = false;
      for (final scope in <Object>{
        ...owners.values.expand((ids) => ids),
        ...counts.keys,
        ...CoverOwnership.values,
      }) {
        errors[scope] = (errors[scope] ?? 0) + 1;
      }
    }
    CacheUsage attributed(Object scope) => CacheUsage(
      errors.containsKey(scope) ? null : bytes[scope] ?? 0,
      counts[scope] ?? 0,
      unreadable: errors[scope] ?? 0,
    );
    final unowned = CoverOwnership.values.map(attributed).toList();
    final coverUsage = await usage(covers);
    final workUsage = await usage(root);
    final physical = <StorageArea, CacheUsage>{
      StorageArea.database: await usage(
        Directory('${support.path}/host-library'),
      ),
      StorageArea.creatorMetadata: await usage(
        Directory('${support.path}/creator-library'),
      ),
      StorageArea.workMetadata: CacheUsage(
        workUsage.bytes == null || coverUsage.bytes == null
            ? null
            : (workUsage.bytes! - coverUsage.bytes!).clamp(0, workUsage.bytes!),
        (workUsage.files - coverUsage.files).clamp(0, workUsage.files),
      ),
      StorageArea.covers: coverUsage,
      StorageArea.plugins: await usage(
        Directory('${support.path}/source-plugins'),
      ),
      StorageArea.temporary: await usage(cache.temporary),
    };
    return HostStorageLedger(
      Map.unmodifiable(physical),
      await cache.inspectByInstance(check: check),
      Map.unmodifiable({
        for (final scope in <Object>{
          ...counts.keys,
          ...errors.keys,
        }.whereType<String>())
          scope: attributed(scope),
        null: CacheUsage(
          unowned.any((v) => v.bytes == null)
              ? null
              : unowned.fold<int>(0, (n, v) => n + v.bytes!),
          unowned.fold<int>(0, (n, v) => n + v.files),
          unreadable: unowned.fold<int>(0, (n, v) => n + v.unreadable),
        ),
      }),
      coversReadable
          ? owners.keys.where((token) => !seen.contains(token)).length
          : null,
      cache.ownershipReadable && coversReadable,
      await SavedMediaLedger.measure(
        await db.libraryDownloadFiles(),
        stat: statSavedMedia,
        check: check,
      ),
      preferences == null
          ? const {}
          : ReaderProgressStore(preferences).countsByInstance(),
      coverAttribution: Map.unmodifiable({
        for (final scope in CoverOwnership.values) scope: attributed(scope),
      }),
      coversReadable: coversReadable,
    );
  }
}
