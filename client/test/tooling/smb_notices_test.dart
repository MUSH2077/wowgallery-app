import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/bundled_licenses.dart';

import '../../../scripts/verify_apk_isolation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SMB notices are readable through the Flutter license registry',
    () async {
      LicenseRegistry.reset();
      addTearDown(LicenseRegistry.reset);
      registerBundledLicenses();
      final contents = <String, String>{};
      await for (final entry in LicenseRegistry.licenses) {
        for (final name in entry.packages) {
          contents[name] = entry.paragraphs.map((p) => p.text).join('\n');
        }
      }
      expect(
        contents['libsmb2'],
        contains('GNU LESSER GENERAL PUBLIC LICENSE'),
      );
      expect(contents['libsmb2 (component licensing)'], contains('DCE/RPC'));
      final dce = contents['libsmb2 DCE/RPC (BSD-2-Clause)'];
      for (final year in [2018, 2020, 2026]) {
        expect(dce, contains('$year by Ronnie Sahlberg'));
      }
      expect(dce, contains('Redistribution and use'));
      expect(contents['dart_smb2'], contains('BSD 3-Clause'));
    },
  );

  test('APK checks reject a missing or changed SMB notice', () {
    Archive package({String? omit, String? replace}) {
      final apk = Archive();
      for (final name in smbNotices.keys) {
        if (name == omit) continue;
        final path = 'assets/licenses/$name';
        final data = name == replace ? [0] : File(path).readAsBytesSync();
        apk.addFile(
          ArchiveFile('assets/flutter_assets/$path', data.length, data),
        );
      }
      return apk;
    }

    expect(smbNotices, hasLength(4));
    expect(smbNoticeViolations(package()), isEmpty);
    for (final name in smbNotices.keys) {
      expect(smbNoticeViolations(package(omit: name)).single, contains(name));
      expect(
        smbNoticeViolations(package(replace: name)).single,
        contains(name),
      );
    }
  });
}
