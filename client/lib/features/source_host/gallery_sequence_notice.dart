import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/gallery_continuation.dart';
import '../../shared/widgets/wow_toast.dart';
import 'gallery_sequence.dart';
import 'source_widgets.dart';

void showGallerySequenceBoundary(
  BuildContext context,
  GalleryWorkSequence? sequence, {
  required bool forward,
  required Future<void> Function() retry,
}) {
  final status = forward ? sequence?.status : null;
  final paused = status?.state == GalleryContinuationState.paused;
  final failed = status?.state == GalleryContinuationState.failed;
  showWowToast(
    context,
    paused
        ? ht('hMixedPaused')
        : failed && status?.error != null
        ? sourceError(status!.error!)
        : ht('hReachedTheBoundaryOfThisList576'),
    tone: failed ? WowToastTone.error : WowToastTone.neutral,
    actionLabel: paused || failed
        ? (paused ? ht('hFindMoreImages263') : ht('hRetry659'))
        : null,
    onAction: paused || failed
        ? () async {
            await sequence!.retryContinuation();
            if (context.mounted) await retry();
          }
        : null,
  );
}
