import 'motion/wow_motion.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../models/creator_library_presence.dart';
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

class WowSectionHeader extends StatelessWidget {
  const WowSectionHeader({
    required this.title,
    this.subtitle,
    this.trailing,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle?.trim().isNotEmpty == true) ...[
                const SizedBox(height: WowDesignTokens.space4),
                Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: WowDesignTokens.space8),
          trailing!,
        ],
      ],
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
          border: Border.all(color: resolvedOutline),
          borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 6 : 8,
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
    final isDark = theme.brightness == Brightness.dark;
    final inherited = WowBadgeColorScope.maybeOf(context);
    final rawAccent = color ?? inherited?.color ?? theme.colorScheme.primary;
    final surface = theme.colorScheme.surface;
    final iconColor = resolveReadableBadgeAccent(rawAccent, surface);
    final pillFill = Color.alphaBlend(
      iconColor.withValues(alpha: isDark ? 0.16 : 0.10),
      surface.withValues(alpha: isDark ? 0.88 : 0.94),
    );
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: pillFill,
        border: Border.all(
          color: iconColor.withValues(alpha: isDark ? 0.76 : 0.64),
          width: 1.1,
        ),
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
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
        child: Icon(icon, size: size, color: iconColor),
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

  static double lineHeight(BuildContext context, TextStyle? style) {
    final text = TextPainter(
      text: TextSpan(text: 'Ag中文', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    return text.height;
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return GalleryPanel(
      radius: radius,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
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
          ),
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
  }
}

class GalleryCreatorChip extends StatelessWidget {
  const GalleryCreatorChip({
    required this.label,
    required this.presence,
    this.onPressed,
    super.key,
  });

  final String label;
  final CreatorLibraryPresence presence;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final present = presence == CreatorLibraryPresence.present;
    final color = present ? tokens.success : tokens.muted;
    return Semantics(
      label: present ? ht('rAlreadyInMyLibrary20', [label]) : label,
      button: onPressed != null,
      child: ActionChip(
        onPressed: onPressed,
        side: BorderSide(color: color),
        backgroundColor: present
            ? color.withValues(alpha: 0.10)
            : Colors.transparent,
        avatar: present
            ? Icon(Icons.check_circle_outline, size: 16, color: color)
            : null,
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: color),
        ),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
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
      flightShuttleBuilder: (context, _, _, _, _) => Material(
        type: MaterialType.transparency,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Icon(
                Icons.search_rounded,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
      child: child,
    );
  }
}

/// Full-width top capsule search trigger with Hero morph support into the
/// live search screen (T-22).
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
