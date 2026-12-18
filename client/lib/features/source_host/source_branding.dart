import '../../shared/widgets/gallery_source_label.dart';
import '../../shared/widgets/wow_components.dart';
export '../../shared/widgets/gallery_source_label.dart' show sourceContrast;
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import '../../plugins/source_registry.dart';
import 'settings_metadata.dart';

// Manifest access is local and works without a login or a successful describe call.
// Listens to PluginAppearanceStore so custom theme colors update immediately
// across card tags, badges, buttons, and the source switcher.
final sourceBrandingProvider = FutureProvider.autoDispose
    .family<SourceBranding?, String>((ref, id) async {
      final registry = await ref.watch(sourceRegistryProvider.future);
      if (!ref.mounted) return null;
      void onAppearanceChanged() => ref.invalidateSelf();
      registry.appearance.addListener(onAppearanceChanged);
      ref.onDispose(
        () => registry.appearance.removeListener(onAppearanceChanged),
      );
      final instance = registry.store.metadata(id);
      if (instance == null) return null;
      final manifest = await ref.watch(
        inspectedManifestProvider((registry, instance.pluginId)).future,
      );
      if (!ref.mounted ||
          registry.store.metadata(id)?.pluginId != instance.pluginId) {
        return null;
      }
      return registry.appearance.effectiveBranding(id, manifest?.branding);
    });

Color galleryBadgeColor(BuildContext context, WidgetRef ref, String id) {
  final theme = Theme.of(context);
  final brand = ref.watch(sourceBrandingProvider(id)).asData?.value;
  final preferred = brand?.color == null
      ? theme.colorScheme.primary
      : SourceBrandColors.resolve(theme, brand).foreground;
  return resolveReadableBadgeAccent(
    preferred,
    theme.colorScheme.surfaceContainerHigh,
  );
}

class SourceBrandColors {
  const SourceBrandColors(this.foreground, this.background);
  final Color foreground, background;
  // Only the seed and brightness feed the generated palette. Custom overrides
  // and blending against the current (possibly animating) surface stay live.
  static final _generated = <(int, Brightness), ColorScheme>{};

  static ColorScheme _palette(int seed, Brightness brightness) =>
      _generated.putIfAbsent((seed, brightness), () {
        if (_generated.length >= 32) _generated.remove(_generated.keys.first);
        return ColorScheme.fromSeed(
          seedColor: Color(seed),
          brightness: brightness,
        );
      });

  static SourceBrandColors resolve(ThemeData theme, SourceBranding? brand) {
    if (brand?.color == null) {
      return SourceBrandColors(
        theme.colorScheme.primary,
        theme.colorScheme.primaryContainer,
      );
    }
    final palette = theme.brightness == Brightness.dark
        ? brand!.dark
        : brand!.light;
    final generated = palette.foreground == null || palette.background == null
        ? _palette(brand.color!, theme.brightness)
        : null;
    return SourceBrandColors(
      palette.foreground == null
          ? generated!.primary
          : Color(palette.foreground!),
      Color.alphaBlend(
        palette.background == null
            ? generated!.primaryContainer
            : Color(palette.background!),
        theme.colorScheme.surface,
      ),
    );
  }
}

ThemeData applySourceBranding(ThemeData base, SourceBranding? brand) {
  if (brand?.color == null) return base;
  final colors = SourceBrandColors.resolve(base, brand);
  final luminance = colors.foreground.computeLuminance();
  final onPrimary = (luminance + .05) / .05 >= 1.05 / (luminance + .05)
      ? Colors.black
      : Colors.white;
  final scheme = base.colorScheme.copyWith(
    primary: colors.foreground,
    onPrimary: onPrimary,
    primaryContainer: colors.background,
    onPrimaryContainer: sourceContrast(
      colors.background,
      preferred: colors.foreground,
    ),
    secondary: colors.foreground,
    onSecondary: onPrimary,
    secondaryContainer: colors.background,
    onSecondaryContainer: sourceContrast(
      colors.background,
      preferred: colors.foreground,
    ),
    tertiary: colors.foreground,
    onTertiary: onPrimary,
    tertiaryContainer: colors.background,
    onTertiaryContainer: sourceContrast(
      colors.background,
      preferred: colors.foreground,
    ),
  );
  return base.copyWith(
    colorScheme: scheme,
    primaryColor: colors.foreground,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Color(brand!.color!),
        foregroundColor: sourceContrast(Color(brand.color!)),
        minimumSize: const Size(48, 48),
      ),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      indicatorColor: colors.background,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? sourceContrast(colors.background, preferred: colors.foreground)
              : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => base.textTheme.labelMedium!.copyWith(
          color: states.contains(WidgetState.selected)
              ? colors.foreground
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    extensions: [
      for (final extension in base.extensions.values)
        if (extension is WowDesignTokens)
          extension.copyWith(accent: colors.foreground)
        else
          extension,
    ],
  );
}

