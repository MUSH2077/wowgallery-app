import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/host_strings.dart';
import '../../shared/widgets/wow_toast.dart';
import 'wallpaper_local_media.dart';

/// Shares a route-scoped Android action between the image and video viewers.
/// An in-flight copy may finish after navigation but cannot launch the picker.
class WallpaperAction extends StatefulWidget {
  const WallpaperAction({
    super.key,
    required this.media,
    required this.current,
    required this.builder,
  });

  final WallpaperLocalMedia? media;
  final bool Function() current;
  final Widget Function(
    BuildContext,
    Future<void> Function()?,
    Future<void> Function()?,
  )
  builder;

  @override
  State<WallpaperAction> createState() => _WallpaperActionState();
}

class _WallpaperActionState extends State<WallpaperAction>
    with WidgetsBindingObserver {
  static const _platform = MethodChannel('io.wowgallery.wowgallery/wallpaper');
  Future<bool>? _availability;
  int _generation = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readAvailability();
  }

  void _readAvailability() {
    _availability = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        // Availability is optional. A failed local record read must not
        // interrupt the viewer, including when it happens before the rebuild.
        ? widget.media?.available().onError<Object>((_, _) => false)
        : null;
  }

  @override
  void didUpdateWidget(WallpaperAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.media, after = widget.media;
    if (before?.registry != after?.registry ||
        !identical(before?.work, after?.work) ||
        before?.ref.id != after?.ref.id ||
        before?.ref.variantId != after?.ref.variantId ||
        before?.video != after?.video) {
      _generation++;
      _readAvailability();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _generation++;
    } else if (state == AppLifecycleState.resumed && mounted) {
      setState(_readAvailability);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _apply({bool enqueue = false}) async {
    if (_busy || !widget.current()) return;
    final media = widget.media!;
    final routeCurrent = widget.current;
    final generation = _generation;
    bool current() => mounted && _generation == generation && routeCurrent();
    setState(() => _busy = true);
    String? token;
    String? feedback;
    var launched = false;
    try {
      final authorization = media.registry.captureCompletedAuthentication(
        media.work.instanceId,
      );
      final input = await media.resolve();
      if (!current()) return;
      authorization.checkCurrent();
      if (input == null) {
        feedback = 'hWallpaperUnavailable';
        return;
      }
      token = await _platform.invokeMethod<String>('prepare', {
        'kind': input.kind,
        'uri': input.uri,
        'root': input.root,
        'video': media.video,
      });
      if (!current()) return;
      if (token == null || await media.resolve() != input) {
        feedback = 'hWallpaperUnavailable';
        return;
      }
      if (!current()) return;
      authorization.checkCurrent();
      if (enqueue) {
        await _platform.invokeMethod<String>('queueAdd', {
          'token': token,
          'title': media.work.title,
        });
        feedback = 'hWallpaperQueueAdded';
        return;
      }
      launched = true;
      final outcome = await _platform.invokeMethod<String>('launch', {
        'token': token,
      });
      feedback = switch (outcome) {
        'confirmed' => 'hWallpaperApplied',
        'cancelled' => null,
        _ => 'hWallpaperUnknown',
      };
    } catch (_) {
      feedback = 'hWallpaperFailed';
    } finally {
      if (token != null) {
        // Android ignores release for a file currently held by its picker.
        try {
          await _platform.invokeMethod<void>('release', {'token': token});
        } on PlatformException {
          // Dedicated native storage reclaims abandoned candidates.
        } on MissingPluginException {
          // The platform channel has detached.
        }
      }
      if (mounted) {
        setState(() => _busy = false);
        // Opening the system picker pauses Flutter. It is expected after the
        // irreversible handoff, while stale preparation must stay silent.
        if (feedback != null && routeCurrent() && (launched || current())) {
          final isError =
              feedback == 'hWallpaperFailed' ||
              feedback == 'hWallpaperUnavailable';
          showWowToast(
            context,
            ht(feedback),
            tone: isError
                ? WowToastTone.error
                : feedback == 'hWallpaperApplied'
                ? WowToastTone.success
                : WowToastTone.neutral,
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _availability,
    builder: (context, snapshot) {
      final ready =
          snapshot.connectionState == ConnectionState.done &&
          snapshot.data == true &&
          !_busy;
      return widget.builder(
        context,
        ready ? _apply : null,
        ready &&
                (widget.media?.video == false ||
                    widget.media?.hasDeviceIdentity == true)
            ? () => _apply(enqueue: true)
            : null,
      );
    },
  );
}
