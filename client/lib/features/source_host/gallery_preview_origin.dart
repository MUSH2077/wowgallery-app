import 'dart:math' as math;
import '../../core/design_tokens.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'primary_navigation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

/// A route-owned handle to pixels already displayed by this exact card.
/// It is a visual placeholder, never a media resource or authorization receipt.
class GalleryPreviewOrigin {
  GalleryPreviewOrigin(
    this.bounds,
    this.image,
    this.scale, {
    this.crop,
    this.borderRadius = BorderRadius.zero,
    this.filterQuality = FilterQuality.low,
    this.onFlightStart,
    this.onFlightEnd,
  });
  final Rect bounds;
  final double scale;
  final Rect? crop;
  final BorderRadius borderRadius;
  final FilterQuality filterQuality;
  final VoidCallback? onFlightStart, onFlightEnd;
  bool _flying = false;
  void beginFlight() {
    if (_flying || image == null) return;
    _flying = true;
    onFlightStart?.call();
  }

  void endFlight() {
    if (!_flying) return;
    _flying = false;
    onFlightEnd?.call();
  }

  bool Function()? isVisible;
  bool get canPaint => image != null && (isVisible?.call() ?? true);
  ui.Image? image;
  void dispose() {
    endFlight();
    image?.dispose();
    image = null;
  }
}

/// Only an attached media frame participates in route geometry. Detach clears
/// the reference synchronously, including when a mask or account change removes it.
class GalleryPreviewTarget {
  _PreviewFrameBox? _box;

