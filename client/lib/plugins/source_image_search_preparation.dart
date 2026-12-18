part of 'source_registry.dart';

/// Safe output metadata, valid only for the exact active consumer and bytes.
class PreparedImageSearchImage {
  PreparedImageSearchImage._(
    this._owner,
    this._input,
    this._consumer,
    this._version,
    this.mimeType,
    this.width,
    this.height,
    this.bytes,
    this._digest,
  );
  final _SourceImageSearchPreparation _owner;
  final MediaWorkSession _input;
  final Future<void> _consumer;
  final Object _version;
  final String _digest;
  final String mimeType;
  final int width, height, bytes;

  /// Digest of the current bounded copy, without revealing its file location.
  String get sha256Digest {
    _check();
    return _digest;
  }

  void _check() {
    _input._check();
    if (_owner._closed ||
        !identical(_input._consuming, _consumer) ||
        !identical(_owner._versions[_input], _version) ||
        _owner.isPreparing(_input)) {
      throw const PluginExecutionException(
        'Prepared image expired',
        code: 'upload_grant',
      );
    }
  }

  /// Rechecks the actual working copy; source metadata cannot attest an edit.
  Future<({String mimeType, int width, int height})> get encoding async {
    _check();
    final copy = _input._copy;
    if (copy == null || await copy.length() != bytes) {
      throw const PluginExecutionException(
        'Prepared image changed',
        code: 'upload_grant',
      );
    }
    final actual = sha256
        .convert(await _readPreparationBytes(copy, bytes, _check))
        .toString();
    _check();
    if (actual != _digest) {
      throw const PluginExecutionException(
        'Prepared image changed',
        code: 'upload_grant',
      );
    }
    return (mimeType: mimeType, width: width, height: height);
  }
}

class _SourceImageSearchPreparation {
  _SourceImageSearchPreparation(this.registry);
  final SourceRegistry registry;
  final _versions = Expando<Object>();
  _ImagePreparationJob? _active;
  bool _closed = false;
  Future<void>? _closing;
  bool isPreparing(MediaWorkSession input) => identical(_active?.input, input);

