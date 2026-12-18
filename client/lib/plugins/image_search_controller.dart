part of 'source_registry.dart';

enum ImageSearchReviewPurpose {
  search,
  candidateValidation;

  bool allowsProvider(SourceImageSearchProvider? provider) => switch (this) {
    search => provider == null || provider.structuredEnabled,
    candidateValidation =>
      provider?.delivery == 'structured' && provider?.status == 'pending',
  };
}

enum ImageSearchGroupStatus {
  idle,
  queued,
  searching,
  cancelling,
  success,
  empty,
  limited,
  failed,
  cancelled,
  invalidated,
}

class ImageSearchRecipient {
  ImageSearchRecipient._(
    this.instanceId,
    this.pluginId,
    this.name,
    this.limits,
  );
  final String instanceId, pluginId, name;
  final SourceImageSearchDescription limits;
}

/// Explicit receiver review. Only its originating selection can be submitted.
class ImageSearchSelection {
  ImageSearchSelection._(
    this.recipients,
    this.mimeType,
    this.width,
    this.height,
    this.bytes,
  );
  final List<ImageSearchRecipient> recipients;
  final String mimeType;
  final int width, height, bytes;
}

class ImageSearchGroup {
  ImageSearchGroup._(
    this.recipient,
    this.status,
    this.attempt,
    this.result,
    this.errorCode, [
    this.candidates = const [],
  ]);
  final ImageSearchRecipient recipient;
  final ImageSearchGroupStatus status;
  final int attempt;
  final SourceImageSearchPage? result;
  final String? errorCode;
  final List<SourceImageSearchHit> candidates;
}

class ImageSearchEvidence {
  ImageSearchEvidence._(this.instanceId, this.pluginId, this.hit);
  final String instanceId, pluginId;
  final SourceImageSearchHit hit;
}

/// Exact URL and explicit page only. Scores remain in each engine's evidence.
class ImageSearchMatch {
  ImageSearchMatch._(this.sourceUrl, this.page, this.evidence);
  final Uri sourceUrl;
  final int? page;
  final List<ImageSearchEvidence> evidence;
}

class _ImageSearchService {
  _ImageSearchService(
    this.recipient,
    this.snapshot,
    this.epoch,
    this.executionContext,
  ) : group = ImageSearchGroup._(
        recipient,
        ImageSearchGroupStatus.idle,
        0,
        null,
        null,
      );
  final ImageSearchRecipient recipient;
  final _SourceExecutionSnapshot snapshot;
  final int epoch;
  final String executionContext;
  ImageSearchGroup group;
  _ScheduledImageSearch? job;
  SourceImageSearchPage? failedPage;
  int pageCount = 0;
}

