import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/web_image_search_preferences.dart';

/// Reads only verified package metadata. Opening the directory performs no
/// search, health check or automatic service declaration request.
Future<List<SourcePackage>> imageSearchPackages(
  SourceRegistry registry, {
  void Function(String)? onFailure,
}) async {
  final revision = registry.packages.activationRevision;
  final result = <SourcePackage>[];
  for (final id in registry.packages.pluginIds) {
    try {
      final package = await registry.packages.inspect(id);
      if (package?.manifest.role == SourcePluginRole.imageSearch &&
          registry.packages.isEnabled(id)) {
        result.add(package!);
      }
    } catch (error) {
      if (revision != registry.packages.activationRevision ||
          error is PluginExecutionException &&
              const {'cancelled', 'auth_changed'}.contains(error.code)) {
        rethrow;
      }
      onFailure?.call(id);
    }
  }
  if (revision != registry.packages.activationRevision) {
    throw StateError('Image search packages changed');
  }
  return List.unmodifiable(result);
}

List<WebImageSearchDestination> imageSearchWebsites(
  List<SourcePackage> packages,
) => [
  // The host shortcut only fills in for an active provider missing from the index.
  for (final legacy in WebImageSearchSite.values)
    if (!PluginPackages.retiredImageSearchIds.contains(legacy.id) &&
        !packages.any(
          (p) =>
              p.manifest.id == legacy.id &&
              p.manifest.imageSearchProvider != null,
        ))
      legacy,
  for (final package in packages)
    if (!PluginPackages.retiredImageSearchIds.contains(package.manifest.id))
      if (package.manifest.imageSearchProvider case final provider?)
        PluginWebImageSearchDestination(
          package.manifest.id,
          package.manifest.nameFor(uiLocaleCode(HostStrings.locale)),
          provider.website,
        ),
];

Future<bool> imageSearchConfigured(
  SourceRegistry registry,
  SourcePackage package,
) async {
  if (package.manifest.imageSearchProvider?.requiredCredentials.isEmpty !=
      false) {
    return true;
  }
  for (final instance in registry.store.instances.where(
    (s) =>
        s.pluginId == package.manifest.id &&
        s.role == SourcePluginRole.imageSearch &&
        s.enabled,
  )) {
    if (await imageSearchInstanceConfigured(
      registry,
      instance.id,
      package.manifest.imageSearchProvider,
    )) {
      return true;
    }
  }
  return false;
}

Future<bool> imageSearchInstanceConfigured(
  SourceRegistry registry,
  String instanceId,
  SourceImageSearchProvider? provider,
) async {
  return registry.imageServiceConfigured(instanceId, provider);
}
