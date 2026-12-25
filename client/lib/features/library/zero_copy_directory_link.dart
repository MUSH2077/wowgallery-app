import 'package:flutter/foundation.dart';

enum DirectoryLinkStatus { active, permissionRevoked, moved }

class LinkedDirectoryRecord {
  const LinkedDirectoryRecord({
    required this.id,
    required this.uri,
    required this.displayName,
    this.status = DirectoryLinkStatus.active,
    this.itemCount = 0,
    this.copiedBytes = 0,
    this.metadata = const {},
  });

  final String id;
  final String uri;
  final String displayName;
  final DirectoryLinkStatus status;
  final int itemCount;
  final int copiedBytes;
  final Map<String, Object?> metadata;

  LinkedDirectoryRecord copyWith({
    String? uri,
    String? displayName,
    DirectoryLinkStatus? status,
    int? itemCount,
    Map<String, Object?>? metadata,
  }) {
    return LinkedDirectoryRecord(
      id: id,
      uri: uri ?? this.uri,
      displayName: displayName ?? this.displayName,
      status: status ?? this.status,
      itemCount: itemCount ?? this.itemCount,
      copiedBytes: copiedBytes,
      metadata: metadata ?? this.metadata,
    );
  }
}

typedef DirectoryPermissionChecker = Future<bool> Function(String uri);

/// Zero-copy in-place local directory association manager (SAF / iOS Bookmark)
/// with permission revocation detection and lossless relinking (T-15).
class ZeroCopyDirectoryLinkManager extends ChangeNotifier {
  ZeroCopyDirectoryLinkManager({required this.permissionChecker});

  final DirectoryPermissionChecker permissionChecker;
  final Map<String, LinkedDirectoryRecord> _records =
      <String, LinkedDirectoryRecord>{};

  List<LinkedDirectoryRecord> get links =>
      List.unmodifiable(_records.values);

  LinkedDirectoryRecord? byId(String id) => _records[id];

  /// Links a directory in-place without copying media files into app storage.
  LinkedDirectoryRecord linkInPlace({
    required String id,
    required String uri,
    required String displayName,
    int itemCount = 0,
    Map<String, Object?> metadata = const {},
  }) {
    final record = LinkedDirectoryRecord(
      id: id,
      uri: uri,
      displayName: displayName,
      status: DirectoryLinkStatus.active,
      itemCount: itemCount,
      copiedBytes: 0,
      metadata: Map.unmodifiable(metadata),
    );
    _records[id] = record;
    notifyListeners();
    return record;
  }

  /// Verifies persisted OS permissions for all linked directories.
  Future<List<LinkedDirectoryRecord>> auditPermissions() async {
    final revoked = <LinkedDirectoryRecord>[];
    for (final entry in _records.entries.toList()) {
      final ok = await permissionChecker(entry.value.uri);
      final nextStatus = ok
          ? DirectoryLinkStatus.active
          : DirectoryLinkStatus.permissionRevoked;
      if (entry.value.status != nextStatus) {
        final updated = entry.value.copyWith(status: nextStatus);
        _records[entry.key] = updated;
        if (!ok) revoked.add(updated);
      } else if (!ok) {
        revoked.add(entry.value);
      }
    }
    notifyListeners();
    return revoked;
  }

  /// Re-associates a revoked or moved directory to a new granted URI while
  /// preserving its ID, itemCount, and user metadata (tags/stars/progress).
  Future<LinkedDirectoryRecord> relinkDirectory({
    required String id,
    required String newUri,
    String? newDisplayName,
  }) async {
    final existing = _records[id];
    if (existing == null) {
      throw StateError('Linked directory not found: $id');
    }
    final granted = await permissionChecker(newUri);
    if (!granted) {
      throw StateError('OS permission not granted for relink URI');
    }
    final updated = existing.copyWith(
      uri: newUri,
      displayName: newDisplayName ?? existing.displayName,
      status: DirectoryLinkStatus.active,
    );
    _records[id] = updated;
    notifyListeners();
    return updated;
  }
}
