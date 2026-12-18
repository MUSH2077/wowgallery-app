part of 'source_registry.dart';

/// Owns the host's short-lived attempt table. Nothing here is persisted or made
/// available to another interpreter, service instance or input session.
class _SourceImageSearchSessions {
  _SourceImageSearchSessions(this.registry);
  final SourceRegistry registry;
  final _jobs = <_ImageSearchJob>{};
  final _grants = <String, _ImageSearchJob>{};
  final _results = Expando<_ImageSearchResultAuthority>();
  final _currentResults = Expando<Map<String, Object>>();
  final _age = Stopwatch()..start();
  Duration get _now => registry.imageUploadClock?.call() ?? _age.elapsed;
  final _reviews =
      <
        ImageSearchController,
        ({MediaWorkSession input, Future<void> consumer})
      >{};
  final _inputs = <MediaWorkSession, VoidCallback>{};
  bool _closed = false;
  Future<void>? _closing;

  void trackReview(
    ImageSearchController controller,
    MediaWorkSession input,
    Future<void> consumer,
  ) {
    if (_closed) {
      throw const PluginExecutionException(
        'Image search cancelled',
        code: 'cancelled',
      );
    }
    _reviews[controller] = (input: input, consumer: consumer);
    if (!_inputs.containsKey(input)) {
      void observeClose() {
        final closing = input._closing;
        if (closing == null) return;
        input.progress.removeListener(observeClose);
        unawaited(
          closing.then<void>(
            (_) {
              _inputs.remove(input);
            },
            onError: (Object _, StackTrace __) {
              // Keep failed cleanup registered. Registry.close awaits the same
              // original Future and reports failure; the route also receives it.
            },
          ),
        );
      }

      _inputs[input] = observeClose;
      input.progress.addListener(observeClose);
    }
  }

  void forgetReview(ImageSearchController controller) =>
      _reviews.remove(controller);

