import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_registry.dart';

void main() {
  test('allows gallery-less imageSearch service plugin', () {
    final description = SourceDescription.fromJson({
      'schemaVersion': 1,
      'operations': ['imageSearch'],
      'entries': [],
      'imageSearch': {
        'acceptedMimeTypes': ['image/jpeg'],
        'maxBytes': 1024 * 1024,
        'maxWidth': 1024,
        'maxHeight': 1024,
        'paginationMode': 'none',
        'uploadTargets': [
          {
            'origin': 'https://example.invalid',
            'path': '/search',
            'method': 'POST',
            'fieldName': 'file',
          },
        ],
      },
    });
    expect(
      () => validateSourcePackageAdmission(
        SourcePluginRole.imageSearch,
        description,
      ),
      returnsNormally,
    );
  });

  test('rejects empty operations list for any plugin', () {
    final description = SourceDescription.fromJson({
      'schemaVersion': 1,
      'operations': [],
      'entries': [],
    });
    expect(
      () =>
          validateSourcePackageAdmission(SourcePluginRole.content, description),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'rejects content browse destination referencing only dangling entries',
    () {
      final raw = <String, dynamic>{
        'schemaVersion': 1,
        'operations': ['browse'],
        'entries': [
          {'id': 'home', 'label': 'Home'},
        ],
        'navigation': {
          'destinations': [
            {
              'id': 'broken',
              'label': 'Broken',
              'kind': 'browse',
              'entries': ['does-not-exist'],
            },
          ],
        },
      };
      final description = SourceDescription.fromJson(raw);
      expect(
        () => validateSourcePackageAdmission(
          SourcePluginRole.content,
          description,
          rawDescription: raw,
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'accepts content destination when at least one declared entry exists',
    () {
      final description = SourceDescription.fromJson({
        'schemaVersion': 1,
        'operations': ['browse'],
        'entries': [
          {'id': 'home', 'label': 'Home'},
        ],
        'navigation': {
          'destinations': [
            {
              'id': 'main',
              'label': 'Main',
              'kind': 'browse',
              'entries': ['home', 'legacy-removed'],
            },
            {'id': 'settings', 'label': 'Settings', 'kind': 'settings'},
          ],
        },
        'presentation': {
          'surfaces': {'home': 'discover_home'},
        },
      });
      expect(
        () => validateSourcePackageAdmission(
          SourcePluginRole.content,
          description,
        ),
        returnsNormally,
      );
    },
  );

  test('rejects malformed presentation.surfaces mappings', () {
    final nonMap = SourceDescription.fromJson({
      'schemaVersion': 1,
      'operations': ['browse'],
      'entries': [
        {'id': 'home', 'label': 'Home'},
      ],
      'presentation': {'surfaces': 'bad'},
    });
    expect(
      () => validateSourcePackageAdmission(SourcePluginRole.content, nonMap),
      throwsA(isA<FormatException>()),
    );

    final emptyVal = SourceDescription.fromJson({
      'schemaVersion': 1,
      'operations': ['browse'],
      'entries': [
        {'id': 'home', 'label': 'Home'},
      ],
      'presentation': {
        'surfaces': {'home': '   '},
      },
    });
    expect(
      () => validateSourcePackageAdmission(SourcePluginRole.content, emptyVal),
      throwsA(isA<FormatException>()),
    );
  });
}
