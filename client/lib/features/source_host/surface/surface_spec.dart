/// Declarative Independent Surface protocol parser & validator (T-08).
/// Mirrors `schemas/surface.schema.json` with strict node/depth ceilings
/// and non-crashing graceful degradation for unknown node types.
library;

const int kSurfaceMaxNodes = 500;
const int kSurfaceMaxDepth = 8;

enum SurfaceSemanticTone {
  normal('default'),
  accent('accent'),
  muted('muted'),
  danger('danger');

  const SurfaceSemanticTone(this.wireName);
  final String wireName;

  static SurfaceSemanticTone parse(Object? raw) => switch (raw) {
    'accent' => SurfaceSemanticTone.accent,
    'muted' => SurfaceSemanticTone.muted,
    'danger' => SurfaceSemanticTone.danger,
    _ => SurfaceSemanticTone.normal,
  };
}

class SurfaceImageRef {
  const SurfaceImageRef({
    required this.url,
    this.headers = const {},
    this.aspectRatio,
  });

  final String url;
  final Map<String, String> headers;
  final double? aspectRatio;

  static SurfaceImageRef? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString() ?? '';
    if (url.isEmpty) return null;
    final headersRaw = raw['headers'];
    final headers = headersRaw is Map
        ? {
            for (final e in headersRaw.entries)
              e.key.toString(): e.value.toString(),
          }
        : const <String, String>{};
    final ar = (raw['aspectRatio'] as num?)?.toDouble();
    return SurfaceImageRef(
      url: url,
      headers: headers,
      aspectRatio: ar?.clamp(0.25, 4.0),
    );
  }
}

class SurfacePagination {
  const SurfacePagination({
    required this.hasMore,
    this.cursor,
    this.event = 'load_more',
  });

  final bool hasMore;
  final String? cursor;
  final String event;

  static SurfacePagination? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return SurfacePagination(
      hasMore: raw['hasMore'] == true,
      cursor: raw['cursor']?.toString(),
      event: raw['event']?.toString() ?? 'load_more',
    );
  }
}

class SurfaceActionSpec {
  const SurfaceActionSpec({
    required this.type,
    this.itemId,
    this.mediaType,
    this.title,
    this.chapterId,
    this.episodeId,
    this.surfaceId,
    this.params = const {},
    this.event,
    this.payload = const {},
    this.url,
    this.cookieOrigins = const [],
    this.message,
    this.confirmLabel,
    this.tone = SurfaceSemanticTone.normal,
    this.onConfirm,
  });

  final String type;
  final String? itemId;
  final String? mediaType;
  final String? title;
  final String? chapterId;
  final String? episodeId;
  final String? surfaceId;
  final Map<String, dynamic> params;
  final String? event;
  final Map<String, dynamic> payload;
  final String? url;
  final List<String> cookieOrigins;
  final String? message;
  final String? confirmLabel;
  final SurfaceSemanticTone tone;
  final SurfaceActionSpec? onConfirm;

  static const Set<String> allowedTypes = {
    'open_detail',
    'open_reader',
    'open_player',
    'navigate_surface',
    'dispatch',
    'open_web_auth',
    'toast',
    'confirm',
  };

  static SurfaceActionSpec? tryParse(
    Object? raw,
    List<String> warnings, {
    int depth = 0,
  }) {
    if (raw is! Map) return null;
    final type = raw['type']?.toString() ?? '';
    if (!allowedTypes.contains(type)) {
      warnings.add('Ignored unknown surface action type "$type"');
      return null;
    }
    if (type == 'open_web_auth') {
      final url = raw['url']?.toString() ?? '';
      if (!url.startsWith('https://')) {
        warnings.add('Rejected non-HTTPS open_web_auth URL');
        return null;
      }
    }
    SurfaceActionSpec? nested;
    if (type == 'confirm') {
      if (depth >= 2) {
        warnings.add('Rejected deeply nested confirm action');
        return null;
      }
      nested = tryParse(raw['onConfirm'], warnings, depth: depth + 1);
      if (nested == null) return null;
    }
    return SurfaceActionSpec(
      type: type,
      itemId: raw['itemId']?.toString(),
      mediaType: raw['mediaType']?.toString(),
      title: raw['title']?.toString(),
      chapterId: raw['chapterId']?.toString(),
      episodeId: raw['episodeId']?.toString(),
      surfaceId: raw['surfaceId']?.toString(),
      params: raw['params'] is Map
          ? Map<String, dynamic>.from(raw['params'] as Map)
          : const {},
      event: raw['event']?.toString(),
      payload: raw['payload'] is Map
          ? Map<String, dynamic>.from(raw['payload'] as Map)
          : const {},
      url: raw['url']?.toString(),
      cookieOrigins: raw['cookieOrigins'] is List
          ? (raw['cookieOrigins'] as List).map((e) => e.toString()).toList()
          : const [],
      message: raw['message']?.toString(),
      confirmLabel: raw['confirmLabel']?.toString(),
      tone: SurfaceSemanticTone.parse(raw['tone']),
      onConfirm: nested,
    );
  }
}

