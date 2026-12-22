import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';

void main() {
  test(
    'static label lookup ignores parameterized messages regardless of argument names',
    () {
      HostStrings.locale = const Locale('zh');
      expect(hostLabel('Concurrent downloads'), '同时下载数量');
      expect(ht('hMixedCoverageAuthors', [2, 25]), contains('2/25'));
      HostStrings.locale = const Locale('en');
      expect(hostLabel('同时下载数量'), 'Concurrent downloads');
      HostStrings.locale = const Locale('zh');
    },
  );
}