  Future<PreparedImageSearchImage> prepare(
    MediaWorkSession input,
    SourceImageSearchDescription limits,
    PluginCancellation? cancellation,
  ) async {
    if (_closed) {
      throw const PluginExecutionException(
        'Image preparation cancelled',
        code: 'cancelled',
      );
    }
    if (!identical(input.registry, registry) ||
        input.purpose != MediaWorkPurpose.imageSearch ||
        input._consuming == null ||
        input._copy == null ||
        input._budgetCache == null) {
      _SourceImageSearchSessions._invalid();
    }
    input._check();
    cancellation?.check();
    if (_active != null ||
        registry._imageSearch._jobs.any((job) => identical(job.input, input))) {
      throw const PluginExecutionException(
        'Image input is busy',
        code: 'image_search_busy',
      );
    }
    final consumer = input._consuming!;
    final job = _active = _ImagePreparationJob(this, input, consumer);
    final version = Object();
    _versions[input] = version;
    final cache = input._budgetCache!;
    final reservations = MediaWorkSession._reservations[cache]!;
    final priorReservation = reservations[input]!;
    File? stage, stageCacheFile;
    CacheLease? stageLease;
    void observe() {
      try {
        job.checkBindings();
      } on PluginExecutionException catch (error) {
        job.fail(error);
      }
    }

    registry.store.addListener(observe);
    // Activation changes need not notify the store. Poll only binding state,
    // preserving the executor's in-flight secure-write renewal window.
    final heartbeat = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => observe(),
    );
    final weak = WeakReference(job);
    void cancel() => weak.target?.cancellation.cancel();
    unawaited(input._cancel.whenCancel.then((_) => cancel()));
    unawaited(consumer.then((_) => cancel()));
    if (cancellation != null) {
      unawaited(cancellation.whenCancelled.then((_) => cancel()));
    }
    try {
      await job.authorize();
      final copy = input._copy!;
      final length = await copy.length();
      job.check();
      if (length > input.maxBytes ||
          length > ImageSearchPreparationLimits.encodedBytes) {
        input._noSpace();
      }
      final source = await _readPreparationBytes(copy, length, job.check);
      job.check();
      // The service can only tighten the host/session upload ceiling.
      final bounded = SourceImageSearchDescription.fromJson({
        'acceptedMimeTypes': limits.acceptedMimeTypes,
        'maxBytes': min(limits.maxBytes, input.maxBytes),
        'maxWidth': limits.maxWidth,
        'maxHeight': limits.maxHeight,
        'uploadTargets': limits.uploadTargets
            .map((target) => target.toJson())
            .toList(),
      });
      final result = await _runImagePreparation(source, bounded, job);
      job.check();
      await job.authorize();
      await input._reserve(
        cache,
        max(priorReservation, length + result.bytes.length),
      );
      job.check();
      final random = Random.secure();
      final name = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final cacheFile = stageCacheFile = File(
        '${cache.temporary.path}/wowgallery-work-$name.${result.mimeType == 'image/png' ? 'png' : 'jpg'}',
      );
      stage = input._selected == null
          ? cacheFile
          : File(p.join(copy.parent.path, p.basename(cacheFile.path)));
      await stage.create(exclusive: true);
      cache.register(
        cacheFile,
        CacheCategory.sharing,
        instanceId: input.sourceInstanceId,
      );
      stageLease = cache.retain(cacheFile);
      job.check();
      await stage.writeAsBytes(result.bytes, flush: true);
      await job.authorize();
      job.check();
      // A fully written staged file replaces only this session's mutable copy.
      // Failure invalidates the session, so a partial result cannot be reused.
      await stage.rename(copy.path);
      job.check();
      return PreparedImageSearchImage._(
        this,
        input,
        consumer,
        version,
        result.mimeType,
        result.width,
        result.height,
        result.bytes.length,
        sha256.convert(result.bytes).toString(),
      );
    } on ImageSearchPreparationException catch (error) {
      job.check();
      input._cancel.cancel();
      throw PluginExecutionException(
        'Image preparation failed',
        code: error.code,
      );
    } catch (_) {
      final failure = job.failure;
      input._cancel.cancel();
      if (failure != null) throw failure;
      rethrow;
    } finally {
      heartbeat.cancel();
      registry.store.removeListener(observe);
      try {
        if (stage != null) {
          if (await stage.exists()) await stage.delete();
          await cache.forget(stageCacheFile ?? stage);
        }
      } catch (_) {
        input._cancel.cancel();
        rethrow;
      } finally {
        stageLease?.release();
        if (reservations.containsKey(input)) {
          reservations[input] = priorReservation;
        }
        _active = null;
        job.done.complete();
      }
    }
  }

  void invalidate(String id) {
    final job = _active;
    if (job != null && job.input.sourceInstanceId == id) {
      job.fail(
        const PluginExecutionException(
          'Image source changed',
          code: 'auth_changed',
        ),
      );
    }
  }

  Future<void> close() => _closing ??= () async {
    _closed = true;
    final job = _active;
    if (job == null) return;
    job.cancellation.cancel(reason: PluginCancellationReason.disposed);
    await job.done.future;
    await job.consumer;
  }();
}

class _ImagePreparationJob {
  _ImagePreparationJob(this.owner, this.input, this.consumer) {
    final token = nativeCancel;
    unawaited(cancellation.whenCancelled.then((_) => token.cancel()));
  }
  final _SourceImageSearchPreparation owner;
  final MediaWorkSession input;
  final Future<void> consumer;
  final cancellation = PluginCancellation();
  final nativeCancel = CancelToken();
  final done = Completer<void>();
  PluginExecutionException? failure;

  void fail(PluginExecutionException error) {
    failure ??= error;
    cancellation.cancel(reason: PluginCancellationReason.accountChanged);
  }

