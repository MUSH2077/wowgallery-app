import 'dart:math' show min;

import 'package:collection/collection.dart';
import 'package:source_plugin_sdk/source_media_files.dart';

/// A total order over current-directory metadata, before pagination.
/// Numeric runs are ASCII, unbounded and case-insensitive for ASCII letters;
/// other characters retain UTF-16 order. Identical names use the resource ID.
int compareDirectoryFiles(
  String name,
  String id,
  String otherName,
  String otherId,
  String sort,
) {
  final order = sort == 'natural' || sort == 'natural_desc'
      ? compareAsciiLowerCaseNatural(name, otherName)
      : name.compareTo(otherName);
  final stable = order != 0 ? order : id.compareTo(otherId);
  return sort == 'natural_desc' || sort == 'name_desc' ? -stable : stable;
}

const _directoryPageSize = 60;

/// Metadata used to filter, order and present a remote directory entry.
final class DirectoryFileEntry {
  const DirectoryFileEntry({
    required this.id,
    required this.name,
    required this.directory,
  });

  final String id;
  final String name;
  final bool directory;
}

/// Orders just the visible page of a freshly filtered WebDAV or SMB listing.
/// Mutates [images] in place.
/// Rows outside the page are not guaranteed to be sorted.
/// The full list length is retained for the next cursor.
void _orderDirectoryPage(
  List<DirectoryFileEntry> images,
  int offset,
  String sort,
) {
  if (offset >= images.length) return;
  int compare(DirectoryFileEntry a, DirectoryFileEntry b) =>
      compareDirectoryFiles(a.name, a.id, b.name, b.id, sort);
  // For up to eight pages, partition setup can cost more than a full sort.
  if (images.length <= 8 * _directoryPageSize) {
    images.sort(compare);
    return;
  }
  final end = offset + _directoryPageSize;
  // Bound partition work even if the server supplies poor pivot positions.
  var remaining = 4 * images.length;
  void order(int start, int stop, int depth) {
    if (start >= end || stop <= offset || stop - start < 2) return;
    if (stop - start <= 96 || remaining < stop - start || depth == 0) {
      mergeSort(images, start: start, end: stop, compare: compare);
      return;
    }
    remaining -= stop - start;
    // Interior samples keep the pivot away from a single peak or rotated seam.
    final inset = (stop - start) ~/ 6;
    final a = images[start + inset];
    final b = images[(start + stop) >> 1];
    final c = images[stop - 1 - inset];
    final byKey = compare(a, b);
    if (byKey == 0 && compare(a, c) == 0) {
      // Equal samples alone cannot prove that the whole range is tied.
      var i = start;
      while (i < stop && images[i].id == a.id && images[i].name == a.name) {
        i++;
      }
      if (i == stop) return;
    }
    final ordered = byKey <= 0;
    final lower = ordered ? a : b;
    final upper = ordered ? b : a;
    final pivot = compare(c, lower) < 0
        ? lower
        : compare(c, upper) > 0
        ? upper
        : c;
    var left = start;
    var right = stop - 1;
    while (left <= right) {
      while (compare(images[left], pivot) < 0) {
        left++;
      }
      while (compare(images[right], pivot) > 0) {
        right--;
      }
      if (left > right) break;
      final tmp = images[left];
      images[left++] = images[right];
      images[right--] = tmp;
    }
    // Only descend into partitions intersecting the requested ranks.
    order(start, right + 1, depth - 1);
    order(left, stop, depth - 1);
  }

  order(0, images.length, 2 * images.length.bitLength);
}

/// Builds one WebDAV or SMB page from normalized directory entries.
/// [query] is already lowercased by the bridge. Folders keep server order
/// and are returned separately, without consuming media cursor positions.
Map<String, dynamic> directoryFilePage(
  Iterable<DirectoryFileEntry> files,
  String query,
  dynamic cursor, {
  String sort = 'name',
}) {
  final directories = <Map<String, dynamic>>[];
  final images = <DirectoryFileEntry>[];
  for (final file in files) {
    if (query.isNotEmpty && !file.name.toLowerCase().contains(query)) continue;
    if (file.directory) {
      directories.add({'id': file.id, 'name': file.name});
    } else if (sourceMediaFileSupported(file.name)) {
      images.add(file);
    }
  }
  // Bound stale cursors before skip().take() adds the page size to the offset.
  final offset = min((cursor?['offset'] as num?)?.toInt() ?? 0, images.length);
  _orderDirectoryPage(images, offset, sort);
  return {
    'collections': directories,
    'items': images
        .skip(offset)
        .take(_directoryPageSize)
        .map(
          (file) => {
            'id': file.id,
            'title': file.name,
            'assets': [sourceMediaFileAsset(file.id, file.name)],
          },
        )
        .toList(),
    'cursor': offset < images.length - _directoryPageSize
        ? {'offset': offset + _directoryPageSize}
        : null,
    if (query.isNotEmpty) 'warning': '仅当前目录的名称匹配，不包含子目录中的图片',
  };
}
