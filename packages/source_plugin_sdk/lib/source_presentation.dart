part of 'source_plugin_sdk.dart';

/// Declarative blocks, never executable widgets or a plugin-controlled tree.
const hostBlockTypes = {
  'media',
  'body',
  'statistics',
  'tags',
  'profile',
  'list',
  'series',
  'comments',
  'actions',
};
const hostTemplates = {'gallery', 'post', 'collection', 'article', 'record'};
const hostLayoutPresets = {
  'media_timeline',
  'album_grid',
  'editorial_masonry',
  'feed_post',
  'directory_browser',
};
const hostHeaderStyles = {'standard', 'largeCollapsible', 'compact'};
const hostDetailPresets = {'standard', 'photo_inspector'};
const hostCapabilityIds = {
  'html.collections',
  'imageSearch.service',
  'imageSearch.web',
  'imageSearch.providerMetadata',
  'imageSearch.preflight',
  'imageSearch.resultKinds',
  'imageSearch.inlineThumbnails',
  'imageUpload.encoded',
  'imageSearch.pagination',
  'imageSearch.boundedPagination',
  'imageSearch.resubmit',
  'imageUpload.scoped',
  'comments.imageUpload',
  'imageUpload.queuedResponse',
  'imageUpload.resultRedirect',
  'presentation.presets',
  'auth.webviewCookies',
  'auth.webviewSessionCookies',
  'auth.webviewAutoComplete',
  'auth.navigationPolicy',
  'auth.atomicSession',
  'auth.callbackState',
  'auth.methods',
  'auth.publicReads',
  'auth.qr',
  'navigation.localHistory',
  'navigation.destinationScope',
  'media.summary',
  'post.repostContext',
  'auth.webStorage',
  'compute.wasm',
  'navigation.sections',
  'media.video',
  'media.wallpaperPackage',
  'steam.workshopClient',
  'media.playbackSession',
  'media.dash',
  'media.formatCatalog',
  'media.formatProfiles',
  'media.preparedDashPlayback',
  'media.playbackDetailReuse',
  'media.playbackDetailDescription',
  'media.routePlayback',
  'media.formatContinuity',
  'media.savePreparation',
  'media.saveDurationObservations',
  'media.annotations',
  'interaction.choiceState',
  'ui.interactionConditions',
  'form.confirmedWrite',
  'visibility.predicates',
  'editor.quoteReply',
  'entity.externalActions',
  'navigation.startDestination',
  'interaction.confirmedState',
  'interaction.floatingActions',
  'http.redirectPolicy',
  'http.responseCookies',
  'http.readErrorResult',
  'http.websocketLease',
  'http.scriptText',
  'http.xmlRecords',
  'http.userConfiguredDomains',
  'search.urlQueries',
  'browse.orderedRecords',
  'browse.orderedRecordActions',
  'editor.validation',
  'text.twitterWeighted',
  'crypto.sha256',
  'media.image',
  'media.animatedImage',
  'media.frameAnimation',
  'block.media',
  'block.body',
  'block.statistics',
  'block.tags',
  'block.profile',
  'block.list',
  'block.series',
  'block.comments',
  'block.actions',
};

class SourceEntryPresentation {
  SourceEntryPresentation.fromJson(Object? json)
      : data = jsonMap(json),
        layoutPreset = hostLayoutPresets.contains(jsonMap(json)['layoutPreset'])
            ? jsonMap(json)['layoutPreset'] as String
            : null,
        layoutConfig = jsonMap(jsonMap(json)['layoutConfig']);

  final Map<String, dynamic> data;
  final String? layoutPreset;
  final Map<String, dynamic> layoutConfig;

