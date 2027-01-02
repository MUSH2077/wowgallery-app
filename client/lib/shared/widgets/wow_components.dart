import 'dart:ui' show ImageFilter;

import 'gallery_card_color.dart';
import 'motion/wow_motion.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import 'gallery_panels.dart';

class WowSurfaceCard extends StatelessWidget {
  const WowSurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(WowDesignTokens.space12),
    this.margin = EdgeInsets.zero,
    this.onTap,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final radius = BorderRadius.circular(WowDesignTokens.cardRadius);
    final content = Padding(padding: padding, child: child);
    return Padding(
      padding: margin,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: tokens.border.withValues(alpha: 0.55),
            width: 0.5,
          ),
          borderRadius: radius,
        ),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? content
            : WowSpringPress(onTap: onTap, child: content),
      ),
    );
  }
}

/// Surface for settings entries that open into nested options.
class WowSettingsCard extends StatelessWidget {
  const WowSettingsCard({required this.child, this.margin, super.key});

  final Widget child;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    return Padding(
      padding: margin ?? const EdgeInsets.only(bottom: WowDesignTokens.space12),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: tokens.border.withValues(alpha: 0.55),
            width: 0.5,
          ),
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: child,
        ),
      ),
    );
  }
}

/// Host-layer inherited badge theme color scope so every [WowStatusBadge]
/// rendered inside a card (AI, R-18/rating, animation, page count, etc.)
/// automatically uses the owning plugin's theme color unless overridden.
class WowBadgeColorScope extends InheritedWidget {
  const WowBadgeColorScope({
    required this.color,
    this.backgroundColor,
    this.outlineColor,
    required super.child,
    super.key,
  });

  final Color color;
  final Color? backgroundColor;
  final Color? outlineColor;

  static WowBadgeColorScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WowBadgeColorScope>();

  @override
  bool updateShouldNotify(WowBadgeColorScope oldWidget) =>
      color != oldWidget.color ||
      backgroundColor != oldWidget.backgroundColor ||
      outlineColor != oldWidget.outlineColor;
}

double _colorContrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  return l1 > l2 ? (l1 + 0.05) / (l2 + 0.05) : (l2 + 0.05) / (l1 + 0.05);
}

/// Ensures [accent] achieves readable contrast against [surface].
///
/// Leaves already-legible plugin theme colors (contrast >= [minContrast])
/// untouched so iconic brand hues stay faithful, while lifting near-black
/// accents (such as X's `#000000` on dark surfaces) into crisp light ink and
/// deepening overly bright accents on light surfaces to at least
/// [targetContrast].
Color resolveReadableBadgeAccent(
  Color accent,
  Color surface, {
  double minContrast = 3.0,
  double targetContrast = 4.5,
}) {
  final opaque = accent.withValues(alpha: 1);
  final opaqueSurface = surface.withValues(alpha: 1);
  if (_colorContrastRatio(opaque, opaqueSurface) >= minContrast) {
    return opaque;
  }
  final darkSurface = opaqueSurface.computeLuminance() < 0.5;
  final hsl = HSLColor.fromColor(opaque);
  if (hsl.saturation < 0.08) {
    return darkSurface ? const Color(0xFFF1F5F9) : const Color(0xFF18181B);
  }
  var low = darkSurface ? hsl.lightness : 0.14;
  var high = darkSurface ? 0.94 : hsl.lightness;
  Color best = darkSurface ? const Color(0xFFF1F5F9) : const Color(0xFF18181B);
  for (var i = 0; i < 12; i++) {
    final mid = (low + high) / 2;
    final candidate = hsl.withLightness(mid.clamp(0.0, 1.0)).toColor();
    if (_colorContrastRatio(candidate, opaqueSurface) >= targetContrast) {
      best = candidate;
      if (darkSurface) {
        high = mid;
      } else {
        low = mid;
      }
    } else {
      if (darkSurface) {
        low = mid;
      } else {
        high = mid;
      }
    }
  }
  return best;
}