  Future<SourceImageSearchPage> search(
    String serviceId,
    MediaWorkSession input,
    ({String mimeType, int width, int height})? encoding,
    PluginCancellation? cancellation, {
    SourceImageSearchPage? previous,
    bool resubmit = false,
    _ScheduledImageSearch? validation,
  }) async {
    if (_closed) {
      throw const PluginExecutionException(
        'Image search cancelled',
        code: 'cancelled',
      );
    }
    final authority = previous == null ? null : _results[previous];
    if (previous != null) {
      if (authority == null ||
          authority.candidateValidation ||
          !identical(authority.input, input) ||
          authority.instance.id != serviceId ||
          previous.cursor == null) {
        _invalidPage();
      }
      authority.check();
    }
    if (!identical(input.registry, registry) ||
        input.purpose != MediaWorkPurpose.imageSearch ||
        input._consuming == null ||
        input._copy == null ||
        input._input == null) {
      _invalid();
    }
    input._check();
    cancellation?.check();
    if (registry._imagePreparation.isPreparing(input)) {
      throw const PluginExecutionException(
        'Image input is being prepared',
        code: 'image_search_busy',
      );
    }
    final instance = registry.store.find(serviceId);
    if (instance.role != SourcePluginRole.imageSearch) _invalid();
    if (_jobs.length >= 2 || _jobs.any((job) => job.instance.id == serviceId)) {
      throw const PluginExecutionException(
        'This image search service is busy',
        code: 'image_search_busy',
      );
    }
    // Reserve before any asynchronous package/description work.
    final job = _ImageSearchJob(
      this,
      input,
      instance,
      authority?.snapshot ?? registry._contexts.capture(instance),
      authority?.activationEpoch ??
          registry.packages.activationEpoch(instance.pluginId),
      input._consuming!,
      authority,
      validation,
    );
    _jobs.add(job);
    // A new explicit upload supersedes this input/service's old results even
    // if it later fails. A failed continuation keeps its predecessor retryable.
    final versions = _currentResults[input] ??= {};
    final version = authority?.version ?? Object();
    if (authority == null) versions[serviceId] = version;
    void observe() {
      try {
        // A secure write advances revision before the executor records its
        // successful renewal. Notifications compare bindings, not that window.
        job.checkBindings();
      } on PluginExecutionException catch (error) {
        job.failure ??= error;
        job.cancellation.cancel(
          reason: PluginCancellationReason.accountChanged,
        );
      }
    }

    registry.store.addListener(observe);
    final weak = WeakReference(job);
    void cancel(PluginCancellationReason reason) {
      final current = weak.target;
      if (current != null && !current.done.isCompleted) {
        current.cancellation.cancel(reason: reason);
      }
    }

    unawaited(
      input._cancel.whenCancel.then(
        (_) => cancel(PluginCancellationReason.offscreen),
      ),
    );
    unawaited(
      job.consumer.then((_) => cancel(PluginCancellationReason.offscreen)),
    );
    if (cancellation != null) {
      unawaited(
        cancellation.whenCancelled.then(
          (_) => cancel(
            cancellation.reason ?? PluginCancellationReason.unspecified,
          ),
        ),
      );
    }
    try {
      job.check();
      if (authority != null) {
        // A rejected input cannot trigger even a service declaration request.
        await job.revalidateInput(job.inputCancel);
        job.check();
      }
      final source = await job.cancellation.wait(
        registry.package(instance.pluginId),
      );
      job.check();
      SourceInstanceDirectory.requireBinding(source.manifest, instance);
      job.executionContext = registry._contexts.executionContext(
        serviceId,
        source,
      );
      job.source = source;
      final provider = source.manifest.imageSearchProvider;
      if (!(validation?.owner.purpose ?? ImageSearchReviewPurpose.search)
          .allowsProvider(provider)) {
        throw const PluginExecutionException(
          'Structured image search awaits verification',
          code: 'unsupported',
        );
      }
      if (provider != null &&
          !await registry.imageServiceConfigured(instance.id, provider)) {
        throw const PluginExecutionException('搜图服务尚未配置', code: 'auth_required');
      }
      job.check();
      if (authority != null &&
          job.executionContext != authority.executionContext) {
        throw const PluginExecutionException(
          'Image search service changed',
          code: 'auth_changed',
        );
      }
      final raw = await registry._validatedSpecification(
        instance,
        source,
        job.cancellation,
      );
      job.check();
      final description = SourceDescription.fromJson(raw);
      if (!description.capabilities.supports('imageSearch') ||
          description.imageSearch == null) {
        throw const PluginExecutionException(
          'Image search is unavailable for this service',
          code: 'unsupported',
        );
      }
      if (resubmit && authority == null) _invalidPage();
      if (authority != null &&
          resubmit &&
          (description.imageSearch!.paginationMode != 'resubmit' ||
              !source.manifest.requiredHostCapabilities.contains(
                'imageSearch.resubmit',
              ))) {
        throw const PluginExecutionException(
          'Image resend is unavailable',
          code: 'unsupported',
        );
      }
      if (authority != null &&
          !resubmit &&
          (description.imageSearch!.paginationMode != 'continuation' ||
              !description.capabilities.supports('imageSearchPage') ||
              !source.manifest.requiredHostCapabilities.contains(
                'imageSearch.pagination',
              ))) {
        throw const PluginExecutionException(
          'Image search continuation is unavailable',
          code: 'unsupported',
        );
      }
      await job.revalidateInput(job.inputCancel);
      job.check();
      late final Map<String, dynamic> result;
      late final String attemptId;
      if (authority != null && !resubmit) {
        attemptId = authority.attemptId;
        job.pageParameters = {
          'attemptId': attemptId,
          'cursor': previous!.cursor,
        };
        job.pageTargets = description.imageSearch!.continuationTargets;
        result = await registry.call(
          serviceId,
          'imageSearchPage',
          job.pageParameters!,
          cancellation: job.cancellation,
        );
      } else {
        final copy = input._copy;
        if (copy == null) _invalid();
        final bytes = await copy.length();
        job.check();
        final random = Random.secure();
        attemptId = base64UrlEncode(
          List.generate(24, (_) => random.nextInt(256)),
        );
        final lease = job.lease = SourceImageUploadLease(
          manifest: source.manifest,
          instance: instance,
          description: description.imageSearch!,
          file: copy,
          mimeType: encoding!.mimeType,
          bytes: bytes,
          width: encoding.width,
          height: encoding.height,
          attemptId: attemptId,
          clock: registry.imageUploadClock,
          checkCurrent: job.check,
        );
        job.preflightTargets = description.imageSearch!.preflightTargets;
        _grants[lease.inputHandle] = job;
        job.uploadParameters = {
          'inputHandle': lease.inputHandle,
          'attemptId': attemptId,
          if (resubmit) 'cursor': previous!.cursor,
        };
        result = await registry.call(
          serviceId,
          'imageSearch',
          job.uploadParameters!,
          cancellation: job.cancellation,
        );
      }
      await job.revalidateInput(job.inputCancel);
      job.check();
      final page = SourceImageSearchPage.fromJson(result);
      job.check();
      final nextVersion = Object();
      versions[serviceId] = nextVersion;
      _results[page] = _ImageSearchResultAuthority(
        this,
        input,
        instance,
        job.snapshot,
        job.activationEpoch,
        job.consumer,
        job.executionContext!,
        attemptId,
        nextVersion,
        resubmit ? _now : authority?.created ?? _now,
        registry._imagePreparation._versions[input],
        validation != null,
      );
      return page;
    } catch (error) {
      // Keep a service's own authentication failure meaningful after the core
      // invalidates its account. Input revocation still takes precedence.
      input._check();
      if (identical(error, registry.accountAccessFailure(serviceId))) rethrow;
      job.check();
      if (error is FormatException) {
        throw const PluginExecutionException(
          'Invalid image search result',
          code: 'content',
        );
      }
      rethrow;
    } finally {
      registry.store.removeListener(observe);
      try {
        await job.lease?.close();
        // Runtime cancellation confirms interpreter exit separately from any
        // outstanding host HTTP. Keep this job's slot until that I/O settles.
        await Future.wait([...job.pageRequests]);
      } finally {
        final handle = job.lease?.inputHandle;
        if (handle != null) _grants.remove(handle);
        _jobs.remove(job);
        job.done.complete();
      }
    }
  }

