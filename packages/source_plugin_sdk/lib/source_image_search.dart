import 'dart:convert';
import 'dart:typed_data';

/// Host protocol ceilings, not a claim about any external service's quota.
abstract final class SourceImageSearchLimits {
  static const maxUploadBytes = 8 * 1024 * 1024;
  static const maxResponseBytes = 2 * 1024 * 1024;
  static const maxDimension = 8192;
  static const maxCandidates = 200;
  static const maxTextLength = 1024;
  static const maxCursorBytes = 4096;
  static const maxRetryAfterMs = 7 * 24 * 60 * 60 * 1000;
}

Never _invalidImageSearch() =>
    throw const FormatException('Invalid image search protocol');

int _imageSearchInt(Object? value, int minimum, int maximum) {
  if (value is! int || value < minimum || value > maximum)
    _invalidImageSearch();
  return value;
}

String _imageSearchText(Object? value, int maximum, {bool content = false}) {
  if (value is! String ||
      value.isEmpty ||
      value.length > maximum ||
      (!content && RegExp(r'[\x00-\x1f\x7f]').hasMatch(value))) {
    _invalidImageSearch();
  }
  return value;
}

Uri _imageSearchUrl(Object? value, {bool httpsOnly = false}) {
  final raw = _imageSearchText(value, 4096);
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.host.length > 253 ||
      uri.authority.contains('@') ||
      uri.hasFragment ||
      !(httpsOnly
          ? uri.scheme == 'https'
          : const {'http', 'https'}.contains(uri.scheme)) ||
      uri.port < 1 ||
      uri.port > 65535 ||
      RegExp(r'\s').hasMatch(uri.host)) {
    _invalidImageSearch();
  }
  return uri;
}

class SourceImageUploadTarget {
  SourceImageUploadTarget._(this.origin, this.path);
  factory SourceImageUploadTarget.fromJson(Map<String, dynamic> json) {
    final origin = _imageSearchUrl(json['origin'], httpsOnly: true);
    final path = _imageSearchText(json['path'], 512);
    final host = origin.host;
    final validHost = host.contains(':')
        ? RegExp(r'^[0-9a-fA-F:]+$').hasMatch(host)
        : host.split('.').every(
              (part) =>
                  RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$')
                      .hasMatch(part),
            );
    if (origin.hasQuery ||
        !const {'', '/'}.contains(origin.path) ||
        !validHost ||
        !RegExp(r'^/[A-Za-z0-9_./~-]*$').hasMatch(path) ||
        path.contains('//') ||
        path.split('/').any((part) => part == '.' || part == '..')) {
      _invalidImageSearch();
    }
    return SourceImageUploadTarget._(Uri.parse(origin.origin), path);
  }
  final Uri origin;
  final String path;
  bool accepts(Uri uri) =>
      uri.scheme == 'https' &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      !uri.authority.contains('@') &&
      !uri.hasFragment &&
      !uri.toString().split('?').first.contains('%') &&
      uri.origin == origin.origin &&
      uri.path == path;
  Map<String, dynamic> toJson() => {'origin': origin.toString(), 'path': path};
}

