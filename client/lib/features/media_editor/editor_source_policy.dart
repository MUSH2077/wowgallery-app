import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Editing is limited to native local libraries, independent of plugin identity.
abstract final class EditorSourcePolicy {
  static bool allows(PluginManifest manifest) =>
      manifest.category == 'library' &&
      (manifest.permissions.contains('media') ||
          manifest.permissions.contains('documents'));
}