  static Never _invalidPage() => throw const PluginExecutionException(
    'Image search result is invalid or expired',
    code: 'page_grant',
  );

  _ImageSearchJob _boundPageJob(
    String instanceId,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  ) {
    final job = _jobs
        .where(
          (job) =>
              job.instance.id == instanceId &&
              job.pageParameters != null &&
              identical(job.cancellation, cancellation),
        )
        .firstOrNull;
    if (job == null ||
        parameters.length != 2 ||
        jsonEncode(parameters) != jsonEncode(job.pageParameters)) {
      _invalidPage();
    }
    job.check();
    return job;
  }

  /// A pending service can only be exercised by a live verification review.
  /// Its existing upload grant still has to pass every bridge check.
  void checkReviewAdmission(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  ) {
    final job = _grants[parameters['inputHandle']];
    if (job == null ||
        job.instance.id != instance.id ||
        !identical(job.cancellation, cancellation) ||
        jsonEncode(parameters) != jsonEncode(job.uploadParameters) ||
        job.executionContext !=
            registry._contexts.executionContext(instance.id, source)) {
      throw const PluginExecutionException(
        'Structured image search awaits verification',
        code: 'unsupported',
      );
    }
    job.check();
  }

  void checkPageAdmission(
    String instanceId,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  ) {
    _boundPageJob(instanceId, parameters, cancellation);
  }

