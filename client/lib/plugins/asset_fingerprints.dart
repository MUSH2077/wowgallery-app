import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:image_hash/image_hash.dart';

import 'plugin_runtime.dart';

/// A feature of cached input bytes, never a claim about original file equality.
class AssetFingerprint {
  AssetFingerprint._(
    this.byteDigest,
    this.perceptualHash,
    this.width,
    this.height,
    List<int> rgbGrid,
  ) : rgbGrid = List.unmodifiable(rgbGrid);

  // image_hash 1.1.0 stores 63 effective DCT bits in a 64-bit value; bit 0 is
  // always zero. Do not use its 64-bit similarity ratio as match confidence.
  static const algorithmVersion =
      'image_hash1.1.0-p63-image4.10.1-bounded-static-orient-white-nearest32-rgb16-v1';
  String get algorithm => algorithmVersion;
  final String byteDigest, perceptualHash;
  final int width, height;
  final List<int> rgbGrid;

  factory AssetFingerprint.fromJson(Map<String, dynamic> value) {
    final digest = value['digest'], hash = value['hash'];
    final width = value['width'], height = value['height'];
    final rgb = value['rgb'];
    if (value['algorithm'] != algorithmVersion ||
        digest is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
        hash is! String ||
        !RegExp(r'^[0-9a-f]{15}[02468ace]$').hasMatch(hash) ||
        width is! int ||
        height is! int ||
        width < 1 ||
        height < 1 ||
        width > AssetFingerprintWorker.maxDimension ||
        height > AssetFingerprintWorker.maxDimension ||
        width * height > AssetFingerprintWorker.maxPixels ||
        rgb is! String ||
        rgb.length != 1024) {
      throw const FormatException('Unsupported cached image feature');
    }
    final grid = base64Decode(rgb);
    if (grid.length != 16 * 16 * 3) {
      throw const FormatException('Invalid cached image feature grid');
    }
    return AssetFingerprint._(digest, hash, width, height, grid);
  }

  Map<String, dynamic> toJson() => {
    'algorithm': algorithm,
    'digest': byteDigest,
    'hash': perceptualHash,
    'width': width,
    'height': height,
    'rgb': base64Encode(rgbGrid),
  };
}

enum FingerprintStatus {
  ready,
  busy,
  cancelled,
  obsolete,
  timedOut,
  cacheUnavailable,
  budgetExceeded,
  unsupported,
  workerFailure,
}

class FingerprintResult {
  const FingerprintResult._(
    this.status, {
    this.feature,
    this.inputStamp,
    this.fromCache = false,
    this.error,
    this.elapsed = Duration.zero,
  });
  final FingerprintStatus status;
  final AssetFingerprint? feature;

  /// A read-consistency receipt only. Feature cache keys use byteDigest instead.
  final String? inputStamp;
  final bool fromCache;
  final Object? error;
  final Duration elapsed;
}

typedef FingerprintLookup =
    Future<AssetFingerprint?> Function(String cachedInputDigest);

/// One terminable worker, with no retained backlog. The host supplies an already
/// cached static thumbnail and owns its cache lease until this future settles.
/// Cache lookup runs after background file hashing and before decoding; it must
/// be a bounded local read. Neither the worker nor this module requests content.
class AssetFingerprintWorker {
  AssetFingerprintWorker({Duration timeout = const Duration(seconds: 2)})
    : _timeout = timeout {
    if (timeout <= Duration.zero || timeout > const Duration(seconds: 2)) {
      throw ArgumentError('Fingerprint work budget must be within two seconds');
    }
  }
  static const maxBytes = 512 * 1024;
  static const maxPixels = 2 * 1024 * 1024;
  static const maxDimension = 4096;
  final Duration _timeout;
  bool _busy = false, _disposed = false;
  Object? _terminationError;
  void Function()? _cancelActive;
  bool get isBusy => _busy;
  bool get terminationConfirmed => _terminationError == null;

