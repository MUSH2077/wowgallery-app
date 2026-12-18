import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/source_registry.dart';

class ImageSearchWorkDestination {
  ImageSearchWorkDestination(this.work, this.name, this._check);
  final WorkRef work;
  final String name;
  final void Function() _check;
  void checkCurrent() => _check();
}

/// Recognition is declared by an installed content package. Local declarations
/// do not probe servers, log in, switch an account, or issue a work request.
Future<List<ImageSearchWorkDestination>> imageSearchWorkDestinations(
  SourceRegistry registry,
  Uri url,
) async {
  final directory = await SourceInstanceDirectory.resolve(
    registry.store.instances,
    registry.packages.inspect,
  );
  final destinations = <ImageSearchWorkDestination>[];
  for (final instance in directory.content.where(
    (s) => s.enabled && registry.packages.isEnabled(s.pluginId),
  )) {
    final binding = registry.browseSessionContext(instance.id);
    void check() {
      if (binding != registry.browseSessionContext(instance.id)) {
        throw const PluginExecutionException(
          'Source changed',
          code: 'auth_changed',
        );
      }
    }

    final SourceDescription description;
    try {
      description = await registry.localSpecification(instance.id);
    } on PluginExecutionException catch (error) {
      if (const {'cancelled', 'auth_changed'}.contains(error.code)) rethrow;
      continue; // No verified local recognition rule: original URL stays usable.
    } on FormatException {
      continue;
    }
    check();
    for (final input in description.search.recognize(url.toString())) {
      if (input.type == 'work') {
        destinations.add(
          ImageSearchWorkDestination(
            WorkRef(instance.id, input.id),
            instance.name,
            check,
          ),
        );
      }
    }
  }
  return List.unmodifiable(destinations);
}