  Rect? get globalBounds {
    final box = _box;
    if (box == null || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  /// A playing Android surface is not a decoded Flutter image. Return using
  /// the currently visible card's poster at the detail media's geometry.
  GalleryPreviewOrigin? capturePoster(
    GalleryPreviewOrigin poster,
    Size screen,
  ) {
    final bounds = globalBounds, box = _box, image = poster.image;
    if (bounds == null ||
        box == null ||
        image == null ||
        !bounds.isFinite ||
        bounds.isEmpty) {
      return null;
    }
    final visible = _visiblePreviewBounds(box, bounds, Offset.zero & screen);
    if (visible.isEmpty ||
        visible.width < bounds.width - 1 ||
        visible.height < bounds.height - 1) {
      return null;
    }
    final pixels = Size(image.width.toDouble(), image.height.toDouble());
    final fit = applyBoxFit(box.fit, pixels, bounds.size);
    final destination = Alignment.center.inscribe(fit.destination, bounds);
    return GalleryPreviewOrigin(
      destination,
      image.clone(),
      poster.scale,
      crop: Alignment.center.inscribe(fit.source, Offset.zero & pixels),
      borderRadius: _effectiveClipBorderRadius(
        box,
        destination,
        TextDirection.ltr,
      ),
      filterQuality: poster.filterQuality,
    );
  }

  /// Resolves the active rounded clip of the target frame in global space.
  BorderRadius? borderRadiusFor(TextDirection textDirection) {
    final bounds = globalBounds, box = _box;
    if (bounds == null || box == null || !bounds.isFinite || bounds.isEmpty) {
      return null;
    }
    return _effectiveClipBorderRadius(box, bounds, textDirection);
  }
}

BorderRadius _effectiveClipBorderRadius(
  RenderObject child,
  Rect visible,
  TextDirection textDirection,
) {
  if (!visible.isFinite || visible.isEmpty) return BorderRadius.zero;
  var tlX = 0.0, tlY = 0.0;
  var trX = 0.0, trY = 0.0;
  var blX = 0.0, blY = 0.0;
  var brX = 0.0, brY = 0.0;
  final maxRx = visible.width / 2;
  final maxRy = visible.height / 2;

  RRect? extractClipRRect(RenderObject parent) {
    if (parent is RenderClipRRect && parent.clipBehavior != Clip.none) {
      final size = parent.size;
      if (size.isEmpty) return null;
      return parent.clipper?.getClip(size) ??
          parent.borderRadius
              .resolve(parent.textDirection ?? textDirection)
              .toRRect(Offset.zero & size);
    }
    if (parent is RenderPhysicalModel &&
        parent.clipBehavior != Clip.none &&
        parent.borderRadius != null) {
      final size = parent.size;
      if (size.isEmpty) return null;
      return parent.borderRadius!.toRRect(Offset.zero & size);
    }
    if (parent is RenderPhysicalShape && parent.clipBehavior != Clip.none) {
      final size = parent.size;
      if (size.isEmpty) return null;
      final clipper = parent.clipper;
      if (clipper is ShapeBorderClipper) {
        final shape = clipper.shape;
        if (shape is RoundedRectangleBorder) {
          return shape.borderRadius
              .resolve(textDirection)
              .toRRect(Offset.zero & size);
        }
        if (shape is ContinuousRectangleBorder) {
          return shape.borderRadius
              .resolve(textDirection)
              .toRRect(Offset.zero & size);
        }
        if (shape is StadiumBorder || shape is CircleBorder) {
          return RRect.fromRectAndRadius(
            Offset.zero & size,
            Radius.circular(size.shortestSide / 2),
          );
        }
      }
    }
    return null;
  }

  for (var parent = child.parent; parent != null; parent = parent.parent) {
    final localRRect = extractClipRRect(parent);
    if (localRRect == null) continue;
    final outer = localRRect.outerRect;
    if (!outer.isFinite || outer.isEmpty) continue;
    final globalOuter = MatrixUtils.transformRect(
      parent.getTransformTo(null),
      outer,
    );
    if (!globalOuter.isFinite || globalOuter.isEmpty) continue;
    final sx = globalOuter.width / outer.width;
    final sy = globalOuter.height / outer.height;

    final insetLeft = (visible.left - globalOuter.left).clamp(
      0.0,
      double.infinity,
    );
    final insetTop = (visible.top - globalOuter.top).clamp(
      0.0,
      double.infinity,
    );
    final insetRight = (globalOuter.right - visible.right).clamp(
      0.0,
      double.infinity,
    );
    final insetBottom = (globalOuter.bottom - visible.bottom).clamp(
      0.0,
      double.infinity,
    );

    void mergeCorner(
      double rx,
      double ry,
      double dx,
      double dy,
      void Function(double, double) apply,
    ) {
      if (rx <= 0 || ry <= 0 || dx >= rx || dy >= ry) return;
      apply((rx - dx).clamp(0.0, maxRx), (ry - dy).clamp(0.0, maxRy));
    }

    mergeCorner(
      localRRect.tlRadiusX * sx,
      localRRect.tlRadiusY * sy,
      insetLeft,
      insetTop,
      (x, y) {
        tlX = math.max(tlX, x);
        tlY = math.max(tlY, y);
      },
    );
    mergeCorner(
      localRRect.trRadiusX * sx,
      localRRect.trRadiusY * sy,
      insetRight,
      insetTop,
      (x, y) {
        trX = math.max(trX, x);
        trY = math.max(trY, y);
      },
    );
    mergeCorner(
      localRRect.blRadiusX * sx,
      localRRect.blRadiusY * sy,
      insetLeft,
      insetBottom,
      (x, y) {
        blX = math.max(blX, x);
        blY = math.max(blY, y);
      },
    );
    mergeCorner(
      localRRect.brRadiusX * sx,
      localRRect.brRadiusY * sy,
      insetRight,
      insetBottom,
      (x, y) {
        brX = math.max(brX, x);
        brY = math.max(brY, y);
      },
    );
  }

  return BorderRadius.only(
    topLeft: Radius.elliptical(tlX, tlY),
    topRight: Radius.elliptical(trX, trY),
    bottomLeft: Radius.elliptical(blX, blY),
    bottomRight: Radius.elliptical(brX, brY),
  );
}

Rect _visiblePreviewBounds(RenderObject child, Rect rect, Rect screen) {
  var visible = rect.intersect(screen);
  for (var parent = child.parent; parent != null; parent = child.parent) {
    if (parent is RenderOffstage && parent.offstage) return Rect.zero;
    // A custom rectangular clip can be tighter than its approximate bounds.
    final clip = parent is RenderClipRect && parent.clipBehavior != Clip.none
        ? parent.clipper?.getClip(parent.size) ?? (Offset.zero & parent.size)
        : parent.describeApproximatePaintClip(child);
    if (clip != null) {
      visible = visible.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
    }
    if (visible.isEmpty) break;
    child = parent;
  }
  return visible;
}

class GalleryPreviewFrame extends SingleChildRenderObjectWidget {
  const GalleryPreviewFrame({
    required this.target,
    this.active = true,
    this.fit = BoxFit.contain,
    required super.child,
    super.key,
  });
  final GalleryPreviewTarget target;
  final bool active;
  final BoxFit fit;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _PreviewFrameBox(target, active, fit);
  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) => (renderObject as _PreviewFrameBox).update(target, active, fit);
}

class _PreviewFrameBox extends RenderProxyBox {
  _PreviewFrameBox(this.target, this.active, this.fit);
  GalleryPreviewTarget target;
  bool active;
  BoxFit fit;
  void update(GalleryPreviewTarget value, bool enabled, BoxFit nextFit) {
    if (identical(target._box, this)) target._box = null;
    target = value;
    active = enabled;
    fit = nextFit;
    if (attached && active) target._box = this;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    if (active) target._box = this;
  }

