import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Optional restrictions, never grants. A format, file, URI, or plugin bridge
/// still needs its own validation and the user must opt into offline work.
enum SourceMediaUse { preview, download, offline, edit }

class SourceMediaPolicy {
  const SourceMediaPolicy(this.description);
  final SourceDescription? description;
  bool get explicit => description?.declaresMediaPolicy == true;

  static String? kind(SourceMediaItem item) => switch (item.kind) {
    SourceMediaKind.image => 'image',
    SourceMediaKind.frameAnimation ||
    SourceMediaKind.animatedImage => 'animation',
    SourceMediaKind.video => 'video',
    _ => null,
  };

  bool allows(String type, SourceMediaUse use) {
    if (!explicit) return true;
    final policy = description!.mediaPolicy;
    final origin = policy['origin'];
    final kinds = policy['kinds'], uses = policy['uses'];
    if (!const {'device', 'remote'}.contains(origin) ||
        kinds is! List ||
        !kinds.contains(type) ||
        uses is! List ||
        !uses.contains(use.name)) {
      return false;
    }
    if (use == SourceMediaUse.edit) {
      return type == 'image' && origin == 'device';
    }
    if (use == SourceMediaUse.offline) {
      return origin == 'remote' && uses.contains('download');
    }
    return true;
  }

  bool forItem(
    SourceMediaItem item,
    SourceMediaUse use, {
    bool frames = false,
    bool catalogInspected = false,
  }) {
    final type = frames ? 'animation' : kind(item);
    if (type == null || !allows(type, use)) return false;
    final purposes = item.data['purposes'];
    if (item.data.containsKey('purposes') &&
        (purposes is! List ||
            !purposes.contains(use.name) ||
            use == SourceMediaUse.offline && !purposes.contains('download'))) {
      return false;
    }
    if (use == SourceMediaUse.edit && item.kind != SourceMediaKind.image) {
      return false;
    }
    if ((use == SourceMediaUse.download || use == SourceMediaUse.offline) &&
        item.kind == SourceMediaKind.video &&
        !catalogInspected &&
        !item.hasFormatCatalog &&
        !item.variants
            .map(SourceMediaVariant.fromJson)
            .any((v) => v.downloadable)) {
      return false;
    }
    return true;
  }

  bool imageDownload(SourceWork work, SourceMediaItem item) {
    final frames = jsonMap(work.data['animation']).isNotEmpty;
    return (frames || item.imageSupported) &&
        forItem(item, SourceMediaUse.download, frames: frames);
  }

  bool canSaveImages(SourceWork work) {
    // Legacy frame archives have a separate reference and may have no pages.
    if (work.assets.isEmpty &&
        jsonMap(work.data['animation'])['assetId'] != null) {
      return allows('animation', SourceMediaUse.download);
    }
    return work.mediaItems.any((v) => imageDownload(work, v));
  }
}
