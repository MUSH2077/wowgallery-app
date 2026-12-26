import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/images/app_icon.dart';

/// Real-time visual preview header for Image Browsing settings.
class VisualImageBrowsingPreview extends StatelessWidget {
  const VisualImageBrowsingPreview({required this.values, super.key});

  final Map<String, dynamic> values;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final blackBg = values['readerBackground'] != 'theme';
    final showPage = values['readerPageNumber'] != false;
    final doubleTap = values['readerDoubleTap'] != false;
    final scaleText = '${values['readerDoubleTapScale'] ?? '2.0'}×';
    final directSave = values['longPressSaveDirect'] == true;
    final quality = switch ('${values['fullscreenQuality'] ?? 'large'}') {
      'original' => isZh ? '原图' : 'Original',
      'medium' => isZh ? '标准' : 'Standard',
      _ => isZh ? '高清' : 'HD',
    };

    return Container(
      key: const ValueKey('visual-image-preview'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      height: 124,
      decoration: BoxDecoration(
        color: blackBg ? const Color(0xFF0A0B0E) : tokens.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                galleryAppIconAsset,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.photo_outlined,
                  color: Colors.white54,
                  size: 36,
                ),
              ),
            ),
          ),
          if (showPage)
            Positioned(
              top: 10,
              right: 12,
              child: _PreviewBadge(label: '1 / 8'),
            ),
          Positioned(
            top: 10,
            left: 12,
            child: _PreviewBadge(label: quality, accent: tokens.accent),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _PreviewBadge(
                  label: doubleTap
                      ? (isZh ? '双击放大 $scaleText' : 'Double-tap $scaleText')
                      : (isZh ? '双击缩放已关' : 'Double-tap off'),
                ),
                _PreviewBadge(
                  label: directSave
                      ? (isZh ? '长按直接保存' : 'Hold saves directly')
                      : (isZh ? '长按弹出菜单' : 'Hold opens menu'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Real-time visual preview header for Manga Browsing settings.
class VisualMangaBrowsingPreview extends StatelessWidget {
  const VisualMangaBrowsingPreview({required this.values, super.key});

  final Map<String, dynamic> values;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final mode = '${values['readerMode'] ?? 'ltr'}';
    final tapZones = values['readerTapZones'] == true;
    final volumeKeys = values['readerVolumeKeys'] == true;
    final keepAwake = values['readerKeepScreenOn'] == true;
    final modeLabel = switch (mode) {
      'rtl' => isZh ? '← 右到左翻页' : '← RTL Paging',
      'vertical' => isZh ? '↓ 纵向分页' : '↓ Vertical Pages',
      'continuous' => isZh ? '⇣ 连续条漫' : '⇣ Webtoon Strip',
      _ => isZh ? '左到右翻页 →' : 'LTR Paging →',
    };

    return Container(
      key: const ValueKey('visual-manga-preview'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      height: 158,
      decoration: BoxDecoration(
        color: const Color(0xFF101319),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Simulated manga panels
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        mode == 'rtl' ? 'P2' : 'P1',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        mode == 'rtl' ? 'P1' : 'P2',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (tapZones)
            Row(
              children: [
                Expanded(
                  child: Container(
                    color: tokens.accent.withValues(alpha: 0.18),
                    alignment: Alignment.center,
                    child: Text(
                      isZh ? '上一页' : 'Prev',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      isZh ? '控栏' : 'Menu',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    color: tokens.accent.withValues(alpha: 0.18),
                    alignment: Alignment.center,
                    child: Text(
                      isZh ? '下一页' : 'Next',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          Positioned(
            top: 10,
            left: 12,
            child: _PreviewBadge(label: modeLabel, accent: tokens.accent),
          ),
          Positioned(
            left: 12,
            bottom: 10,
            child: Wrap(
              spacing: 6,
              children: [
                if (volumeKeys)
                  _PreviewBadge(label: isZh ? '音量键翻页' : 'Vol keys'),
                if (keepAwake) _PreviewBadge(label: isZh ? '常亮' : 'Keep awake'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Real-time visual preview header for Video Browsing settings.
class VisualVideoBrowsingPreview extends StatelessWidget {
  const VisualVideoBrowsingPreview({
    required this.values,
    required this.previewMode,
    super.key,
  });

  final Map<String, dynamic> values;
  final String previewMode;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final muted = values['muted'] == true;
    final speed = (values['speed'] as num? ?? 1.0).toDouble();
    final vertical = values['verticalFeed'] == true;
    final subBg = values['subtitleBackground'] == true;

    return Container(
      key: const ValueKey('visual-video-preview'),
      margin: const EdgeInsets.only(bottom: 14),
      height: 152,
      decoration: BoxDecoration(
        color: const Color(0xFF0C0F14),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AnimatedContainer(
              duration: WowDesignTokens.standardMotion,
              width: vertical ? 72 : 176,
              height: 112,
              decoration: BoxDecoration(
                color: tokens.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: tokens.accent.withValues(alpha: 0.55),
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.white,
                  size: 38,
                ),
              ),
            ),
          ),
          Positioned(
            top: 10,
            left: 12,
            child: _PreviewBadge(
              label: previewMode == 'playback'
                  ? (isZh ? '长按动态预览' : 'Hold live preview')
                  : (isZh ? '长按静态封面' : 'Hold cover preview'),
              accent: tokens.accent,
            ),
          ),
          Positioned(
            top: 10,
            right: 12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PreviewBadge(
                  label:
                      '${speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×',
                ),
                const SizedBox(width: 6),
                _PreviewBadge(
                  label: muted
                      ? (isZh ? '静音' : 'Muted')
                      : (isZh ? '有声' : 'Audio'),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 10,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: subBg
                      ? Colors.black.withValues(alpha: 0.72)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isZh ? '字幕样式预览 · Subtitle Preview' : 'Subtitle Preview',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewBadge extends StatelessWidget {
  const _PreviewBadge({required this.label, this.accent});

  final String label;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent != null
            ? accent!.withValues(alpha: 0.25)
            : const Color(0xB8000000),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accent != null
              ? accent!.withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.22),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