  Future<FingerprintResult> compute(
    File cachedThumbnail, {
    required PluginCancellation cancellation,
    required bool Function() isCurrent,
    FingerprintLookup? lookup,
  }) async {
    if (_disposed || cancellation.isCancelled) {
      return const FingerprintResult._(FingerprintStatus.cancelled);
    }
    if (!isCurrent()) {
      return const FingerprintResult._(FingerprintStatus.obsolete);
    }
    if (_terminationError case final error?) {
      return FingerprintResult._(FingerprintStatus.workerFailure, error: error);
    }
    if (_busy) return const FingerprintResult._(FingerprintStatus.busy);
    _busy = true;
    final clock = Stopwatch()..start();
    final resultPort = ReceivePort(), errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final completed = Completer<FingerprintResult>();
    final exited = Completer<void>();
    Isolate? isolate;
    void finish(FingerprintResult result) {
      if (!completed.isCompleted) completed.complete(result);
    }

    void cancel() {
      finish(const FingerprintResult._(FingerprintStatus.cancelled));
      isolate?.kill(priority: Isolate.immediate);
    }

    _cancelActive = cancel;
    Future<void> lookupInput(Map message) async {
      try {
        final digest = message['digest'], stamp = message['stamp'];
        final reply = message['reply'];
        if (digest is! String ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
            stamp is! String ||
            stamp.isEmpty ||
            stamp.length > 128 ||
            reply is! SendPort) {
          throw const FormatException('Invalid fingerprint worker receipt');
        }
        if (completed.isCompleted) return;
        if (!isCurrent()) {
          finish(const FingerprintResult._(FingerprintStatus.obsolete));
          return;
        }
        final cached = await lookup?.call(digest);
        if (completed.isCompleted) return;
        if (cancellation.isCancelled || _disposed) {
          cancel();
          return;
        }
        if (!isCurrent()) {
          finish(const FingerprintResult._(FingerprintStatus.obsolete));
          return;
        }
        if (cached != null) {
          if (cached.byteDigest != digest) {
            throw StateError(
              'Cached image feature digest does not match input',
            );
          }
          finish(
            FingerprintResult._(
              FingerprintStatus.ready,
              feature: cached,
              inputStamp: stamp,
              fromCache: true,
            ),
          );
        } else {
          reply.send(true);
        }
      } catch (error) {
        finish(
          FingerprintResult._(FingerprintStatus.workerFailure, error: error),
        );
      }
    }

    final resultSubscription = resultPort.listen((message) {
      try {
        if (message is! Map) {
          throw const FormatException('Invalid worker message');
        }
        if (message['kind'] == 'input') {
          unawaited(lookupInput(message));
        } else if (message['kind'] == 'ready') {
          finish(
            FingerprintResult._(
              FingerprintStatus.ready,
              feature: AssetFingerprint.fromJson(
                Map<String, dynamic>.from(message['feature'] as Map),
              ),
              inputStamp: message['stamp'] as String,
            ),
          );
        } else if (message['kind'] == 'skipped') {
          final status = FingerprintStatus.values.byName(
            message['status'] as String,
          );
          if (!const {
            FingerprintStatus.cacheUnavailable,
            FingerprintStatus.budgetExceeded,
            FingerprintStatus.unsupported,
            FingerprintStatus.obsolete,
          }.contains(status)) {
            throw const FormatException('Invalid worker outcome');
          }
          finish(FingerprintResult._(status));
        } else {
          throw const FormatException('Unknown fingerprint worker message');
        }
      } catch (error) {
        finish(
          FingerprintResult._(FingerprintStatus.workerFailure, error: error),
        );
      }
    });
    final errorSubscription = errorPort.listen((message) {
      final error = message is List && message.length == 2
          ? RemoteError('${message[0]}', '${message[1]}')
          : StateError('Fingerprint worker failed');
      finish(
        FingerprintResult._(FingerprintStatus.workerFailure, error: error),
      );
    });
    final exitSubscription = exitPort.listen((_) {
      if (!exited.isCompleted) exited.complete();
    });
    // A short-lived timer avoids retaining a .then listener on a caller's
    // potentially long-lived cancellation Future after each completed job.
    final cancellationTimer = Timer.periodic(const Duration(milliseconds: 16), (
      _,
    ) {
      if (cancellation.isCancelled || _disposed) cancel();
    });
    final deadline = Timer(_timeout, () {
      finish(const FingerprintResult._(FingerprintStatus.timedOut));
    });
    var answer = const FingerprintResult._(FingerprintStatus.workerFailure);
    try {
      isolate = await Isolate.spawn(
        _fingerprintWorkerMain,
        (cachedThumbnail.path, resultPort.sendPort),
        paused: true,
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
        errorsAreFatal: true,
      );
      if (completed.isCompleted) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        isolate.resume(isolate.pauseCapability!);
      }
      answer = await completed.future;
    } catch (error) {
      answer = FingerprintResult._(
        FingerprintStatus.workerFailure,
        error: error,
      );
    } finally {
      deadline.cancel();
      cancellationTimer.cancel();
      isolate?.kill(priority: Isolate.immediate);
      if (isolate != null) {
        try {
          await exited.future.timeout(const Duration(seconds: 1));
        } on TimeoutException catch (error) {
          // Do not admit another worker when termination is unconfirmed.
          _terminationError = error;
          answer = FingerprintResult._(
            FingerprintStatus.workerFailure,
            error: error,
          );
        }
      }
      await resultSubscription.cancel();
      await errorSubscription.cancel();
      await exitSubscription.cancel();
      resultPort.close();
      errorPort.close();
      exitPort.close();
      _cancelActive = null;
      _busy = false;
      clock.stop();
    }
    if (_terminationError == null && (_disposed || cancellation.isCancelled)) {
      answer = const FingerprintResult._(FingerprintStatus.cancelled);
    } else if (!isCurrent()) {
      answer = const FingerprintResult._(FingerprintStatus.obsolete);
    }
    return FingerprintResult._(
      answer.status,
      feature: answer.feature,
      inputStamp: answer.inputStamp,
      fromCache: answer.fromCache,
      error: answer.error,
      elapsed: clock.elapsed,
    );
  }

  void dispose() {
    _disposed = true;
    _cancelActive?.call();
  }
}

