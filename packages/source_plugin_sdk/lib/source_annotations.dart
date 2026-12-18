part of 'source_plugin_sdk.dart';

/// Rectangles use original pixels, independently of the selected media variant.
class SourceAnnotation {
  SourceAnnotation.fromJson(this.data);
  final Map<String, dynamic> data;
  String get assetId => '${data['assetId']}';
  String get body => '${data['body'] ?? ''}';
  num? get x => data['x'] is num ? data['x'] as num : null;
  num? get y => data['y'] is num ? data['y'] as num : null;
  num? get width => data['width'] is num ? data['width'] as num : null;
  num? get height => data['height'] is num ? data['height'] as num : null;
  bool fits(num w, num h) =>
      [x, y, width, height].every((v) => v != null && v.isFinite) &&
      x! >= 0 &&
      y! >= 0 &&
      width! > 0 &&
      height! > 0 &&
      x! + width! <= w &&
      y! + height! <= h;
}