  _ImageSearchJob _pageJob(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  ) {
    final job = _boundPageJob(instance.id, parameters, cancellation);
    if (job.executionContext !=
            registry._contexts.executionContext(instance.id, source) ||
        !source.manifest.requiredHostCapabilities.contains(
          'imageSearch.pagination',
        )) {
      _invalidPage();
    }
    return job;
  }

  void checkPage(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  ) {
    _pageJob(instance, source, parameters, cancellation);
  }

  Future<Object?> pageHttp(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    PluginCancellation? cancellation,
    void Function() checkExecution,
  ) async {
    final job = _pageJob(instance, source, parameters, cancellation);
    final uri = arguments['url'] is String
        ? Uri.tryParse(arguments['url'] as String)
        : null;
    if (job.pageHttpClaimed ||
        uri == null ||
        !job.pageTargets.any((target) => target.accepts(uri))) {
      _invalidPage();
    }
    // Claim synchronously, before revalidation or dispatch can yield.
    job.pageHttpClaimed = true;
    return _protocolHttp(
      job,
      instance,
      source,
      arguments,
      cancel,
      checkExecution,
    );
  }

  Future<Object?> preflightHttp(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    PluginCancellation? cancellation,
    void Function() checkExecution,
  ) async {
    final job = _grants[parameters['inputHandle']];
    final uri =
        arguments['url'] is String &&
            (arguments['url'] as String).length <= 4096
        ? Uri.tryParse(arguments['url'] as String)
        : null;
    if (job == null ||
        job.instance.id != instance.id ||
        !identical(job.cancellation, cancellation) ||
        jsonEncode(parameters) != jsonEncode(job.uploadParameters) ||
        job.claimed ||
        job.preflightClaimed ||
        job.executionContext !=
            registry._contexts.executionContext(instance.id, source) ||
        !source.manifest.requiredHostCapabilities.contains(
          'imageSearch.preflight',
        ) ||
        uri == null ||
        uri.hasQuery ||
        !job.preflightTargets.any((target) => target.accepts(uri)) ||
        (arguments['method'] ?? 'GET') != 'GET' ||
        arguments.keys.any(
          (key) => !const {
            'url',
            'method',
            'responseType',
            'maxBytes',
            'redirectPolicy',
          }.contains(key),
        )) {
      _invalid();
    }
    job.check();
    job.preflightClaimed = true;
    return _protocolHttp(
      job,
      instance,
      source,
      arguments,
      cancel,
      checkExecution,
      maxBytes: 32768,
    );
  }

  Future<Object?> _protocolHttp(
    _ImageSearchJob job,
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution, {
    int maxBytes = SourceImageSearchLimits.maxResponseBytes,
  }) async {
    final settled = Completer<void>();
    job.pageRequests.add(settled.future);
    // Observe early close failures without dropping them: the search's finally
    // block always awaits the same original Future before releasing its slot.
    unawaited(
      settled.future.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    );
    final transport = _ImageSearchPageTransport(
      registry.bridge.http.httpClientAdapter,
      maxBytes: maxBytes,
    );
    final client = Dio(
      registry.bridge.http.options.copyWith(
        headers: {},
        queryParameters: {},
        extra: {},
      ),
    )..httpClientAdapter = transport;
    final bridge = SourceHostBridge(
      registry.store,
      http: client,
      platformCall: registry.bridge.platformCall,
      sessionCache: registry.bridge.sessionCache,
    );
    try {
      // The OS grant can disappear while a script is awaiting another host
      // call. Native authorization must be current immediately before HTTP.
      await job.revalidateInput(cancel);
      checkExecution();
      return await bridge.call(source.manifest, instance, 'http', {
        ...arguments,
        'redirectPolicy': 'reject',
      }, cancel);
    } catch (error) {
      // The generic HTTP bridge maps transport failures to network errors.
      // Retain the host's precise response-limit failure for this operation.
      if (transport.failure case final failure?) throw failure;
      rethrow;
    } finally {
      try {
        await transport.finish();
      } catch (error, stack) {
        settled.completeError(error, stack);
        rethrow;
      } finally {
        client.close();
        if (!settled.isCompleted) {
          settled.complete();
          job.pageRequests.remove(settled.future);
        }
      }
    }
  }