/// Runs inside one MediaWorkSession.use callback. Its finally waits for all
/// actual request consumers, so returning the UI callback cannot delete an
/// image while a cancelled upload still reads it.
class ImageSearchController extends ChangeNotifier {
  ImageSearchController._(
    this.registry,
    this.input,
    this.prepared,
    this._scheduler,
    this.purpose,
  ) : _consumer = input._consuming! {
    _checkInput();
    registry._imageSearch.trackReview(this, input, _consumer);
    registry.store.addListener(_observeBindings);
    _heartbeat = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _observeBindings(),
    );
    final weak = WeakReference(this);
    unawaited(
      _consumer.then((_) => weak.target?._invalidateInput('cancelled')),
    );
    unawaited(
      input._cancel.whenCancel.then(
        (_) => weak.target?._invalidateInput('cancelled'),
      ),
    );
  }
  final SourceRegistry registry;
  final MediaWorkSession input;
  final PreparedImageSearchImage prepared;
  final ImageSearchReviewPurpose purpose;
  final Future<void> _consumer;
  final _ImageSearchScheduler _scheduler;
  static final _schedulers = Expando<_ImageSearchScheduler>();
  final _services = <String, _ImageSearchService>{};
  final _jobs = <_ScheduledImageSearch>{};
  final _selections = <Future<void>>{};
  late final Timer _heartbeat;
  PluginCancellation? _selecting;
  ImageSearchSelection? _selection;
  Future<void>? _submission, _closing;
  int _generation = 0;
  bool _closed = false;
  bool _consumersSettled = false, _notifierDisposed = false;
  String? _inputFailure;
  late final _thumbnails = _ImageSearchThumbnails(this);
  Future<MemoryImage?> thumbnail(String instanceId, SourceImageSearchHit hit) =>
      _thumbnails.load(instanceId, hit);
  Future<void> pauseThumbnails() => _thumbnails.pause();
  void resumeThumbnails() => _thumbnails.resume();

  /// The action owns the route lifetime; never return it while still rendering
  /// this controller. Preparation and receiver review perform zero uploads.
  static Future<T> run<T>(
    SourceRegistry registry,
    MediaWorkSession input,
    PreparedImageSearchImage prepared,
    Future<T> Function(ImageSearchController) action, {
    Duration Function()? clock,
    ImageSearchReviewPurpose purpose = ImageSearchReviewPurpose.search,
  }) async {
    if (!identical(input.registry, registry) ||
        !identical(prepared._input, input) ||
        input.purpose != MediaWorkPurpose.imageSearch ||
        input._consuming == null ||
        !identical(prepared._consumer, input._consuming)) {
      _SourceImageSearchSessions._invalid();
    }
    final scheduler = _schedulers[registry] ??= _ImageSearchScheduler(
      registry,
      clock,
    );
    if (clock != null && !identical(clock, scheduler.suppliedClock)) {
      throw ArgumentError(
        'Controllers sharing a registry must share its clock',
      );
    }
    final controller = ImageSearchController._(
      registry,
      input,
      prepared,
      scheduler,
      purpose,
    );
    try {
      return await action(controller);
    } finally {
      await controller.close();
    }
  }

  List<ImageSearchGroup> get groups =>
      List.unmodifiable(_services.values.map((s) => s.group));

  /// The route must stop displaying a revoked input and release its consumer.
  String? get inputErrorCode => _inputFailure;
  void checkResultCurrent(SourceImageSearchHit hit) {
    _checkInput();
    for (final service in _services.values) {
      if (service.group.candidates.contains(hit)) {
        _checkService(service);
        return;
      }
    }
    throw const PluginExecutionException(
      'Image search result expired',
      code: 'auth_changed',
    );
  }

  void verifyCurrentInput() => _checkInput();

  List<ImageSearchMatch> get matches {
    final grouped = <Object, List<ImageSearchEvidence>>{};
    for (final service in _services.values) {
      for (final hit in service.group.candidates) {
        if (hit.kind != 'work') continue;
        final evidence = ImageSearchEvidence._(
          service.recipient.instanceId,
          service.recipient.pluginId,
          hit,
        );
        (grouped[hit.mergeKey ?? Object()] ??= []).add(evidence);
      }
    }
    return List.unmodifiable(
      grouped.values.map(
        (evidence) => ImageSearchMatch._(
          evidence.first.hit.sourceUrl!,
          evidence.first.hit.page,
          List.unmodifiable(evidence),
        ),
      ),
    );
  }

  void _checkInput({bool credentials = true}) {
    if (_closed ||
        _inputFailure != null ||
        !identical(input._consuming, _consumer)) {
      throw PluginExecutionException(
        'Image search input expired',
        code: _inputFailure ?? 'cancelled',
      );
    }
    if (input._closed || input._cancel.isCancelled) {
      throw const PluginExecutionException(
        'Image input cancelled',
        code: 'cancelled',
      );
    }
    input._checkBinding();
    if (prepared._owner._closed ||
        !identical(prepared._owner._versions[input], prepared._version) ||
        prepared._owner.isPreparing(input)) {
      throw const PluginExecutionException(
        'Prepared image expired',
        code: 'upload_grant',
      );
    }
    if (credentials) prepared._check();
  }

  void _checkService(_ImageSearchService service, {bool credentials = true}) {
    if (registry.packages.activationEpoch(service.recipient.pluginId) !=
            service.epoch ||
        !registry._contexts.isCurrent(
          service.snapshot,
          includeCredentials: false,
        ) ||
        registry.accountNeedsLogin(service.recipient.instanceId) ||
        credentials &&
            !registry._contexts.canAdvanceCredentials(service.snapshot)) {
      throw const PluginExecutionException(
        'Image search service changed',
        code: 'auth_changed',
      );
    }
  }

  bool _fits(_ImageSearchService service) {
    final limits = service.recipient.limits;
    return limits.acceptedMimeTypes.contains(prepared.mimeType) &&
        prepared.bytes <= limits.maxBytes &&
        prepared.width <= limits.maxWidth &&
        prepared.height <= limits.maxHeight;
  }

  void _set(
    _ImageSearchService service,
    ImageSearchGroupStatus status, {
    SourceImageSearchPage? result,
    List<SourceImageSearchHit>? candidates,
    String? error,
  }) {
    service.group = ImageSearchGroup._(
      service.recipient,
      status,
      service.group.attempt,
      status == ImageSearchGroupStatus.invalidated
          ? null
          : result ?? service.group.result,
      error,
      status == ImageSearchGroupStatus.invalidated
          ? const []
          : candidates ?? service.group.candidates,
    );
    if (!_closed) notifyListeners();
  }

  static String _code(Object error) {
    final code = error is PluginExecutionException ? error.code : 'source';
    return RegExp(r'^[a-z_]{1,64}$').hasMatch(code) ? code : 'source';
  }

  void _invalidateInput(String code) {
    if (_closed || _inputFailure != null) return;
    _inputFailure = code;
    _selecting?.cancel();
    for (final service in _services.values) {
      _set(service, ImageSearchGroupStatus.invalidated, error: code);
    }
    if (_services.isEmpty && !_closed) notifyListeners();
    for (final job in _jobs.toList()) {
      _scheduler.cancel(job);
    }
  }

  void _observeBindings() {
    if (_closed) return;
    _thumbnails.recheck();
    try {
      _checkInput(credentials: false);
    } on PluginExecutionException catch (error) {
      _invalidateInput(error.code);
      return;
    }
    for (final service in _services.values) {
      try {
        _checkService(service, credentials: false);
      } on PluginExecutionException catch (error) {
        if (service.group.status == ImageSearchGroupStatus.invalidated) {
          continue;
        }
        _set(service, ImageSearchGroupStatus.invalidated, error: error.code);
        if (service.job case final job?) _scheduler.cancel(job);
      }
    }
  }

  /// Recheck on foreground restoration or a controlled scheduler clock change.
  void recheck() {
    _observeBindings();
    _scheduler.pump();
  }

  Future<ImageSearchSelection> select(List<String> instanceIds) {
    final pending = _select(List<String>.of(instanceIds));
    final settled = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _selections.add(settled);
    unawaited(settled.then((_) => _selections.remove(settled)));
    return pending;
  }

  Future<ImageSearchSelection> _select(List<String> instanceIds) async {
    _checkInput();
    if (instanceIds.isEmpty ||
        instanceIds.length > 8 ||
        instanceIds.toSet().length != instanceIds.length) {
      throw ArgumentError(
        'Choose between one and eight distinct service instances',
      );
    }
    final generation = ++_generation;
    _selecting?.cancel(reason: PluginCancellationReason.selectionChanged);
    final selecting = _selecting = PluginCancellation();
    _selection = null;
    _submission = null;
    final old = _jobs.toList();
    for (final job in old) {
      _scheduler.cancel(job);
    }
    await Future.wait(old.map((job) => job.done.future));
    void check() {
      _checkInput();
      selecting.check();
      if (generation != _generation) {
        throw const PluginExecutionException(
          'Selection changed',
          code: 'cancelled',
        );
      }
    }

    check();
    _services.clear();
    for (final id in List<String>.of(instanceIds)) {
      check();
      final instance = registry.store.find(id);
      if (instance.role != SourcePluginRole.imageSearch) {
        throw const PluginExecutionException(
          'Select an image-search service',
          code: 'role_operation',
        );
      }
      final snapshot = registry._contexts.capture(instance);
      final epoch = registry.packages.activationEpoch(instance.pluginId);
      final source = await registry.package(instance.pluginId);
      check();
      SourceInstanceDirectory.requireBinding(source.manifest, instance);
      final provider = source.manifest.imageSearchProvider;
      if (!purpose.allowsProvider(provider)) {
        throw const PluginExecutionException(
          'Structured image search awaits verification',
          code: 'unsupported',
        );
      }
      if (provider != null &&
          !await registry.imageServiceConfigured(id, provider)) {
        throw const PluginExecutionException('搜图服务尚未配置', code: 'auth_required');
      }
      check();
      final context = registry._contexts.executionContext(id, source);
      final description = await registry.descriptionFor(
        id,
        cancellation: selecting,
      );
      check();
      final limits = description.imageSearch;
      if (!description.capabilities.supports('imageSearch') || limits == null) {
        throw const PluginExecutionException(
          'Image search unavailable',
          code: 'unsupported',
        );
      }
      final service = _ImageSearchService(
        ImageSearchRecipient._(id, instance.pluginId, instance.name, limits),
        snapshot,
        epoch,
        context,
      );
      _checkService(service);
      _services[id] = service;
      if (!_fits(service)) {
        _set(service, ImageSearchGroupStatus.failed, error: 'input_limits');
      }
    }
    check();
    await prepared.encoding;
    check();
    final selection = _selection = ImageSearchSelection._(
      List.unmodifiable(_services.values.map((s) => s.recipient)),
      prepared.mimeType,
      prepared.width,
      prepared.height,
      prepared.bytes,
    );
    notifyListeners();
    return selection;
  }

  /// Calling this is the explicit send action for exactly the reviewed list.
  Future<void> submit(ImageSearchSelection selection) {
    _checkInput();
    if (!identical(selection, _selection)) {
      throw const PluginExecutionException(
        'Receiver review expired',
        code: 'upload_grant',
      );
    }
    if (_submission case final pending?) return pending;
    final done = Completer<void>();
    _submission = done.future;
    final generation = _generation;
    final services = _services.values
        .where((s) => s.group.status == ImageSearchGroupStatus.idle)
        .toList();
    final work = <Future<void>>[];
    try {
      for (final service in services) {
        if (_closed ||
            generation != _generation ||
            !identical(selection, _selection)) {
          break;
        }
        work.add(_enqueue(service));
      }
      unawaited(
        Future.wait(
          work,
        ).then<void>((_) => done.complete(), onError: done.completeError),
      );
    } catch (error, stack) {
      done.completeError(error, stack);
    }
    return done.future;
  }

  Future<void> _enqueue(
    _ImageSearchService service, {
    SourceImageSearchPage? previous,
  }) {
    _checkInput();
    if (service.job case final job?) return job.done.future;
    try {
      _checkService(service);
    } on PluginExecutionException catch (error) {
      _set(service, ImageSearchGroupStatus.invalidated, error: error.code);
      return Future.value();
    }
    if (!_fits(service)) {
      _set(service, ImageSearchGroupStatus.failed, error: 'input_limits');
      return Future.value();
    }
    if (previous == null) {
      service.pageCount = 0;
      service.failedPage = null;
    } else {
      service.failedPage = previous;
    }
    service.group = ImageSearchGroup._(
      service.recipient,
      ImageSearchGroupStatus.queued,
      service.group.attempt + 1,
      previous,
      null,
      previous == null ? const [] : service.group.candidates,
    );
    final job = service.job = _ScheduledImageSearch(
      this,
      service,
      _generation,
      previous,
    );
    _jobs.add(job);
    notifyListeners();
    _scheduler.enqueue(job);
    return job.done.future;
  }

  Future<void> retry(String instanceId) {
    _checkInput();
    if (_submission == null || !_services.containsKey(instanceId)) {
      throw StateError('Only a submitted service can be retried');
    }
    final service = _services[instanceId]!;
    return _enqueue(service, previous: service.failedPage);
  }

  bool canNextPage(String instanceId) {
    if (purpose == ImageSearchReviewPurpose.candidateValidation) return false;
    final service = _services[instanceId];
    return service != null &&
        service.job == null &&
        service.group.status != ImageSearchGroupStatus.invalidated &&
        service.recipient.limits.paginationMode != 'none' &&
        service.group.result?.cursor != null &&
        service.pageCount < 20 &&
        service.group.candidates.length < 1000;
  }

  /// The caller presents resend/cost wording before this explicit action.
  Future<void> nextPage(String instanceId) {
    _checkInput();
    if (!canNextPage(instanceId)) {
      throw StateError('No continuation is available');
    }
    final service = _services[instanceId]!;
    return _enqueue(service, previous: service.group.result);
  }

  Future<void> cancel(String instanceId) {
    final service = _services[instanceId];
    final job = service?.job;
    if (job == null) return Future.value();
    _scheduler.cancel(job);
    return job.done.future;
  }

  bool _current(_ScheduledImageSearch job) =>
      !_closed &&
      _inputFailure == null &&
      job.generation == _generation &&
      identical(job.service.job, job);

  Future<void> _execute(_ScheduledImageSearch job) async {
    final service = job.service;
    try {
      _checkInput();
      _checkService(service);
      job.cancel.check();
      final encoding = await prepared.encoding;
      _checkInput();
      _checkService(service);
      job.cancel.check();
      final package = await registry.package(service.recipient.pluginId);
      _checkInput();
      _checkService(service);
      job.cancel.check();
      if (registry._contexts.executionContext(
            service.recipient.instanceId,
            package,
          ) !=
          service.executionContext) {
        throw const PluginExecutionException(
          'Image service package changed',
          code: 'auth_changed',
        );
      }
      final previous = job.previous;
      final page = previous == null
          ? purpose == ImageSearchReviewPurpose.candidateValidation
                ? await registry.validatePreparedImage(
                    service.recipient.instanceId,
                    input,
                    review: this,
                    encoding: encoding,
                    cancellation: job.cancel,
                  )
                : await registry.searchPreparedImage(
                    service.recipient.instanceId,
                    input,
                    encoding: encoding,
                    cancellation: job.cancel,
                  )
          : service.recipient.limits.paginationMode == 'resubmit'
          ? await registry.resubmitImageSearchPage(
              service.recipient.instanceId,
              input,
              previous,
              encoding: encoding,
              cancellation: job.cancel,
            )
          : await registry.nextImageSearchPage(
              service.recipient.instanceId,
              input,
              previous,
              cancellation: job.cancel,
            );
      _checkInput();
      _checkService(service);
      job.cancel.check();
      if (!_current(job)) return;
      service.pageCount++;
      service.failedPage = null;
      if (page.retryAfterMs case final delay?) {
        _scheduler.delay(
          service.recipient.instanceId,
          Duration(milliseconds: delay),
        );
      }
      _set(
        service,
        page.retryAfterMs != null
            ? ImageSearchGroupStatus.limited
            : page.candidates.isEmpty
            ? ImageSearchGroupStatus.empty
            : ImageSearchGroupStatus.success,
        result: page,
        candidates: List.unmodifiable([
          if (previous != null) ...service.group.candidates,
          ...page.candidates,
        ]),
      );
    } catch (error) {
      if (!_current(job)) return;
      var code = _code(error);
      try {
        _checkInput();
      } on PluginExecutionException catch (failure) {
        _invalidateInput(failure.code);
        return;
      }
      try {
        _checkService(service);
      } on PluginExecutionException catch (failure) {
        code =
            identical(
              error,
              registry.accountAccessFailure(service.recipient.instanceId),
            )
            ? code
            : failure.code;
      }
      if (service.group.status == ImageSearchGroupStatus.invalidated) return;
      _set(
        service,
        code == 'auth_changed'
            ? ImageSearchGroupStatus.invalidated
            : job.cancel.isCancelled || code == 'cancelled'
            ? ImageSearchGroupStatus.cancelled
            : ImageSearchGroupStatus.failed,
        error: code,
      );
    } finally {
      _scheduler.delay(
        service.recipient.instanceId,
        Duration(milliseconds: service.recipient.limits.minIntervalMs),
      );
      _complete(job);
    }
  }

  void _complete(_ScheduledImageSearch job) {
    if (_current(job) &&
        job.cancel.isCancelled &&
        job.service.group.status == ImageSearchGroupStatus.cancelling) {
      _set(job.service, ImageSearchGroupStatus.cancelled, error: 'cancelled');
    }
    if (identical(job.service.job, job)) job.service.job = null;
    _jobs.remove(job);
    if (!job.done.isCompleted) job.done.complete();
  }

  Future<void> close() => _closing ??= () async {
    _closed = true;
    _heartbeat.cancel();
    registry.store.removeListener(_observeBindings);
    _selecting?.cancel(reason: PluginCancellationReason.disposed);
    final jobs = _jobs.toList();
    for (final job in jobs) {
      _scheduler.cancel(job);
    }
    await Future.wait(jobs.map((job) => job.done.future));
    await _thumbnails.close();
    await Future.wait(_selections.toList());
    _services.clear();
    registry._imageSearch.forgetReview(this);
    _consumersSettled = true;
    dispose();
  }();

  @override
  void dispose() {
    unawaited(close());
    // Keep async consumer cleanup, including reentrant notification exits,
    // ahead of releasing ChangeNotifier. Repeated close/dispose stays safe.
    if (!_consumersSettled || _notifierDisposed) return;
    _notifierDisposed = true;
    super.dispose();
  }
}

