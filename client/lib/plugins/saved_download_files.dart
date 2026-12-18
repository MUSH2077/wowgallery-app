import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:photo_manager/photo_manager.dart';

import 'platform_bridge.dart';
import 'source_downloads.dart';

typedef SavedDownloadThumbnail = ({Uint8List? bytes, bool needsMediaAccess});
typedef OwnedMediaDeleteResult = ({
  List<String> deleted,
  List<String> skipped,
  List<String> failed,
});
typedef StagedSavedMedia = ({
  String token,
  String path,
  String mimeType,
  String fileName,
});

/// Host-only file intents. Records never authorize remote URLs or arbitrary
/// local paths; Android also checks MediaStore ownership and readability.
class SavedDownloadFiles {
  const SavedDownloadFiles({this.shareFile});
  final Future<ShareResult> Function(ShareParams)? shareFile;

  static bool supportedUri(String? value) {
    final uri = Uri.tryParse(value ?? '');
    return uri != null &&
        uri.scheme == 'content' &&
        uri.authority == 'media' &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        RegExp(
          r'^/(external|external_primary)/(images/media|video/media|downloads)/[0-9]+$',
        ).hasMatch(uri.path);
  }

  /// Deletes only validated MediaStore URIs owned by this application.
  /// Unowned or unreadable URIs are reported in [skipped] / [failed].
  Future<OwnedMediaDeleteResult> deleteOwnedMedia(Iterable<String> uris) async {
    final valid = uris.where(supportedUri).toSet().toList();
    if (valid.isEmpty) {
      return (
        deleted: const <String>[],
        skipped: const <String>[],
        failed: const <String>[],
      );
    }
    try {
      final raw = await sourcePlatformChannel.invokeMapMethod<String, dynamic>(
        'deleteOwnedSavedMedia',
        {'uris': valid},
      );
      List<String> listOf(String key) =>
          (raw?[key] as List? ?? const []).map((e) => '$e').toList();
      return (
        deleted: listOf('deleted'),
        skipped: listOf('skipped'),
        failed: listOf('failed'),
      );
    } on MissingPluginException {
      return (
        deleted: const <String>[],
        skipped: valid,
        failed: const <String>[],
      );
    }
  }

  /// Stages a readable MediaStore file for in-app viewing without leaving the
  /// host. Call [releaseStaged] when the viewer no longer needs the file.
  Future<StagedSavedMedia?> stageForInAppViewer(String? localUri) async {
    if (!supportedUri(localUri)) return null;
    try {
      final raw = await sourcePlatformChannel.invokeMapMethod<String, dynamic>(
        'stageSavedDownloadForViewer',
        {'uri': localUri},
      );
      final token = raw?['token'] as String?;
      final path = raw?['path'] as String?;
      if (token == null || path == null) return null;
      return (
        token: token,
        path: path,
        mimeType: raw?['mime'] as String? ?? 'application/octet-stream',
        fileName: raw?['name'] as String? ?? 'media',
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> releaseStaged(String token) async {
    try {
      await sourcePlatformChannel.invokeMethod<void>('releaseSavedDownload', {
        'token': token,
      });
    } on MissingPluginException {
      // Non-Android test environments do not register native staging.
    }
  }

  /// Requests a bounded thumbnail of the recorded local URI. The extra
  /// metadata lets Android validate a readable legacy row with no owner.
  Future<SavedDownloadThumbnail> thumbnail(SourceDownload task) async {
    const unavailable = (bytes: null, needsMediaAccess: false);
    if (task.status != 'completed' ||
        !supportedUri(task.localUri) ||
        !(task.mimeType.startsWith('image/') ||
            task.mimeType.startsWith('video/'))) {
      return unavailable;
    }
    try {
      final bytes = await sourcePlatformChannel
          .invokeMethod<Uint8List>('thumbnailSavedDownload', {
            'uri': task.localUri,
            'displayName': task.fileName,
            'mimeType': task.mimeType,
          });
      return (bytes: bytes, needsMediaAccess: false);
    } on PlatformException catch (error) {
      return (
        bytes: null,
        needsMediaAccess: error.code == 'saved_thumbnail_access',
      );
    } on MissingPluginException {
      return unavailable;
    }
  }

  /// Uses the system's scoped media-access prompt after a user action.
  Future<void> requestThumbnailAccess(SourceDownload task) async {
    final type = task.mimeType.startsWith('video/')
        ? RequestType.video
        : RequestType.image;
    final option = PermissionRequestOption(
      androidPermission: AndroidPermission(type: type, mediaLocation: false),
    );
    final current = await PhotoManager.getPermissionState(
      requestOption: option,
    );
    if (current == PermissionState.limited) {
      await PhotoManager.presentLimited(type: type);
    } else {
      await requestHostVisualMediaPermission(type);
    }
  }

  Future<String> perform(
    SourceDownload task, {
    required bool share,
    required bool Function() current,
    Rect? origin,
  }) async {
    if (task.status != 'completed' || !supportedUri(task.localUri)) {
      throw PlatformException(code: 'saved_file_unsupported');
    }
    if (!current()) return 'stale';
    if (!share) {
      final token = await sourcePlatformChannel.invokeMethod<String>(
        'prepareSavedDownloadOpen',
        {'uri': task.localUri},
      );
      if (token == null) {
        throw PlatformException(code: 'saved_file_unavailable');
      }
      try {
        if (!current()) return 'stale';
        await sourcePlatformChannel.invokeMethod<void>('openSavedDownload', {
          'token': token,
        });
        return 'opened';
      } finally {
        await sourcePlatformChannel.invokeMethod<void>('releaseSavedDownload', {
          'token': token,
        });
      }
    }
    final staged = await sourcePlatformChannel.invokeMapMethod<String, dynamic>(
      'stageSavedDownload',
      {'uri': task.localUri},
    );
    final token = staged?['token'] as String?;
    if (token == null) {
      throw PlatformException(code: 'saved_file_unavailable');
    }
    try {
      if (!current()) return 'stale';
      // share_plus copies this input to its own FileProvider cache before
      // handing it off. Releasing our staging copy never revokes that copy.
      final result = await (shareFile ?? SharePlus.instance.share)(
        ShareParams(
          files: [
            XFile(
              staged!['path'] as String,
              mimeType: staged['mime'] as String,
            ),
          ],
          fileNameOverrides: [staged['name'] as String],
          sharePositionOrigin: origin,
        ),
      );
      return switch (result.status) {
        ShareResultStatus.success => 'shared',
        ShareResultStatus.dismissed => 'cancelled',
        ShareResultStatus.unavailable => 'unknown',
      };
    } catch (_) {
      // Receiver/plugin failures may contain a private staging path. Keep
      // those details inside the host rather than rendering them in the UI.
      throw PlatformException(code: 'saved_file_unavailable');
    } finally {
      await sourcePlatformChannel.invokeMethod<void>('releaseSavedDownload', {
        'token': token,
      });
    }
  }
}