  String get groupBy => switch (layoutConfig['groupBy']) {
        'day' => 'day',
        'month' => 'month',
        'none' => 'none',
        _ => 'day',
      };
  int? get columns => (layoutConfig['columns'] as num?)?.toInt();
  bool get edgeToEdge => layoutConfig['edgeToEdge'] == true;
  bool get allowPinchDensity => layoutConfig['allowPinchDensity'] != false;
  bool get showDurationBadge => layoutConfig['showDurationBadge'] != false;
  double get aspectRatio =>
      ((layoutConfig['aspectRatio'] as num?)?.toDouble() ?? 1.0).clamp(
        0.5,
        2.0,
      );
  String get defaultView => layoutConfig['defaultView'] as String? ?? 'grid';
  List<String> get pinnedCollectionIds =>
      (layoutConfig['pinnedCollectionIds'] as List? ?? [])
          .whereType<String>()
          .toList();
}

class SourceChromePresentation {
  SourceChromePresentation.fromJson(Object? json)
      : data = jsonMap(json),
        headerStyle = hostHeaderStyles.contains(jsonMap(json)['headerStyle'])
            ? jsonMap(json)['headerStyle'] as String
            : 'standard',
        floatingNav = jsonMap(json)['floatingNav'] == true,
        searchBarStyle =
            jsonMap(json)['searchBarStyle'] == 'pill' ? 'pill' : 'standard',
        browseTabsStyle = jsonMap(json)['browseTabsStyle'] == 'swipeableTabs'
            ? 'swipeableTabs'
            : 'standard';

  final Map<String, dynamic> data;
  final String headerStyle;
  final bool floatingNav;
  final String searchBarStyle;
  final String browseTabsStyle;
}

class SourceActionPolicy {
  SourceActionPolicy.fromJson(Object? json)
      : data = jsonMap(json),
        primaryOrder = (jsonMap(json)['primaryOrder'] as List? ?? [])
            .whereType<String>()
            .take(8)
            .toList();

  final Map<String, dynamic> data;
  final List<String> primaryOrder;
}

class SourcePresentation {
  SourcePresentation.fromJson(Object? json)
      : data = jsonMap(json),
        chrome = SourceChromePresentation.fromJson(jsonMap(json)['chrome']),
        actionPolicy =
            SourceActionPolicy.fromJson(jsonMap(json)['actionPolicy']),
        workDetailPreset = hostDetailPresets.contains(
          jsonMap(jsonMap(json)['workDetail'])['preset'],
        )
            ? jsonMap(jsonMap(json)['workDetail'])['preset'] as String
            : 'standard' {
    for (final entry in data.entries) {
      if (const {'chrome', 'actionPolicy'}.contains(entry.key)) continue;
      _regions[entry.key] = SourceRegion.fromJson(entry.value);
    }
  }
  final Map<String, dynamic> data;
  final SourceChromePresentation chrome;
  final SourceActionPolicy actionPolicy;
  final String workDetailPreset;
  final Map<String, SourceRegion> _regions = {};
  SourceRegion region(String name) =>
      _regions[name] ?? SourceRegion.fromJson(null);
}

class SourceRegion {
  SourceRegion.fromJson(Object? json)
      : order = (jsonMap(json)['order'] as List? ?? [])
            .whereType<String>()
            .toList(),
        blocks = jsonMaps(jsonMap(json)['blocks'])
            .map(SourceBlock.fromJson)
            .toList() {
    if (order.length > 32 ||
        blocks.length > 16 ||
        blocks.map((block) => block.id).toSet().length != blocks.length) {
      throw const FormatException('页面区块声明无效');
    }
  }
  final List<String> order;
  final List<SourceBlock> blocks;
  List<String> arrange(Iterable<String> defaults) {
    final available = {...defaults, ...blocks.map((block) => block.id)};
    return [
      ...order.where(available.contains).toSet(),
      ...available.where((id) => !order.contains(id)),
    ];
  }
}

Object? _entityFieldValue(Map<String, dynamic> entity, String key) {
  Object? result = entity;
  for (final part in key.split('.')) {
    result = jsonMap(result)[part];
  }
  return result;
}