String _inputStamp(FileStat stat) =>
    '${stat.size}:${stat.modified.microsecondsSinceEpoch}:${stat.changed.microsecondsSinceEpoch}';

class _FingerprintInputRejected implements Exception {
  const _FingerprintInputRejected(this.status);
  final FingerprintStatus status;
}

const _unsupportedInput = _FingerprintInputRejected(
  FingerprintStatus.unsupported,
);
const _expandedInput = _FingerprintInputRejected(
  FingerprintStatus.budgetExceeded,
);

void _checkDimensions(int width, int height) {
  if (width < 1 ||
      height < 1 ||
      width > AssetFingerprintWorker.maxDimension ||
      height > AssetFingerprintWorker.maxDimension ||
      width * height > AssetFingerprintWorker.maxPixels) {
    throw _expandedInput;
  }
}

/// The pinned EXIF reader can revisit IFDs and copy overlapping values. Charge
/// every materialized field, including repeated pointers, before it runs.
class _ExifBudget {
  var directories = 0, entries = 0, expandedBytes = 0;

  void check(Uint8List bytes) {
    if (bytes.length < 8) throw _unsupportedInput;
    final data = ByteData.sublistView(bytes);
    final endian = switch (data.getUint16(0)) {
      0x4949 => Endian.little,
      0x4d4d => Endian.big,
      _ => throw _unsupportedInput,
    };
    if (data.getUint16(2, endian) != 42) throw _unsupportedInput;
    final subDirectories = <int>[];
    int readDirectory(int offset, {required bool root}) {
      if (++directories > 32) throw _expandedInput;
      if (offset < 8 || offset + 2 > bytes.length) throw _unsupportedInput;
      final count = data.getUint16(offset, endian);
      entries += count;
      if (entries > 1024) throw _expandedInput;
      final end = offset + 2 + count * 12;
      if (end + (root ? 4 : 0) > bytes.length) throw _unsupportedInput;
      for (var index = 0; index < count; index++) {
        final item = offset + 2 + index * 12;
        final tag = data.getUint16(item, endian);
        final format = data.getUint16(item + 2, endian);
        const sizes = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4];
        if (format < 1 || format >= sizes.length) throw _unsupportedInput;
        final elements = data.getUint32(item + 4, endian);
        final size = elements * sizes[format];
        expandedBytes += size;
        if (expandedBytes > 64 * 1024) throw _expandedInput;
        final field = size > 4 ? data.getUint32(item + 8, endian) : item + 8;
        if (field + size > bytes.length) throw _unsupportedInput;
        if (root && const {0x8769, 0xa005, 0x8825}.contains(tag)) {
          if ((format != 4 && format != 13) || elements != 1) {
            throw _unsupportedInput;
          }
          subDirectories.add(data.getUint32(field, endian));
        }
      }
      return root ? data.getUint32(end, endian) : 0;
    }

