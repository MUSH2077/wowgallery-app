part of 'gallery_viewer.dart';

class _ViewerLayout {
  _ViewerLayout(this.work, int initial)
    : index = work.assets.isEmpty
          ? 0
          : initial.clamp(0, work.assets.length - 1) {
    pages = PageController(initialPage: index);
  }

  final SourceWork work;
  int index;
  double fraction = 0;
  late PageController pages;
  final Set<PageController> retiredPages = {};
  final Map<int, PhotoViewScaleStateController> scales = {};
  final Map<int, PhotoViewController> controllers = {};
  final ContinuousReaderController continuousPages =
      ContinuousReaderController();
  Set<int> visiblePages = {};
  Map<String, dynamic> preferences = {};
  String mode = 'ltr', fit = 'screen';
  bool showAnnotations = false;
  int pointers = 0, gestureIndex = 0;
  Offset? start;

  bool get continuous => mode == 'continuous' && !showAnnotations;
  bool get isManga => isMangaWork(work);
  double get doubleTapScale =>
      double.tryParse('${preferences['readerDoubleTapScale'] ?? '2.0'}') ?? 2.0;
  bool get volumeKeysEnabled =>
      isManga && preferences['readerVolumeKeys'] == true;
  bool get tapZonesEnabled =>
      isManga && !continuous && preferences['readerTapZones'] == true;
  bool get keepScreenOnEnabled =>
      isManga && preferences['readerKeepScreenOn'] == true;
  Color background(BuildContext context) =>
      preferences['readerBackground'] == 'theme'
      ? Theme.of(context).scaffoldBackgroundColor
      : Colors.black;
  Color foreground(BuildContext context) =>
      preferences['readerBackground'] == 'theme'
      ? Theme.of(context).colorScheme.onSurface
      : Colors.white;

  void _replacePages() {
    final previous = pages;
    retiredPages.add(previous);
    pages = PageController(initialPage: index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (retiredPages.remove(previous)) previous.dispose();
    });
  }

  void restorePosition(ReaderPosition? saved) {
    if (saved != null) {
      final nextIndex = saved.resolve(work.assets);
      final changedPage = nextIndex != index;
      index = nextIndex;
      fraction = '${work.assets[index]['id']}' == saved.assetId
          ? saved.fraction
          : 0;
      if (changedPage) {
        if (pages.hasClients) {
          pages.jumpToPage(index);
        } else {
          _replacePages();
        }
      }
    }
    continuousPages.anchor = ReaderAnchor(index, fraction);
  }

  void _reset() {
    continuousPages.anchor = ReaderAnchor(index, fraction);
    visiblePages = {};
    for (final scale in scales.values) {
      scale.reset();
    }
    _replacePages();
  }

  bool configure(Map<String, dynamic> next) {
    final manga = isMangaWork(work);
    final nextMode = manga ? '${next['readerMode']}' : 'ltr';
    final nextFit = manga ? '${next['readerFit']}' : 'screen';
    final reset = mode != nextMode || fit != nextFit;
    preferences = next;
    mode = nextMode;
    fit = nextFit;
    if (reset) _reset();
    return reset;
  }

  void setAnnotations(bool enabled) {
    // Contained annotation canvases and ordinary images use different scale units.
    _reset();
    showAnnotations = enabled;
  }

  void pageChanged(int page) {
    start = null;
    pointers = 0;
    index = page;
    fraction = 0;
  }

  bool anchorChanged(ReaderAnchor anchor) {
    final changed = index != anchor.index;
    index = anchor.index;
    fraction = anchor.fraction;
    return changed;
  }

  void disposeContinuous() => continuousPages.dispose();

  void disposePages() {
    for (final controller in retiredPages) {
      controller.dispose();
    }
    retiredPages.clear();
    pages.dispose();
    for (final scale in scales.values) {
      scale.dispose();
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
  }
}

Size? _viewerOriginalSize(Map<String, dynamic> asset) {
  final w = asset['width'], h = asset['height'];
  return w is num &&
          h is num &&
          w.isFinite &&
          h.isFinite &&
          w > 0 &&
          h > 0 &&
          w <= 100000 &&
          h <= 100000
      ? Size(w.toDouble(), h.toDouble())
      : null;
}
