import '../../../core/host_strings.dart';
import '../../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';

import '../../../core/visual_quality_tier.dart';
import '../../../shared/widgets/wow_toast.dart';
import '../gallery_preview_origin.dart';
import 'surface_controller.dart';
import 'surface_renderer.dart';
import 'surface_spec.dart';

typedef SurfaceOpenDetailHandler =
    Future<void> Function(String itemId, {String? mediaType, String? title});
typedef SurfaceOpenMediaDetailHandler =
    Future<void> Function(
      String itemId, {
      String? mediaType,
      String? title,
      GalleryPreviewOrigin? origin,
    });
typedef SurfaceNavigateHandler =
    Future<void> Function(String surfaceId, Map<String, dynamic> params);
typedef SurfaceWebAuthHandler =
    Future<bool> Function(Uri url, List<String> cookieOrigins, {String? title});

/// Host screen shell that binds [SurfaceController], [SurfaceRenderer],
/// action routing, isolated WebView auth handoff, and error containment.
class SurfaceScreen extends StatefulWidget {
  const SurfaceScreen({
    super.key,
    required this.controller,
    required this.onOpenDetail,
    required this.onNavigateSurface,
    this.onOpenMediaDetail,
    this.onOpenWebAuth,
    this.imageBuilder,
    this.tier = VisualQualityTier.tier2High,
    this.showDiagnostics = false,
  });

  final SurfaceController controller;
  final SurfaceOpenDetailHandler onOpenDetail;
  final SurfaceOpenMediaDetailHandler? onOpenMediaDetail;
  final SurfaceNavigateHandler onNavigateSurface;
  final SurfaceWebAuthHandler? onOpenWebAuth;
  final SurfaceImageBuilder? imageBuilder;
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

  Future<void> _handleAction(
    SurfaceActionSpec action, {
    GalleryPreviewOrigin? origin,
  }) async {
    if (!mounted) {
      origin?.dispose();
      return;
    }
    switch (action.type) {
      case 'open_detail':
      case 'open_reader':
      case 'open_player':
        if (action.itemId != null) {
          if (widget.onOpenMediaDetail != null) {
            await widget.onOpenMediaDetail!(
              action.itemId!,
              mediaType: action.mediaType,
              title: action.title,
              origin: origin,
            );
          } else {
            origin?.dispose();
            await widget.onOpenDetail(
              action.itemId!,
              mediaType: action.mediaType,
              title: action.title,
            );
          }
        } else {
          origin?.dispose();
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
          showWowToast(context, action.message!);
        }
        return;

      case 'confirm':
        if (action.onConfirm == null || !mounted) return;
        final owner = widget.controller;
        final view = owner.view;
        final confirmed = await showWowConfirmDialog(
          context: context,
          title: action.title ?? ht('hReviewConfirm'),
          message: action.message,
          confirmLabel: action.confirmLabel ?? ht('hConfirm415'),
        );
        if (confirmed &&
            mounted &&
            identical(owner, widget.controller) &&
            identical(view, owner.view) &&
            ModalRoute.isCurrentOf(context) != false) {
          await _handleAction(action.onConfirm!);
        }
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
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
            onMediaAction: (action, origin) =>
                _handleAction(action, origin: origin),
            imageBuilder: widget.imageBuilder,
            tier: widget.tier,
            showDiagnostics: widget.showDiagnostics,
          ),
        );
      },
    );
  }
}