class SourceBlock {
  SourceBlock.fromJson(this.data) {
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(id) ||
        (dataKey != null &&
            !RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(dataKey!))) {
      throw const FormatException('区块标识或数据键无效');
    }
  }
  final Map<String, dynamic> data;
  String get id => '${data['id'] ?? data['type']}';
  String get type => '${data['type']}';
  String get label => '${data['label'] ?? id}';
  String? get dataKey => data['dataKey'] as String?;
  String? get operation => data['operation'] as String?;
  bool get supported => hostBlockTypes.contains(type);
  Object? value(Map<String, dynamic> entity) {
    if (dataKey == null) return data['value'];
    return _entityFieldValue(entity, dataKey!);
  }
}

enum SourceMediaKind {
  image,
  animatedImage,
  frameAnimation,
  video,
  audio,
  unknown,
}

/// Content type and transport kind (http/photo/smb/...) are independent.
class SourceMediaItem {
  SourceMediaItem.fromJson(this.data);
  final Map<String, dynamic> data;
  String get id => '${data['id']}';
  String? get mimeType => data['mimeType'] as String?;
  num? get width => data['width'] as num?;
  num? get height => data['height'] as num?;
  num? get durationMs => data['durationMs'] as num?;
  List<Map<String, dynamic>> get variants => jsonMaps(data['variants']);
  bool get loop => data['loop'] == true;

  /// Requests structured format discovery, without advertising a file version.
  bool get hasFormatCatalog =>
      kind == SourceMediaKind.video && data['formatCatalog'] == true;
  bool? get hasAudio =>
      data['hasAudio'] is bool ? data['hasAudio'] as bool : null;
  String? get playbackUnavailableReason =>
      data['playbackUnavailableReason'] as String?;
  List<SourceMediaVariant> get playableVariants => variants
      .map(SourceMediaVariant.fromJson)
      .where((v) => v.playable)
      .toList();
  SourceMediaKind get kind {
    final legacy = data['kind'];
    final declared = data['mediaKind'] ??
        (const {
          'http',
          'smb',
          'webdav',
          'local',
          'file',
          'document',
        }.contains(legacy)
            ? null
            : legacy);
    if (declared == 'video' ||
        declared == 'animated_gif' ||
        mimeType?.startsWith('video/') == true) return SourceMediaKind.video;
    if (declared == 'audio' || mimeType?.startsWith('audio/') == true)
      return SourceMediaKind.audio;
    if (declared == 'frameAnimation' || declared == 'ugoira')
      return SourceMediaKind.frameAnimation;
    if (declared == 'animatedImage' || mimeType == 'image/gif')
      return SourceMediaKind.animatedImage;
    if (declared == 'unknown' ||
        (mimeType != null && !mimeType!.startsWith('image/')))
      return SourceMediaKind.unknown;
    // Legacy assets without a kind/mime remain images. Explicit new kinds do not.
    if (declared != null &&
        !{'image', 'photo', 'illustration', 'manga'}.contains(declared))
      return SourceMediaKind.unknown;
    return SourceMediaKind.image;
  }

  bool get imageSupported =>
      kind == SourceMediaKind.image || kind == SourceMediaKind.animatedImage;
  bool get previewSupported =>
      imageSupported || kind == SourceMediaKind.frameAnimation;
  String get label => switch (kind) {
        SourceMediaKind.video =>
          data['loop'] == true || data['kind'] == 'animated_gif'
              ? '动图（视频格式）'
              : '视频',
        SourceMediaKind.audio => '音频',
        SourceMediaKind.frameAnimation => '帧动画',
        SourceMediaKind.animatedImage => '动图',
        SourceMediaKind.image => '图片',
        SourceMediaKind.unknown => '未知媒体',
      };
}