    var offset = data.getUint32(4, endian);
    final visited = <int>{};
    while (offset != 0) {
      if (!visited.add(offset)) throw _unsupportedInput;
      offset = readDirectory(offset, root: true);
    }
    for (final offset in subDirectories) {
      readDirectory(offset, root: false);
    }
  }
}

/// JpegDecoder.startDecode already allocates DCT blocks. Bound the only
/// supported frame and its component sampling before calling that method.
void _checkJpeg(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final metadata = _ExifBudget();
  var offset = 2, segments = 0;
  Set<int>? components;
  var sawScan = false, sawExif = false;
  while (offset < bytes.length) {
    if (bytes[offset++] != 0xff) {
      if (!sawScan) throw _unsupportedInput;
      continue;
    }
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset == bytes.length) throw _unsupportedInput;
    final marker = bytes[offset++];
    if (marker == 0 || (marker >= 0xd0 && marker <= 0xd7)) {
      if (!sawScan) throw _unsupportedInput;
      continue;
    }
    if (++segments > 4096) throw _expandedInput;
    if (marker == 0xd9) {
      if (components == null || !sawScan) throw _unsupportedInput;
      return;
    }
    if (!const {
          0xc0,
          0xc1,
          0xc2,
          0xc4,
          0xda,
          0xdb,
          0xdd,
          0xfe,
        }.contains(marker) &&
        !(marker >= 0xe0 && marker <= 0xef)) {
      throw _unsupportedInput;
    }
    if (offset + 2 > bytes.length) throw _unsupportedInput;
    final length = data.getUint16(offset), start = offset + 2;
    final end = offset + length;
    if (length < 2 || end > bytes.length) throw _unsupportedInput;
    if (marker == 0xe1 && length < 8) throw _unsupportedInput;
    if (marker >= 0xc0 && marker <= 0xc2) {
      if (components != null || length < 8 || bytes[start] != 8) {
        throw _unsupportedInput;
      }
      final height = data.getUint16(start + 1);
      final width = data.getUint16(start + 3);
      _checkDimensions(width, height);
      final count = bytes[start + 5];
      if (!const {1, 3, 4}.contains(count) || length != 8 + count * 3) {
        throw _unsupportedInput;
      }
      components = <int>{};
      for (var index = 0; index < count; index++) {
        final item = start + 6 + index * 3;
        final sampling = bytes[item + 1];
        final horizontal = sampling >> 4, vertical = sampling & 15;
        if (!components.add(bytes[item]) ||
            horizontal < 1 ||
            horizontal > 4 ||
            vertical < 1 ||
            vertical > 4 ||
            bytes[item + 2] > 3) {
          throw _unsupportedInput;
        }
      }
    } else if (marker == 0xda) {
      if (components == null || length < 6) throw _unsupportedInput;
      final count = bytes[start];
      if (count < 1 || count > 4 || length != 6 + count * 2) {
        throw _unsupportedInput;
      }
      final scanComponents = <int>{};
      for (var index = 0; index < count; index++) {
        final id = bytes[start + 1 + index * 2];
        if (!components.contains(id) || !scanComponents.add(id)) {
          throw _unsupportedInput;
        }
      }
      sawScan = true;
    } else if (marker == 0xe1 &&
        length >= 8 &&
        data.getUint32(start) == 0x45786966 &&
        data.getUint16(start + 4) == 0) {
      // ExifData.read retains directories across APP1 blocks, then follows old
      // sub-IFD offsets in the new block. Do not allow that stateful ambiguity.
      if (sawExif) throw _unsupportedInput;
      sawExif = true;
      metadata.check(Uint8List.sublistView(bytes, start + 6, end));
    }
    offset = end;
  }
  throw _unsupportedInput;
}

