import 'package:flutter/material.dart';

import '../../core/host_strings.dart';
import '../../core/localization.dart';
import '../../plugins/plugin_runtime.dart';

String imageSearchErrorCode(String? code) => ht(switch (code) {
  'auth_changed' ||
  'input_permission' ||
  'permission' ||
  'forbidden' ||
  'auth_required' => 'hImageSearchAccess',
  'input_limits' => 'hImageSearchInputLimits',
  'unsupported' || 'space' || 'image_input' => 'hImageSearchUnsupported',
  'image_search_busy' => 'hImageSearchBusy',
  'upload_grant' => 'hImageSearchExpired',
  'cancelled' => 'hImageSearchStatuscancelled',
  'role_operation' ||
  'role_mismatch' ||
  'plugin_mismatch' => 'hImageSearchServiceUnavailable',
  'rate_limited' || 'rate' || 'quota' => 'hImageSearchStatuslimited',
  'content' ||
  'upload_content' ||
  'response' ||
  'redirect' ||
  'parse' => 'hImageSearchResponse',
  _ => 'hImageSearchStatusfailed',
});

String imageSearchError(Object error) {
  final fallback = imageSearchErrorCode(
    error is PluginExecutionException ? error.code : null,
  );
  if (error is! PluginExecutionException) return fallback;
  return error.localization?.text(
        error.messageKey,
        locale: uiLocaleCode(HostStrings.locale),
        fallback: fallback,
        args: error.messageArgs,
      ) ??
      fallback;
}

class ImageSearchFailure extends StatelessWidget {
  const ImageSearchFailure(this.error, {this.retry, super.key});
  final Object error;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(imageSearchError(error)),
      if (retry != null)
        TextButton(onPressed: retry, child: Text(ht('hImageEditorRetry'))),
    ],
  );
}
