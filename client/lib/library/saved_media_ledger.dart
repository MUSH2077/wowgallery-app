import 'dart:io';
import 'package:flutter/services.dart';
import '../core/host_cache.dart';

/// Metadata for saved download references, never a remote or directory scan.
class SavedMediaLedger {
  const SavedMediaLedger(this.total, this.byInstance);
  final CacheUsage total;
  final Map<String?, CacheUsage> byInstance;
  static Future<SavedMediaLedger> measure(
    List<({String instance, String uri})> references, {
    Future<CacheUsage> Function(List<String>)? stat,
    void Function()? check,
  }) async {
    final owners = <String, Set<String>>{};
    for (final ref in references) {
      (owners[ref.uri] ??= {}).add(ref.instance);
    }
    final groups = <String?, List<String>>{};
    for (final entry in owners.entries) {
      (groups[entry.value.length == 1 ? entry.value.single : null] ??= []).add(
        entry.key,
      );
    }
    final values = <String?, CacheUsage>{};
    for (final scope in groups.entries) {
      check?.call();
      try {
        var bytes = 0, unknown = 0;
        for (var start = 0; start < scope.value.length; start += 64) {
          check?.call();
          final uris = scope.value.sublist(
            start,
            (start + 64).clamp(0, scope.value.length),
          );
          final batch = await (stat ?? _stat)(uris);
          check?.call();
          bytes += batch.bytes ?? 0;
          unknown += batch.bytes == null && batch.unreadable == 0
              ? uris.length
              : batch.unreadable;
        }
        values[scope.key] = CacheUsage(
          unknown == 0 ? bytes : null,
          scope.value.length,
          unreadable: unknown,
        );
      } catch (_) {
        check?.call();
        values[scope.key] = CacheUsage(
          null,
          scope.value.length,
          unreadable: scope.value.length,
        );
      }
    }
    return SavedMediaLedger(
      CacheUsage(
        values.values.any((v) => v.bytes == null)
            ? null
            : values.values.fold<int>(0, (n, v) => n + v.bytes!),
        owners.length,
        unreadable: values.values.fold<int>(0, (n, v) => n + v.unreadable),
      ),
      Map.unmodifiable(values),
    );
  }

  static Future<CacheUsage> _stat(List<String> uris) async {
    if (Platform.isAndroid) {
      final result = await const MethodChannel(
        'io.wowgallery.wowgallery/source_platform',
      ).invokeMapMethod<String, dynamic>('statReferencedMedia', {'uris': uris});
      final unknown = (result?['unknown'] as num?)?.toInt() ?? uris.length;
      return CacheUsage(
        unknown == 0 ? (result?['bytes'] as num?)?.toInt() : null,
        uris.length,
        unreadable: unknown,
      );
    }
    var bytes = 0, unknown = 0;
    for (final value in uris) {
      try {
        final uri = Uri.parse(value);
        if (uri.scheme != 'file') throw const FileSystemException();
        bytes += await File.fromUri(uri).length();
      } catch (_) {
        unknown++;
      }
    }
    return CacheUsage(
      unknown == 0 ? bytes : null,
      uris.length,
      unreadable: unknown,
    );
  }
}