/// Signed provider information. Status is a publisher declaration, not a probe.
class SourceImageSearchProvider {
  SourceImageSearchProvider._(
    this.category,
    this.delivery,
    this.status,
    this.website,
    this.reasonKey,
    this.replacement,
    this.verifiedAt,
    this.requiredCredentials,
  );
  factory SourceImageSearchProvider.fromJson(Map<String, dynamic> json) {
    final category = json['category'],
        delivery = json['delivery'],
        status = json['status'];
    final replacement = json['replacement'], verifiedAt = json['verifiedAt'];
    final credentials = json['requiredCredentials'] ?? const [];
    if (credentials is! List ||
        credentials.length > 4 ||
        credentials.toSet().length != credentials.length ||
        credentials.any(
          (key) =>
              key is! String ||
              !RegExp(r'^[a-zA-Z][a-zA-Z0-9]{0,63}$').hasMatch(key),
        )) {
      _invalidImageSearch();
    }
    if (!const {
          'artwork',
          'general',
          'scene',
          'character',
        }.contains(category) ||
        !const {'structured', 'web'}.contains(delivery) ||
        !const {'pending', 'verified', 'web', 'deprecated'}.contains(status) ||
        replacement != null &&
            (replacement is! String ||
                !RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(replacement)) ||
        verifiedAt != null &&
            (verifiedAt is! String ||
                !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(verifiedAt)) ||
        status == 'verified' && verifiedAt == null) _invalidImageSearch();
    return SourceImageSearchProvider._(
      category as String,
      delivery as String,
      status as String,
      _imageSearchUrl(json['website'], httpsOnly: true),
      json['reasonKey'] == null
          ? null
          : _imageSearchText(json['reasonKey'], 128),
      replacement as String?,
      verifiedAt as String?,
      List<String>.unmodifiable(credentials),
    );
  }
  final String category, delivery, status;
  final Uri website;
  final List<String> requiredCredentials;
  final String? reasonKey, replacement, verifiedAt;
  bool get structuredEnabled =>
      delivery == 'structured' && status == 'verified';
  Map<String, dynamic> toJson() => {
        'category': category,
        'delivery': delivery,
        'status': status,
        'website': website.toString(),
        if (requiredCredentials.isNotEmpty)
          'requiredCredentials': requiredCredentials,
        if (reasonKey != null) 'reasonKey': reasonKey,
        if (replacement != null) 'replacement': replacement,
        if (verifiedAt != null) 'verifiedAt': verifiedAt,
      };
}

/// Optional service declaration. It contains no source-media identity or grants.
class SourceImageSearchDescription {
  SourceImageSearchDescription._(
    this.acceptedMimeTypes,
    this.maxBytes,
    this.maxWidth,
    this.maxHeight,
    this.minIntervalMs,
    this.uploadTargets,
    this.uploadModes,
    this.paginationMode,
    this.continuationTargets,
    this.resultTargets,
    this.preflightTargets,
  );
  factory SourceImageSearchDescription.fromJson(Map<String, dynamic> json) {
    final mimes = json['acceptedMimeTypes'];
    final targets = json['uploadTargets'];
    final modes = json['uploadModes'] ?? const ['multipart'];
    final continuation = json['continuationTargets'] ?? targets;
    final resultTargets = json['resultTargets'] ?? const [];
    final preflightTargets = json['preflightTargets'] ?? const [];
    if (preflightTargets is! List ||
        preflightTargets.length > 4 ||
        preflightTargets.any((v) => v is! Map<String, dynamic>))
      _invalidImageSearch();
    if (resultTargets is! List ||
        resultTargets.length > 4 ||
        resultTargets.any((v) => v is! Map<String, dynamic>))
      _invalidImageSearch();
    if (continuation is! List ||
        continuation.isEmpty ||
        continuation.length > 4 ||
        continuation.any((v) => v is! Map<String, dynamic>))
      _invalidImageSearch();
    final paginationMode = json['paginationMode'] ?? 'continuation';
    if (!const {'none', 'continuation', 'resubmit'}.contains(paginationMode)) {
      _invalidImageSearch();
    }
    if (modes is! List ||
        modes.isEmpty ||
        modes.length > 3 ||
        modes.toSet().length != modes.length ||
        modes.any(
          (value) =>
              !const {'multipart', 'jsonBase64', 'formBase64'}.contains(value),
        )) {
      _invalidImageSearch();
    }
    if (mimes is! List ||
        mimes.isEmpty ||
        mimes.length > 2 ||
        mimes.any(
          (value) => !const {'image/jpeg', 'image/png'}.contains(value),
        ) ||
        mimes.toSet().length != mimes.length ||
        targets is! List ||
        targets.isEmpty ||
        targets.length > 4 ||
        targets.any((target) => target is! Map<String, dynamic>)) {
      _invalidImageSearch();
    }
    final parsed = targets
        .map(
          (target) =>
              SourceImageUploadTarget.fromJson(target as Map<String, dynamic>),
        )
        .toList();
    if (parsed
            .map((target) => '${target.origin}${target.path}')
            .toSet()
            .length !=
        parsed.length) {
      _invalidImageSearch();
    }
    return SourceImageSearchDescription._(
      List.unmodifiable(mimes.cast<String>()),
      _imageSearchInt(
        json['maxBytes'],
        1,
        SourceImageSearchLimits.maxUploadBytes,
      ),
      _imageSearchInt(
        json['maxWidth'],
        1,
        SourceImageSearchLimits.maxDimension,
      ),
      _imageSearchInt(
        json['maxHeight'],
        1,
        SourceImageSearchLimits.maxDimension,
      ),
      _imageSearchInt(json['minIntervalMs'] ?? 0, 0, 24 * 60 * 60 * 1000),
      List.unmodifiable(parsed),
      List<String>.unmodifiable(modes),
      paginationMode as String,
      List.unmodifiable(
        continuation.map(
          (v) => SourceImageUploadTarget.fromJson(v as Map<String, dynamic>),
        ),
      ),
      List.unmodifiable(
        resultTargets.map(
          (v) => SourceImageUploadTarget.fromJson(v as Map<String, dynamic>),
        ),
      ),
      List.unmodifiable(
        preflightTargets.map(
          (v) => SourceImageUploadTarget.fromJson(v as Map<String, dynamic>),
        ),
      ),
    );
  }
  final List<String> acceptedMimeTypes;
  final int maxBytes, maxWidth, maxHeight, minIntervalMs;
  final List<SourceImageUploadTarget> uploadTargets;
  final List<SourceImageUploadTarget> continuationTargets;
  final List<SourceImageUploadTarget> resultTargets;
  final List<SourceImageUploadTarget> preflightTargets;
  final List<String> uploadModes;