void _checkWebP(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(4, Endian.little) + 8 != bytes.length) {
    throw _unsupportedInput;
  }
  final metadata = _ExifBudget();
  var offset = 12, chunks = 0;
  while (offset + 8 <= bytes.length) {
    if (++chunks > 4096) throw _expandedInput;
    final type = data.getUint32(offset);
    final size = data.getUint32(offset + 4, Endian.little);
    final start = offset + 8, end = start + size;
    final paddedEnd = end + (size & 1);
    if (paddedEnd > bytes.length) throw _unsupportedInput;
    if (type == 0x414e494d || type == 0x414e4d46) throw _unsupportedInput;
    if ((type == 0x56503858 && size != 10) ||
        (type == 0x414c5048 && size < 1)) {
      throw _unsupportedInput;
    }
    if (type == 0x45584946) {
      metadata.check(Uint8List.sublistView(bytes, start, end));
    }
    offset = paddedEnd;
  }
  if (offset != bytes.length) throw _unsupportedInput;
}

img.Decoder _staticDecoder(Uint8List bytes) {
  if (bytes.length < 12) throw _unsupportedInput;
  final data = ByteData.sublistView(bytes);
  if (bytes[0] == 0xff && bytes[1] == 0xd8) {
    _checkJpeg(bytes);
    return img.JpegDecoder();
  }
  if (data.getUint32(0) == 0x89504e47 && data.getUint32(4) == 0x0d0a1a0a) {
    return img.PngDecoder();
  }
  final prefix = String.fromCharCodes(Uint8List.sublistView(bytes, 0, 6));
  if (prefix == 'GIF87a' || prefix == 'GIF89a') return img.GifDecoder();
  if (data.getUint32(0) == 0x52494646 && data.getUint32(8) == 0x57454250) {
    _checkWebP(bytes);
    return img.WebPDecoder();
  }
  throw _unsupportedInput;
}

/// Bounds the pinned PNG codec's eager IDAT inflation before decodeFrame can
/// materialize it. Chunk boundaries must agree with that codec's header reader.
class _PngInput {
  _PngInput(this.imageData, this.profile);
  final List<Uint8List> imageData;
  final Uint8List? profile;

  factory _PngInput.inspect(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final blocks = <Uint8List>[];
    Uint8List? profile;
    var offset = 8, chunks = 0, colorType = -1;
    var sawHeader = false, endedImageData = false, compressedBytes = 0;
    while (offset + 12 <= bytes.length) {
      if (++chunks > 4096) throw _expandedInput;
      final length = data.getUint32(offset);
      final start = offset + 8, end = start + length;
      if (end + 4 > bytes.length) throw _unsupportedInput;
      final type = String.fromCharCodes(
        Uint8List.sublistView(bytes, offset + 4, start),
      );
      if (!sawHeader && type != 'IHDR') throw _unsupportedInput;
      if (type != 'IDAT' && blocks.isNotEmpty) endedImageData = true;
      switch (type) {
        case 'IHDR':
          if (sawHeader || length != 13) throw _unsupportedInput;
          sawHeader = true;
          colorType = bytes[start + 9];
          if (bytes[start + 10] != 0 ||
              bytes[start + 11] != 0 ||
              bytes[start + 12] > 1) {
            throw _unsupportedInput;
          }
        case 'acTL' || 'fcTL' || 'fdAT':
          throw _unsupportedInput;
        case 'IDAT':
          if (endedImageData) throw _unsupportedInput;
          compressedBytes += length;
          blocks.add(Uint8List.sublistView(bytes, start, end));
        case 'iCCP':
          if (profile != null) throw _unsupportedInput;
          final chunk = Uint8List.sublistView(bytes, start, end);
          final nameEnd = chunk.indexOf(0);
          if (nameEnd < 1 ||
              nameEnd > 79 ||
              nameEnd + 2 >= length ||
              chunk[nameEnd + 1] != 0) {
            throw _unsupportedInput;
          }
          profile = Uint8List.sublistView(chunk, nameEnd + 2);
        case 'pHYs':
          if (length != 9) throw _unsupportedInput;
        case 'gAMA':
          if (length != 4) throw _unsupportedInput;
        case 'bKGD':
          final expected = switch (colorType) {
            0 || 4 => 2,
            2 || 6 => 6,
            3 => 1,
            _ => -1,
          };
          if (length != expected) throw _unsupportedInput;
        case 'IEND':
          if (length != 0 || end + 4 != bytes.length || compressedBytes == 0) {
            throw _unsupportedInput;
          }
          return _PngInput(blocks, profile);
      }
      offset = end + 4;
    }
    throw _unsupportedInput;
  }

