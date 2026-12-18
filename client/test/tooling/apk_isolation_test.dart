import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../scripts/verify_apk_isolation.dart';

Archive sample({bool release = false, String code = 'normal app'}) => Archive()
  ..addFile(ArchiveFile.string('AndroidManifest.xml', 'manifest'))
  ..addFile(ArchiveFile.string('classes.dex', 'dex'))
  ..addFile(
    ArchiveFile.string(
      release
          ? 'lib/arm64-v8a/libapp.so'
          : 'assets/flutter_assets/kernel_blob.bin',
      code,
    ),
  );

List<String> check(
  Archive archive, {
  bool release = false,
  Set<String> classes = const {},
  String id = 'io.wowgallery.wowgallery',
}) => apkIsolationViolations(
  archive,
  mode: release ? ApkMode.release : ApkMode.debug,
  applicationId: id,
  debuggable: !release,
  definedClasses: classes,
);

void main() {
  test('project native unit tests stay out of application APKs', () {
    for (final release in [false, true]) {
      for (final name in [
        'SourceTextValidationTest',
        'LoginCookieOriginTest',
      ]) {
        expect(
          check(
            sample(release: release),
            release: release,
            classes: {'io.wowgallery.wowgallery.$name'},
          ),
          contains(contains('project test class')),
        );
      }
    }
  });
  test('default debug permits SDK test support but release rejects it', () {
    const classes = {
      'dev.flutter.plugins.integration_test.IntegrationTestPlugin',
    };
    expect(check(sample(), classes: classes), isEmpty);
    expect(
      check(sample(release: true), release: true, classes: classes),
      contains(contains('integration_test')),
    );
  });
  test('diagnostic entry cannot masquerade as either default build', () {
    for (final release in [false, true]) {
      expect(
        check(
          sample(
            release: release,
            code: 'prefix ext.wowgallery.frames.start suffix',
          ),
          release: release,
        ),
        contains(contains('diagnostic code')),
      );
    }
  });
  test('test assets and native tracing libraries are rejected', () {
    final archive = sample()
      ..addFile(
        ArchiveFile.string(
          'assets/flutter_assets/fixtures/image.png',
          'fixture',
        ),
      )
      ..addFile(
        ArchiveFile.string(
          'lib/arm64-v8a/libVkLayer_MemoryTracker.so',
          'layer',
        ),
      );
    final issues = check(archive);
    expect(issues, contains(contains('test asset')));
    expect(issues, contains(contains('tracing library')));
  });
  test('capacity diagnostic cannot enter either default APK payload', () {
    for (final release in [false, true]) {
      expect(
        check(
          sample(release: release, code: 'WOWGALLERY_LIBRARY_CAPACITY'),
          release: release,
        ),
        contains(contains('diagnostic code')),
      );
    }
  });
  test('site packages cannot enter a normal APK even as fallback assets', () {
    final archive =
        sample(code: '@docImport package:flutter_test/flutter_test.dart;')
          ..addFile(
            ArchiveFile.string(
              'assets/flutter_assets/assets/source_plugins/packages/pixiv.wgp',
              'signed package',
            ),
          );
    expect(check(archive), contains(contains('external plugin')));
  });
  test(
    'standard SDK Debug Vulkan validation is distinct from tracing tools',
    () {
      final archive = sample()
        ..addFile(
          ArchiveFile.string(
            'lib/arm64-v8a/libVkLayer_khronos_validation.so',
            'sdk',
          ),
        );
      expect(check(archive), isEmpty);
      expect(
        check(archive, release: true),
        contains(contains('tracing library')),
      );
    },
  );
  test('wrong identity and missing or wrong-mode application payload fail', () {
    expect(
      check(sample(), id: 'io.wowgallery.wowgallery.benchmark'),
      contains(contains('applicationId')),
    );
    expect(check(Archive()), contains(contains('payload')));
    expect(check(sample(), release: true), contains(contains('payload')));
  });
  test('release rejects the test channel even if classes were renamed', () {
    final archive = sample(release: true)
      ..addFile(
        ArchiveFile.string(
          'classes2.dex',
          'plugins.flutter.io/integration_test',
        ),
      );
    expect(
      check(archive, release: true),
      contains(contains('integration_test channel')),
    );
    expect(
      apkIsolationViolations(
        sample(release: true),
        mode: ApkMode.release,
        applicationId: 'io.wowgallery.wowgallery',
        debuggable: true,
        definedClasses: {},
      ),
      contains(contains('debuggable')),
    );
  });
}