class _ScheduledImageSearch {
  _ScheduledImageSearch(
    this.owner,
    this.service,
    this.generation,
    this.previous,
  );
  final ImageSearchController owner;
  final _ImageSearchService service;
  final int generation;
  final SourceImageSearchPage? previous;
  final cancel = PluginCancellation();
  final done = Completer<void>();
  bool started = false;
  bool validationClaimed = false;

  void checkValidation() {
    if (owner.purpose != ImageSearchReviewPurpose.candidateValidation ||
        !owner._current(this) ||
        !started ||
        previous != null ||
        owner.registry._imageSearch._reviews[owner]?.input != owner.input) {
      _SourceImageSearchSessions._invalid();
    }
    owner._checkInput(credentials: false);
    owner._checkService(service, credentials: false);
    cancel.check();
  }
}

/// Shared per Registry: total <= 2, each instance <= 1, bounded waiting list.
class _ImageSearchScheduler {
  _ImageSearchScheduler(this.registry, this.suppliedClock);
  final SourceRegistry registry;
  final Duration Function()? suppliedClock;
  final _clock = Stopwatch()..start();
  Duration get now => suppliedClock?.call() ?? _clock.elapsed;
  final _queue = <_ScheduledImageSearch>[];
  final _running = <String, _ScheduledImageSearch>{};
  final _next = <String, Duration>{};
  Timer? _wake;
  bool _pumping = false;