  /// Legacy declarations default to continuation; new providers declare none.
  final String paginationMode;
}

class SourceImageSearchScore {
  SourceImageSearchScore._(this.value, this.label);
  factory SourceImageSearchScore.fromJson(Map<String, dynamic> json) {
    final value = json['value'];
    if (value is! num || !value.isFinite) _invalidImageSearch();
    return SourceImageSearchScore._(
      value,
      _imageSearchText(json['label'], 128),
    );
  }
  final num value;
  final String label;
}

class SourceImageSearchThumbnail {
  SourceImageSearchThumbnail._(
    this.url,
    this.inlineBytes,
    this.width,
    this.height,
  );
  factory SourceImageSearchThumbnail.fromJson(Map<String, dynamic> json) {
    final encoded = json['base64'];
    if ((json['url'] == null) == (encoded == null)) _invalidImageSearch();
    Uint8List? bytes;
    if (encoded != null) {
      if (encoded is! String || encoded.length > 174764) _invalidImageSearch();
      bytes = base64Decode(encoded);
      if (bytes.isEmpty || bytes.length > 128 * 1024) _invalidImageSearch();
      bytes = bytes.asUnmodifiableView();
    }
    return SourceImageSearchThumbnail._(
      json['url'] == null
          ? null
          : _imageSearchUrl(json['url'], httpsOnly: true),
      bytes,
      json['width'] == null
          ? null
          : _imageSearchInt(
              json['width'],
              1,
              SourceImageSearchLimits.maxDimension,
            ),
      json['height'] == null
          ? null
          : _imageSearchInt(
              json['height'],
              1,
              SourceImageSearchLimits.maxDimension,
            ),
    );
  }
  final Uri? url;
  final Uint8List? inlineBytes;
  final int? width, height;
}