class WowCoverTag extends StatelessWidget {
  const WowCoverTag({
    required this.label,
    this.icon,
    this.accentColor,
    this.tabular = true,
    super.key,
  });

  final String label;
  final IconData? icon;
  final Color? accentColor;
  final bool tabular;

  static const _scrim = Color(0xC212151C);

  @override
  Widget build(BuildContext context) {
    final iconColor = accentColor != null
        ? resolveReadableBadgeAccent(accentColor!, const Color(0xFF12151C))
        : Colors.white.withValues(alpha: 0.92);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _scrim,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 0.6,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 11.5, color: iconColor),
              const SizedBox(width: 3),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                  letterSpacing: 0.15,
                  fontFeatures: tabular
                      ? const [FontFeature.tabularFigures()]
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WowStatusBadge extends StatelessWidget {
  const WowStatusBadge({
    required this.label,
    this.color,
    this.backgroundColor,
    this.outlineColor,
    this.icon,
    this.compact = true,
    super.key,
  });

  final String label;
  final Color? color, backgroundColor, outlineColor;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surface = theme.colorScheme.surface;
    final tokens = WowDesignTokens.of(context);
    final inherited = WowBadgeColorScope.maybeOf(context);
    final rawAccent = color ?? inherited?.color ?? tokens.muted;
    final explicitBg = backgroundColor ?? inherited?.backgroundColor;
    final Color resolvedBackground;
    final Color resolved;
    final Color resolvedOutline;
    if (explicitBg != null) {
      final blendedBg = Color.alphaBlend(explicitBg, surface);
      resolvedBackground = explicitBg;
      resolved = resolveReadableBadgeAccent(rawAccent, blendedBg);
      resolvedOutline = outlineColor != null
          ? resolveReadableBadgeAccent(outlineColor!, blendedBg)
          : inherited?.outlineColor ??
                resolved.withValues(alpha: isDark ? 0.56 : 0.44);
    } else {
      resolved = resolveReadableBadgeAccent(rawAccent, surface);
      resolvedBackground = Color.alphaBlend(
        resolved.withValues(alpha: isDark ? 0.16 : 0.10),
        surface.withValues(alpha: isDark ? 0.86 : 0.94),
      );
      resolvedOutline = outlineColor != null
          ? resolveReadableBadgeAccent(outlineColor!, surface)
          : inherited?.outlineColor ??
                resolved.withValues(alpha: isDark ? 0.52 : 0.42);
    }
    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: resolvedBackground,
          border: Border.all(color: resolvedOutline, width: 0.75),
          borderRadius: BorderRadius.circular(
            compact ? 999 : WowDesignTokens.controlRadius,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 9,
            vertical: compact ? 2 : 4,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: compact ? 12 : 16, color: resolved),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      (compact
                              ? Theme.of(context).textTheme.labelSmall
                              : Theme.of(context).textTheme.labelMedium)
                          ?.copyWith(
                            color: resolved,
                            fontSize: compact ? 10.5 : null,
                            fontWeight: FontWeight.w600,
                          ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// High-contrast top-left card status icon tinted with the owning plugin's
/// theme color (via [WowBadgeColorScope] or explicit [color]) on a crisp
/// translucent badge pill so it remains unmistakable over light or dark art.
class WowCardStatusIcon extends StatelessWidget {
  const WowCardStatusIcon(
    this.icon, {
    this.tooltip,
    this.color,
    this.size = 16,
    super.key,
  });

  final IconData icon;
  final String? tooltip;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inherited = WowBadgeColorScope.maybeOf(context);
    final rawAccent = color ?? inherited?.color ?? theme.colorScheme.primary;
    const darkGlass = Color(0xC212151C);
    final iconColor = resolveReadableBadgeAccent(
      rawAccent,
      const Color(0xFF12151C),
    );
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: darkGlass,
        border: Border.all(
          color: iconColor.withValues(alpha: 0.45),
          width: 0.75,
        ),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(3.5),
        child: Icon(icon, size: size <= 16 ? 14.5 : size, color: iconColor),
      ),
    );
    if (tooltip == null || tooltip!.isEmpty) return badge;
    return Tooltip(message: tooltip!, child: badge);
  }
}

