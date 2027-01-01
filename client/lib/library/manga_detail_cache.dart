import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../plugins/work_cover.dart';
import 'host_database.dart';

/// Disposable SQLite cache for manga book metadata and chapter lists.
///
/// Strictly scoped by `(instanceId, accountScope, workId)`. Never stores
/// cookies, tokens, secrets, restricted media bodies, or raw image bytes.
/// Excluded from library backups and exports.
class MangaDetailCache {
  MangaDetailCache(this.database);

  final HostDatabase database;

  static const int maxEntryBytes = 256 * 1024;
  static const int maxTotalBytes = 4 * 1024 * 1024;
  static const int maxEntries = 200;

  static String keyFor(String instanceId, String accountScope, String workId) =>
      '$instanceId\u0000$accountScope\u0000$workId';

  static Map<String, dynamic> _sanitizeWork(SourceWork work) {
    final chapters = <Map<String, dynamic>>[];
    final rawChapters = work.extensions['chapters'];
    if (rawChapters is List) {
      for (final item in rawChapters) {
        if (item is! Map) continue;
        final id = item['id'];
        final title = item['title'];
        if (id is! String ||
            id.isEmpty ||
            id.length > 256 ||
            title is! String ||
            title.trim().isEmpty) {
          continue;
        }
        final count = item['pageCount'];
        chapters.add({
          'id': id,
          'title': title.trim(),
          if (count is int && count > 0) 'pageCount': count,
        });
      }
    }

    final cover = work.displayCover;
    final sanitizedCover = cover == null
        ? null
        : <String, dynamic>{
            'id': '${cover['id'] ?? 'cover'}',
            if (cover['kind'] is String) 'kind': cover['kind'],
            if (cover['width'] is num) 'width': cover['width'],
            if (cover['height'] is num) 'height': cover['height'],
            if (cover['mimeType'] is String) 'mimeType': cover['mimeType'],
          };

    final creator = <String, dynamic>{
      if (work.creator['id'] != null) 'id': work.creator['id'],
      if (work.creator['name'] is String) 'name': work.creator['name'],
      if (work.creator['displayName'] is String)
        'displayName': work.creator['displayName'],
    };

    return {
      'id': work.id,
      'title': work.title,
      'type': work.type,
      if (work.rating != null) 'rating': work.rating,
      'mediaComplete': false,
      if (work.pageCount > 0) 'pageCount': work.pageCount,
      if (work.pageUrl != null && work.pageUrl!.isNotEmpty)
        'pageUrl': work.pageUrl,
      if (work.description != null && work.description!.isNotEmpty)
        'description': work.description,
      if (creator.isNotEmpty) 'creator': creator,
      'tags': work.tags,
      'assets': [if (sanitizedCover != null) sanitizedCover],
      if (chapters.isNotEmpty) 'extensions': {'chapters': chapters},
    };
  }

  Future<SourceWork?> read(
    String instanceId,
    String accountScope,
    String workId,
  ) async {
    final key = keyFor(instanceId, accountScope, workId);
    final row = await database
        .customSelect(
          'SELECT payload FROM manga_detail_cache '
          'WHERE cache_key = ? AND instance_id = ? AND account_scope = ? AND work_id = ?',
          variables: [
            Variable(key),
            Variable(instanceId),
            Variable(accountScope),
            Variable(workId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    try {
      final decoded = jsonDecode(row.read<String>('payload'));
      if (decoded is! Map) return null;
      return SourceWork.fromJson(instanceId, jsonMap(decoded));
    } on FormatException {
      await delete(instanceId, accountScope, workId);
      return null;
    }
  }

  Future<void> write(
    String instanceId,
    String accountScope,
    SourceWork work, {
    DateTime? now,
  }) async {
    if (work.type != 'manga' || work.instanceId != instanceId) return;
    final sanitized = _sanitizeWork(work);
    final payload = jsonEncode(sanitized);
    final bytes = utf8.encode(payload).length;
    if (bytes > maxEntryBytes) return;
    final key = keyFor(instanceId, accountScope, work.id);
    final updatedAt = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await database.transaction(() async {
      await database.customInsert(
        'INSERT OR REPLACE INTO manga_detail_cache '
        '(cache_key, instance_id, account_scope, work_id, updated_at, bytes, payload) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        variables: [
          Variable(key),
          Variable(instanceId),
          Variable(accountScope),
          Variable(work.id),
          Variable(updatedAt),
          Variable(bytes),
          Variable(payload),
        ],
        updates: {},
      );
      await _prune();
    });
  }

  Future<void> _prune() async {
    final rows = await database
        .customSelect(
          'SELECT cache_key, bytes FROM manga_detail_cache '
          'ORDER BY updated_at DESC, cache_key ASC',
        )
        .get();
    var total = 0;
    final drop = <String>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      total += row.read<int>('bytes');
      if (i >= maxEntries || total > maxTotalBytes) {
        drop.add(row.read<String>('cache_key'));
      }
    }
    if (drop.isEmpty) return;
    final placeholders = List.filled(drop.length, '?').join(',');
    await database.customUpdate(
      'DELETE FROM manga_detail_cache WHERE cache_key IN ($placeholders)',
      variables: [for (final key in drop) Variable(key)],
      updates: {},
    );
  }

  Future<void> delete(
    String instanceId,
    String accountScope,
    String workId,
  ) async {
    final key = keyFor(instanceId, accountScope, workId);
    await database.customUpdate(
      'DELETE FROM manga_detail_cache WHERE cache_key = ?',
      variables: [Variable(key)],
      updates: {},
    );
  }

  Future<void> clearInstance(String instanceId) async {
    await database.customUpdate(
      'DELETE FROM manga_detail_cache WHERE instance_id = ?',
      variables: [Variable(instanceId)],
      updates: {},
    );
  }

  Future<void> clearAll() async {
    await database.customUpdate('DELETE FROM manga_detail_cache', updates: {});
  }
}