  void checkExpansion(int width, int height) {
    // At most 8 bytes per pixel (16-bit RGBA), plus conservative Adam7 row
    // padding/filter overhead across seven passes. No inflated bytes retained.
    _checkInflation(imageData, width * height * 8 + height * 14 + 64);
    if (profile case final compressed?) {
      _checkInflation([compressed], 64 * 1024);
    }
  }
}

class _ExpansionCounter implements Sink<List<int>> {
  _ExpansionCounter(this.limit);
  final int limit;
  var length = 0;
  @override
  void add(List<int> data) {
    length += data.length;
    if (length > limit) throw _expandedInput;
  }

  @override
  void close() {}
}

void _checkInflation(List<Uint8List> blocks, int limit) {
  final decoder = ZLibDecoder().startChunkedConversion(
    _ExpansionCounter(limit),
  );
  try {
    for (final block in blocks) {
      for (var offset = 0; offset < block.length; offset += 4096) {
        final end = offset + 4096 < block.length ? offset + 4096 : block.length;
        decoder.addSlice(block, offset, end, false);
      }
    }
  } finally {
    // The pinned Dart filter marks itself closed when the counting sink throws.
    decoder.close();
  }
}

Future<void> _fingerprintWorkerMain((String, SendPort) request) async {
  final (path, parent) = request;
  void skipped(FingerprintStatus status) =>
      parent.send({'kind': 'skipped', 'status': status.name});
  try {
    final file = File(path);
    final before = file.statSync();
    if (before.type != FileSystemEntityType.file) {
      skipped(FingerprintStatus.cacheUnavailable);
      return;
    }
    if (before.size < 1 || before.size > AssetFingerprintWorker.maxBytes) {
      skipped(FingerprintStatus.budgetExceeded);
      return;
    }
    final handle = file.openSync();
    final bytes = (() {
      try {
        return handle.readSync(AssetFingerprintWorker.maxBytes + 1);
      } finally {
        handle.closeSync();
      }
    })();
    final after = file.statSync();
    if (_inputStamp(before) != _inputStamp(after) ||
        bytes.length != before.size) {
      skipped(FingerprintStatus.obsolete);
      return;
    }
    final digest = sha256.convert(bytes).toString();
    final decision = ReceivePort();
    try {
      parent.send({
        'kind': 'input',
        'digest': digest,
        'stamp': _inputStamp(after),
        'reply': decision.sendPort,
      });
      if (await decision.first != true) return;
    } finally {
      decision.close();
    }
    final decoder = _staticDecoder(bytes);
    final png = decoder.format == img.ImageFormat.png
        ? _PngInput.inspect(bytes)
        : null;
    final info = decoder.startDecode(bytes);
    final staticFrame = info is img.WebPInfo
        ? !info.hasAnimation && info.numFrames == 0 && decoder.numFrames() == 0
        : info?.numFrames == 1 && decoder.numFrames() == 1;
    if (info == null ||
        !staticFrame ||
        (info is img.PngInfo && info.isAnimated)) {
      skipped(FingerprintStatus.unsupported);
      return;
    }
    _checkDimensions(info.width, info.height);
    png?.checkExpansion(info.width, info.height);
    final decoded = decoder.decodeFrame(0);
    if (decoded == null || decoded.numFrames != 1) {
      skipped(FingerprintStatus.unsupported);
      return;
    }
    final oriented = img.bakeOrientation(decoded);
    final opaque = img.Image(width: oriented.width, height: oriented.height);
    img.fill(opaque, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(opaque, oriented);
    final hash = ImageHasher.perceptual(
      opaque,
    ).hash.toRadixString(16).padLeft(16, '0');
    final grid = img.copyResize(opaque, width: 16, height: 16);
    final rgb = <int>[];
    for (final pixel in grid) {
      rgb.addAll([pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()]);
    }
    parent.send({
      'kind': 'ready',
      'stamp': _inputStamp(after),
      'feature': AssetFingerprint._(
        digest,
        hash,
        oriented.width,
        oriented.height,
        rgb,
      ).toJson(),
    });
  } on FileSystemException {
    skipped(FingerprintStatus.cacheUnavailable);
  } on _FingerprintInputRejected catch (error) {
    skipped(error.status);
  } on img.ImageException {
    skipped(FingerprintStatus.unsupported);
  } on FormatException {
    skipped(FingerprintStatus.unsupported);
  } on RangeError {
    skipped(FingerprintStatus.unsupported);
  }
}
