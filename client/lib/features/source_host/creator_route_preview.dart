import 'dart:io';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/source_registry.dart';

/// Shared decode width for circular creator avatars across list cards, work
/// detail rows, and creator headers. Decoding at header resolution (~80dp)
/// instead of the generic 600px thumbnail cap cuts memory ~6x while letting
/// source and target `CreatorAvatarHero` widgets share one `ImageCache` entry.
int creatorAvatarDecodeWidth(BuildContext context, {double size = 80}) {
  final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 4.0);
  return (size * dpr).round().clamp(128, 384);
}

/// Builds a pure, stateless visual node for `CreatorAvatarHero` flight shuttles.
///
/// Never mounts a live `SourceImage`, `FutureBuilder`, `CacheLease`, or async
/// RPC inside the Hero overlay — preventing mid-flight rebuilds and jank.
Widget buildCreatorAvatarShuttle(
  BuildContext context, {
  required SourceRegistry? registry,
  required AssetRef ref,
  required Map<String, dynamic>? hint,
  required double size,
}) {
  final cached = registry?.peekCachedMediaSync(ref, hint: hint);
  final placeholder = ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Center(child: Icon(Icons.person_outline, size: size * 0.52)),
  );
  if (cached == null) return RepaintBoundary(child: placeholder);
  return RepaintBoundary(
    child: Image(
      image: ResizeImage.resizeIfNeeded(
        creatorAvatarDecodeWidth(context),
        null,
        FileImage(cached),
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => placeholder,
    ),
  );
}

/// Detached, frame-0 snapshot handed from creator rows / cards to
/// `SourceCreator` via route `extra` so the destination `CreatorAvatarHero`
/// and header exist immediately on push frame 0 instead of flashing a spinner.
class CreatorRoutePreview {
  const CreatorRoutePreview({
    required this.ref,
    this.displayName,
    this.avatarUrl,
    this.avatarResource,
    this.backgroundUrl,
    this.backgroundResource,
    this.cachedAvatarFile,
    this.sessionContext,
  });

  final CreatorRef ref;
  final String? displayName;
  final String? avatarUrl;
  final Map<String, dynamic>? avatarResource;
  final String? backgroundUrl;
  final Map<String, dynamic>? backgroundResource;
  final File? cachedAvatarFile;
  final String? sessionContext;

  bool get hasAvatar =>
      (avatarUrl != null && avatarUrl!.trim().isNotEmpty) ||
      (avatarResource != null && avatarResource!.isNotEmpty);

  bool get hasBackground =>
      (backgroundUrl != null && backgroundUrl!.trim().isNotEmpty) ||
      (backgroundResource != null && backgroundResource!.isNotEmpty);

  bool matches(CreatorRef target, {String? currentSessionContext}) {
    if (ref.instanceId != target.instanceId || ref.id != target.id) {
      return false;
    }
    if (sessionContext != null &&
        currentSessionContext != null &&
        sessionContext != currentSessionContext) {
      return false;
    }
    return true;
  }

  Map<String, dynamic> toPreviewCreatorMap() => {
    'id': ref.id,
    if (displayName != null) 'displayName': displayName,
    if (displayName != null) 'name': displayName,
    if (avatarUrl != null) 'avatarUrl': avatarUrl,
    if (avatarResource != null) 'avatarResource': {...avatarResource!},
    if (backgroundUrl != null) 'backgroundUrl': backgroundUrl,
    if (backgroundResource != null)
      'backgroundResource': {...backgroundResource!},
  };

  static Map<String, dynamic>? _buildHint(
    String? url,
    Map<String, dynamic>? resource,
  ) {
    if (resource != null && resource.isNotEmpty) return {...resource};
    if (url != null && url.startsWith('http')) {
      return {'kind': 'http', 'locator': url};
    }
    return null;
  }

  static CreatorRoutePreview capture({
    required SourceRegistry? registry,
    required CreatorRef ref,
    required Map<String, dynamic> creator,
    WorkRef? fallbackWorkRef,
  }) {
    final rawName = creator['displayName'] ?? creator['name'];
    final displayName = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : null;
    final rawAvatarUrl = creator['avatarUrl'];
    final avatarUrl = rawAvatarUrl is String && rawAvatarUrl.trim().isNotEmpty
        ? rawAvatarUrl.trim()
        : null;
    final rawAvatarRes = jsonMap(creator['avatarResource']);
    final avatarResource = rawAvatarRes.isEmpty
        ? null
        : Map<String, dynamic>.from(rawAvatarRes);
    final rawBgUrl = creator['backgroundUrl'];
    final backgroundUrl = rawBgUrl is String && rawBgUrl.trim().isNotEmpty
        ? rawBgUrl.trim()
        : null;
    final rawBgRes = jsonMap(creator['backgroundResource']);
    final backgroundResource = rawBgRes.isEmpty
        ? null
        : Map<String, dynamic>.from(rawBgRes);

    String? sessionContext;
    File? cachedAvatarFile;
    if (registry != null && ref.instanceId.isNotEmpty) {
      sessionContext = registry.browseSessionContext(ref.instanceId);
      final hint = _buildHint(avatarUrl, avatarResource);
      if (ref.id.isNotEmpty) {
        cachedAvatarFile = registry.peekCachedMediaSync(
          AssetRef(ref, 'avatar', quality: 'thumbnail'),
          hint: hint,
        );
      }
      if (cachedAvatarFile == null && fallbackWorkRef != null) {
        cachedAvatarFile = registry.peekCachedMediaSync(
          AssetRef(fallbackWorkRef, 'avatar', quality: 'thumbnail'),
          hint: hint,
        );
      }
    }

    return CreatorRoutePreview(
      ref: ref,
      displayName: displayName,
      avatarUrl: avatarUrl,
      avatarResource: avatarResource,
      backgroundUrl: backgroundUrl,
      backgroundResource: backgroundResource,
      cachedAvatarFile: cachedAvatarFile,
      sessionContext: sessionContext,
    );
  }
}
