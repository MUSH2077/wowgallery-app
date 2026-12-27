import '../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/host_strings.dart';
import '../../library/mixed_feed_cache.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/source_registry.dart';
import 'creator_library_actions.dart';
import '../../shared/widgets/wow_toast.dart';

class MixedFeedSettings extends StatelessWidget {
  const MixedFeedSettings(this.registry, this.library, {super.key});

  final SourceRegistry registry;
  final CreatorLibraryStore library;

  @override
  Widget build(BuildContext context) {
    final policy = MixedFeedPolicy(library.settings);
    return ExpansionTile(
      title: Text(ht('hMixedFeedSettings')),
      children: [
        ListTile(
          title: Text(ht('hMixedFeedRefreshMinutes')),
          subtitle: Text(
            policy.refreshMinutes == 0
                ? ht('hMixedFeedManual')
                : ht('hMixedFeedMinutes', [policy.refreshMinutes]),
          ),
          onTap: () => creatorUiAction(context, () async {
            final value = await _ask(
              context,
              'hMixedFeedRefreshMinutes',
              policy.refreshMinutes,
              MixedFeedPolicy.maxRefreshMinutes,
            );
            if (value != null) {
              await library.setSetting('mixedFeedRefreshMinutes', value);
            }
          }),
        ),
        ListTile(
          title: Text(ht('hMixedFeedCacheMiB')),
          subtitle: Text(
            policy.cacheMiB == 0
                ? ht('hMixedFeedCacheDisabled')
                : '${HostStrings.number(policy.cacheMiB)} MiB',
          ),
          onTap: () => creatorUiAction(context, () async {
            final value = await _ask(
              context,
              'hMixedFeedCacheMiB',
              policy.cacheMiB,
              MixedFeedPolicy.maxCacheMiB,
            );
            if (value != null) {
              await library.setSetting('mixedFeedCacheMiB', value);
              await (await registry.mixedFeedCache)?.trim(value * 1024 * 1024);
            }
          }),
        ),
        ListTile(
          title: Text(ht('hMixedFeedClearCache')),
          onTap: () => creatorUiAction(context, () async {
            await (await registry.mixedFeedCache)?.clear();
            if (!context.mounted) return;
            showWowToast(context, ht('hMixedFeedCacheCleared'));
          }),
        ),
      ],
    );
  }

  Future<int?> _ask(
    BuildContext context,
    String title,
    int initial,
    int max,
  ) async {
    final form = GlobalKey<FormState>();
    var input = '$initial';
    return showWowFormSheet<int>(
      context: context,
      builder: (dialog) => WowFormSheet.fields(
        title: ht(title),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: input,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              helperText: ht('hMixedFeedSettingRange', [max]),
            ),
            onChanged: (value) => input = value,
            validator: (value) {
              final number = int.tryParse(value ?? '');
              return number != null && number <= max
                  ? null
                  : ht('hMixedFeedSettingRange', [max]);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(ht('hCancel393')),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() == true) {
                Navigator.pop(dialog, int.parse(input));
              }
            },
            child: Text(ht('hSave44')),
          ),
        ],
      ),
    );
  }
}