class SurfaceMediaCardSpec {
  const SurfaceMediaCardSpec({
    required this.itemId,
    required this.title,
    this.id,
    this.subtitle,
    this.cover,
    this.badge,
    this.tone = SurfaceSemanticTone.normal,
    this.progress,
    this.onTap,
  });

  final String? id;
  final String itemId;
  final String title;
  final String? subtitle;
  final SurfaceImageRef? cover;
  final String? badge;
  final SurfaceSemanticTone tone;
  final double? progress;
  final SurfaceActionSpec? onTap;

  static SurfaceMediaCardSpec? tryParse(Object? raw, List<String> warnings) {
    if (raw is! Map) return null;
    final itemId = raw['itemId']?.toString() ?? '';
    final title = raw['title']?.toString() ?? '';
    if (itemId.isEmpty || title.isEmpty) {
      warnings.add('Skipped media_card missing itemId or title');
      return null;
    }
    return SurfaceMediaCardSpec(
      id: raw['id']?.toString(),
      itemId: itemId,
      title: title,
      subtitle: raw['subtitle']?.toString(),
      cover: SurfaceImageRef.tryParse(raw['cover']),
      badge: raw['badge']?.toString(),
      tone: SurfaceSemanticTone.parse(raw['tone']),
      progress: (raw['progress'] as num?)?.toDouble().clamp(0.0, 1.0),
      onTap: SurfaceActionSpec.tryParse(raw['onTap'], warnings),
    );
  }
}

class SurfaceNodeSpec {
  const SurfaceNodeSpec({
    required this.type,
    this.id,
    this.raw = const {},
    this.child,
    this.items = const [],
    this.pagination,
    this.primaryAction,
    this.moreAction,
    this.onChange,
    this.onSubmit,
    this.onAction,
  });

  final String type;
  final String? id;
  final Map<String, dynamic> raw;
  final SurfaceNodeSpec? child;
  final List<SurfaceMediaCardSpec> items;
  final SurfacePagination? pagination;
  final SurfaceActionSpec? primaryAction;
  final SurfaceActionSpec? moreAction;
  final SurfaceActionSpec? onChange;
  final SurfaceActionSpec? onSubmit;
  final SurfaceActionSpec? onAction;

  SurfaceNodeSpec copyWithItems(
    List<SurfaceMediaCardSpec> nextItems,
    SurfacePagination? nextPagination,
  ) {
    return SurfaceNodeSpec(
      type: type,
      id: id,
      raw: raw,
      child: child,
      items: nextItems,
      pagination: nextPagination ?? pagination,
      primaryAction: primaryAction,
      moreAction: moreAction,
      onChange: onChange,
      onSubmit: onSubmit,
      onAction: onAction,
    );
  }
}

class SurfaceViewSpec {
  const SurfaceViewSpec({
    required this.title,
    required this.body,
    this.subtitle,
    this.compact = false,
    this.refreshable = true,
    this.header,
    this.state = const {},
  });

  final String title;
  final String? subtitle;
  final bool compact;
  final bool refreshable;
  final SurfaceNodeSpec? header;
  final List<SurfaceNodeSpec> body;
  final Map<String, dynamic> state;

  SurfaceViewSpec appendItemsToTarget(
    String targetId,
    List<SurfaceMediaCardSpec> extraItems,
    SurfacePagination? nextPagination,
  ) {
    SurfaceNodeSpec updateNode(SurfaceNodeSpec node) {
      if (node.id == targetId) {
        return node.copyWithItems(
          [...node.items, ...extraItems],
          nextPagination,
        );
      }
      if (node.child != null) {
        final updatedChild = updateNode(node.child!);
        if (!identical(updatedChild, node.child)) {
          return SurfaceNodeSpec(
            type: node.type,
            id: node.id,
            raw: node.raw,
            child: updatedChild,
            items: node.items,
            pagination: node.pagination,
            primaryAction: node.primaryAction,
            moreAction: node.moreAction,
            onChange: node.onChange,
            onSubmit: node.onSubmit,
            onAction: node.onAction,
          );
        }
      }
      return node;
    }

    return SurfaceViewSpec(
      title: title,
      subtitle: subtitle,
      compact: compact,
      refreshable: refreshable,
      header: header,
      body: [for (final n in body) updateNode(n)],
      state: state,
    );
  }
}