  @override
  void detach() {
    if (identical(target._box, this)) target._box = null;
    super.detach();
  }
}

/// No capture or extra image subscription while the gallery is scrolling.
class GalleryPreviewAnchor extends StatefulWidget {
  const GalleryPreviewAnchor({
    required this.media,
    required this.builder,
    super.key,
  }) : _builderWithBounds = null;

  /// Also exposes the visible media geometry when there are no decoded pixels.
  const GalleryPreviewAnchor.withBounds({
    required this.media,
    required Widget Function(
      Widget,
      GalleryPreviewOrigin? Function(),
      Rect? Function(),
    )
    builder,
    super.key,
  }) : builder = null,
       _builderWithBounds = builder;

  final Widget media;
  final Widget Function(Widget, GalleryPreviewOrigin? Function())? builder;
  final Widget Function(
    Widget,
    GalleryPreviewOrigin? Function(),
    Rect? Function(),
  )?
  _builderWithBounds;
  @override
  State<GalleryPreviewAnchor> createState() => _GalleryPreviewAnchorState();
}

class _GalleryPreviewAnchorState extends State<GalleryPreviewAnchor> {
  final _media = GlobalKey();
  Object? _hiddenBy;
  ({BuildContext context, Rect screen, Rect bounds})? _mediaBounds() {
    if (!mounted) return null;
    final context = _media.currentContext;
    var box = context?.findRenderObject();
    if (box is RenderBox && box.hasSize && box.size.isEmpty) {
      box = this.context.findRenderObject();
    }
    if (context == null ||
        box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return null;
    }
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final bounds = _visiblePreviewBounds(
      box,
      MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      ),
      screen,
    );
    return bounds.isFinite && !bounds.isEmpty
        ? (context: context, screen: screen, bounds: bounds)
        : null;
  }

