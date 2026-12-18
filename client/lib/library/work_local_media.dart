import 'dart:convert';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Deterministic binding key for a downloaded/offlined local media entity
/// attached to a host library work asset.
String workLocalMediaKey(
  WorkRef work,
  String assetId, {
  String? variantId,
  String format = 'original',
}) => jsonEncode([work.instanceId, work.id, assetId, variantId ?? '', format]);

/// Extracts the numeric Android MediaStore row ID from a validated public
/// MediaStore content URI (images, video, or downloads).
String? extractMediaStoreId(String? localUri) {
  if (localUri == null || localUri.isEmpty) return null;
  final uri = Uri.tryParse(localUri);
  if (uri == null ||
      uri.scheme != 'content' ||
      uri.authority != 'media' ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final match = RegExp(
    r'^/(?:external|external_primary)/(?:images/media|video/media|downloads)/([0-9]+)$',
  ).firstMatch(uri.path);
  return match?.group(1);
}

String workLocalMediaKindFor(
  String mimeType, {
  String format = 'original',
  String quality = 'original',
}) {
  if (format == 'gif' || mimeType == 'image/gif' || quality == 'animation') {
    return 'animation';
  }
  if (mimeType.startsWith('video/')) return 'video';
  if (mimeType.startsWith('image/')) return 'image';
  return 'file';
}

/// Host-owned binding between a library work asset and its published local
/// Android MediaStore entity. Never stores remote URLs or credentials.
class WorkLocalMediaBinding {
  const WorkLocalMediaBinding({
    required this.id,
    required this.workRef,
    required this.assetId,
    this.variantId,
    this.quality = 'original',
    this.format = 'original',
    required this.mediaKind,
    required this.localUri,
    this.mediaStoreId,
    required this.displayName,
    required this.mimeType,
    this.sizeBytes,
    this.status = 'available',
    required this.savedAt,
  });

  factory WorkLocalMediaBinding.create({
    required WorkRef workRef,
    required String assetId,
    String? variantId,
    String quality = 'original',
    String format = 'original',
    required String localUri,
    required String displayName,
    required String mimeType,
    int? sizeBytes,
    String status = 'available',
    String? savedAt,
  }) => WorkLocalMediaBinding(
    id: workLocalMediaKey(
      workRef,
      assetId,
      variantId: variantId,
      format: format,
    ),
    workRef: workRef,
    assetId: assetId,
    variantId: variantId,
    quality: quality,
    format: format,
    mediaKind: workLocalMediaKindFor(
      mimeType,
      format: format,
      quality: quality,
    ),
    localUri: localUri,
    mediaStoreId: extractMediaStoreId(localUri),
    displayName: displayName,
    mimeType: mimeType,
    sizeBytes: sizeBytes,
    status: status,
    savedAt: savedAt ?? DateTime.now().toUtc().toIso8601String(),
  );

  final String id;
  final WorkRef workRef;
  final String assetId;
  final String? variantId;
  final String quality;
  final String format;
  final String mediaKind;
  final String localUri;
  final String? mediaStoreId;
  final String displayName;
  final String mimeType;
  final int? sizeBytes;
  final String status;
  final String savedAt;

  String get workRefKey => jsonEncode(workRef.toJson());
  bool get isAvailable => status == 'available';

  WorkLocalMediaBinding copyWith({
    String? localUri,
    String? mediaStoreId,
    String? displayName,
    String? mimeType,
    int? sizeBytes,
    String? status,
    String? savedAt,
  }) => WorkLocalMediaBinding(
    id: id,
    workRef: workRef,
    assetId: assetId,
    variantId: variantId,
    quality: quality,
    format: format,
    mediaKind: mediaKind,
    localUri: localUri ?? this.localUri,
    mediaStoreId: mediaStoreId ?? this.mediaStoreId,
    displayName: displayName ?? this.displayName,
    mimeType: mimeType ?? this.mimeType,
    sizeBytes: sizeBytes ?? this.sizeBytes,
    status: status ?? this.status,
    savedAt: savedAt ?? this.savedAt,
  );
}
