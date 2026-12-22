import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/directory_file_order.dart';

void main() {
  test(
    'directory filename contract matches Android shared cases in both directions',
    () {
      final groups = <String, List<List<String>>>{};
      for (final line in File(
        'android/app/src/test/resources/natural_file_sort.tsv',
      ).readAsLinesSync()) {
        if (line.isEmpty || line.startsWith('#')) continue;
        final row = line.split('\t');
        (groups[row[0]] ??= []).add(row);
      }
      for (final entry in groups.entries) {
        for (final sort in ['natural', 'natural_desc']) {
          final actual = entry.value.reversed.toList()
            ..sort(
              (a, b) => compareDirectoryFiles(a[2], a[1], b[2], b[1], sort),
            );
          expect(
            actual,
            sort == 'natural' ? entry.value : entry.value.reversed.toList(),
            reason: '${entry.key} $sort',
          );
        }
      }
    },
  );
}
