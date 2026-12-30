import '../../core/design_tokens.dart';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/network/system_proxy.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import 'gallery_detail_preview.dart';
import 'gallery_preview_origin.dart';

/// A visual handoff only. Fresh detail and media authorization still run.
class GalleryDetailTransition extends ChangeNotifier
    with WidgetsBindingObserver {
  GalleryDetailTransition._(
    this.registry,
    this.preview,
    this.workRef,
    this.assetId,
    this.origin,
    this.returnCapture,
    this._returnSupported,
    this.videoPoster,
    this._incompleteVideoCover,
    this.detailRadius,
  ) : _decodedAspectRatio = origin.image!.width / origin.image!.height,
      _proxy = SystemProxyManager.instance.contextKey,
      _mask =
          registry.gallery.display(workRef.instanceId)['restrictedMask'] ==
          true {
    origin.isVisible = () => current;
    _changes = Listenable.merge([
      SystemProxyManager.instance.changes,
      registry.store,
      registry.gallery,
      registry.browsingPolicy,
    ]);
    _changes.addListener(_check);
    WidgetsBinding.instance.addObserver(this);
  }

  static GalleryDetailTransition? capture(
    SourceRegistry registry,
    SourceWork work,
    String assetId,
    GalleryPreviewOrigin? origin, {
    GalleryPreviewOrigin? Function(String assetId)? returnCapture,
  }) {
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext(work.instanceId),
    );
    final rating = work.rating?.toLowerCase();
    final asset = work.type == 'manga'
        ? work.displayCover
        : work.assets.where((asset) => '${asset['id']}' == assetId).firstOrNull;
    final masked =
        registry.gallery.display(work.instanceId)['restrictedMask'] == true &&
        rating != null &&
        !{'safe', 'general', 'g', 's', 'all'}.contains(rating);
    if (preview == null ||
        asset == null ||
        '${asset['id']}' != assetId ||
        origin?.image == null ||
        !origin!.canPaint ||
        masked) {
      origin?.dispose();
      return null;
    }
    final kind = SourceMediaItem.fromJson(asset).kind;
    return GalleryDetailTransition._(
      registry,
      preview,
      work.ref,
      assetId,
      origin,
      returnCapture,
      kind == SourceMediaKind.image || kind == SourceMediaKind.video,
      kind == SourceMediaKind.video,
      kind == SourceMediaKind.video &&
          !work.mediaComplete &&
          '${work.assets.firstOrNull?['id']}' == assetId,
      work.type == 'manga' ? mangaCoverRadius : 0,
    );
  }

  final SourceRegistry registry;
  final GalleryDetailPreview preview;
  final WorkRef workRef;
  final String assetId, _proxy;
  final bool _mask;
  static const mangaCoverRadius = 14.0;
  final double detailRadius;
  final double _decodedAspectRatio;
  final GalleryPreviewOrigin origin;
  final GalleryPreviewOrigin? Function(String assetId)? returnCapture;
  GalleryPreviewOrigin? Function()? captureDetail;
  GalleryPreviewOrigin? Function(GalleryPreviewOrigin)? captureVideoDetail;
  final bool videoPoster, _incompleteVideoCover;
  String? _detailVideoAssetId;
  GalleryPreviewOrigin? returning, destination;
  final target = GalleryPreviewTarget();
  late final Listenable _changes;
  VoidCallback? onAttached;
  bool Function()? routeCovered;
  bool _disposed = false, _retired = false, _ready = false, _arrived = false;
  bool reversingEntry = false;
  bool _returnSupported;
  bool get _contextCurrent =>
      !_disposed &&
      !_retired &&
      preview.currentFor(registry, workRef) &&
      SystemProxyManager.instance.contextKey == _proxy &&
      (registry.gallery.display(workRef.instanceId)['restrictedMask'] ==
              true) ==
          _mask;
  bool get current => _contextCurrent && routeCovered?.call() != true;
  bool get entering => current && !_arrived;
  bool get returningVideo => videoPoster && returning?.canPaint == true;

  int indexIn(SourceWork work) =>
      work.assets.indexWhere((asset) => '${asset['id']}' == assetId);
  bool isAsset(SourceWork work, Map<String, dynamic> asset) =>
      work.instanceId == workRef.instanceId &&
      work.id == workRef.id &&
      ('${asset['id']}' == assetId || '${asset['id']}' == _detailVideoAssetId);

  void _check() {
    if (_retired || _disposed) return;
    if (!_contextCurrent) {
      retire();
    } else if (routeCovered?.call() == true && origin.image != null) {
      origin.dispose();
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) retire();
  }

  void arrived() {
    if (_disposed || _arrived) return;
    _arrived = true;
    origin.endFlight();
    if (_ready) origin.dispose();
    // A decoded destination may have reported success before the route
    // finished. Reveal it now, even when no subsequent frame is decoded.
    notifyListeners();
  }

  void imageResult(Object? result) {
    if (result != null) return;
    _ready = true;
    if (_arrived) {
      origin.dispose();
      notifyListeners();
    }
  }

  void prepareReturn() {
    if (!current) return;
    if (!_returnSupported) {
      arrived();
      return;
    }
    if (!_arrived && origin.image != null) {
      reversingEntry = true;
      return;
    }
    final source = returnCapture?.call(assetId);
    final detail = videoPoster
        ? source == null
              ? null
              : captureVideoDetail?.call(source)
        : captureDetail?.call();
    if (source?.image == null || detail?.image == null) {
      source?.dispose();
      detail?.dispose();
      return;
    }
    destination = source;
    returning = detail;
    source!.isVisible = detail!.isVisible = () => current;
    source.beginFlight();
    detail.beginFlight();
  }

  void finishReturn() {
    origin.endFlight();
    destination?.endFlight();
  }

  void acceptDetail(SourceWork work) {
    final rating = work.rating?.toLowerCase();
    if (work.instanceId != workRef.instanceId ||
        work.id != workRef.id ||
        jsonMap(work.data['animation']).isNotEmpty ||
        _mask &&
            rating != null &&
            !{'safe', 'general', 'g', 's', 'all'}.contains(rating)) {
      retire();
      return;
    }
    if (work.type == 'manga') {
      final jacket = work.detailCover(preview.resolve(registry, work.ref));
      if (jacket == null ||
          jacket['id'] != assetId ||
          !SourceMediaItem.fromJson(jacket).imageSupported) {
        retire();
      }
      return;
    }
    final index = indexIn(work);
    final asset = index < 0 ? null : work.assets[index];
    if (videoPoster) {
      // A list response can describe the work's cover before it knows P1's ID.
      // This mapping only affects the poster flight, never playback selection.
      final video =
          asset ?? (_incompleteVideoCover ? work.assets.firstOrNull : null);
      if (video != null) {
        final media = SourceMediaItem.fromJson(video);
        if (media.kind == SourceMediaKind.video &&
            (media.playableVariants.isNotEmpty || media.hasFormatCatalog)) {
          _detailVideoAssetId = media.id;
          return;
        }
      }
    } else if (asset != null) {
      final media = SourceMediaItem.fromJson(asset);
      _returnSupported = media.kind == SourceMediaKind.image;
      if (media.imageSupported) return;
    }
    retire();
  }

  double get capturedAspectRatio => _decodedAspectRatio;

  double aspectRatio(Map<String, dynamic> asset) {
    final width = (asset['width'] as num? ?? 0).toDouble();
    final height = (asset['height'] as num? ?? 0).toDouble();
    final ratio = width / height;
    if (ratio.isFinite && ratio > 0) return ratio;
    return _decodedAspectRatio;
  }

  void retire({bool notify = true}) {
    if (_retired || _disposed) return;
    _retired = true;
    _changes.removeListener(_check);
    WidgetsBinding.instance.removeObserver(this);
    origin.dispose();
    returning?.dispose();
    destination?.dispose();
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    retire(notify: false);
    _disposed = true;
    onAttached = null;
    routeCovered = null;
    captureDetail = null;
    captureVideoDetail = null;
    super.dispose();
  }

  Widget? placeholder(
    SourceWork work,
    Map<String, dynamic> asset, {
    BoxFit fit = BoxFit.contain,
  }) {
    if (!current || origin.image == null || !isAsset(work, asset)) return null;
    return RawImage(
      key: const Key('detail-held-pixels'),
      image: origin.image,
      scale: origin.scale,
      fit: fit,
      filterQuality: origin.filterQuality,
    );
  }
}