class SurfaceParseResult {
  const SurfaceParseResult({required this.view, required this.warnings});
  final SurfaceViewSpec view;
  final List<String> warnings;
}

class SurfaceSpecValidator {
  static const Set<String> allowedNodeTypes = {
    'section',
    'horizontal_rail',
    'grid',
    'masonry_grid',
    'list',
    'banner_carousel',
    'hero_header',
    'stat_row',
    'tag_cloud',
    'markdown_block',
    'notice_banner',
    'filter_bar',
    'search_header',
    'tabs',
    'form',
  };

  static const Set<String> allowedHeaderTypes = {
    'filter_bar',
    'search_header',
    'tabs',
  };

  /// Parses & validates a plugin-returned ViewSpec JSON map.
  /// Throws [FormatException] for structural/budget violations (schemaVersion,
  /// maxNodes > 500, maxDepth > 8); skips unknown leaf nodes with warnings.
  static SurfaceParseResult parse(Map<String, dynamic> json) {
    if (json['schemaVersion'] != 1) {
      throw FormatException(
        'Unsupported surface schemaVersion: ${json['schemaVersion']}',
      );
    }
    final title = json['title']?.toString().trim() ?? '';
    if (title.isEmpty) {
      throw const FormatException('Surface title must be non-empty');
    }
    final layout = json['layout'];
    if (layout is! Map || layout['body'] is! List) {
      throw const FormatException('Surface layout.body must be a list');
    }

    final warnings = <String>[];
    var nodeCount = 0;

    SurfaceNodeSpec? visit(Object? raw, int depth) {
      if (depth > kSurfaceMaxDepth) {
        throw const FormatException(
          'Surface exceeds maximum nesting depth ($kSurfaceMaxDepth)',
        );
      }
      if (raw is! Map) {
        warnings.add('Skipped non-object node at depth $depth');
        return null;
      }
      final map = Map<String, dynamic>.from(raw);
      final type = map['type']?.toString() ?? '';
      if (!allowedNodeTypes.contains(type)) {
        warnings.add('Skipped unsupported surface node type "$type"');
        return null;
      }
      nodeCount += 1;
      if (nodeCount > kSurfaceMaxNodes) {
        throw const FormatException(
          'Surface exceeds maximum node budget ($kSurfaceMaxNodes)',
        );
      }

      SurfaceNodeSpec? child;
      if (type == 'section') {
        child = visit(map['child'], depth + 1);
        if (child == null) return null;
      }

      final items = <SurfaceMediaCardSpec>[];
      if (map['items'] is List) {
        for (final item in map['items'] as List) {
          nodeCount += 1;
          if (nodeCount > kSurfaceMaxNodes) {
            throw const FormatException(
              'Surface exceeds maximum node budget ($kSurfaceMaxNodes)',
            );
          }
          final card = SurfaceMediaCardSpec.tryParse(item, warnings);
          if (card != null) items.add(card);
        }
      }

      return SurfaceNodeSpec(
        type: type,
        id: map['id']?.toString(),
        raw: map,
        child: child,
        items: items,
        pagination: SurfacePagination.tryParse(map['pagination']),
        primaryAction: map['primaryAction'] is Map
            ? SurfaceActionSpec.tryParse(
                (map['primaryAction'] as Map)['action'],
                warnings,
              )
            : null,
        moreAction: SurfaceActionSpec.tryParse(map['moreAction'], warnings),
        onChange: SurfaceActionSpec.tryParse(map['onChange'], warnings),
        onSubmit: SurfaceActionSpec.tryParse(map['onSubmit'], warnings),
        onAction: SurfaceActionSpec.tryParse(map['onAction'], warnings),
      );
    }

    SurfaceNodeSpec? header;
    if (layout['header'] != null) {
      final headerRaw = layout['header'];
      if (headerRaw is Map &&
          allowedHeaderTypes.contains(headerRaw['type']?.toString())) {
        header = visit(headerRaw, 1);
      } else {
        warnings.add('Ignored unsupported layout.header node');
      }
    }

    final body = <SurfaceNodeSpec>[];
    for (final rawNode in layout['body'] as List) {
      final parsed = visit(rawNode, 1);
      if (parsed != null) body.add(parsed);
    }

    final stateMap = json['state'] is Map
        ? Map<String, dynamic>.from(json['state'] as Map)
        : const <String, dynamic>{};

    return SurfaceParseResult(
      view: SurfaceViewSpec(
        title: title,
        subtitle: json['subtitle']?.toString(),
        compact: json['density'] == 'compact',
        refreshable: layout['refreshable'] != false,
        header: header,
        body: body,
        state: stateMap,
      ),
      warnings: warnings,
    );
  }
}
