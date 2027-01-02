import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/plugin_appearance_store.dart';
import '../../plugins/source_registry.dart';
import '../../shared/images/app_icon.dart';
import '../../shared/images/source_icon_tint.dart';
import 'source_branding.dart';

/// Scoped Hero tag for plugin/source identity icons across management and
/// settings screens.
String sourceIdentityHeroTag(String instanceId) =>
    'wow-source-identity:$instanceId';

final Expando<Map<Object, State>> _sourceIdentityHeroClaimsByRoute =
    Expando<Map<Object, State>>('sourceIdentityHeroClaimsByRoute');

class _ScopedSourceIdentityHero extends StatefulWidget {
  const _ScopedSourceIdentityHero({
    required this.tag,
    required this.circular,
    required this.size,
    required this.child,
  });

  final Object tag;
  final bool circular;
  final double size;
  final Widget child;

  @override
  State<_ScopedSourceIdentityHero> createState() =>
      _ScopedSourceIdentityHeroState();
}

class _ScopedSourceIdentityHeroState extends State<_ScopedSourceIdentityHero> {
  ModalRoute<dynamic>? _route;
  Object? _claimedTag;

  void _release() {
    final route = _route;
    final tag = _claimedTag;
    if (route != null && tag != null) {
      final claims = _sourceIdentityHeroClaimsByRoute[route];
      if (identical(claims?[tag], this)) {
        claims!.remove(tag);
      }
    }
    _route = null;
    _claimedTag = null;
  }

  bool _ensureClaim(ModalRoute<dynamic>? route, Object tag) {
    if (route == null) {
      _release();
      return false;
    }
    if (identical(_route, route) && _claimedTag == tag) {
      final claims = _sourceIdentityHeroClaimsByRoute[route];
      if (identical(claims?[tag], this)) return true;
    }
    _release();
    final claims = _sourceIdentityHeroClaimsByRoute[route] ??=
        <Object, State>{};
    final existing = claims[tag];
    if (existing == null || !existing.mounted) {
      claims[tag] = this;
      _route = route;
      _claimedTag = tag;
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _release();
      return widget.child;
    }
    final route = ModalRoute.of(context);
    if (!_ensureClaim(route, widget.tag)) return widget.child;
    return Hero(
      tag: widget.tag,
      flightShuttleBuilder:
          (
            BuildContext flightContext,
            Animation<double> animation,
            HeroFlightDirection flightDirection,
            BuildContext fromHeroContext,
            BuildContext toHeroContext,
          ) {
            final target = flightDirection == HeroFlightDirection.push
                ? toHeroContext.widget as Hero
                : fromHeroContext.widget as Hero;
            return widget.circular
                ? ClipOval(child: target.child)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(widget.size / 4),
                    child: target.child,
                  );
          },
      child: widget.child,
    );
  }
}

/// Source identity only; action glyphs and source text badges remain separate.
///
/// Uses persisted per-instance avatars from [PluginAppearanceStore] via
/// synchronous memory reads so the source switcher never recomputes or flashes.
/// Plugins without a custom avatar or theme color display the neutral grey
/// default avatar (`#9CA3AF`).
class SourceIdentityIcon extends ConsumerWidget {
  const SourceIdentityIcon(
    this.instanceId, {
    this.size = 40,
    this.enabled = true,
    this.circular = false,
    this.heroTag,
    super.key,
  }) : branding = null;
  const SourceIdentityIcon.branding(
    this.branding, {
    this.size = 40,
    this.enabled = true,
    this.circular = false,
    this.heroTag,
    super.key,
  }) : instanceId = null;
  final String? instanceId;
  final SourceBranding? branding;
  final double size;
  final bool enabled;
  final bool circular;
  final Object? heroTag;

  Widget _memoryAvatar(Uint8List bytes, Widget Function() fallback) =>
      Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback(),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pixels = (size * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 256);

    Widget assetFallback() => Image.asset(
      galleryAppIconAsset,
      width: size,
      height: size,
      cacheWidth: pixels,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const Icon(Icons.photo_library_outlined),
    );

    Widget buildColorAvatar(int color, {Uint8List? syncFallback}) {
      // Check both exact pixel size and the persisted 256px avatar synchronously
      // so repeated mounts (e.g. opening the source switcher) render on frame 0.
      final immediate =
          SourceIconCache.shared.peek(color, pixels) ??
          SourceIconCache.shared.peek(color, kPersistedAvatarPixelSize);
      if (immediate != null) {
        return _memoryAvatar(immediate, assetFallback);
      }
      Widget waitingFallback() => syncFallback != null
          ? _memoryAvatar(syncFallback, assetFallback)
          : assetFallback();
      return FutureBuilder<Uint8List?>(
        future: SourceIconCache.shared.image(color, pixels),
        builder: (context, snapshot) =>
            snapshot.connectionState == ConnectionState.done &&
                snapshot.data != null
            ? _memoryAvatar(snapshot.data!, waitingFallback)
            : waitingFallback(),
      );
    }

    Widget buildBody() {
      if (instanceId != null) {
        final registry = ref.watch(sourceRegistryProvider).asData?.value;
        final brandAsync = ref.watch(sourceBrandingProvider(instanceId!));
        final brand = brandAsync.asData?.value;
        if (registry != null) {
          return ListenableBuilder(
            listenable: registry.appearance,
            builder: (context, _) {
              final saved = registry.appearance.peekAvatarBytes(instanceId!);
              if (saved != null) {
                return _memoryAvatar(saved, assetFallback);
              }
              final grey = registry.appearance.peekDefaultGreyBytes();
              if (brandAsync.hasValue) {
                unawaited(
                  registry.appearance.ensurePrepared(instanceId!, brand),
                );
              }
              final targetColor = brand?.color ?? kDefaultSourceAvatarColor;
              return buildColorAvatar(targetColor, syncFallback: grey);
            },
          );
        }
        return buildColorAvatar(brand?.color ?? kDefaultSourceAvatarColor);
      }
      final targetColor = branding?.color ?? kDefaultSourceAvatarColor;
      return buildColorAvatar(targetColor);
    }

    final content = SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Opacity(opacity: enabled ? 1 : .6, child: buildBody()),
          if (!enabled)
            Align(
              alignment: Alignment.bottomRight,
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Icon(Icons.pause_circle_filled, size: size * .4),
              ),
            ),
        ],
      ),
    );
    final clipped = circular
        ? ClipOval(child: content)
        : ClipRRect(
            borderRadius: BorderRadius.circular(size / 4),
            child: content,
          );
    return ExcludeSemantics(
      child: heroTag == null
          ? clipped
          : _ScopedSourceIdentityHero(
              tag: heroTag!,
              circular: circular,
              size: size,
              child: clipped,
            ),
    );
  }
}