/// Uses the existing crop-aware painter; detail chrome fades without scaling.
class GalleryDetailTransitionSurface extends StatefulWidget {
  const GalleryDetailTransitionSurface({
    required this.transition,
    required this.animation,
    this.animatePreview = true,
    required this.child,
    super.key,
  });
  final GalleryDetailTransition? transition;
  final Animation<double> animation;
  final bool animatePreview;
  final Widget child;
  @override
  State<GalleryDetailTransitionSurface> createState() =>
      _GalleryDetailTransitionSurfaceState();
}

class _GalleryDetailTransitionSurfaceState
    extends State<GalleryDetailTransitionSurface> {
  final _surface = GlobalKey();
  Rect? _segmentStart, _target, _lastPosition;
  Rect? _reverseStart;
  double _reverseProgress = 0;
  double _segmentProgress = 0, _lastProgress = 0;
  // Fresh metadata or decoded dimensions may relayout the target mid-flight.
  // Continue from the last painted position using the remaining progress.
  Rect _position(Rect start, Rect target, double progress) {
    if (widget.transition?.reversingEntry == true && _reverseStart != null) {
      final fraction = _reverseProgress <= 0
          ? 0.0
          : (progress / _reverseProgress).clamp(0.0, 1.0);
      return Rect.lerp(start, _reverseStart, fraction)!;
    }
    _segmentStart ??= start;
    if (_target != target && _lastPosition != null) {
      _segmentStart = _lastPosition;
      _segmentProgress = _lastProgress;
    }
    _target = target;
    final remaining = 1 - _segmentProgress;
    final portion = remaining <= 0
        ? 1.0
        : ((progress - _segmentProgress) / remaining).clamp(0.0, 1.0);
    _lastProgress = progress;
    return _lastPosition = Rect.lerp(_segmentStart, target, portion)!;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    widget.transition?.routeCovered = () =>
        mounted && route?.isActive == true && route?.isCurrent == false;
    // ModalRoute.of registers for coverage changes. Release retained frames
    // outside the build pass, and re-check coverage before acting.
    final visual = widget.transition;
    if (visual?.routeCovered?.call() == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.transition == visual) visual?._check();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_status);
    final attached = widget.transition?.onAttached;
    widget.transition?.onAttached = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.animation.status == AnimationStatus.forward &&
          widget.transition?.current == true) {
        widget.transition?.origin.beginFlight();
      }
      attached?.call();
      if (mounted && widget.animation.isCompleted) {
        widget.transition?.origin.endFlight();
        widget.transition?.arrived();
      }
    });
  }

  @override
  void didUpdateWidget(GalleryDetailTransitionSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_status);
      widget.animation.addStatusListener(_status);
    }
  }

  void _status(AnimationStatus status) {
    // Only direction and endpoints change the flight tree. The existing
    // painter and fade render object listen to each animation tick directly.
    if (mounted) setState(() {});
    if (status == AnimationStatus.completed) widget.transition?.arrived();
    if (status == AnimationStatus.reverse) {
      widget.transition?.prepareReturn();
      if (widget.transition?.reversingEntry == true) {
        _reverseStart = _lastPosition;
        // The painter already maps both geometry and crop to standardEasing.
        _reverseProgress = _lastProgress;
      }
    }
    if (status == AnimationStatus.dismissed) widget.transition?.finishReturn();
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_status);
    widget.transition?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.transition ?? kAlwaysCompleteAnimation,
    builder: (context, _) {
      final forward = widget.animation.status != AnimationStatus.reverse;
      final visual = widget.transition;
      final returning =
          !forward && visual?.returning != null && visual?.destination != null;
      final reduced = MediaQuery.disableAnimationsOf(context);
      final flying =
          !reduced &&
          widget.animatePreview &&
          visual?.current == true &&
          (returning ||
              visual!.reversingEntry ||
              forward && visual.origin.canPaint);
      final curve = !flying
          ? WowDesignTokens.standardEasing
          : returning
          ? WowDesignTokens.flightFade.flipped
          : WowDesignTokens.flightFade;
      return Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: !reduced && widget.animation.isAnimating,
            child: FadeTransition(
              opacity: reduced
                  ? kAlwaysCompleteAnimation
                  : widget.animation.drive(CurveTween(curve: curve)),
              child: widget.child,
            ),
          ),
          if (flying && !widget.animation.isCompleted)
            IgnorePointer(
              child: CustomPaint(
                key: _surface,
                painter: returning
                    ? GalleryPreviewFlight.betweenFrames(
                        ReverseAnimation(widget.animation),
                        visual!.returning!,
                        visual.destination!,
                        () =>
                            (_surface.currentContext?.findRenderObject()
                                    as RenderBox?)
                                ?.localToGlobal(Offset.zero) ??
                            Offset.zero,
                        startRadius: visual.detailRadius,
                      )
                    : GalleryPreviewFlight.toTarget(
                        widget.animation,
                        widget.transition!.origin,
                        widget.transition!.target,
                        () =>
                            (_surface.currentContext?.findRenderObject()
                                    as RenderBox?)
                                ?.localToGlobal(Offset.zero) ??
                            Offset.zero,
                        interpolate: _position,
                        endRadius: widget.transition!.detailRadius,
                      ),
              ),
            ),
        ],
      );
    },
  );
}