  GalleryPreviewOrigin? _capture() {
    if (!mounted ||
        _hiddenBy != null ||
        PrimaryPageScope.maybeOf(this.context)?.interactive == false) {
      return null;
    }
    final geometry = _mediaBounds();
    if (geometry == null) return null;
    final (context: context, screen: screen, bounds: mediaBounds) = geometry;
    final textDirection = Directionality.of(context);
    var bounds = mediaBounds;
    ui.Image? image;
    var scale = 1.0;
    var filterQuality = FilterQuality.low;
    Rect? crop;
    BorderRadius borderRadius = BorderRadius.zero;
    void visit(Element element) {
      if (image != null) return;
      final widget = element.widget;
      if (widget is Offstage && widget.offstage ||
          widget is Opacity && widget.opacity == 0) {
        return;
      }
      if (widget is RawImage && widget.image != null) {
        final render = element.findRenderObject();
        if (render is! RenderBox || !render.hasSize || render.size.isEmpty) {
          return;
        }
        final pixels = Size(
          widget.image!.width.toDouble(),
          widget.image!.height.toDouble(),
        );
        final fitted = applyBoxFit(
          widget.fit ?? BoxFit.scaleDown,
          pixels / widget.scale,
          render.size,
        );
        final alignment = widget.alignment.resolve(textDirection);
        final destination = MatrixUtils.transformRect(
          render.getTransformTo(null),
          alignment.inscribe(fitted.destination, Offset.zero & render.size),
        );
        final visible = _visiblePreviewBounds(render, destination, screen);
        if (!visible.isFinite || visible.isEmpty || destination.isEmpty) return;
        final source = alignment.inscribe(
          fitted.source * widget.scale,
          Offset.zero & pixels,
        );
        crop = Rect.fromLTRB(
          source.left +
              (visible.left - destination.left) /
                  destination.width *
                  source.width,
          source.top +
              (visible.top - destination.top) /
                  destination.height *
                  source.height,
          source.right -
              (destination.right - visible.right) /
                  destination.width *
                  source.width,
          source.bottom -
              (destination.bottom - visible.bottom) /
                  destination.height *
                  source.height,
        );
        // A cancellable image can retire its handle before the next build.
        try {
          image = widget.image!.clone();
        } on StateError {
          return;
        } on AssertionError {
          return;
        }
        bounds = visible;
        scale = widget.scale;
        filterQuality = widget.filterQuality;
        borderRadius = _effectiveClipBorderRadius(
          render,
          visible,
          textDirection,
        );
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    final token = Object();
    return GalleryPreviewOrigin(
      bounds,
      image,
      scale,
      crop: crop,
      borderRadius: borderRadius,
      filterQuality: filterQuality,
      onFlightStart: () {
        if (mounted) setState(() => _hiddenBy = token);
      },
      onFlightEnd: () {
        void restore() {
          if (mounted && identical(_hiddenBy, token)) {
            setState(() => _hiddenBy = null);
          }
        }

        // Animation status changes run before build. Restore in that same frame
        // so a dismissed route never uncovers a still-hidden source image.
        // Awaiting teardown can also resume between animation callbacks and
        // build. Only an active build/layout/paint needs a deferred restore.
        if (WidgetsBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
          restore();
          return;
        }
        // Revocation may happen during another route's build. Restore paint
        // after that frame without rebuilding or disposing the image itself.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          restore();
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = Opacity(
      opacity: _hiddenBy == null ? 1 : 0,
      child: KeyedSubtree(key: _media, child: widget.media),
    );
    return widget._builderWithBounds?.call(
          media,
          _capture,
          () => _mediaBounds()?.bounds,
        ) ??
        widget.builder!(media, _capture);
  }
}

/// Keeps one decoded frame alive until the route has finished returning.
class GalleryMediaHandoff {
  GalleryMediaHandoff._(this.origin);

  final GalleryPreviewOrigin origin;
  final target = GalleryPreviewTarget();

  Widget frame(
    BuildContext context, {
    BoxFit fit = BoxFit.contain,
    bool show = true,
  }) {
    final animation = ModalRoute.of(context)!.animation!;
    return GalleryPreviewFrame(
      target: target,
      fit: fit,
      child: !show
          ? const SizedBox.expand()
          : AnimatedBuilder(
              animation: animation,
              child: RawImage(
                image: origin.image,
                fit: fit,
                filterQuality: origin.filterQuality,
              ),
              builder: (_, child) => Opacity(
                opacity: animation.isCompleted || !origin.canPaint ? 1 : 0,
                child: child,
              ),
            ),
    );
  }

  /// The source retains ownership of its image. The captured frame is owned
  /// by this push, including when motion is disabled or a push fails.
  static Future<void> open(
    BuildContext context, {
    GalleryPreviewOrigin? origin,
    required Widget Function(GalleryMediaHandoff?) builder,
    bool rootNavigator = false,
  }) => openForResult<void>(
    context,
    origin: origin,
    builder: builder,
    rootNavigator: rootNavigator,
  );

  /// Variant of [open] that returns the popped route result while retaining
  /// ownership of [origin] until the return transition completes.
  static Future<T?> openForResult<T>(
    BuildContext context, {
    GalleryPreviewOrigin? origin,
    required Widget Function(GalleryMediaHandoff?) builder,
    bool rootNavigator = false,
  }) async {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final handoff = !reduceMotion && origin?.canPaint == true
        ? GalleryMediaHandoff._(origin!)
        : null;
    final navigator = Navigator.of(context, rootNavigator: rootNavigator);
    final route = PageRouteBuilder<T>(
      transitionDuration: reduceMotion
          ? Duration.zero
          : WowDesignTokens.sharedElementMotion,
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : WowDesignTokens.sharedElementMotion,
      pageBuilder: (_, _, _) => builder(handoff),
      transitionsBuilder: (_, animation, _, child) => handoff == null
          ? FadeTransition(opacity: animation, child: child)
          : _GalleryMediaRouteSurface(
              handoff: handoff,
              animation: animation,
              child: child,
            ),
    );
    try {
      handoff?.origin.beginFlight();
      final result = await navigator.push<T>(route);
      await route.completed;
      return result;
    } finally {
      origin?.dispose();
    }
  }
}

class _GalleryMediaRouteSurface extends StatefulWidget {
  const _GalleryMediaRouteSurface({
    required this.handoff,
    required this.animation,
    required this.child,
  });

  final GalleryMediaHandoff handoff;
  final Animation<double> animation;
  final Widget child;

  @override
  State<_GalleryMediaRouteSurface> createState() =>
      _GalleryMediaRouteSurfaceState();
}

class _GalleryMediaRouteSurfaceState extends State<_GalleryMediaRouteSurface> {
  final _surface = GlobalKey();
  Rect? _targetBounds;
  Rect? _targetCrop;

  _FlightGeometry? _geometry(Size _) {
    final origin = widget.handoff.origin;
    final surface = _surface.currentContext?.findRenderObject();
    final target = widget.handoff.target;
    final bounds = target.globalBounds;
    final image = origin.image;
    if (surface is! RenderBox || !surface.attached || image == null) {
      return null;
    }
    if (bounds != null && !bounds.isEmpty && bounds.isFinite) {
      final pixels = Size(image.width.toDouble(), image.height.toDouble());
      final fitted = applyBoxFit(target._box!.fit, pixels, bounds.size);
      _targetBounds = Alignment.center.inscribe(fitted.destination, bounds);
      _targetCrop = Alignment.center.inscribe(
        fitted.source,
        Offset.zero & pixels,
      );
    }
    final end = _targetBounds;
    if (end == null) return null;
    final offset = -surface.localToGlobal(Offset.zero);
    return _FlightGeometry(
      origin.bounds.shift(offset),
      end.shift(offset),
      endCrop: _targetCrop,
    );
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: _surface,
    foregroundPainter: GalleryPreviewFlight._(
      widget.animation,
      widget.handoff.origin,
      _geometry,
      resolveEndBorderRadius: () =>
          widget.handoff.target.borderRadiusFor(Directionality.of(context)) ??
          BorderRadius.zero,
    ),
    child: FadeTransition(
      opacity: widget.animation.drive(
        CurveTween(curve: WowDesignTokens.flightFade),
      ),
      child: widget.child,
    ),
  );
}

class _FlightGeometry {
  const _FlightGeometry(this.start, this.end, {this.endCrop});
  final Rect start, end;
  final Rect? endCrop;
  Rect at(double value) => Rect.lerp(start, end, value)!;
}

/// Draws the already-held image with an interpolated crop. Its geometry is
/// observable for regression checks; it never represents high-resolution ready.
class GalleryPreviewFlight extends CustomPainter {
  GalleryPreviewFlight.betweenFrames(
    this.animation,
    this.origin,
    GalleryPreviewOrigin destination,
    Offset Function() surfaceOrigin, {
    double startRadius = 0,
    double endRadius = 0,
    BorderRadius? startBorderRadius,
    BorderRadius? endBorderRadius,
  }) : startBorderRadius =
           startBorderRadius ??
           (startRadius > 0
               ? BorderRadius.circular(startRadius)
               : origin.borderRadius),
       _endBorderRadius =
           endBorderRadius ??
           (endRadius > 0
               ? BorderRadius.circular(endRadius)
               : destination.borderRadius),
       _resolveEndBorderRadius = null,
       _geometry = ((_) => _FlightGeometry(
         origin.bounds.shift(-surfaceOrigin()),
         destination.bounds.shift(-surfaceOrigin()),
       )),
       _endCrop = ((pixels) {
         final image = destination.image!;
         final crop =
             destination.crop ??
             Rect.fromLTWH(
               0,
               0,
               image.width.toDouble(),
               image.height.toDouble(),
             );
         return Rect.fromLTRB(
           crop.left / image.width * pixels.width,
           crop.top / image.height * pixels.height,
           crop.right / image.width * pixels.width,
           crop.bottom / image.height * pixels.height,
         );
       }),
       interpolate = null,
       super(repaint: animation);
  GalleryPreviewFlight._(
    this.animation,
    this.origin,
    this._geometry, {
    this._resolveEndBorderRadius,
  }) : startBorderRadius = origin.borderRadius,
       _endBorderRadius = null,
       _endCrop = null,
       interpolate = null,
       super(repaint: animation);
  GalleryPreviewFlight.toTarget(
    this.animation,
    this.origin,
    GalleryPreviewTarget target,
    Offset Function() surfaceOrigin, {
    this.interpolate,
    double startRadius = 0,
    double endRadius = 0,
    BorderRadius? startBorderRadius,
    BorderRadius? endBorderRadius,
  }) : startBorderRadius =
           startBorderRadius ??
           (startRadius > 0
               ? BorderRadius.circular(startRadius)
               : origin.borderRadius),
       _endBorderRadius =
           endBorderRadius ??
           (endRadius > 0 ? BorderRadius.circular(endRadius) : null),
       _resolveEndBorderRadius = endBorderRadius == null && endRadius <= 0
           ? (() =>
                 target.borderRadiusFor(TextDirection.ltr) ?? BorderRadius.zero)
           : null,
       _endCrop = null,
       _geometry = ((_) {
         final bounds = target.globalBounds;
         final offset = -surfaceOrigin();
         final image = origin.image;
         final start = origin.bounds.shift(offset);
         if (bounds == null || bounds.isEmpty || image == null) {
           return _FlightGeometry(start, start, endCrop: origin.crop);
         }
         final pixels = Size(image.width.toDouble(), image.height.toDouble());
         final fit = applyBoxFit(target._box!.fit, pixels, bounds.size);
         return _FlightGeometry(
           start,
           Alignment.center.inscribe(fit.destination, bounds).shift(offset),
           endCrop: Alignment.center.inscribe(fit.source, Offset.zero & pixels),
         );
       }),
       super(repaint: animation);
  final Animation<double> animation;
  final GalleryPreviewOrigin origin;
  final _FlightGeometry? Function(Size) _geometry;
  final Rect Function(Size)? _endCrop;
  final Rect Function(Rect start, Rect target, double progress)? interpolate;
  final BorderRadius startBorderRadius;
  final BorderRadius? _endBorderRadius;
  final BorderRadius Function()? _resolveEndBorderRadius;
  Rect? _cachedTargetBounds;
  BorderRadius? _cachedEndBorderRadius;

  BorderRadius _resolveCachedEndBorderRadius(Rect targetBounds) {
    if (_endBorderRadius != null) return _endBorderRadius;
    if (_cachedTargetBounds == targetBounds && _cachedEndBorderRadius != null) {
      return _cachedEndBorderRadius!;
    }
    _cachedTargetBounds = targetBounds;
    return _cachedEndBorderRadius =
        _resolveEndBorderRadius?.call() ?? BorderRadius.zero;
  }

  BorderRadius get endBorderRadius =>
      _endBorderRadius ??
      _cachedEndBorderRadius ??
      _resolveEndBorderRadius?.call() ??
      BorderRadius.zero;

  static double _maxRadius(BorderRadius radius) => [
    radius.topLeft.x,
    radius.topLeft.y,
    radius.topRight.x,
    radius.topRight.y,
    radius.bottomLeft.x,
    radius.bottomLeft.y,
    radius.bottomRight.x,
    radius.bottomRight.y,
  ].reduce(math.max);

  double get startRadius => _maxRadius(startBorderRadius);
  double get endRadius => _maxRadius(endBorderRadius);

  Rect? lastPaintedBounds;
  BorderRadius? lastPaintedBorderRadius;
  @override
  void paint(Canvas canvas, Size size) {
    lastPaintedBounds = null;
    lastPaintedBorderRadius = null;
    if (animation.isCompleted || !origin.canPaint) return;
    final g = _geometry(size), image = origin.image;
    if (g == null || image == null) return;
    final value = WowDesignTokens.standardEasing.transform(animation.value);
    final destination = interpolate?.call(g.start, g.end, value) ?? g.at(value);
    final pixels = Size(image.width.toDouble(), image.height.toDouble());
    final full = Offset.zero & pixels;
    final initial = origin.crop ?? full;
    final terminal = _endCrop?.call(pixels) ?? g.endCrop ?? full;
    final largestInitial = applyBoxFit(
      BoxFit.cover,
      pixels,
      g.start.size,
    ).source;
    final largestTerminal = applyBoxFit(
      BoxFit.cover,
      pixels,
      g.end.size,
    ).source;
    final cropScale =
        (initial.width / largestInitial.width) * (1 - value) +
        (terminal.width / largestTerminal.width) * value;
    final projected =
        applyBoxFit(BoxFit.cover, pixels, destination.size).source * cropScale;
    // Transform interpolation can overshoot a pixel bound by a floating-point
    // epsilon; keep the subsequent crop-center clamp's range nonnegative.
    final cropSize = Size(
      projected.width.clamp(0.0, pixels.width),
      projected.height.clamp(0.0, pixels.height),
    );
    final center = Offset.lerp(initial.center, terminal.center, value)!;
    final crop = Rect.fromLTWH(
      (center.dx - cropSize.width / 2).clamp(0, pixels.width - cropSize.width),
      (center.dy - cropSize.height / 2).clamp(
        0,
        pixels.height - cropSize.height,
      ),
      cropSize.width,
      cropSize.height,
    );
    final borderRadius = BorderRadius.lerp(
      startBorderRadius,
      _resolveCachedEndBorderRadius(g.end),
      value,
    )!;
    final hasClip = borderRadius != BorderRadius.zero;
    if (hasClip) {
      canvas.save();
      canvas.clipRRect(borderRadius.toRRect(destination).scaleRadii());
    }
    canvas.drawImageRect(
      image,
      crop,
      destination,
      Paint()
        ..filterQuality = origin.filterQuality
        ..isAntiAlias = true,
    );
    if (hasClip) canvas.restore();
    lastPaintedBounds = destination;
    lastPaintedBorderRadius = borderRadius;
  }

  @override
  bool shouldRepaint(GalleryPreviewFlight old) => true;
}