class SourceImageSearchCharacter {
  SourceImageSearchCharacter._(
    this.name,
    this.work,
    this.notConfident,
    this.box,
  );
  factory SourceImageSearchCharacter.fromJson(Map<String, dynamic> json) {
    final uncertain = json['notConfident'], box = json['box'];
    if (uncertain != null && uncertain is! bool ||
        box != null &&
            (box is! List ||
                box.length != 4 ||
                box.any(
                  (value) =>
                      value is! num ||
                      !value.isFinite ||
                      value < 0 ||
                      value > 1,
                ))) {
      _invalidImageSearch();
    }
    if (box is List && (box[2] <= box[0] || box[3] <= box[1])) {
      _invalidImageSearch();
    }
    return SourceImageSearchCharacter._(
      _imageSearchText(json['name'], 256, content: true),
      json['work'] == null
          ? null
          : _imageSearchText(json['work'], 1024, content: true),
      uncertain as bool?,
      box == null ? null : List<num>.unmodifiable(box as List),
    );
  }
  final String name;
  final String? work;
  final bool? notConfident;
  final List<num>? box;
}

class SourceImageSearchScene {
  SourceImageSearchScene._(
    this.episode,
    this.fromSeconds,
    this.toSeconds,
    this.episodeStart,
    this.episodeEnd,
  );
  factory SourceImageSearchScene.fromJson(Map<String, dynamic> json) {
    final start = json['fromSeconds'], end = json['toSeconds'];
    final episodeStart = json['episodeStart'], episodeEnd = json['episodeEnd'];
    if ((episodeStart == null) != (episodeEnd == null) ||
        episodeStart != null &&
            (episodeStart is! int ||
                episodeStart < 1 ||
                episodeEnd is! int ||
                episodeEnd < episodeStart)) {
      _invalidImageSearch();
    }
    for (final value in [start, end]) {
      if (value != null &&
          (value is! num || !value.isFinite || value < 0 || value > 86400)) {
        _invalidImageSearch();
      }
    }
    if (start is num && end is num && end < start) _invalidImageSearch();
    return SourceImageSearchScene._(
      json['episode'] == null
          ? null
          : _imageSearchText(json['episode'], 128, content: true),
      start as num?,
      end as num?,
      episodeStart as int?,
      episodeEnd as int?,
    );
  }
  final String? episode;

  /// Actual episode range supplied by the service, distinct from filename parsing.
  final int? episodeStart, episodeEnd;
  final num? fromSeconds, toSeconds;
}

class SourceImageSearchHit {
  SourceImageSearchHit._(
    this.id,
    this.sourceUrl,
    this.page,
    this.title,
    this.creator,
    this.score,
    this.thumbnail, {
    this.kind = 'work',
    this.matchKind,
    this.character,
    this.scene,
    this.imageUrl,
    this.indexedAt,
  });
  factory SourceImageSearchHit.fromJson(Map<String, dynamic> json) {
    final score = json['score'];
    final thumbnail = json['thumbnail'];
    final kind = json['kind'] ?? 'work';
    if (!const {'work', 'image', 'scene', 'character'}.contains(kind) ||
        kind == 'work' && json['sourceUrl'] == null ||
        kind == 'image' && json['imageUrl'] == null ||
        kind == 'character' && json['character'] is! Map<String, dynamic> ||
        kind == 'scene' && json['scene'] is! Map<String, dynamic> ||
        kind != 'character' && json['character'] != null ||
        kind != 'scene' && json['scene'] != null) _invalidImageSearch();
    if (score != null && score is! Map<String, dynamic> ||
        thumbnail != null && thumbnail is! Map<String, dynamic>)
      _invalidImageSearch();
    return SourceImageSearchHit._(
      _imageSearchText(json['id'], 128),
      json['sourceUrl'] == null ? null : _imageSearchUrl(json['sourceUrl']),
      json['page'] == null ? null : _imageSearchInt(json['page'], 0, 100000),
      json['title'] == null
          ? null
          : _imageSearchText(
              json['title'],
              SourceImageSearchLimits.maxTextLength,
              content: true,
            ),
      json['creator'] == null
          ? null
          : _imageSearchText(json['creator'], 256, content: true),
      score == null
          ? null
          : SourceImageSearchScore.fromJson(score as Map<String, dynamic>),
      thumbnail == null
          ? null
          : SourceImageSearchThumbnail.fromJson(
              thumbnail as Map<String, dynamic>,
            ),
      kind: kind as String,
      matchKind: json['matchKind'] == null
          ? null
          : _imageSearchText(json['matchKind'], 128, content: true),
      character: kind == 'character'
          ? SourceImageSearchCharacter.fromJson(
              json['character'] as Map<String, dynamic>,
            )
          : null,
      scene: kind == 'scene'
          ? SourceImageSearchScene.fromJson(
              json['scene'] as Map<String, dynamic>,
            )
          : null,
      imageUrl:
          json['imageUrl'] == null ? null : _imageSearchUrl(json['imageUrl']),
      indexedAt: json['indexedAt'] == null
          ? null
          : _imageSearchText(json['indexedAt'], 64),
    );
  }
  final String id;
  final Uri? sourceUrl;
  final String kind;
  final String? matchKind;
  final SourceImageSearchCharacter? character;
  final SourceImageSearchScene? scene;
  final Uri? imageUrl;
  final String? indexedAt;

