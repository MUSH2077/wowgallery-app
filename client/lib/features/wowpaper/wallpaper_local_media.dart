import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/lossless_video_mux.dart' show VideoMuxException;
import '../../plugins/saved_download_files.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_save_selection.dart';

typedef WallpaperLocalInput = ({String kind, String uri, String? root});

/// An exact viewer asset. Every resolution uses local state and platform
/// grants; it cannot call a source resolve operation or start a download.
class WallpaperLocalMedia {
  WallpaperLocalMedia(
    this.registry,
    this.work,
    this.asset, {
    required this.video,
    String? variantId,
    this.selection,
  }) : ref = AssetRef(work.ref, '${asset['id'] ?? ''}', variantId: variantId);

  /// Only library items with an on-device identity qualify before async checks.
  /// The existing viewer can also resolve completed, device-owned downloads.
  static Iterable<WallpaperLocalMedia> deviceSelection(
    SourceRegistry registry,
    SourceWork work,
  ) sync* {
    for (final asset in work.assets) {
      final kind = SourceMediaItem.fromJson(asset).kind;
      if (kind != SourceMediaKind.image && kind != SourceMediaKind.video) {
        continue;
      }
      final media = WallpaperLocalMedia(
        registry,
        work,
        asset,
        video: kind == SourceMediaKind.video,
      );
      if (media.hasDeviceIdentity) yield media;
    }
  }

  final SourceRegistry registry;
  final SourceWork work;
  final Map<String, dynamic> asset;
  final AssetRef ref;
  final bool video;
  final SourceMediaSelection? selection;

  bool get _photo =>
      ref.id == work.id &&
      RegExp(r'^\d+$').hasMatch(ref.id) &&
      asset['originalUrl'] == 'photo:${ref.id}';

  bool get _workshopVideo =>
      video &&
      RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(ref.id) &&
      asset['originalUrl'] == 'steamworkshop:video:${ref.id}';

  /// Allows a bounded thumbnail through the existing local-library renderer.
  bool get hasDeviceIdentity => _photo || _deviceFile;

  // This system provider represents device storage. Other SAF providers may
  // fetch content, so a generic documents permission does not qualify here.
  bool get _deviceFile =>
      ref.id == work.id &&
      ref.id.startsWith('content://com.android.externalstorage.documents/');

  /// An on-device-looking asset ID alone does not authorize a thumbnail
  /// request. Only a local library with the matching platform grant may read it.
  Future<bool> allowsDeviceThumbnail() async {
    if (!hasDeviceIdentity) return false;
    final instance = registry.store.findOrNull(work.instanceId);
    if (instance == null || !instance.enabled) return false;
    final context = registry.captureCompletedAuthentication(work.instanceId);
    final manifest = (await registry.package(instance.pluginId)).manifest;
    context.checkCurrent();
    return manifest.category == 'library' &&
        manifest.domains.isEmpty &&
        manifest.permissions.contains(_photo ? 'media' : 'documents');
  }

  Future<SourceDownload?> _saved() async {
    final database = await registry.hostDatabase;
    return wallpaperSavedMedia(
      ref,
      SourceDownloadStore(
        registry.store.preferences,
        database: database,
      ).loadCurrent(),
      video: video,
      selection: selection,
    );
  }

  Future<bool> available() async =>
      ref.id.isNotEmpty &&
      (_photo ||
          _deviceFile ||
          (_workshopVideo && await _workshopVideoUri() != null) ||
          await _saved() != null);

  Future<String?> _workshopVideoUri() async {
    final instance = registry.store.findOrNull(work.instanceId);
    if (instance == null || !instance.enabled) return null;
    final package = await registry.package(instance.pluginId);
    return registry.platform.wallpaperWorkshopVideoUri(
      package.manifest,
      instance,
      work.ref,
    );
  }

  /// Returns a fresh URI, or null if the selected asset is no longer readable.
  Future<WallpaperLocalInput?> resolve() async {
    final context = registry.captureCompletedAuthentication(work.instanceId);
    final instance = registry.store.find(work.instanceId);
    if (!instance.enabled || registry.accountNeedsLogin(work.instanceId)) {
      return null;
    }
    final package = await registry.package(instance.pluginId);
    context.checkCurrent();
    final manifest = package.manifest;
    if (manifest.category == 'library' && manifest.domains.isEmpty) {
      if (_photo && manifest.permissions.contains('media')) {
        final uri = await registry.platform.wallpaperPhotoUri(
          manifest,
          instance,
          work.ref,
          video: video,
        );
        context.checkCurrent();
        return uri == null ? null : (kind: 'photo', uri: uri, root: null);
      }
      if (_deviceFile && manifest.permissions.contains('documents')) {
        final root = instance.config['directoryUri'];
        if (root is String &&
            root.startsWith(
              'content://com.android.externalstorage.documents/',
            ) &&
            await registry.platform.canReadCachedMedia(
              manifest,
              instance,
              work.ref,
              'document',
            )) {
          context.checkCurrent();
          return (kind: 'document', uri: ref.id, root: root);
        }
        return null;
      }
    }
    if (_workshopVideo && manifest.permissions.contains('steamWorkshop')) {
      final uri = await registry.platform.wallpaperWorkshopVideoUri(
        manifest,
        instance,
        work.ref,
      );
      context.checkCurrent();
      return uri == null
          ? null
          : (kind: 'workshop_video', uri: uri, root: null);
    }
    final saved = await _saved();
    context.checkCurrent();
    return saved == null
        ? null
        : (kind: 'saved', uri: saved.localUri!, root: null);
  }
}

/// Match a completed user save to the displayed asset. Multiple different
/// files might represent different variants, so leave that choice to the user.
SourceDownload? wallpaperSavedMedia(
  AssetRef asset,
  Iterable<SourceDownload> downloads, {
  required bool video,
  SourceMediaSelection? selection,
}) {
  var variantId = asset.variantId;
  if (selection != null) {
    final selectedAsset = selection.catalog.ref;
    if (selectedAsset.work.instanceId != asset.work.instanceId ||
        selectedAsset.work.id != asset.work.id ||
        selectedAsset.id != asset.id) {
      return null;
    }
    // Structured playback uses a controller-local key. Completed saves
    // persist the durable identity of the exact video and audio selections.
    try {
      variantId = VideoSaveSelection.fromSelection(selection).variantId;
    } on FormatException {
      return null;
    } on VideoMuxException {
      return null;
    }
  }
  SourceDownload? saved;
  for (final item in downloads) {
    if (item.status != 'completed' ||
        item.ref.work.instanceId != asset.work.instanceId ||
        item.ref.work.id != asset.work.id ||
        item.ref.id != asset.id ||
        item.format != 'original' ||
        item.ref.quality != 'original' ||
        (variantId != null && variantId != item.ref.variantId) ||
        !item.mimeType.toLowerCase().startsWith(video ? 'video/' : 'image/') ||
        !SavedDownloadFiles.supportedUri(item.localUri)) {
      continue;
    }
    if (saved != null && saved.localUri != item.localUri) return null;
    saved = item;
  }
  return saved;
}
