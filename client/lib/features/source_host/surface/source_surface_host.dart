import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../../core/visual_quality_tier.dart';
import '../../../plugins/source_registry.dart';
import '../source_widgets.dart' show workPath;
import 'surface_controller.dart';
import 'surface_screen.dart';

/// Resolves whether a source's [description] declares an optional independent
/// declarative surface for the given [entryId] (T-24).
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
/// operations `renderSurface` and `onAction` (T-24).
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
    return SurfaceScreen(
      controller: _controller,
      tier: tier,
      onOpenDetail: (itemId, {mediaType, title}) async {
        if (!mounted) return;
        await context.push(workPath(WorkRef(widget.instanceId, itemId)));
      },
      onNavigateSurface: (nextSurfaceId, nextParams) async {
        if (!mounted) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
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