  void delay(String id, Duration duration) {
    final until = now + duration;
    if (until > (_next[id] ?? Duration.zero)) _next[id] = until;
  }

  void enqueue(_ScheduledImageSearch job) {
    if (_queue.length >= 32) {
      job.owner._set(
        job.service,
        ImageSearchGroupStatus.failed,
        error: 'image_search_busy',
      );
      job.owner._complete(job);
      return;
    }
    _queue.add(job);
    pump();
  }

  void cancel(_ScheduledImageSearch job) {
    job.cancel.cancel();
    if (_queue.remove(job)) {
      if (job.owner._current(job) &&
          job.service.group.status != ImageSearchGroupStatus.invalidated) {
        job.owner._set(
          job.service,
          ImageSearchGroupStatus.cancelled,
          error: 'cancelled',
        );
      }
      job.owner._complete(job);
    } else if (job.started &&
        job.owner._current(job) &&
        job.service.group.status != ImageSearchGroupStatus.invalidated) {
      job.owner._set(job.service, ImageSearchGroupStatus.cancelling);
    }
    pump();
  }

  void pump() {
    if (_pumping) return;
    _pumping = true;
    _wake?.cancel();
    _wake = null;
    try {
      while (_running.length < 2) {
        final available = _queue
            .where(
              (job) =>
                  !_running.containsKey(job.service.recipient.instanceId) &&
                  (_next[job.service.recipient.instanceId] ?? Duration.zero) <=
                      now &&
                  registry._imageSearch._jobs.length < 2 &&
                  !registry._imageSearch._jobs.any(
                    (active) =>
                        active.instance.id == job.service.recipient.instanceId,
                  ),
            )
            .firstOrNull;
        if (available == null) break;
        _queue.remove(available);
        final id = available.service.recipient.instanceId;
        _running[id] = available;
        available.started = true;
        delay(
          id,
          Duration(
            milliseconds: available.service.recipient.limits.minIntervalMs,
          ),
        );
        available.owner._set(
          available.service,
          ImageSearchGroupStatus.searching,
        );
        unawaited(
          available.owner._execute(available).whenComplete(() {
            _running.remove(id);
            pump();
          }),
        );
      }
      if (_queue.isNotEmpty && _running.length < 2) {
        var wait = const Duration(milliseconds: 100);
        for (final job in _queue) {
          final remaining =
              (_next[job.service.recipient.instanceId] ?? Duration.zero) - now;
          if (remaining > Duration.zero && remaining < wait) wait = remaining;
        }
        _wake = Timer(wait, pump);
      }
    } finally {
      _pumping = false;
    }
  }
}
