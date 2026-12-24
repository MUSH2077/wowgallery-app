import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';

/// One aspect-ratio preset displayed inside the image-search crop bar.
class ImageSearchCropPreset {
  const ImageSearchCropPreset({
    required this.id,
    required this.ratio,
    this.labelKey,
    this.labelLiteral,
    this.recommended = false,
  }) : assert(labelKey != null || labelLiteral != null);

  final String id;
  final double ratio;
  final String? labelKey;
  final String? labelLiteral;
  final bool recommended;

  String label() => labelLiteral ?? ht(labelKey!);

  bool matches(double? activeRatio) {
    if (activeRatio == null) return false;
    if (ratio < 0) return activeRatio < 0;
    if (ratio == 0) return activeRatio == 0;
    return (activeRatio - ratio).abs() < 0.015;
  }

  AspectRatioItem toAspectRatioItem() =>
      AspectRatioItem(text: label(), value: ratio);
}

/// Declarative crop guidance derived solely from selected provider categories
/// and shared upload limits — never from hardcoded site names.
class ImageSearchCropProfile {
  const ImageSearchCropProfile({
    required this.categories,
    required this.recipientNames,
    required this.presets,
    required this.guidanceKey,
    this.maxWidth,
    this.maxHeight,
    this.maxBytes,
  });

  final List<String> categories;
  final List<String> recipientNames;
  final List<ImageSearchCropPreset> presets;
  final String guidanceKey;
  final int? maxWidth;
  final int? maxHeight;
  final int? maxBytes;

  static const _free = ImageSearchCropPreset(
    id: 'free',
    ratio: -1,
    labelKey: 'hImageEditorFreeRatio',
  );
  static const _freeRec = ImageSearchCropPreset(
    id: 'free',
    ratio: -1,
    labelKey: 'hImageEditorFreeRatio',
    recommended: true,
  );
  static const _original = ImageSearchCropPreset(
    id: 'original',
    ratio: 0,
    labelKey: 'hImageEditorOriginalRatio',
  );
  static const _ratio16x9 = ImageSearchCropPreset(
    id: '16x9',
    ratio: 16 / 9,
    labelLiteral: '16:9',
  );
  static const _ratio16x9Rec = ImageSearchCropPreset(
    id: '16x9',
    ratio: 16 / 9,
    labelLiteral: '16:9',
    recommended: true,
  );
  static const _ratio4x3 = ImageSearchCropPreset(
    id: '4x3',
    ratio: 4 / 3,
    labelLiteral: '4:3',
  );
  static const _ratio4x3Rec = ImageSearchCropPreset(
    id: '4x3',
    ratio: 4 / 3,
    labelLiteral: '4:3',
    recommended: true,
  );
  static const _ratio1x1 = ImageSearchCropPreset(
    id: '1x1',
    ratio: 1,
    labelLiteral: '1:1',
  );
  static const _ratio1x1Rec = ImageSearchCropPreset(
    id: '1x1',
    ratio: 1,
    labelLiteral: '1:1',
    recommended: true,
  );
  static const _ratio3x4 = ImageSearchCropPreset(
    id: '3x4',
    ratio: 3 / 4,
    labelLiteral: '3:4',
  );
  static const _ratio3x4Rec = ImageSearchCropPreset(
    id: '3x4',
    ratio: 3 / 4,
    labelLiteral: '3:4',
    recommended: true,
  );
  static const _ratio9x16 = ImageSearchCropPreset(
    id: '9x16',
    ratio: 9 / 16,
    labelLiteral: '9:16',
  );

  factory ImageSearchCropProfile.forSelection({
    required Iterable<String> categories,
    required List<String> recipientNames,
    SourceImageSearchDescription? limits,
  }) {
    final normalized = <String>[];
    for (final raw in categories) {
      if (const {'scene', 'character', 'artwork', 'general'}.contains(raw) &&
          !normalized.contains(raw)) {
        normalized.add(raw);
      }
    }

    final (guidanceKey, presets) = switch (normalized.length == 1
        ? normalized.single
        : normalized.isEmpty
        ? 'general'
        : 'mixed') {
      'scene' => (
        'hImageSearchCropHintScene',
        const [_ratio16x9Rec, _ratio4x3Rec, _free, _original, _ratio1x1],
      ),
      'character' => (
        'hImageSearchCropHintCharacter',
        const [_ratio1x1Rec, _ratio3x4Rec, _free, _original, _ratio4x3],
      ),
      'artwork' => (
        'hImageSearchCropHintArtwork',
        const [
          _freeRec,
          _original,
          _ratio1x1,
          _ratio4x3,
          _ratio3x4,
          _ratio16x9,
        ],
      ),
      'mixed' => (
        'hImageSearchCropHintMixed',
        const [
          _freeRec,
          _original,
          _ratio16x9,
          _ratio4x3,
          _ratio1x1,
          _ratio3x4,
          _ratio9x16,
        ],
      ),
      _ => (
        'hImageSearchCropHintGeneral',
        const [
          _freeRec,
          _original,
          _ratio1x1,
          _ratio4x3,
          _ratio16x9,
          _ratio3x4,
          _ratio9x16,
        ],
      ),
    };

    return ImageSearchCropProfile(
      categories: List.unmodifiable(normalized),
      recipientNames: List.unmodifiable(recipientNames),
      presets: presets,
      guidanceKey: guidanceKey,
      maxWidth: limits?.maxWidth,
      maxHeight: limits?.maxHeight,
      maxBytes: limits?.maxBytes,
    );
  }

  List<AspectRatioItem> toAspectRatioItems() => [
    for (final preset in presets) preset.toAspectRatioItem(),
  ];

  String? limitsSummary() {
    if (maxWidth == null || maxHeight == null || maxBytes == null) return null;
    return ht('hImageSearchCropLimits', [
      maxWidth!,
      maxHeight!,
      HostStrings.bytes(maxBytes!),
    ]);
  }
}
