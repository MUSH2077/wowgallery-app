import 'dart:convert';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'gallery_creator_display.dart';

import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import 'gallery_sequence.dart';
import 'video_orientation.dart';
import '../../plugins/video_state.dart';
import 'gallery_detail_transition.dart';
import 'gallery_preview_origin.dart';
import 'gallery_inline_video.dart';
import 'gallery_episode_picker.dart';
import 'gallery_video.dart' show GalleryVideoHandoff;
import 'work_multipage_prefetcher.dart';

/// In-memory route data only; the refs-only sequence never carries media.
class GalleryDetailRouteData {
  const GalleryDetailRouteData({
    this.sequence,
    this.openFeed = false,
    this.openPlayer = false,
    this.fromDetail = false,
    this.resolveOrientation = false,
    this.returnToPlayer = false,
    this.portraitOnly = true,
    this.preview,
    this.transition,
    this.initialAssetId,
    this.videoHandoff,
    this.episodeDirectory,
    this.playSelectedEpisode = false,
  });
  final GalleryWorkSequence? sequence;
  final bool openFeed, portraitOnly;

  /// A regular, non-rotating player can also open without a list.
  final bool openPlayer, resolveOrientation, fromDetail, returnToPlayer;
  final GalleryDetailPreview? preview;
  final GalleryDetailTransition? transition;
  final String? initialAssetId;
  final GalleryVideoHandoff? videoHandoff;
  final GalleryEpisodeDirectory? episodeDirectory;
  final bool playSelectedEpisode;

  /// Reuse accepted display data and pixels, never an authorization receipt.
  factory GalleryDetailRouteData.fromCard(
    SourceRegistry registry,
    SourceWork work, {
    GalleryDetailPreview? preview,
    GalleryWorkSequence? sequence,
    GalleryPreviewOrigin? origin,
    String? assetId,
    GalleryPreviewOrigin? Function(String assetId)? returnCapture,
    GalleryVideoHandoff? videoHandoff,
  }) {
    final accepted = preview?.resolve(registry, work.ref);
    final id = assetId ?? accepted?.displayCover?['id']?.toString();
    final transition = accepted == null || id == null
        ? null
        : GalleryDetailTransition.capture(
            registry,
            accepted,
            id,
            origin,
            returnCapture: returnCapture,
          );
    if (transition == null) origin?.dispose();
    final candidate = videoHandoff;
    final acceptedVideo =
        candidate != null &&
        accepted != null &&
        identical(candidate.registry, registry) &&
        candidate.workRef.instanceId == accepted.instanceId &&
        candidate.workRef.id == accepted.id &&
        candidate.assetId == id &&
        candidate.current;
    if (acceptedVideo) {
      candidate.offerPreview();
    } else {
      candidate?.close();
    }
    final item = work.assets.firstOrNull;
    // A video detail declaration requests the embedded player and information
    // tabs. Only a portrait feed opt-in may bypass that route from a card.
    final videoDetail =
        registry
            .cachedDescription(work.instanceId)
            ?.playback
            .videoDetailPresentation ==
        true;
    final playable =
        item != null &&
        videoFeedCandidate(work, portraitOnly: false) &&
        (assetId == null || assetId == item['id']) &&
        !registry.hidden(work) &&
        (videoDetail ||
            SourceMediaItem.fromJson(item).hasFormatCatalog ||
            SourceMediaItem.fromJson(item).playableVariants.isNotEmpty);
    final direction = item == null
        ? VideoOrientation.unknown
        : videoOrientation(item);
    final allowFeed =
        VideoState(
          registry.store.preferences,
        ).preferences(work.instanceId)['verticalFeed'] ==
        true;
    return GalleryDetailRouteData(
      sequence: sequence,
      openFeed: playable && allowFeed && direction == VideoOrientation.portrait,
      openPlayer:
          !videoDetail &&
          playable &&
          (direction == VideoOrientation.landscape ||
              direction == VideoOrientation.square ||
              (direction == VideoOrientation.unknown && allowFeed)),
      resolveOrientation: direction == VideoOrientation.unknown,
      preview: preview,
      transition: transition,
      initialAssetId: assetId,
      videoHandoff: acceptedVideo
          ? candidate
          : accepted == null || id == null
          ? null
          : GalleryInlineVideo.capture(registry, accepted, id),
    );
  }
}

/// A readonly view of an already accepted list response, never a getWork result.
class GalleryDetailPreview {
  GalleryDetailPreview._(
    this._registry,
    this._context,
    this._instanceId,
    this._workId,
    this._json,
    this.transfer,
  );
  final WorkPreviewTransfer? transfer;
  final SourceRegistry _registry;
  final String _context, _instanceId, _workId, _json;

  static GalleryDetailPreview? capture(
    SourceRegistry registry,
    SourceWork work,
    String? originContext, {
    WorkMultiPagePrefetcher? prefetcher,
  }) {
    final instance = registry.store.metadata(work.instanceId);
    if (instance == null ||
        !instance.enabled ||
        !registry.packages.isEnabled(instance.pluginId) ||
        originContext == null ||
        originContext != registry.browseSessionContext(work.instanceId) ||
        registry.accountNeedsLogin(work.instanceId)) {
      return null;
    }
    return GalleryDetailPreview._(
      registry,
      originContext,
      work.instanceId,
      work.id,
      jsonEncode({
        'id': work.id,
        'title': work.title,
        'type': work.type,
        'mediaComplete': work.mediaComplete,
        'rating': work.rating,
        'assets': work.assets,
        if (work.declaredMangaCover case final cover?)
          'extensions': work.assets.any((a) => a['id'] == cover['id'])
              ? {'coverAssetId': cover['id']}
              : {'cover': cover},
        if (work.initialPlaybackAssetId case final id?)
          'initialPlaybackAssetId': id,
        for (final key in [
          'description',
          'descriptionHtml',
          'titleIsDescription',
          'tags',
          'stats',
          'postedAt',
          'timestampKind',
          'pageCount',
        ])
          if (work.data.containsKey(key)) key: work.data[key],
        // Public text only: no avatar resource, interaction state or links.
        'creator': {
          if (galleryCreatorDisplayName(work.creator) case final label
              when label.isNotEmpty)
            'displayName': label,
          if (galleryCreatorHandle(work.creator) case final handle?)
            'profileFields': [
              {'value': handle},
            ],
        },
      }),
      prefetcher?.transfer(work),
    );
  }

  bool currentFor(SourceRegistry registry, WorkRef ref) {
    final instance = registry.store.metadata(_instanceId);
    if (instance == null ||
        !instance.enabled ||
        !registry.packages.isEnabled(instance.pluginId) ||
        !identical(registry, _registry) ||
        ref.instanceId != _instanceId ||
        ref.id != _workId ||
        _context != registry.browseSessionContext(_instanceId) ||
        registry.accountNeedsLogin(_instanceId)) {
      return false;
    }
    return true;
  }

  SourceWork? resolve(SourceRegistry registry, WorkRef ref) {
    if (!currentFor(registry, ref)) return null;
    final work = SourceWork.fromJson(
      _instanceId,
      jsonDecode(_json) as Map<String, dynamic>,
    );
    return work.id == ref.id ? work : null;
  }
}
