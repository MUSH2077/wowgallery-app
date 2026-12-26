import 'package:flutter/material.dart';

import '../../../core/visual_quality_tier.dart';
import 'surface_controller.dart';
import 'surface_renderer.dart';
import 'surface_spec.dart';

typedef SurfaceOpenDetailHandler =
    Future<void> Function(String itemId, {String? mediaType, String? title});
typedef SurfaceNavigateHandler =
    Future<void> Function(String surfaceId, Map<String, dynamic> params);
typedef SurfaceWebAuthHandler =
    Future<bool> Function(Uri url, List<String> cookieOrigins, {String? title});

/// Host screen shell that binds [SurfaceController], [SurfaceRenderer],
/// action routing, isolated WebView auth handoff, and error containment (T-10).
class SurfaceScreen extends StatefulWidget {
  const SurfaceScreen({
    super.key,
    required this.controller,
    required this.onOpenDetail,
    required this.onNavigateSurface,
    this.onOpenWebAuth,
    this.tier = VisualQualityTier.tier2High,
    this.showDiagnostics = false,
  });

  final SurfaceController controller;
  final SurfaceOpenDetailHandler onOpenDetail;
  final SurfaceNavigateHandler onNavigateSurface;
  final SurfaceWebAuthHandler? onOpenWebAuth;
  final VisualQualityTier tier;
  final bool showDiagnostics;

  @override
  State<SurfaceScreen> createState() => _SurfaceScreenState();
}

class _SurfaceScreenState extends State<SurfaceScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.controller.phase == SurfaceLoadPhase.initial) {
      widget.controller.load();
    }
  }

  Future<void> _handleAction(SurfaceActionSpec action) async {
    if (!mounted) return;
    switch (action.type) {
      case 'open_detail':
      case 'open_reader':
      case 'open_player':
        if (action.itemId != null) {
          await widget.onOpenDetail(
            action.itemId!,
            mediaType: action.mediaType,
            title: action.title,
          );
        }
        return;

      case 'navigate_surface':
        if (action.surfaceId != null) {
          await widget.onNavigateSurface(action.surfaceId!, action.params);
        }
        return;

      case 'dispatch':
        if (action.event != null) {
          final followUp = await widget.controller.dispatchEvent(
            action.event!,
            payload: action.payload,
          );
          if (followUp != null && mounted) {
            await _handleAction(followUp);
          }
        }
        return;

      case 'open_web_auth':
        final uri = Uri.tryParse(action.url ?? '');
        if (uri != null &&
            uri.scheme == 'https' &&
            widget.onOpenWebAuth != null) {
          final ok = await widget.onOpenWebAuth!(
            uri,
            action.cookieOrigins,
            title: action.title,
          );
          if (ok && mounted) {
            await widget.controller.load(keepPrevious: true);
          }
        }
        return;

      case 'toast':
        if (action.message != null && mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(action.message!)));
        }
        return;

      case 'confirm':
        if (action.onConfirm == null || !mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(action.title ?? '确认操作'),
            content: Text(action.message ?? ''),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(action.confirmLabel ?? '确认'),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          await _handleAction(action.onConfirm!);
        }
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final title =
            widget.controller.view?.title ?? widget.controller.surfaceId;
        return Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SurfaceRenderer(
            controller: widget.controller,
            onAction: _handleAction,
            tier: widget.tier,
            showDiagnostics: widget.showDiagnostics,
          ),
        );
      },
    );
  }
}
