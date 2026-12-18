import 'package:collection/collection.dart';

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