  Future<Map<String, dynamic>> upload(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution,
  ) async {
    final job = _grants[parameters['inputHandle']];
    final lease = job?.lease;
    if (job == null ||
        lease == null ||
        job.instance.id != instance.id ||
        job.claimed ||
        job.pageRequests.isNotEmpty ||
        jsonEncode(parameters) != jsonEncode(job.uploadParameters) ||
        parameters['attemptId'] != lease.attemptId ||
        job.executionContext !=
            registry._contexts.executionContext(instance.id, source)) {
      _invalid();
    }
    job.check();
    job.claimed = true;
    job.checkExecution = checkExecution;
    // Interpreter/auth work may have waited since use began. Check the actual
    // native source grant immediately before opening the upload copy.
    await job.revalidateInput(cancel);
    return lease.send(
      registry.bridge,
      source.manifest,
      instance,
      arguments,
      cancel,
    );
  }

  void invalidate(String id) {
    for (final job in _jobs) {
      if (job.instance.id == id || job.input.sourceInstanceId == id) {
        job.failure ??= const PluginExecutionException(
          'Image search context changed',
          code: 'auth_changed',
        );
        job.cancellation.cancel(
          reason: PluginCancellationReason.accountChanged,
        );
      }
    }
  }

  Future<void> close() {
    if (_closing case final pending?) return pending;
    final done = Completer<void>();
    // Publish the closing Future before notifying route listeners, which can
    // reenter close. Stop admission and signal cancellation synchronously.
    _closing = done.future;
    _closed = true;
    final current = _jobs.toList();
    final reviews = Map.of(_reviews);
    final inputs = {
      ..._inputs.keys,
      ...current.map((job) => job.input),
      ...reviews.values.map((r) => r.input),
    };
    final consumers = {
      ...current.map((job) => job.consumer),
      ...reviews.values.map((r) => r.consumer),
    };
    for (final controller in reviews.keys) {
      controller._invalidateInput('cancelled');
    }
    for (final job in current) {
      job.cancellation.cancel(reason: PluginCancellationReason.disposed);
    }
    unawaited(() async {
      try {
        await Future.wait(current.map((job) => job.done.future));
        await Future.wait(consumers);
        // A review action releases its callback before input.close, so this
        // never asks a callback to wait for its own completion.
        await Future.wait(inputs.map((input) => input.close()));
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    }());
    return done.future;
  }

  static Never _invalid() => throw const PluginExecutionException(
    'Image upload requires its active working-copy grant',
    code: 'upload_grant',
  );
}

/// Like the upload transport, borrow the host adapter without closing it.
/// Dio cancellation does not await fetch or upstream subscription cancellation;
/// the owning page job must await both before releasing its concurrency slot.
class _ImageSearchPageTransport implements HttpClientAdapter {
  _ImageSearchPageTransport(
    this.delegate, {
    this.maxBytes = SourceImageSearchLimits.maxResponseBytes,
  });
  final HttpClientAdapter delegate;
  final int maxBytes;
  final _reads = <_ImageSearchPageRead>[];
  int _received = 0;
  bool _claimed = false;
  bool _closing = false;
  Future<void>? _finishing;
  PluginExecutionException? failure;