  void checkBindings() {
    if (failure case final error?) throw error;
    if (owner._closed ||
        input._closed ||
        input._cancel.isCancelled ||
        !identical(input._consuming, consumer)) {
      throw const PluginExecutionException(
        'Image preparation cancelled',
        code: 'cancelled',
      );
    }
    input._checkBinding();
    cancellation.check();
  }

  void check() {
    checkBindings();
    input._check();
  }

  Future<void> authorize() async {
    check();
    await input._authorize();
    check();
    try {
      await input.revalidate(cancellation: nativeCancel);
    } on PluginExecutionException catch (error) {
      if (const {'permission', 'forbidden'}.contains(error.code)) {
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

Future<Uint8List> _readPreparationBytes(
  File file,
  int expected,
  void Function() check,
) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    check();
    if (bytes.length + chunk.length > expected) {
      throw const PluginExecutionException(
        'Image input changed or exceeded its limit',
        code: 'space',
      );
    }
    bytes.add(chunk);
  }
  check();
  if (bytes.length != expected) {
    throw const PluginExecutionException('Image input changed', code: 'media');
  }
  return bytes.takeBytes();
}

Future<ImageSearchEncodedImage> _runImagePreparation(
  Uint8List bytes,
  SourceImageSearchDescription limits,
  _ImagePreparationJob job,
) async {
  final port = ReceivePort();
  final result = Completer<ImageSearchEncodedImage>();
  final exited = Completer<void>();
  final subscription = port.listen((message) {
    if (message == null) {
      if (!exited.isCompleted) exited.complete();
      if (!result.isCompleted) {
        result.completeError(
          const ImageSearchPreparationException('unsupported'),
        );
      }
    } else if (message is List && message.first == 'started') {
      try {
        job.owner.registry.imagePreparationActivity?.call(true);
      } catch (error, stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      }
    } else if (!result.isCompleted) {
      if (message is List && message.first == true) {
        result.complete(
          ImageSearchEncodedImage(
            (message[1] as TransferableTypedData).materialize().asUint8List(),
            message[2] as String,
            message[3] as int,
            message[4] as int,
          ),
        );
      } else {
        final code = message is List && message.first == false
            ? message[1] as String
            : 'unsupported';
        result.completeError(ImageSearchPreparationException(code));
      }
    }
  });
  // Observe before spawning: cancellation may win while the worker exits.
  final pending = job.cancellation.wait(
    result.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw const ImageSearchPreparationException('timeout'),
    ),
  );
  unawaited(pending.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
  Isolate? worker;
  try {
    worker = await Isolate.spawn(
      _imagePreparationEntry,
      [
        port.sendPort,
        TransferableTypedData.fromList([bytes]),
        limits,
      ],
      onExit: port.sendPort,
      onError: port.sendPort,
      errorsAreFatal: true,
    );
    return await pending;
  } finally {
    if (worker == null && !result.isCompleted) {
      result.completeError(
        const ImageSearchPreparationException('unsupported'),
      );
    }
    worker?.kill(priority: Isolate.immediate);
    if (worker != null) await exited.future;
    try {
      if (worker != null) {
        job.owner.registry.imagePreparationActivity?.call(false);
      }
    } finally {
      await subscription.cancel();
      port.close();
    }
  }
}

void _imagePreparationEntry(List<Object> arguments) {
  // Stay alive until the owner has received the result and explicitly kills us;
  // an unexpected exit is therefore a failure, never a result/exit ordering race.
  final keepAlive = ReceivePort();
  keepAlive.listen((_) {});
  final reply = arguments[0] as SendPort;
  try {
    reply.send(['started']);
    final image = prepareImageSearchBytes(
      (arguments[1] as TransferableTypedData).materialize().asUint8List(),
      arguments[2] as SourceImageSearchDescription,
    );
    reply.send([
      true,
      TransferableTypedData.fromList([image.bytes]),
      image.mimeType,
      image.width,
      image.height,
    ]);
  } on ImageSearchPreparationException catch (error) {
    reply.send([false, error.code]);
  } catch (_) {
    reply.send([false, 'unsupported']);
  }
}