/// No transport URLs are required to present or persist a version choice.
class SourceMediaVariant {
  SourceMediaVariant.fromJson(this.data);
  final Map<String, dynamic> data;
  String get id => '${data['id'] ?? ''}';
  String get mimeType => '${data['mimeType'] ?? ''}';
  bool get fileSupported =>
      RegExp(r'^[a-zA-Z0-9_.-]{1,128}$').hasMatch(id) &&
      sourceHostPlayableMimeTypes.contains(mimeType);
  bool get playable =>
      fileSupported && (data['purposes'] as List? ?? []).contains('playback');
  bool get downloadable =>
      fileSupported && (data['purposes'] as List? ?? []).contains('download');
  String get label =>
      data['label'] as String? ??
      (data['height'] is num
          ? '${data['height']}p'
          : data['bitRate'] is num
              ? '${((data['bitRate'] as num) / 1000).round()} kbps'
              : id);
}

class SourcePlaybackDescription {
  static final _operationPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$');
  SourcePlaybackDescription.fromJson(Object? value) : data = jsonMap(value);
  final Map<String, dynamic> data;
  List<String> get containers => (data['containers'] as List? ?? [])
      .whereType<String>()
      .where(
        (value) =>
            sourceHostPlayableMimeTypes.contains(value) ||
            value == 'application/dash+xml',
      )
      .toSet()
      .toList();
  String get operation => data['resolveOperation'] as String? ?? 'resolveMedia';
  String? get formatsOperation {
    final value = data['formatsOperation'];
    return value is String && _operationPattern.hasMatch(value) ? value : null;
  }

  /// Fresh exact-track resolution for inspection, never a publication grant.
  String? get prepareSaveOperation {
    final value = data['prepareSaveOperation'];
    return value is String && _operationPattern.hasMatch(value) ? value : null;
  }

  /// Optional directory read using the existing {id, sectionId?} -> records
  /// protocol. Legacy packages only supplied the canonical operation name.
  String? get episodeDirectoryOperation {
    if (!data.containsKey('episodeDirectoryOperation')) return 'pgcSeason';
    final value = data['episodeDirectoryOperation'];
    return value is String && _operationPattern.hasMatch(value) ? value : null;
  }

  /// Optional read-only timeline for an exact work and video asset.
  String? get danmakuOperation {
    final value = data['danmakuOperation'];
    return value is String && _operationPattern.hasMatch(value) ? value : null;
  }

  /// Read-only segments for {workId, assetId}. The response echoes assetId and
  /// supplies segments with integer startMs/endMs and a 'skip' or 'point' kind.
  String? get communitySegmentsOperation {
    final value = data['communitySegmentsOperation'];
    return value is String && _operationPattern.hasMatch(value) ? value : null;
  }

  /// Read-only captions for {workId, assetId}. List returns tracks with an
  /// opaque id, language and label. Supplying trackId returns timed text in
  /// cues (integer startMs/endMs, plain text). Both replies echo assetId.
  String? get subtitlesOperation {
    final value = data['subtitlesOperation'];
    return value is String && _operationPattern.hasMatch(value) ? value : null;
  }

  /// Opt into a sticky player and paused-video header on portrait detail pages.
  bool get videoDetailPresentation => data['detailPresentation'] == 'video';

  /// Promote valid plain-text timestamps in this source's video comments.
  bool get commentTimeLinks => data['commentTimeLinks'] == true;

  bool get supported =>
      containers.isNotEmpty && _operationPattern.hasMatch(operation);
}

/// Legacy creator output retains its original labels and order.
List<Map<String, dynamic>> creatorStatistics(Map<String, dynamic> creator) {
  if (creator.containsKey('statistics')) return jsonMaps(creator['statistics']);
  return [
    for (final entry in const {
      'totalWorks': '作品',
      'totalManga': '漫画',
      'totalBookmarks': '收藏',
      'totalFollowing': '关注',
    }.entries)
      {
        'key': entry.key,
        'label': entry.value,
        'value': creator[entry.key] ?? '-',
      },
  ];
}