  void _acceptBytes(int count) {
    _received += count;
    if (_received > maxBytes) {
      throw failure ??= const PluginExecutionException(
        'Image search response exceeds its size limit',
        code: 'content',
      );
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (_closing) _SourceImageSearchSessions._invalidPage();
    if (_claimed) _SourceImageSearchSessions._invalidPage();
    _claimed = true;
    // The bridge validates every redirect before issuing its next fetch.
    final read = _ImageSearchPageRead(delegate, _acceptBytes);
    _reads.add(read);
    return read.fetch(options, requestStream, cancelFuture);
  }

  Future<void> finish() => _finishing ??= () async {
    _closing = true;
    await Future.wait(_reads.map((read) => read.finish()));
  }();

  @override
  void close({bool force = false}) {}
}

class _ImageSearchPageRead {
  _ImageSearchPageRead(this.delegate, this.acceptBytes);
  final HttpClientAdapter delegate;
  final void Function(int) acceptBytes;
  final _fetchDone = Completer<void>();
  Stream<Uint8List>? _source;
  StreamSubscription<Uint8List>? _subscription;
  Future<void>? _cancelling, _finishing;
  Timer? _flushTimer;
  bool _closing = false;

  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    try {
      final response = await delegate.fetch(
        options,
        requestStream,
        cancelFuture,
      );
      final source = _source = response.stream;
      late StreamController<Uint8List> controller;
      var buffer = Uint8List(8192), buffered = 0;
      var failed = false;
      void flush() {
        _flushTimer?.cancel();
        _flushTimer = null;
        if (!failed && !_closing && !controller.isClosed && buffered > 0) {
          controller.add(Uint8List.sublistView(buffer, 0, buffered));
          buffer = Uint8List(8192);
          buffered = 0;
        }
      }

      void closeAfterCancellation() {
        // This observer closes the wrapper, while finish retains and reports
        // any error from the actual upstream cancellation Future.
        unawaited(
          _cancelSource().then<void>(
            (_) {
              unawaited(controller.close());
            },
            onError: (Object _, StackTrace __) {
              unawaited(controller.close());
            },
          ),
        );
      }

      controller = StreamController<Uint8List>(
        onListen: () {
          if (_closing) {
            closeAfterCancellation();
          } else {
            _subscription = source.listen(
              (chunk) {
                if (failed) return;
                try {
                  acceptBytes(chunk.length);
                  var offset = 0;
                  while (offset < chunk.length) {
                    final count = min(
                      buffer.length - buffered,
                      chunk.length - offset,
                    );
                    buffer.setRange(buffered, buffered + count, chunk, offset);
                    buffered += count;
                    offset += count;
                    if (buffered == buffer.length) {
                      controller.add(buffer);
                      buffer = Uint8List(8192);
                      buffered = 0;
                    }
                  }
                  if (buffered > 0) {
                    _flushTimer ??= Timer(
                      const Duration(milliseconds: 100),
                      flush,
                    );
                  }
                } catch (error, stack) {
                  failed = true;
                  controller.addError(error, stack);
                  closeAfterCancellation();
                }
              },
              onError: controller.addError,
              onDone: () {
                flush();
                unawaited(controller.close());
              },
            );
          }
        },
        onPause: () => _subscription?.pause(),
        onResume: () => _subscription?.resume(),
        onCancel: _cancelSource,
      );
      response.stream = controller.stream;
      return response;
    } finally {
      _fetchDone.complete();
    }
  }

  Future<void> _cancelSource() => _cancelling ??= () async {
    _flushTimer?.cancel();
    _flushTimer = null;
    await (_subscription ?? _source?.listen((_) {}))?.cancel();
  }();

