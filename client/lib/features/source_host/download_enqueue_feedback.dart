import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_downloads.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_widgets.dart';

void showDownloadEnqueueFeedback(
  BuildContext context,
  DownloadEnqueueResult result, {
  required Future<void> Function() resaveUnavailable,
}) {
  if (!context.mounted) return;
  showWowToast(
    context,
    ht('hDownloadEnqueueCounts', [
      result.added,
      result.queued,
      result.saved,
      result.unavailable,
    ]),
    tone: result.unavailable > 0 ? WowToastTone.warning : WowToastTone.neutral,
    actionLabel: result.unavailable == 0
        ? null
        : ht('hDownloadResaveUnchecked'),
    onAction: result.unavailable == 0
        ? null
        : () async {
            try {
              await resaveUnavailable();
            } catch (error) {
              if (context.mounted) {
                showWowToast(
                  context,
                  sourceError(error),
                  tone: WowToastTone.error,
                );
              }
            }
          },
  );
}
