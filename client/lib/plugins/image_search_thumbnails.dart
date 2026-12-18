part of 'source_registry.dart';

/// One review owns all thumbnail consumers and their memory-cache entries.
/// Accepted hit identity, rather than its URL, is the authority to read.
class _ImageSearchThumbnails {
  _ImageSearchThumbnails(this.owner);
  final ImageSearchController owner;
  final _entries = <SourceImageSearchHit, Future<MemoryImage?>>{};
  final _images = <MemoryImage>{};
  final _retry = <SourceImageSearchHit>{};
  final _reads = <CancelToken>{};
  final _checks = <CancelToken, void Function()>{};
  final _waiting = <Completer<void>>[];
  bool _paused = false, _closed = false;
  int _active = 0, _reserved = 0;
  static const _limit = 128 * 1024;

  Future<MemoryImage?> load(String serviceId, SourceImageSearchHit hit) {
    if (_closed || _paused || hit.thumbnail == null) return Future.value();
    final service = owner._services[serviceId];
    if (service == null || !service.group.candidates.take(4).contains(hit)) {
      return Future.value();
    }
    if (_entries[hit] case final existing?) return existing;
    if (_entries.length >= 16 || _reserved + _limit > 2 * 1024 * 1024) {
      return Future.value();
    }
    return _entries.putIfAbsent(hit, () {
      _reserved += _limit;
      return _load(service, hit);
    });
  }

  Future<MemoryImage?> _load(
    _ImageSearchService service,
    SourceImageSearchHit hit,
  ) async {
    final token = CancelToken();
    _reads.add(token);
    final generation = owner._generation;
    void check() {
      owner._checkInput();
      owner._checkService(service);
      if (_closed ||
          _paused ||
          token.isCancelled ||
          generation != owner._generation ||
          !identical(owner._services[service.recipient.instanceId], service) ||
          !service.group.candidates.contains(hit) ||
          service.group.status == ImageSearchGroupStatus.invalidated) {
        throw const PluginExecutionException(
          'Thumbnail expired',
          code: 'cancelled',
        );
      }
    }

    _checks[token] = check;
    Completer<void>? queued;
    var acquired = false;
    _ImageSearchPageTransport? transport;
    Dio? client;
    try {
      check();
      while (_active >= 2) {
        queued = Completer<void>();
        _waiting.add(queued);
        await queued.future;
        check();
      }
      _active++;
      acquired = true;
      check();
      final package = await owner.registry.package(service.recipient.pluginId);
      check();
      final thumbnail = hit.thumbnail!;
      Uint8List bytes;
      if (thumbnail.inlineBytes case final inline?) {
        if (!package.manifest.requiredHostCapabilities.contains(
          'imageSearch.inlineThumbnails',
        )) {
          throw const PluginExecutionException(
            'Undeclared inline thumbnail',
            code: 'permission',
          );
        }
        bytes = inline;
      } else {
        final uri = thumbnail.url!;
        if (!package.manifest.permissions.contains('http') ||
            uri.scheme != 'https' ||
            uri.port != 443 ||
            uri.hasFragment) {
          throw const PluginExecutionException(
            'Thumbnail domain unavailable',
            code: 'permission',
          );
        }
        owner.registry.bridge.checkUri(
          package.manifest,
          owner.registry.store.find(service.recipient.instanceId),
          uri,
        );
        transport = _ImageSearchPageTransport(
          owner.registry.bridge.http.httpClientAdapter,
          maxBytes: _limit,
        );
        client = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 10),
            sendTimeout: const Duration(seconds: 10),
          ),
        )..httpClientAdapter = transport;
        final response = await client.getUri<List<int>>(
          uri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: false,
            headers: const {
              'Accept': 'image/png,image/jpeg,image/webp,image/gif',
            },
            validateStatus: (_) => true,
          ),
        );
        check();
        if (response.statusCode != 200 || response.data == null) return null;
        bytes = Uint8List.fromList(response.data!);
      }
      check();
      if (bytes.isEmpty || bytes.length > _limit) return null;
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        check();
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          check();
          if (descriptor.width > 512 || descriptor.height > 512) return null;
          final codec = await descriptor.instantiateCodec();
          try {
            check();
            if (codec.frameCount != 1) return null;
            final frame = await codec.getNextFrame();
            frame.image.dispose();
            check();
          } finally {
            codec.dispose();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
      final image = MemoryImage(bytes);
      _images.add(image);
      return image;
    } on Exception {
      // An optional preview failure never hides the result's source evidence.
      return null;
    } finally {
      try {
        await transport?.finish();
      } finally {
        client?.close();
        _reads.remove(token);
        if (token.isCancelled && !_closed) _retry.add(hit);
        _checks.remove(token);
        if (queued != null) _waiting.remove(queued);
        if (acquired) {
          _active--;
          if (_waiting.isNotEmpty) {
            _waiting.removeAt(0).complete();
          }
        }
      }
    }
  }

  void recheck() {
    for (final entry in _checks.entries.toList()) {
      try {
        entry.value();
      } on Exception {
        entry.key.cancel();
      }
    }
  }

  Future<void> pause() async {
    _paused = true;
    for (final token in _reads.toList()) {
      token.cancel();
    }
    // Wake waiting requests so that each observes cancellation and settles.
    for (final waiter in _waiting.toList()) {
      waiter.complete();
    }
    _waiting.clear();
    await Future.wait(_entries.values);
  }

  void resume() {
    if (!_closed) {
      for (final hit in _retry) {
        _entries.remove(hit);
      }
      _retry.clear();
      _paused = false;
    }
  }

  Future<void> close() async {
    _closed = true;
    await pause();
    for (final image in _images) {
      await image.evict();
    }
    _images.clear();
    _entries.clear();
  }
}
