import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter/material.dart';
import '../../plugins/source_registry.dart';

/// Rebuild public settings metadata after declarations or activations change.
class SettingsMetadataBuilder extends StatelessWidget {
  const SettingsMetadataBuilder({
    required this.registry,
    required this.builder,
    super.key,
  });
  final SourceRegistry registry;
  final WidgetBuilder builder;
  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: registry.packages.activationChanges,
    builder: (context, _) => StreamBuilder<void>(
      stream: registry.descriptionChanges,
      builder: (context, _) => ListenableBuilder(
        listenable: registry.store,
        builder: (context, _) => builder(context),
      ),
    ),
  );
}

/// Resolve authorized metadata once for concurrent readers, including cards in
/// a mixed feed. Never recover or activate a package just to display a menu.
final inspectedManifestProvider = FutureProvider.autoDispose
    .family<PluginManifest?, (SourceRegistry, String)>((ref, key) async {
      final (registry, id) = key;
      final packages = registry.packages;
      final epoch = packages.activationEpoch(id);
      final subscription = packages.activationChanges.listen((_) {
        if (packages.activationEpoch(id) != epoch) ref.invalidateSelf();
      });
      ref.onDispose(subscription.cancel);
      final manifest = (await packages.inspect(id))?.manifest;
      if (!ref.mounted || packages.activationEpoch(id) != epoch) return null;
      return manifest;
    });

PluginManifest? inspectedManifest(
  WidgetRef ref,
  SourceRegistry registry,
  String pluginId,
) {
  final value = ref.watch(inspectedManifestProvider((registry, pluginId)));
  return value.isLoading ? null : value.asData?.value;
}