class WowAsyncSection extends StatelessWidget {
  const WowAsyncSection({
    required this.child,
    this.loading = false,
    this.error,
    this.onRetry,
    this.empty = false,
    this.emptyMessage = '暂无内容',
    super.key,
  });

  final Widget child;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final bool empty;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(WowDesignTokens.space24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (error != null) {
      return WowSurfaceCard(
        child: Row(
          children: [
            const Icon(Icons.cloud_off_outlined),
            const SizedBox(width: WowDesignTokens.space12),
            Expanded(child: Text(hostLabel(error!))),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: Text(ht('hRetry659'))),
          ],
        ),
      );
    }
    if (empty) {
      return Padding(
        padding: const EdgeInsets.all(WowDesignTokens.space24),
        child: Center(
          child: Text(
            hostLabel(emptyMessage),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
    }
    return child;
  }
}

class GalleryWorkCard extends StatelessWidget {
  const GalleryWorkCard({
    this.radius = WowDesignTokens.sheetRadius,
    required this.media,
    required this.title,
    required this.onTap,
    this.onLongPress,
    this.subtitle,
    this.creator,
    this.mediaAspectRatio,
    this.topLeading,
    this.topTrailing,
    this.bottomLeading,
    this.bottomTrailing,
    this.statuses = const [],
    this.metadata = const [],
    this.cardStyle = 'standard',
    this.dynamicColor,
    this.enableBlur = true,
    super.key,
  });

  final double radius;
  final Widget media;
  final String title;
  final String? subtitle;
  final Widget? creator;
  final double? mediaAspectRatio;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? topLeading;
  final Widget? topTrailing;
  final Widget? bottomLeading;
  final Widget? bottomTrailing;
  final List<Widget> statuses;
  final List<Widget> metadata;

  /// `'standard'` (default outlined), `'dynamicColor'` (artwork-tinted surface),
  /// or `'frostedOverlay'` (full-bleed artwork with frosted glass bottom bar).
  final String cardStyle;
  final Color? dynamicColor;
  final bool enableBlur;

  static double lineHeight(BuildContext context, TextStyle? style) {
    final text = TextPainter(
      text: TextSpan(text: 'Ag中文', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    return text.height;
  }

  Widget _buildMediaFrame() => SizedBox(
    width: double.infinity,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Stack(
        children: [
          if (mediaAspectRatio == null)
            media
          else
            AspectRatio(
              aspectRatio: mediaAspectRatio!,
              child: SizedBox.expand(child: media),
            ),
          if (topLeading != null)
            Positioned(left: 6, top: 6, child: topLeading!),
          if (topTrailing != null)
            Positioned(right: 6, top: 6, child: topTrailing!),
          if (bottomLeading != null)
            Positioned(left: 6, bottom: 6, child: bottomLeading!),
          if (bottomTrailing != null)
            Positioned(right: 6, bottom: 6, child: bottomTrailing!),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final brightness = Theme.of(context).brightness;
    final hasFooter =
        title.isNotEmpty ||
        subtitle?.isNotEmpty == true ||
        creator != null ||
        statuses.isNotEmpty ||
        metadata.isNotEmpty;

    if (cardStyle == 'frostedOverlay') {
      final useBlur = enableBlur && !MediaQuery.disableAnimationsOf(context);
      final footerContent = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (subtitle?.isNotEmpty == true)
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.white.withValues(alpha: 0.84),
              ),
            ),
          if (creator != null)
            DefaultTextStyle.merge(
              style: TextStyle(color: Colors.white.withValues(alpha: 0.90)),
              child: IconTheme.merge(
                data: IconThemeData(
                  color: Colors.white.withValues(alpha: 0.86),
                ),
                child: creator!,
              ),
            ),
          if (statuses.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final status in statuses)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: status,
                      ),
                  ],
                ),
              ),
            ),
          if (metadata.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: Colors.white.withValues(alpha: 0.78)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: metadata,
                ),
              ),
            ),
        ],
      );
      final overlayBox = Container(
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
        decoration: BoxDecoration(
          color: useBlur
              ? Colors.black.withValues(alpha: 0.34)
              : Colors.black.withValues(alpha: 0.62),
          border: Border(
            top: BorderSide(
              color: Colors.white.withValues(alpha: 0.22),
              width: 0.5,
            ),
          ),
        ),
        child: footerContent,
      );
      return GalleryPanel(
        radius: radius,
        borderColor: Colors.white.withValues(
          alpha: brightness == Brightness.dark ? 0.14 : 0.20,
        ),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Stack(
          children: [
            _buildMediaFrame(),
            if (hasFooter)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ClipRect(
                  child: useBlur
                      ? BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                          child: overlayBox,
                        )
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.42),
                                Colors.black.withValues(alpha: 0.74),
                              ],
                            ),
                          ),
                          child: overlayBox,
                        ),
                ),
              ),
          ],
        ),
      );
    }

    final harmonized = cardStyle == 'dynamicColor' && dynamicColor != null
        ? harmonizeCardSurface(dynamicColor!, brightness, tokens)
        : null;

    Widget card = GalleryPanel(
      radius: radius,
      backgroundColor: harmonized?.surface,
      borderColor: harmonized?.border,
      animateColorDuration: cardStyle == 'dynamicColor'
          ? WowDesignTokens.standardMotion
          : null,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildMediaFrame(),
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          if (subtitle?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
              child: Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (creator != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
              child: creator!,
            ),
          if (statuses.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final status in statuses)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: status,
                      ),
                  ],
                ),
              ),
            )
          else if (metadata.isEmpty &&
              (title.isNotEmpty ||
                  creator != null ||
                  subtitle?.isNotEmpty == true))
            const SizedBox(height: 8),
          if (metadata.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: metadata,
              ),
            ),
        ],
      ),
    );
    if (harmonized != null) {
      card = WowBadgeColorScope(color: harmonized.badgeAccent, child: card);
    }
    return card;
  }
}

