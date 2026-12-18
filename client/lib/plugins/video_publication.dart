import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class VideoPublicationException implements Exception {
  const VideoPublicationException(this.code);
  final String code;
  @override
  String toString() => 'VideoPublicationException($code)';
}

bool _digest(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

/// Private execution identity, never an imported reference or a saving grant.
class VideoPublicationIdentity {
  factory VideoPublicationIdentity.fromPrivateJson(Map<String, dynamic> json) {
    if (json.length != 2 ||
        !_digest(json['executionId']) ||
        !_digest(json['bindingSha256'])) {
      throw const FormatException('Invalid private publication identity');
    }
    return VideoPublicationIdentity(
      executionId: json['executionId'],
      bindingSha256: json['bindingSha256'],
    );
  }
  VideoPublicationIdentity({
    required this.executionId,
    required this.bindingSha256,
  }) {
    if (!_digest(executionId) || !_digest(bindingSha256)) {
      throw const FormatException('Invalid publication identity');
    }
  }
  final String executionId, bindingSha256;
  Map<String, dynamic> toPrivateJson() => {
    'executionId': executionId,
    'bindingSha256': bindingSha256,
  };
}

/// Persist this request in the private task journal BEFORE calling prepare.
/// Only host-owned, completely inspected local output is eligible. This class
/// does not establish source permission, media completeness or absence of DRM.
class VideoPublicationRequest {
  factory VideoPublicationRequest.fromPrivateJson(Map<String, dynamic> json) {
    if (json.length != 8 ||
        json['executionId'] is! String ||
        json['bindingSha256'] is! String ||
        json['path'] is! String ||
        json['displayName'] is! String ||
        json['mimeType'] is! String ||
        json['expectedBytes'] is! int ||
        json['sha256'] is! String ||
        !json.containsKey('sourceFolder') ||
        json['sourceFolder'] != null && json['sourceFolder'] is! String) {
      throw const FormatException('Invalid private publication request');
    }
    return VideoPublicationRequest(
      identity: VideoPublicationIdentity(
        executionId: json['executionId'],
        bindingSha256: json['bindingSha256'],
      ),
      path: json['path'],
      displayName: json['displayName'],
      mimeType: json['mimeType'],
      expectedBytes: json['expectedBytes'],
      sha256: json['sha256'],
      sourceFolder: json['sourceFolder'],
    );
  }
  VideoPublicationRequest({
    required this.identity,
    required this.path,
    required this.displayName,
    required this.mimeType,
    required this.expectedBytes,
    required this.sha256,
    this.sourceFolder,
  }) {
    if (path.isEmpty ||
        path.length > 4096 ||
        path.contains('\u0000') ||
        displayName.isEmpty ||
        displayName == '.' ||
        displayName == '..' ||
        utf8.encode(displayName).length > 180 ||
        RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(displayName) ||
        !{'video/mp4', 'video/webm', 'video/x-matroska'}.contains(mimeType) ||
        expectedBytes <= 0 ||
        expectedBytes > 9007199254740991 ||
        !_digest(sha256) ||
        sourceFolder != null &&
            !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(sourceFolder!)) {
      throw const FormatException('Invalid video publication request');
    }
  }
  final VideoPublicationIdentity identity;
  final String path, displayName, mimeType, sha256;
  final String? sourceFolder;
  final int expectedBytes;
  Map<String, dynamic> toPrivateJson() => {
    ...identity.toPrivateJson(),
    'path': path,
    'displayName': displayName,
    'mimeType': mimeType,
    'sourceFolder': sourceFolder,
    'expectedBytes': expectedBytes,
    'sha256': sha256,
  };
}

enum VideoPublicationPhase {
  absent,
  preparing,
  copying,
  prepared,
  publishing,
  published,
  acknowledged,
  cancelling,
  cancelled,
  unknown,
}

bool _mediaUri(Object? value) {
  if (value is! String) return false;
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'content' &&
      uri.authority == 'media' &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      RegExp(r'^/external_primary/video/media/[1-9][0-9]*$').hasMatch(uri.path);
}

class VideoPublicationReceipt {
  const VideoPublicationReceipt._(
    this.identity,
    this.phase,
    this.uri,
    this.reason,
  );
  final VideoPublicationIdentity identity;
  final VideoPublicationPhase phase;
  final String? uri, reason;
  bool get isPublished =>
      phase == VideoPublicationPhase.published ||
      phase == VideoPublicationPhase.acknowledged;

  factory VideoPublicationReceipt._read(
    Object? raw,
    VideoPublicationIdentity expected,
  ) {
    if (raw is! Map ||
        raw.length != 6 ||
        !raw.containsKey('uri') ||
        !raw.containsKey('reason') ||
        raw['schema'] != 1 ||
        raw['executionId'] != expected.executionId ||
        raw['bindingSha256'] != expected.bindingSha256 ||
        raw['phase'] is! String ||
        raw['uri'] != null && !_mediaUri(raw['uri']) ||
        raw['reason'] != null &&
            (raw['reason'] is! String ||
                !RegExp(r'^[a-z_]{1,64}$').hasMatch(raw['reason']))) {
      throw const FormatException('Invalid video publication receipt');
    }
    final phase = VideoPublicationPhase.values.byName(raw['phase']);
    if ({
          VideoPublicationPhase.prepared,
          VideoPublicationPhase.publishing,
          VideoPublicationPhase.published,
          VideoPublicationPhase.acknowledged,
        }.contains(phase) &&
        raw['uri'] == null) {
      throw const FormatException('Publication URI missing');
    }
    return VideoPublicationReceipt._(
      expected,
      phase,
      raw['uri'],
      raw['reason'],
    );
  }
}

/// Host-only bridge. isCurrent tracks the original private execution owner;
/// source/account permission is checked separately for prepare/public publish.
/// The caller persists receipts and holds inputs until native work settles.
/// A lost response is UNKNOWN: read back this identity, never create a new
/// execution to retry publication. Inputs are retained through queue commit.
class VideoPublicationBridge {
  VideoPublicationBridge({required this.isCurrent});
  final bool Function() isCurrent;
  bool _revoked = false;
  static const _channel = MethodChannel(
    'io.wowgallery.wowgallery/local_storage',
  );

  void _check() {
    if (_revoked || !isCurrent()) {
      _revoked = true;
      throw const VideoPublicationException('auth_changed');
    }
  }

  Future<Directory> stagingRoot() async {
    _check();
    Object? raw;
    try {
      raw = await _channel.invokeMethod<Object?>('videoPublicationRoot');
    } on MissingPluginException {
      _check();
      throw const VideoPublicationException('unsupported');
    } on PlatformException catch (error) {
      _check();
      if (error.code == 'unsupported_android') {
        throw const VideoPublicationException('unsupported');
      }
      throw const VideoPublicationException('unavailable');
    }
    _check();
    if (raw is! String || !raw.startsWith('/') || raw.contains('\u0000')) {
      throw const VideoPublicationException('protocol');
    }
    return Directory(raw);
  }

  Future<VideoPublicationReceipt> _call(
    String method,
    VideoPublicationIdentity identity,
    Map<String, dynamic> arguments,
  ) async {
    _check();
    Object? raw;
    try {
      raw = await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      _check();
      throw const VideoPublicationException('unsupported');
    } on PlatformException catch (error) {
      _check();
      if (error.code == 'unsupported_android') {
        throw const VideoPublicationException('unsupported');
      }
      return VideoPublicationReceipt._(
        identity,
        VideoPublicationPhase.unknown,
        null,
        'response_lost',
      );
    }
    _check();
    try {
      return VideoPublicationReceipt._read(raw, identity);
    } on FormatException {
      return VideoPublicationReceipt._(
        identity,
        VideoPublicationPhase.unknown,
        null,
        'protocol',
      );
    } on ArgumentError {
      return VideoPublicationReceipt._(
        identity,
        VideoPublicationPhase.unknown,
        null,
        'protocol',
      );
    }
  }

  Future<VideoPublicationReceipt> prepare(VideoPublicationRequest request) =>
      _call(
        'prepareVideoPublication',
        request.identity,
        request.toPrivateJson(),
      );
  Future<VideoPublicationReceipt> readback(VideoPublicationIdentity identity) =>
      _call('readVideoPublication', identity, identity.toPrivateJson());

  /// Match all original request fields before native journal reconciliation.
  /// This never prepares, publishes or deletes a MediaStore row.
  Future<VideoPublicationReceipt> readbackExact(
    VideoPublicationRequest request,
  ) => _call(
    'readExactVideoPublication',
    request.identity,
    request.toPrivateJson(),
  );
  Future<VideoPublicationReceipt> publish(VideoPublicationIdentity identity) =>
      _call('publishVideoPublication', identity, identity.toPrivateJson());

  /// Call only AFTER the queue has durably stored the published exact URI.
  /// An ack does not delete the input; workspace cleanup belongs to the queue.
  Future<VideoPublicationReceipt> acknowledge(
    VideoPublicationIdentity identity,
    String uri,
  ) {
    if (!_mediaUri(uri)) throw const FormatException('Invalid publication URI');
    return _call('ackVideoPublication', identity, {
      ...identity.toPrivateJson(),
      'uri': uri,
    });
  }

  /// Serializes behind native copying. Does not remove the local input or a
  /// durably acknowledged publication. Unknown ownership remains unresolved.
  Future<VideoPublicationReceipt> cancel(VideoPublicationIdentity identity) =>
      _call('cancelVideoPublication', identity, identity.toPrivateJson());

  /// Cancel only this exact original request. Native never deletes public rows.
  /// After an unknown response, read back the same request instead of resending.
  Future<VideoPublicationReceipt> cancelExact(
    VideoPublicationRequest request,
  ) => _call(
    'cancelExactVideoPublication',
    request.identity,
    request.toPrivateJson(),
  );
}