class SourceBrandHeading extends ConsumerWidget {
  const SourceBrandHeading(this.instanceId, this.text, {super.key});
  final String instanceId, text;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: SourceBrandColors.resolve(
          Theme.of(context),
          ref.watch(sourceBrandingProvider(instanceId)).asData?.value,
        ).foreground,
      ),
    );
  }
}

/// Source actions keep the entity's brand even inside a mixed-source page.
class SourceActionTheme extends ConsumerWidget {
  const SourceActionTheme(this.instanceId, {required this.child, super.key});
  final String instanceId;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final brand = ref.watch(sourceBrandingProvider(instanceId)).asData?.value;
    final theme = applySourceBranding(Theme.of(context), brand);
    final body = brand?.color == null
        ? theme.colorScheme.primary
        : Color(brand!.color!);
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            backgroundColor: body,
            foregroundColor: sourceContrast(body),
            minimumSize: const Size(48, 48),
          ),
        ),
      ),
      child: child,
    );
  }
}

class SourceBrandMark extends ConsumerWidget {
  const SourceBrandMark(
    this.instanceId, {
    this.icon = Icons.photo_library_outlined,
    this.bare = false,
    this.selected = false,
    super.key,
  });
  final String instanceId;
  final IconData icon;
  final bool bare, selected;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final colors = SourceBrandColors.resolve(
      Theme.of(context),
      ref.watch(sourceBrandingProvider(instanceId)).asData?.value,
    );
    if (bare) {
      return Icon(icon, size: 24, color: colors.foreground);
    }
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        icon,
        color: sourceContrast(colors.background, preferred: colors.foreground),
        size: 22,
      ),
    );
  }
}

/// Compact instance mark; palette is provided by the plugin manifest.
class SourceBrandBadge extends ConsumerWidget {
  const SourceBrandBadge(this.instanceId, this.label, {super.key});
  final String instanceId, label;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final colors = SourceBrandColors.resolve(
      Theme.of(context),
      ref.watch(sourceBrandingProvider(instanceId)).asData?.value,
    );
    return GallerySourceLabel(
      label,
      foreground: colors.foreground,
      background: colors.background,
    );
  }
}

/// Outlines media metadata over a cover using the owning source's palette.
class SourceMediaBadge extends ConsumerWidget {
  const SourceMediaBadge(this.instanceId, this.label, {super.key});

  final String instanceId, label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = SourceBrandColors.resolve(
      Theme.of(context),
      ref.watch(sourceBrandingProvider(instanceId)).asData?.value,
    );
    return WowStatusBadge(
      label: label,
      backgroundColor: colors.background,
      outlineColor: colors.foreground,
      color: sourceContrast(colors.background, preferred: colors.foreground),
    );
  }
}

/// High-contrast plugin-themed badge for platform creator/account identifiers
/// (e.g. `UID 12345`, `PID 12345`, `@handle`, `ID ...`).
class SourceIdentityTag extends ConsumerWidget {
  const SourceIdentityTag(
    this.instanceId,
    this.label, {
    this.maxWidth,
    super.key,
  });

  final String instanceId;
  final String label;
  final double? maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final brand = instanceId.isEmpty
        ? null
        : ref.watch(sourceBrandingProvider(instanceId)).asData?.value;
    final colors = SourceBrandColors.resolve(theme, brand);
    final foreground = sourceContrast(
      colors.background,
      preferred: colors.foreground,
    );
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
        border: Border.all(color: colors.foreground.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    if (maxWidth == null) return badge;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth!),
      child: badge,
    );
  }
}