const String kGlobalSearchHeroTag = 'wow_global_search_bar_hero';

String sourceSearchHeroTag(String instance) => 'wow_source_search_$instance';

/// A single, non-interactive flight for hot and cold search routes. A live
/// editable child would attach the same FocusNode to the overlay twice.
class WowSearchHero extends StatelessWidget {
  const WowSearchHero({required this.tag, required this.child, super.key});
  final String tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return Hero(
      tag: tag,
      flightShuttleBuilder: (context, _, _, _, _) {
        final tokens = WowDesignTokens.of(context);
        return Material(
          color: tokens.subtle,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            side: BorderSide(
              color: tokens.border.withValues(alpha: 0.7),
              width: 0.6,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Icon(Icons.search_rounded, size: 20, color: tokens.muted),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// Full-width top capsule search trigger with Hero morph support into the
/// live search screen.
class WowPillSearchTrigger extends StatelessWidget {
  const WowPillSearchTrigger({
    required this.hintText,
    required this.onTap,
    this.heroTag = kGlobalSearchHeroTag,
    this.onImageSearch,
    super.key,
  });

  final String hintText;
  final VoidCallback onTap;
  final String heroTag;
  final VoidCallback? onImageSearch;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final pillRadius = BorderRadius.circular(WowDesignTokens.pillRadius);

    final pill = Material(
      color: tokens.subtle,
      shape: RoundedRectangleBorder(
        borderRadius: pillRadius,
        side: BorderSide(
          color: tokens.border.withValues(alpha: 0.7),
          width: 0.6,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('top_pill_search_trigger'),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              const SizedBox(width: 14),
              Icon(Icons.search_rounded, size: 20, color: tokens.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hintText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.muted,
                  ),
                ),
              ),
              if (onImageSearch != null)
                IconButton(
                  key: const ValueKey('top_pill_image_search_button'),
                  tooltip: ht('hImageSearchTitle'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.image_search_rounded,
                    size: 20,
                    color: tokens.muted,
                  ),
                  onPressed: onImageSearch,
                )
              else
                const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );

    return WowSearchHero(tag: heroTag, child: pill);
  }
}

/// Unified capsule search input shared across global search, single-source
/// search, and in-page filter bars (Library, Creators, Downloads).
class WowSearchBar extends StatefulWidget {
  const WowSearchBar({
    required this.hintText,
    this.controller,
    this.focusNode,
    this.fieldKey,
    this.clearKey,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.showSubmitButton = false,
    this.submitTooltip,
    this.submitIcon = Icons.arrow_forward_rounded,
    this.helperText,
    this.textInputAction = TextInputAction.search,
    super.key,
  });

  final String hintText;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final Key? fieldKey;
  final Key? clearKey;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final VoidCallback? onClear;
  final bool showSubmitButton;
  final String? submitTooltip;
  final IconData submitIcon;
  final String? helperText;
  final TextInputAction textInputAction;

  @override
  State<WowSearchBar> createState() => _WowSearchBarState();
}

class _WowSearchBarState extends State<WowSearchBar> {
  TextEditingController? _ownedController;

  TextEditingController get _controller =>
      widget.controller ?? (_ownedController ??= TextEditingController());

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    widget.onClear?.call();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    const pillRadius = BorderRadius.all(
      Radius.circular(WowDesignTokens.pillRadius),
    );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) {
        final hasText = value.text.isNotEmpty;
        final hasSubmit = widget.showSubmitButton && widget.onSubmitted != null;
        return TextField(
          key: widget.fieldKey,
          controller: _controller,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          textInputAction: widget.textInputAction,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted == null
              ? null
              : (_) => widget.onSubmitted!(),
          decoration: InputDecoration(
            hintText: widget.hintText,
            helperText: widget.helperText,
            isDense: true,
            filled: true,
            fillColor: tokens.subtle,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: WowDesignTokens.space16,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: pillRadius,
              borderSide: BorderSide(color: tokens.border, width: 0.5),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: pillRadius,
              borderSide: BorderSide(color: tokens.border, width: 0.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: pillRadius,
              borderSide: BorderSide(color: tokens.accent, width: 1.5),
            ),
            prefixIcon: Icon(Icons.search, size: 20, color: tokens.muted),
            suffixIcon: hasText || hasSubmit
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasText)
                        IconButton(
                          key: widget.clearKey,
                          tooltip: ht('hClearInput383'),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: tokens.muted,
                          ),
                          onPressed: _clear,
                        ),
                      if (hasSubmit)
                        IconButton(
                          tooltip: widget.submitTooltip ?? ht('hSearch465'),
                          icon: Icon(
                            widget.submitIcon,
                            size: 20,
                            color: tokens.accent,
                          ),
                          onPressed: widget.onSubmitted,
                        ),
                    ],
                  )
                : null,
          ),
        );
      },
    );
  }
}

/// Consistent empty or idle state container using design tokens.
class WowEmptyState extends StatelessWidget {
  const WowEmptyState({
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WowDesignTokens.space24,
        vertical: WowDesignTokens.space32,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: tokens.subtle,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  border: Border.all(color: tokens.border, width: 0.5),
                ),
                child: Icon(icon, size: 24, color: tokens.muted),
              ),
              const SizedBox(height: WowDesignTokens.space12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                const SizedBox(height: WowDesignTokens.space4),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: WowDesignTokens.space16),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
