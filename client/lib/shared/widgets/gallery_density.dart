import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../core/design_tokens.dart';
import '../../core/haptics.dart';
import '../../core/host_strings.dart';
import 'wow_toast.dart';

double galleryCardWidth(Map<String, dynamic> values, {bool landscape = false}) {
  final raw = (values['columnWidth'] as num? ?? 0).toDouble();
  if (raw > 0) return raw.clamp(120, 320);
  return switch (values[landscape ? 'densityLandscape' : 'densityPortrait']) {
    'compact' => 120,
    'comfortable' => 320,
    _ => 190,
  };
}

double galleryEffectiveSpacing(
  Map<String, dynamic> values, {
  bool landscape = false,
}) {
  final gap = (values['spacingDp'] as num? ?? 8).toDouble();
  final rawWidth = (values['columnWidth'] as num? ?? 0).toDouble();
  final requested =
      (values[landscape ? 'columnsLandscape' : 'columnsPortrait'] as num? ?? 0)
          .toInt();
  if (rawWidth > 0 || requested > 0) return gap;
  return switch (values[landscape ? 'densityLandscape' : 'densityPortrait']) {
    'compact' => (gap * 0.65).clamp(4.0, 12.0),
    'comfortable' => (gap * 1.35).clamp(10.0, 22.0),
    _ => gap,
  };
}

double scaledGalleryWidth(double base, double scale) =>
    (base * scale).clamp(120.0, 320.0);

int galleryColumns(
  double width,
  double extent,
  int requested, {
  required bool dense,
  bool resized = false,
  bool compact = false,
}) => (requested > 0 ? requested : (width / extent).round()).clamp(
  1,
  (width /
          (dense
              ? 72
              : compact
              ? 110
              : resized
              ? 120
              : 140))
      .floor()
      .clamp(1, 8),
);

bool compactCards(Map<String, dynamic> settings) =>
    settings['showTitle'] == false &&
    settings['showCreator'] == false &&
    settings['showMediaBadges'] == false;

class GridPinchConfig {
  const GridPinchConfig({
    required this.owner,
    required this.scope,
    required this.settings,
    required this.onSave,
    this.host = false,
  });
  final Object owner;
  final String scope;
  final bool host;
  final Map<String, dynamic> settings;
  final Future<void> Function(Map<String, dynamic> changes) onSave;
  bool get available =>
      const {'grid', 'masonry', 'image'}.contains(settings['layout']);
  Object get revision => (
    owner,
    scope,
    host,
    settings['layout'],
    settings['columnWidth'],
    settings['columnsPortrait'],
    settings['columnsLandscape'],
  );
  Future<void> save(Map<String, dynamic> changes) => onSave(changes);
}

class GalleryDensity extends InheritedWidget {
  const GalleryDensity({
    super.key,
    required this.columns,
    required this.width,
    required super.child,
  });
  final int? columns;
  final double? width;
  static GalleryDensity? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GalleryDensity>();
  @override
  bool updateShouldNotify(GalleryDensity oldWidget) =>
      columns != oldWidget.columns;
}

/// Wait for exactly two pointers. A single pointer stays available to the
/// scrollable, long press selection and the card's nested actions.
class _GridScaleGesture extends OneSequenceGestureRecognizer {
  final _positions = <int, Offset>{};
  late bool Function() allowed;
  late VoidCallback start;
  late ValueChanged<double> update;
  late ValueChanged<bool> finish;
  double? _span;
  double get distance =>
      (_positions.values.first - _positions.values.last).distance;
  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!allowed() || _positions.length >= 2) return;
    super.addAllowedPointer(event);
    _positions[event.pointer] = event.position;
    if (_positions.length == 2 && distance >= 16) {
      _span = distance;
      resolve(GestureDisposition.accepted);
      if (_span != null) start();
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_positions.containsKey(event.pointer)) return;
    if (event is PointerMoveEvent && _span != null) {
      _positions[event.pointer] = event.position;
      update(distance / _span!);
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_span != null) {
        _span = null;
        finish(event is PointerUpEvent);
      }
      _positions.remove(event.pointer);
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (_positions.remove(pointer) == null) return;
    if (_span != null) {
      _span = null;
      finish(false);
    }
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    resolve(GestureDisposition.rejected);
  }

  @override
  String get debugDescription => 'gallery density';
}

class GalleryPinch extends StatefulWidget {
  const GalleryPinch({
    super.key,
    required this.config,
    required this.canStart,
    required this.child,
  });
  final GridPinchConfig config;
  final bool Function() canStart;
  final Widget child;
  @override
  State<GalleryPinch> createState() => _GalleryPinchState();
}