  Future<void> finish() => _finishing ??= () async {
    _closing = true;
    await _fetchDone.future;
    await _cancelSource();
  }();
}

/// Unserializable authority attached only to an accepted host result object.
/// It never survives the input consumer, search replacement or context change.
class _ImageSearchResultAuthority {
  _ImageSearchResultAuthority(
    this.owner,
    this.input,
    this.instance,
    this.snapshot,
    this.activationEpoch,
    this.consumer,
    this.executionContext,
    this.attemptId,
    this.version,
    this.created,
    this.inputVersion,
    this.candidateValidation,
  );
  final _SourceImageSearchSessions owner;
  final MediaWorkSession input;
  final SourceInstance instance;
  final _SourceExecutionSnapshot snapshot;
  final int activationEpoch;
  final Future<void> consumer;
  final String executionContext, attemptId;
  final Object version;
  final Object? inputVersion;
  final bool candidateValidation;
  final Duration created;
  void check() {
    final age = owner._now - created;
    if (!identical(input._consuming, consumer) ||
        !identical(owner._currentResults[input]?[instance.id], version) ||
        !identical(
          owner.registry._imagePreparation._versions[input],
          inputVersion,
        ) ||
        age < Duration.zero ||
        age > const Duration(minutes: 10)) {
      _SourceImageSearchSessions._invalidPage();
    }
  }
}

class _ImageSearchJob {
  _ImageSearchJob(
    this.owner,
    this.input,
    this.instance,
    this.snapshot,
    this.activationEpoch,
    this.consumer,
    this.authority,
    this.validation,
  ) {
    final token = inputCancel;
    unawaited(cancellation.whenCancelled.then((_) => token.cancel()));
  }
  final _SourceImageSearchSessions owner;
  final MediaWorkSession input;
  final SourceInstance instance;
  final _SourceExecutionSnapshot snapshot;
  final int activationEpoch;
  final Future<void> consumer;
  final _ImageSearchResultAuthority? authority;
  final _ScheduledImageSearch? validation;
  Map<String, dynamic>? pageParameters;
  Map<String, dynamic>? uploadParameters;
  final pageRequests = <Future<void>>{};
  bool pageHttpClaimed = false;
  List<SourceImageUploadTarget> pageTargets = const [];
  bool preflightClaimed = false;
  List<SourceImageUploadTarget> preflightTargets = const [];
  final cancellation = PluginCancellation();
  final inputCancel = CancelToken();
  final done = Completer<void>();
  SourcePackage? source;
  String? executionContext;
  SourceImageUploadLease? lease;
  PluginExecutionException? failure;
  void Function()? checkExecution;
  bool claimed = false;

  void checkBindings() {
    final error = failure;
    if (error != null) throw error;
    if (owner._closed) {
      throw const PluginExecutionException(
        'Image search cancelled',
        code: 'cancelled',
      );
    }
    authority?.check();
    validation?.checkValidation();
    final registry = owner.registry;
    if (input._closed ||
        input._cancel.isCancelled ||
        !identical(input._consuming, consumer)) {
      throw const PluginExecutionException(
        'Image search cancelled',
        code: 'cancelled',
      );
    }
    input._checkBinding();
    if (activationEpoch !=
            registry.packages.activationEpoch(instance.pluginId) ||
        !registry._contexts.isCurrent(snapshot, includeCredentials: false) ||
        registry.accountNeedsLogin(instance.id)) {
      throw const PluginExecutionException(
        'Image search context changed',
        code: 'auth_changed',
      );
    }
    final package = source;
    if (package != null &&
        executionContext !=
            registry._contexts.executionContext(instance.id, package)) {
      throw const PluginExecutionException(
        'Image search service changed',
        code: 'auth_changed',
      );
    }
    cancellation.check();
  }

  void check() {
    checkBindings();
    input._check();
    if (!owner.registry._contexts.canAdvanceCredentials(snapshot)) {
      throw const PluginExecutionException(
        'Image search context changed',
        code: 'auth_changed',
      );
    }
    checkExecution?.call();
  }

  Future<void> revalidateInput(CancelToken cancel) async {
    check();
    await input._authorize();
    check();
    try {
      await input.revalidate(cancellation: cancel);
    } on PluginExecutionException catch (error) {
      if (const {'permission', 'forbidden'}.contains(error.code)) {
        // An input OS/directory revoke must not invalidate the receiving
        // service's separate account.
        throw const PluginExecutionException(
          'Image input permission was revoked',
          code: 'input_permission',
        );
      }
      rethrow;
    }
    check();
  }
}
