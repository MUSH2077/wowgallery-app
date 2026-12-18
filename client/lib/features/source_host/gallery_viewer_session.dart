part of 'gallery_viewer.dart';

class _ViewerReadingSession {
  _ViewerReadingSession(
    this.registry,
    this.work, {
    required this.commentImages,
    required this.applyBookmark,
    required this.resume,
    required this.active,
    required this.position,
    required this.restorePosition,
    required this.invalidatedChanged,
    required this.reportError,
    required this.reportPruneError,
    required this.readyChanged,
  }) : accountEpoch = registry.accountVersion(work.instanceId),
       _progress = ReaderProgressStore(registry.store.preferences);

  final SourceRegistry registry;
  final SourceWork work;
  final bool applyBookmark, resume;
  final bool commentImages;
  final bool Function() active;
  final ReaderPosition Function() position;
  final ValueChanged<ReaderPosition?> restorePosition;
  final VoidCallback invalidatedChanged, readyChanged;
  final ValueChanged<Object> reportError, reportPruneError;
  final ReaderProgressStore _progress;
  final int accountEpoch;
  String? _readerAccount, _progressEpoch;
  Timer? _progressTimer;
  bool invalidated = false, ready = false, localEditorAllowed = false;
  List<String> qualities = const [];

  bool get _remember =>
      applyBookmark &&
      registry.gallery.local(work.instanceId)['recordHistory'] != false &&
      registry.gallery.display(work.instanceId)['readerRememberProgress'] !=
          false;

  void attach() {
    registry.gallery.addListener(_accountChanged);
    registry.store.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (invalidated ||
        accountEpoch == registry.accountVersion(work.instanceId)) {
      return;
    }
    invalidated = true;
    _progressTimer?.cancel();
    _readerAccount = null;
    invalidatedChanged();
  }

  Future<void> initialize() async {
    if (commentImages) {
      // Attachment loads have their own authorized hints and no reader progress.
      ready = true;
      readyChanged();
      return;
    }
    try {
      final description = await registry.descriptionFor(work.instanceId);
      qualities = description.mediaQualities;
      try {
        final instance = registry.store.find(work.instanceId);
        final source = await registry.package(instance.pluginId);
        localEditorAllowed = EditorSourcePolicy.allows(source.manifest);
      } catch (_) {
        // Editing is optional; unavailable eligibility must not discard the
        // successful reading description or skip reader initialization.
        localEditorAllowed = false;
      }
      _readerAccount = await registry.readerAccount(
        work.instanceId,
        description,
      );
      if (isMangaWork(work)) {
        try {
          await _progress.prune();
        } catch (error) {
          if (active()) reportPruneError(error);
        }
        if (!active() || invalidated) return;
        if (accountEpoch != registry.accountVersion(work.instanceId)) {
          _accountChanged();
          return;
        }
        _progressEpoch = _progress.epoch(work.instanceId, work.id);
        final saved = resume && _remember && _readerAccount != null
            ? _progress.read(work.instanceId, _readerAccount!, work.id)
            : null;
        restorePosition(saved);
      }
    } catch (_) {
      // Existing work/media remains viewable if the description is unavailable.
      qualities = const [];
      localEditorAllowed = false;
    }
    if (!active() || invalidated) return;
    if (accountEpoch != registry.accountVersion(work.instanceId)) {
      _accountChanged();
      return;
    }
    ready = true;
    readyChanged();
  }

  void scheduleProgress() {
    if (commentImages) return;
    _progressTimer?.cancel();
    _progressTimer = Timer(const Duration(milliseconds: 250), _saveProgress);
  }

  Future<void> _saveProgress() async {
    if (invalidated ||
        !ready ||
        !_remember ||
        _readerAccount == null ||
        !isMangaWork(work) ||
        accountEpoch != registry.accountVersion(work.instanceId)) {
      return;
    }
    try {
      await _progress.save(
        work.instanceId,
        _readerAccount!,
        work.id,
        position(),
        expectedEpoch: _progressEpoch,
      );
    } catch (error) {
      if (active()) reportError(error);
    }
  }

  void saveOnClose() {
    _progressTimer?.cancel();
    unawaited(_saveProgress());
  }

  void dispose() {
    registry.gallery.removeListener(_accountChanged);
    registry.store.removeListener(_accountChanged);
  }
}

class _ViewerPresentationSession {
  _ViewerPresentationSession({required this.active, required this.changed});

  final bool Function() active;
  final VoidCallback changed;
  bool controls = false, fullscreen = false;
  bool _videoOrientation = false;
  bool surfaceActive = true;

  void toggleControls() {
    if (active() && surfaceActive) {
      controls = !controls;
      changed();
    }
  }

  Future<void> toggleFullscreen({
    required bool video,
    double? aspectRatio,
  }) async {
    fullscreen = !fullscreen;
    controls = !fullscreen;
    changed();
    if (video) {
      _videoOrientation = fullscreen;
      await setVideoFullscreen(fullscreen, aspectRatio: aspectRatio ?? 16 / 9);
    } else {
      if (_videoOrientation) {
        _videoOrientation = false;
        await setVideoFullscreen(false);
      }
      await setGalleryFullscreen(fullscreen);
    }
  }

  void restoreSystemUi() {
    if (fullscreen || _videoOrientation) {
      unawaited(
        _videoOrientation
            ? setVideoFullscreen(false)
            : setGalleryFullscreen(false),
      );
    }
  }
}
