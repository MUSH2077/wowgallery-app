import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'app_icon.dart';

/// Neutral grey default avatar color (matches the built-in device gallery icon).
const int kDefaultSourceAvatarColor = 0xFF9CA3AF;

typedef SourceIconTintRequest = ({Uint8List png, int color, int size});

/// Center-crops any user-selected image to a square 256×256 PNG avatar.
Uint8List prepareCustomSourceAvatar(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) throw const FormatException('Invalid avatar image');
  final side = decoded.width < decoded.height ? decoded.width : decoded.height;
  final x = (decoded.width - side) ~/ 2;
  final y = (decoded.height - side) ~/ 2;
  final cropped = img.copyCrop(decoded, x: x, y: y, width: side, height: side);
  final resized = side != 256
      ? img.copyResize(
          cropped,
          width: 256,
          height: 256,
          interpolation: img.Interpolation.average,
        )
      : cropped;
  return Uint8List.fromList(img.encodePng(resized));
}

double _smooth(double start, double end, num value) {
  final t = ((value - start) / (end - start)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Blue accent mask: 185–265 degrees, with 15-degree feathered edges.
/// Desaturated hair/skin highlights and dark outlines are protected.
double sourceIconAccentMask(num red, num green, num blue) {
  final hsv = <num>[0, 0, 0];
  img.rgbToHsv(red, green, blue, hsv);
  return _smooth(170, 185, hsv[0]) *
      (1 - _smooth(265, 280, hsv[0])) *
      _smooth(.12, .35, hsv[1]) *
      _smooth(.10, .30, hsv[2] / 255);
}

/// Runs in compute; resize first, then recolor accents. Neutral seeds also
/// control accent darkness, retaining relative shading and every alpha value.
/// Pixels outside the soft mask are untouched.
Uint8List recolorSourceIcon(SourceIconTintRequest request) {
  final decoded = img.decodePng(request.png);
  if (decoded == null) throw const FormatException('Invalid app icon');
  final size = request.size.clamp(1, 256);
  final image = decoded.width > size || decoded.height > size
      ? img.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? size : null,
          height: decoded.height > decoded.width ? size : null,
          interpolation: img.Interpolation.average,
        )
      : decoded;
  final color = request.color;
  final target = img.rgbToHsl(
    (color >> 16) & 255,
    (color >> 8) & 255,
    color & 255,
  );
  final targetHsv = <num>[0, 0, 0];
  img.rgbToHsv((color >> 16) & 255, (color >> 8) & 255, color & 255, targetHsv);
  final saturation = targetHsv[1] < .18 ? 0.0 : target[1];
  // A mid-light neutral keeps the existing gray treatment. Dark neutrals
  // produce charcoal accents while retaining detail instead of flat black.
  final lightnessScale = saturation == 0
      ? (target[2] / .65).clamp(.18, 1.0)
      : 1.0;
  final rgb = <int>[0, 0, 0];
  for (final pixel in image) {
    final weight = sourceIconAccentMask(pixel.r, pixel.g, pixel.b);
    if (weight == 0 || pixel.a == 0) continue;
    final source = img.rgbToHsl(pixel.r, pixel.g, pixel.b);
    // Interpolate in HSL along the shortest hue arc for smooth mask edges.
    final delta = saturation == 0
        ? 0.0
        : ((target[0] - source[0] + .5) % 1) - .5;
    final hue = (source[0] + delta * weight) % 1;
    final sat = source[1] * (1 + (saturation - 1) * weight);
    final lightness = source[2] * (1 + (lightnessScale - 1) * weight);
    img.hslToRgb(hue, sat, lightness, rgb);
    pixel.setRgb(rgb[0], rgb[1], rgb[2]);
  }
  return img.encodePng(image);
}

typedef SourceIconProcessor = Future<Uint8List> Function(SourceIconTintRequest);

/// Shares completed and in-flight work across all source identities. Bounded
/// by color/size, independent of source IDs and widget rebuilds.
class SourceIconCache {
  SourceIconCache({
    Future<Uint8List> Function()? load,
    SourceIconProcessor? process,
    this.capacity = 48,
  }) : assert(capacity > 0),
       _load = load ?? _loadAsset,
       _process = process ?? _background;
  static final shared = SourceIconCache();
  final Future<Uint8List> Function() _load;
  final SourceIconProcessor _process;
  final int capacity;
  Future<Uint8List>? _original;
  final _entries = <(int, int), Future<Uint8List?>>{};
  final _resolved = <(int, int), Uint8List?>{};
  final _pending = <(int, int), Future<Uint8List?>>{};

  static Future<Uint8List> _loadAsset() async {
    final data = await rootBundle.load(galleryAppIconAsset);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static Future<Uint8List> _background(SourceIconTintRequest request) =>
      compute(recolorSourceIcon, request, debugLabel: 'source-icon-tint');

  Future<Uint8List> loadBaseAsset() => _original ??= _load();

  /// Synchronous lookup for already-resolved tinted icons so widgets render on
  /// frame 0 without a waiting-frame flash.
  Uint8List? peek(int color, int size) =>
      _resolved[(color & 0xffffff, size.clamp(1, 256))];

  void put(int color, int size, Uint8List bytes) {
    final key = (color & 0xffffff, size.clamp(1, 256));
    _resolved[key] = bytes;
    _entries.remove(key);
    _entries[key] = Future<Uint8List?>.value(bytes);
    while (_entries.length > capacity) {
      final evicted = _entries.keys.first;
      _entries.remove(evicted);
      _resolved.remove(evicted);
    }
  }

  Future<Uint8List?> image(int color, int size) {
    final key = (color & 0xffffff, size.clamp(1, 256));
    final running = _pending[key];
    if (running != null) return running;
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached;
    }
    late final Future<Uint8List?> pending;
    pending = _create(key).then((bytes) {
      _pending.remove(key);
      _resolved[key] = bytes;
      _entries[key] = pending;
      while (_entries.length > capacity) {
        final evicted = _entries.keys.first;
        _entries.remove(evicted);
        _resolved.remove(evicted);
      }
      return bytes;
    });
    _pending[key] = pending;
    return pending;
  }

  Future<Uint8List?> _create((int, int) key) async {
    try {
      final bytes = await (_original ??= _load());
      return await _process((png: bytes, color: key.$1, size: key.$2));
    } catch (_) {
      // Null tells every caller to display the unchanged asset. Remember the
      // failed result too, so list rebuilds do not retry a broken resource.
      return null;
    }
  }
}
