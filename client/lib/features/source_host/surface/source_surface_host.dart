import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../../core/visual_quality_tier.dart';
import '../../../plugins/source_registry.dart';
import '../../../shared/widgets/wow_motion_kit.dart';
import '../creator_route_preview.dart';
import '../source_widgets.dart'
    show SourceImage, sourceNavigationIcon, workPath;
import 'surface_controller.dart';
import 'surface_spec.dart';
import 'surface_screen.dart';

/// Metadata for one plugin-declared 2D surface resolved from a
/// [SourceDescription].
@immutable
class DeclaredSourceSurface {
  const DeclaredSourceSurface({
    required this.surfaceId,
    required this.label,
    this.entryId,
    this.destinationId,
    this.section,
    this.icon = Icons.auto_awesome_mosaic_outlined,
  });

  final String surfaceId;
  final String label;
  final String? entryId;
  final String? destinationId;
  final String? section;
  final IconData icon;
}

/// Persisted per-instance default home selection stored inside
/// `instance.config`. Keeps `startDestination` for backward compatibility
/// while supporting explicit `startEntry` and `startSurface` targets.
@immutable
class SourceStartHomeConfig {
  const SourceStartHomeConfig({
    this.destinationId,
    this.entryId,
    this.surfaceId,
  });

  factory SourceStartHomeConfig.fromInstanceConfig(
    Map<String, dynamic> config,
  ) {
    String? clean(Object? raw) {
      if (raw is! String) return null;
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    return SourceStartHomeConfig(
      destinationId: clean(config['startDestination']),
      entryId: clean(config['startEntry']),
      surfaceId: clean(config['startSurface']),
    );
  }

  final String? destinationId;
  final String? entryId;
  final String? surfaceId;

  bool get isAuto =>
      destinationId == null && entryId == null && surfaceId == null;

  Map<String, dynamic> applyToConfig(Map<String, dynamic> config) {
    final next = {...config};
    if (destinationId == null) {
      next.remove('startDestination');
    } else {
      next['startDestination'] = destinationId;
    }
    if (entryId == null) {
      next.remove('startEntry');
    } else {
      next['startEntry'] = entryId;
    }
    if (surfaceId == null) {
      next.remove('startSurface');
    } else {
      next['startSurface'] = surfaceId;
    }
    return next;
  }

  @override
  bool operator ==(Object other) =>
      other is SourceStartHomeConfig &&
      destinationId == other.destinationId &&
      entryId == other.entryId &&
      surfaceId == other.surfaceId;

  @override
  int get hashCode => Object.hash(destinationId, entryId, surfaceId);
}

/// Validated default home target after checking against an effective
/// [SourceDescription].
@immutable
class ResolvedStartHome {
  const ResolvedStartHome({this.destinationId, this.entryId, this.surfaceId});

  final String? destinationId;
  final String? entryId;
  final String? surfaceId;

