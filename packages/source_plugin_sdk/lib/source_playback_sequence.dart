part of 'source_plugin_sdk.dart';

/// Explicit ordering within one work; the final asset never wraps to the first.
class SourcePlaybackSequence {
  factory SourcePlaybackSequence.fromJson(
    Object? value, {
    required SourceWork work,
  }) {
    if (value is! Map || value['assetIds'] is! List) {
      throw const FormatException('Invalid playback sequence');
    }
    final rawIds = value['assetIds'] as List;
    if (rawIds.isEmpty ||
        rawIds.length > 1000 ||
        rawIds.any((id) => id is! String || id.isEmpty || id.length > 512) ||
        value['autoAdvance'] != null && value['autoAdvance'] is! bool ||
        value['stableFormatIds'] != null && value['stableFormatIds'] is! bool) {
      throw const FormatException('Invalid playback sequence fields');
    }
    final ids = List<String>.unmodifiable(rawIds.cast<String>());
    final autoAdvance = value['autoAdvance'] == true;
    if (work.data['mediaComplete'] != null &&
        work.data['mediaComplete'] is! bool) {
      throw const FormatException('Invalid media completeness flag');
    }
    if (ids.toSet().length != ids.length ||
        autoAdvance && !work.mediaComplete) {
      throw const FormatException('Ambiguous or incomplete playback sequence');
    }
    final assets = work.assets;
    if (assets.length > 1000) {
      throw const FormatException('Too many playback sequence assets');
    }
    for (final id in ids) {
      final matches = assets
          .where((asset) => SourceMediaItem.fromJson(asset).id == id)
          .toList();
      if (matches.length != 1) {
        throw const FormatException('Playback sequence asset is not unique');
      }
      final asset = matches.single;
      if (asset['id'] is! String && asset['id'] is! int ||
          asset['loop'] != null && asset['loop'] is! bool) {
        throw const FormatException('Invalid playback asset fields');
      }
      final media = SourceMediaItem.fromJson(asset);
      if (media.kind != SourceMediaKind.video || media.loop) {
        throw const FormatException('Playback sequence requires video assets');
      }
    }
    return SourcePlaybackSequence._(
      work.ref,
      ids,
      autoAdvance,
      value['stableFormatIds'] == true,
    );
  }

  SourcePlaybackSequence._(
    this.work,
    this.assetIds,
    this.autoAdvance,
    this.stableFormatIds,
  );
  final WorkRef work;
  final List<String> assetIds;
  final bool autoAdvance;

  /// The source asserts that equal format IDs keep their quality grade across
  /// these parts. Rebind through a fresh catalog; this grants no media access.
  final bool stableFormatIds;

  AssetRef? nextAsset(String currentAssetId) {
    final index = assetIds.indexOf(currentAssetId);
    return index < 0 || index + 1 >= assetIds.length
        ? null
        : AssetRef(work, assetIds[index + 1]);
  }
}
