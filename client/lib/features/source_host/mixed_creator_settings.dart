import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';
import '../../plugins/creator_library.dart';
import '../../library/library_providers.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

class SourceMixedSettings extends ConsumerWidget {
  const SourceMixedSettings(this.instanceId, this.integration, {super.key});
  final String instanceId;
  final SourceCreatorIntegration integration;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(creatorLibraryProvider)
      .when(
        data: (library) =>
            MixedCreatorSettings(library, instanceId, integration),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => SourceFailure(error),
      );
}

class MixedCreatorSettings extends StatefulWidget {
  const MixedCreatorSettings(
    this.library,
    this.instanceId,
    this.integration, {
    this.creatorId,
    super.key,
  });
  final CreatorLibraryStore library;
  final String instanceId;
  final SourceCreatorIntegration integration;
  final String? creatorId;
  @override
  State<MixedCreatorSettings> createState() => _MixedCreatorSettingsState();
}

class _MixedCreatorSettingsState extends State<MixedCreatorSettings> {
  bool _busy = false;
  Future<void> _save({String? entry, bool? value, bool reset = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.library.setMixedParticipation(
        widget.instanceId,
        creatorId: widget.creatorId,
        entryId: entry,
        value: value,
        reset: reset,
      );
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) {
      HostStrings.bind(context);
      final prefs = widget.library.mixedPreferences;
      final enabled = prefs.enabled(
        widget.instanceId,
        widget.integration,
        creatorId: widget.creatorId,
      );
      Widget control(String title, {CreatorWorkStream? entry}) {
        final selected = entry == null
            ? enabled
            : prefs.entryEnabled(
                widget.instanceId,
                entry,
                creatorId: widget.creatorId,
              );
        final effective = enabled && selected;
        if (widget.creatorId == null) {
          return SwitchListTile(
            key: ValueKey('mixed-source:${entry?.id ?? 'enabled'}'),
            title: Text(title),
            value: selected,
            onChanged: _busy || entry != null && !enabled
                ? null
                : (value) => _save(entry: entry?.id, value: value),
          );
        }
        final choice = prefs.choice(
          widget.instanceId,
          creatorId: widget.creatorId,
          entryId: entry?.id,
        );
        final value = choice == null
            ? 'inherit'
            : choice
            ? 'on'
            : 'off';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: DropdownButtonFormField<String>(
            key: ValueKey('mixed-author:${entry?.id ?? 'enabled'}:$value'),
            initialValue: value,
            isExpanded: true,
            itemHeight: null,
            decoration: InputDecoration(
              labelText: title,
              helperText: effective
                  ? ht('hMixedParticipating')
                  : ht('hMixedNotParticipating'),
            ),
            items: [
              DropdownMenuItem(
                value: 'inherit',
                child: Text(ht('hMixedInherit')),
              ),
              DropdownMenuItem(value: 'on', child: Text(ht('hMixedInclude'))),
              DropdownMenuItem(value: 'off', child: Text(ht('hMixedExclude'))),
            ],
            onChanged: _busy || entry != null && !enabled
                ? null
                : (value) => _save(
                    entry: entry?.id,
                    value: value == 'inherit' ? null : value == 'on',
                  ),
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.creatorId == null
                ? ht('hMixedSourceDefaultsHint')
                : ht('hMixedAuthorOverridesHint'),
          ),
          control(ht('hMixedParticipation')),
          for (final entry in widget.integration.streams)
            control(entry.label, entry: entry),
          if (_busy) const LinearProgressIndicator(),
          TextButton(
            onPressed: _busy ? null : () => _save(reset: true),
            child: Text(ht('hMixedRestoreDefaults')),
          ),
        ],
      );
    },
  );
}