  bool get isEmpty =>
      destinationId == null && entryId == null && surfaceId == null;
}

/// Enumerates all unique declarative surfaces exposed by [description] when
/// `renderSurface` is supported.
List<DeclaredSourceSurface> resolveDeclaredSurfaces(
  SourceDescription? description,
) {
  if (description == null) return const [];
  if (!description.capabilities.supports('renderSurface')) return const [];

  final browseDestinations = description.navigation.destinations
      .where((d) => d.kind == 'browse')
      .toList();
  final rawSurfaces = description.presentation.data['surfaces'];
  final surfacesMap = rawSurfaces is Map ? rawSurfaces : const {};
  final result = <DeclaredSourceSurface>[];
  final seen = <String>{};

  for (final entry in description.capabilities.entries) {
    if (entry['enabled'] == false) continue;
    final entryId = '${entry['id'] ?? ''}'.trim();
    if (entryId.isEmpty) continue;
    final mappedSurface = surfacesMap[entryId];
    final declaredSurface = entry['surfaceId'];
    final surfaceId = mappedSurface is String && mappedSurface.trim().isNotEmpty
        ? mappedSurface.trim()
        : declaredSurface is String && declaredSurface.trim().isNotEmpty
        ? declaredSurface.trim()
        : null;
    if (surfaceId == null || !seen.add(surfaceId)) continue;
    final owner = browseDestinations
        .where((d) => d.entries.contains(entryId))
        .firstOrNull;
    final iconRaw = entry['icon'];
    final labelRaw = '${entry['label'] ?? ''}'.trim();
    result.add(
      DeclaredSourceSurface(
        surfaceId: surfaceId,
        label: labelRaw.isNotEmpty ? labelRaw : entryId,
        entryId: entryId,
        destinationId: owner?.id,
        section: owner?.section,
        icon: iconRaw is String && iconRaw.trim().isNotEmpty
            ? sourceNavigationIcon(iconRaw.trim())
            : Icons.auto_awesome_mosaic_outlined,
      ),
    );
  }

  for (final item in surfacesMap.entries) {
    final key = '${item.key}'.trim();
    final value = item.value;
    if (value is! String) continue;
    final surfaceId = value.trim();
    if (surfaceId.isEmpty || !seen.add(surfaceId)) continue;
    final owner = key == 'default'
        ? browseDestinations.firstOrNull
        : browseDestinations.where((d) => d.entries.contains(key)).firstOrNull;
    result.add(
      DeclaredSourceSurface(
        surfaceId: surfaceId,
        label: key == 'default' || key.isEmpty ? surfaceId : key,
        entryId:
            key != 'default' &&
                description.capabilities.entries.any(
                  (e) => e['enabled'] != false && e['id'] == key,
                )
            ? key
            : null,
        destinationId: owner?.id,
        section: owner?.section,
      ),
    );
  }

  return result;
}

/// Validates [config] against [effectiveDescription]. Returns an empty
/// [ResolvedStartHome] when the configured target is missing or disabled by
/// capability policy so callers safely fall back to the plugin default.
ResolvedStartHome resolveStartHome(
  SourceDescription? effectiveDescription,
  SourceStartHomeConfig config,
) {
  if (effectiveDescription == null || config.isAuto) {
    return const ResolvedStartHome();
  }
  final browseDestinations = effectiveDescription.navigation.destinations
      .where((d) => d.kind == 'browse')
      .toList();
  final enabledEntries = effectiveDescription.capabilities.entries
      .where((e) => e['enabled'] != false && e['id'] is String)
      .toList();

  if (config.surfaceId != null) {
    final surface = resolveDeclaredSurfaces(
      effectiveDescription,
    ).where((s) => s.surfaceId == config.surfaceId).firstOrNull;
    if (surface != null) {
      return ResolvedStartHome(
        surfaceId: surface.surfaceId,
        entryId: surface.entryId,
        destinationId: surface.destinationId,
      );
    }
  }

  if (config.entryId != null) {
    final entry = enabledEntries
        .where((e) => e['id'] == config.entryId)
        .firstOrNull;
    if (entry != null) {
      final entryId = entry['id'] as String;
      final owner = browseDestinations
          .where((d) => d.entries.contains(entryId))
          .firstOrNull;
      final boundSurface = resolveDeclaredSurfaceId(
        effectiveDescription,
        entryId: entryId,
      );
      return ResolvedStartHome(
        entryId: entryId,
        destinationId: owner?.id,
        surfaceId: boundSurface,
      );
    }
  }

  if (config.destinationId != null &&
      browseDestinations.any((d) => d.id == config.destinationId)) {
    return ResolvedStartHome(destinationId: config.destinationId);
  }

  return const ResolvedStartHome();
}

/// Resolves whether a source's [description] declares an optional independent
/// declarative surface for the given [entryId].
String? resolveDeclaredSurfaceId(
  SourceDescription? description, {
  String? entryId,
}) {
  if (description == null) return null;
  if (!description.capabilities.supports('renderSurface')) return null;

  final surfaces = description.presentation.data['surfaces'];
  if (surfaces is Map) {
    if (entryId != null && surfaces[entryId] is String) {
      final target = (surfaces[entryId] as String).trim();
      if (target.isNotEmpty) return target;
    }
    if (surfaces['default'] is String) {
      final fallback = (surfaces['default'] as String).trim();
      if (fallback.isNotEmpty) return fallback;
    }
  }
  final entryMeta = entryId == null
      ? null
      : description.capabilities.entries
            .where((e) => e['id'] == entryId)
            .firstOrNull;
  final declared = entryMeta?['surfaceId'];
  if (declared is String && declared.trim().isNotEmpty) {
    return declared.trim();
  }
  return null;
}

/// Hosts a live plugin-declared [SurfaceScreen] connected to [SourceRegistry]
/// operations `renderSurface` and `onAction`.
class SourceDeclarativeSurfaceHost extends ConsumerStatefulWidget {
  const SourceDeclarativeSurfaceHost({
    required this.registry,
    required this.instanceId,
    required this.surfaceId,
    this.params = const {},
    this.embedded = true,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final String surfaceId;
  final Map<String, dynamic> params;
  final bool embedded;

  @override
  ConsumerState<SourceDeclarativeSurfaceHost> createState() =>
      _SourceDeclarativeSurfaceHostState();
}

class _SourceDeclarativeSurfaceHostState
    extends ConsumerState<SourceDeclarativeSurfaceHost> {
  late final SurfaceController _controller;

  @override
  void initState() {
    super.initState();
    _controller = SurfaceController(
      surfaceId: widget.surfaceId,
      initialParams: widget.params,
      loader:
          ({
            required surfaceId,
            required params,
            required state,
            required cancellation,
          }) => widget.registry.call(widget.instanceId, 'renderSurface', {
            'surfaceId': surfaceId,
            'params': params,
            'state': state,
          }, cancellation: cancellation),
      actionInvoker:
          ({
            required surfaceId,
            required event,
            required payload,
            required state,
            required cancellation,
          }) => widget.registry.call(widget.instanceId, 'onAction', {
            'surfaceId': surfaceId,
            'event': event,
            'payload': payload,
            'state': state,
          }, cancellation: cancellation),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tier = effectiveVisualQualityTier(context, ref);
    Widget buildSurfaceImage(
      BuildContext context,
      SurfaceImageRef image, {
      String? itemId,
      BoxFit fit = BoxFit.cover,
      bool isAvatar = false,
    }) {
      final url = image.url.trim();
      final hint = url.startsWith('http')
          ? <String, dynamic>{
              'kind': 'http',
              'locator': url,
              if (image.headers.isNotEmpty) 'headers': image.headers,
            }
          : null;
      final placeholder = ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Center(
          child: Icon(
            isAvatar ? Icons.person_outline : Icons.photo_outlined,
            size: isAvatar ? 24 : 28,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
      if (hint == null) return placeholder;
      final ref = isAvatar
          ? AssetRef(
              CreatorRef(widget.instanceId, itemId ?? widget.surfaceId),
              'avatar',
              quality: 'thumbnail',
            )
          : AssetRef(
              WorkRef(widget.instanceId, itemId ?? url),
              'cover',
              quality: 'thumbnail',
            );
      return SourceImage(
        registry: widget.registry,
        ref: ref,
        asset: {'thumbnailUrl': url, 'thumbnailResource': hint},
        fit: fit,
        cacheWidth: isAvatar ? creatorAvatarDecodeWidth(context) : null,
        fadeSlowThumbnail: !isAvatar,
        loadingPlaceholder: placeholder,
        failure: placeholder,
      );
    }

    return SurfaceScreen(
      controller: _controller,
      tier: tier,
      imageBuilder: buildSurfaceImage,
      onOpenDetail: (itemId, {mediaType, title}) async {
        if (!mounted) return;
        await context.push(workPath(WorkRef(widget.instanceId, itemId)));
      },
      onOpenMediaDetail: (itemId, {mediaType, title, origin}) async {
        // Dispose any captured preview origin until work detail accepts an
        // origin-only handoff without a preloaded SourceWork snapshot.
        origin?.dispose();
        if (!mounted) return;
        await context.push(workPath(WorkRef(widget.instanceId, itemId)));
      },
      onNavigateSurface: (nextSurfaceId, nextParams) async {
        if (!mounted) return;
        await Navigator.of(context).push<void>(
          wowBidirectionalRoute<void>(
            builder: (_) => SourceDeclarativeSurfaceHost(
              registry: widget.registry,
              instanceId: widget.instanceId,
              surfaceId: nextSurfaceId,
              params: nextParams,
              embedded: false,
            ),
          ),
        );
      },
    );
  }
}