  /// Explicit zero-based asset page; null stays unknown and is not deduplicated.
  final int? page;
  final String? title, creator;
  final SourceImageSearchScore? score;
  final SourceImageSearchThumbnail? thumbnail;
  String? get mergeKey =>
      kind != 'work' || page == null ? null : '$sourceUrl#$page';
}

Object? _imageSearchCursor(Object? input) {
  var nodes = 0;
  Object? copy(Object? value, int depth) {
    if (++nodes > 128 || depth > 6) _invalidImageSearch();
    if (value == null || value is bool) return value;
    if (value is num) {
      if (!value.isFinite) _invalidImageSearch();
      return value;
    }
    if (value is String) {
      if (value.length > SourceImageSearchLimits.maxCursorBytes)
        _invalidImageSearch();
      return value;
    }
    if (value is List && value.length <= 128) {
      return List<Object?>.unmodifiable(
        value.map((item) => copy(item, depth + 1)),
      );
    }
    if (value is Map<String, dynamic> && value.length <= 64) {
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          _imageSearchText(entry.key, 128): copy(entry.value, depth + 1),
      });
    }
    _invalidImageSearch();
  }

  final result = copy(input, 0);
  if (utf8.encode(jsonEncode(result)).length >
      SourceImageSearchLimits.maxCursorBytes) _invalidImageSearch();
  return result;
}

class SourceImageSearchPage {
  SourceImageSearchPage._(this.candidates, this.cursor, this.retryAfterMs);
  factory SourceImageSearchPage.fromJson(Map<String, dynamic> json) {
    final candidates = json['candidates'];
    if (candidates is! List ||
        candidates.length > SourceImageSearchLimits.maxCandidates ||
        candidates.any((hit) => hit is! Map<String, dynamic>))
      _invalidImageSearch();
    final parsed = candidates
        .map(
          (hit) => SourceImageSearchHit.fromJson(hit as Map<String, dynamic>),
        )
        .toList();
    if (parsed.map((hit) => hit.id).toSet().length != parsed.length)
      _invalidImageSearch();
    return SourceImageSearchPage._(
      List.unmodifiable(parsed),
      _imageSearchCursor(json['cursor']),
      json['retryAfterMs'] == null
          ? null
          : _imageSearchInt(
              json['retryAfterMs'],
              0,
              SourceImageSearchLimits.maxRetryAfterMs,
            ),
    );
  }
  final List<SourceImageSearchHit> candidates;
  final Object? cursor;
  final int? retryAfterMs;
}
