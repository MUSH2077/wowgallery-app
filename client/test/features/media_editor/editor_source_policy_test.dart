import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/media_editor/editor_source_policy.dart';

void main() {
  for (final (category, permissions, allowed) in <(String, List<String>, bool)>[
    ('online', ['http'], false),
    ('online', ['media'], false),
    ('online', ['documents'], false),
    ('selfhost', ['http', 'media', 'documents'], false),
    ('library', [], false),
    ('library', ['http'], false),
    ('library', ['webdav'], false),
    ('library', ['smb'], false),
    ('library', ['media'], true),
    ('library', ['documents'], true),
    ('library', ['http', 'media', 'documents'], true),
  ]) {
    test('$category $permissions has editor eligibility $allowed', () {
      final manifest = PluginManifest.fromJson({
        'id': 'arbitrary-source',
        'name': 'Not a site identity',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'category': category,
        'permissions': permissions,
      });
      expect(EditorSourcePolicy.allows(manifest), allowed);
    });
  }
}