class _GalleryPinchState extends State<GalleryPinch> {
  Timer? _dismiss;
  double? _width, _base;
  int? _columns, _before;
  double? _beforeWidth;
  bool _visible = false;
  String? _orientation;
  int _revision = 0;
  int? _initialColumns;
  double _viewWidth = 0;
  String get _key => MediaQuery.orientationOf(context) == Orientation.landscape
      ? 'columnsLandscape'
      : 'columnsPortrait';
  void _clear() {
    _dismiss?.cancel();
    _columns = null;
    _base = _width = null;
    _visible = false;
    _revision++;
  }

  @override
  void didUpdateWidget(GalleryPinch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.config, next = widget.config;
    if (old.revision == next.revision) return;
    // Do not dismiss the HUD on the notification from our own successful save.
    if (old.owner == next.owner &&
        old.host == next.host &&
        old.scope == next.scope &&
        old.settings['layout'] == next.settings['layout'] &&
        _columns != null &&
        next.settings[_orientation] == _columns &&
        next.settings['columnWidth'] == _width?.round()) {
      return;
    }
    _clear();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_orientation != _key) {
      _clear();
      _orientation = _key;
    }
  }

  void _start() {
    // Mount the scrollable even when a retained tab has not laid out yet.
    // A pointer can only reach this surface after it has a measured width.
    _viewWidth = context.size!.width;
    final values = widget.config.settings;
    _beforeWidth = _width;
    _before = _columns;
    final extent =
        _width ??
        galleryCardWidth(values, landscape: _key == 'columnsLandscape');
    final explicit = _columns ?? (values[_key] as int? ?? 0);
    _initialColumns = galleryColumns(
      _viewWidth,
      extent,
      explicit,
      dense: compactCards(values),
      resized:
          explicit > 0 &&
          (_width != null || (values['columnWidth'] as num? ?? 0) > 0),
    );
    _base = _viewWidth / _initialColumns!;
    _revision++;
  }

  void _update(double scale) {
    if (_base == null || !widget.canStart()) return;
    if ((scale - 1).abs() < .035 && _width == _beforeWidth) return;
    final dense = compactCards(widget.config.settings);
    final width = scaledGalleryWidth(_base!, scale);
    final columns = galleryColumns(
      _viewWidth,
      width,
      (_initialColumns! / scale.clamp(.2, 5.0)).round().clamp(1, 8),
      dense: dense,
      resized: true,
    );
    if (columns != (_columns ?? _initialColumns)) {
      unawaited(WowHaptics.selectionClick());
    }
    _dismiss?.cancel();
    setState(() {
      _visible = true;
      _columns = columns;
      _width = width;
    });
  }

  Future<void> _finish(bool save) async {
    if (_base == null) return;
    final revision = _revision;
    final config = widget.config;
    final width = _width;
    final previous = _before;
    final previousWidth = _beforeWidth;
    _base = null;
    void rollback() {
      if (mounted && _revision == revision) {
        setState(() {
          _width = previousWidth;
          _columns = previous;
          _visible = false;
        });
      }
    }

    if (!save || !widget.canStart()) {
      rollback();
      return;
    }
    if (width == null || !_visible) return;
    setState(() {});
    _dismiss = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _visible = false);
    });
    try {
      await config.save({'columnWidth': width.round(), _key: _columns});
    } catch (_) {
      rollback();
      if (mounted && _revision == revision) {
        showWowToast(
          context,
          ht('hCouldNotSaveDisplaySettingsTryAgain539'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  @override
  void dispose() {
    _dismiss?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale =
        _base == null ||
            _columns == null ||
            MediaQuery.disableAnimationsOf(context)
        ? 1.0
        : ((_width ?? _base!) * _columns! / _viewWidth).clamp(.91, 1.09);
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _GridScaleGesture:
            GestureRecognizerFactoryWithHandlers<_GridScaleGesture>(
              _GridScaleGesture.new,
              (g) {
                g
                  ..allowed = widget.canStart
                  ..start = _start
                  ..update = _update
                  ..finish = _finish;
              },
            ),
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          GalleryDensity(
            columns: _columns,
            width: _width,
            child: Transform.scale(scale: scale, child: widget.child),
          ),
          if (_columns != null)
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedOpacity(
                    opacity: _visible ? 1 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : WowDesignTokens.fastMotion,
                    child: DecoratedBox(
                      key: const Key('gallery-density-hud'),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .78),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text(
                          ht('hTimelineColumns', [_columns]),
                          style: Theme.of(
                            context,
                          ).textTheme.labelLarge?.copyWith(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
