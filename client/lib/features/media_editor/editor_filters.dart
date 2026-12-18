import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_interactive_button.dart';

const _strengthKey = 'wowgalleryFilterStrength';
final _presets = [
  PresetFilters.none,
  PresetFilters.clarendon,
  PresetFilters.kelvin,
  PresetFilters.lark,
  PresetFilters.gingham,
  PresetFilters.moon,
];

FilterEditorConfigs editorFilterConfigs(WowDesignTokens tokens) =>
    FilterEditorConfigs(
      enableMultiSelection: false,
      filterList: _presets,
      style: FilterEditorStyle(
        background: tokens.canvas,
        appBarBackground: tokens.surface,
        appBarColor: tokens.text,
        filterListSpacing: WowDesignTokens.space8,
        filterListMargin: const EdgeInsets.all(WowDesignTokens.space8),
      ),
      widgets: FilterEditorWidgets(
        bottomBar: (editor, stream) => ReactiveWidget(
          stream: stream,
          builder: (_) => _FilterControls(editor),
        ),
        filterButton: (filter, selected, _, onSelect, preview, key) =>
            _FilterTile(
              key: key,
              label: filter.name,
              selected: selected,
              onSelect: onSelect,
              preview: preview,
            ),
      ),
    );

/// Reopens the current preset and commits one history entry on confirmation.
Future<void> openEditorFilters(
  ProImageEditorState editor, {
  required bool Function() canCommit,
}) async {
  final previous = editor.stateManager.activeFilters.firstOrNull;
  final preset =
      _presets.where((filter) => filter.name == previous?.name).firstOrNull ??
      PresetFilters.none;
  final strength = (previous?.meta[_strengthKey] as double?) ?? 1.0;
  final key = editor.filterEditor;
  var chosenStrength = strength;

  // The SDK's main-editor shortcut appends filters. Use its standalone route
  // to preview a replacement, and commit it with the same capture/history path.
  final result = await editor.openPage<FilterState>(
    FilterEditor.autoSource(
      key: key,
      editorImage: editor.editorImage,
      initConfigs: FilterEditorInitConfigs(
        theme: Theme.of(editor.context),
        configs: editor.configs,
        callbacks: ProImageEditorCallbacks(
          filterEditorCallbacks: FilterEditorCallbacks(
            onAfterViewInit: () {
              key.currentState
                ?..setFilter(preset)
                ..setFilterOpacity(strength);
            },
            onDone: () {
              chosenStrength = key.currentState?.filterOpacity ?? strength;
            },
          ),
        ),
        transformConfigs: editor.stateManager.transformConfigs,
        layers: [for (final layer in editor.activeLayers) layer.copyWith()],
        mainImageSize: editor.sizesManager.decodedImageSize,
        mainBodySize: editor.sizesManager.bodySize,
        appliedBlurFactor: editor.stateManager.activeBlur,
        appliedTuneAdjustments: editor.stateManager.activeTuneAdjustments,
        convertToUint8List: false,
      ),
    ),
    duration: MediaQuery.disableAnimationsOf(editor.context)
        ? Duration.zero
        : WowDesignTokens.fastMotion,
  );
  if (result == null || !editor.mounted || !canCommit()) return;
  final clear = result.name == PresetFilters.none.name;
  if (clear
      ? previous == null
      : result.name == preset.name && chosenStrength == strength) {
    return;
  }
  editor.addHistory(
    filters: [
      if (!clear) result.copyWith(meta: {_strengthKey: chosenStrength}),
    ],
    heroScreenshotRequired: true,
  );
}

class _FilterControls extends StatefulWidget {
  const _FilterControls(this.editor);
  final FilterEditorState editor;

  @override
  State<_FilterControls> createState() => _FilterControlsState();
}

class _FilterControlsState extends State<_FilterControls> {
  FilterModel? _selected;
  Widget? _strip;
  double? _stripHeight;

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final label = ht('hImageEditorFilterStrength');
    final strength = editor.filterOpacity;
    final hasFilter = editor.selectedFilter.filters.isNotEmpty;
    String percent(double value) =>
        '${HostStrings.number((value * 100).round())}%';
    final textHeight = MediaQuery.textScalerOf(
      context,
    ).scale(theme.textTheme.labelMedium?.fontSize ?? 12);
    // Keep the thumbnail subtree stable while dragging intensity. Only the
    // live image and slider need the SDK's per-update filter notifications.
    final height = 80 + textHeight * 1.4;
    if (!identical(_selected, editor.selectedFilter) ||
        _stripHeight != height) {
      _selected = editor.selectedFilter;
      _stripHeight = height;
      _strip = FilterEditorItemList(
        editorImage: editor.editorImage,
        configs: editor.configs,
        mainImageSize: editor.mainImageSize ?? Size.zero,
        mainBodySize: editor.mainBodySize ?? Size.zero,
        activeTuneAdjustments: editor.appliedTuneAdjustments,
        blurFactor: editor.appliedBlurFactor,
        transformConfigs: editor.initialTransformConfigs,
        selectedFilter: editor.selectedFilter.filters,
        onSelectFilter: editor.setFilter,
        previewImageSize: const Size.square(48),
        listHeight: height,
      );
    }
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: hasFilter
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: hasFilter
                            ? scheme.primaryContainer
                            : scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: hasFilter
                              ? scheme.primary.withValues(alpha: 0.4)
                              : tokens.border,
                        ),
                      ),
                      child: Text(
                        percent(strength),
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: hasFilter
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  activeTrackColor: scheme.primary,
                  inactiveTrackColor: scheme.outlineVariant.withValues(
                    alpha: 0.55,
                  ),
                  thumbColor: scheme.primary,
                  overlayColor: scheme.primary.withValues(alpha: 0.16),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7.5,
                  ),
                ),
                child: Slider(
                  key: const ValueKey('editor-filter-strength'),
                  value: strength,
                  divisions: 100,
                  label: percent(strength),
                  semanticFormatterCallback: (value) =>
                      '$label ${percent(value)}',
                  onChanged: hasFilter ? editor.setFilterOpacity : null,
                ),
              ),
              _strip!,
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterTile extends StatelessWidget {
  const _FilterTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelect,
    required this.preview,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final Widget preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    return Semantics(
      selected: selected,
      child: WowPressScale(
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(
              horizontal: WowDesignTokens.space8,
              vertical: WowDesignTokens.space4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: selected
                    ? colors.primary.withValues(alpha: 0.55)
                    : Colors.transparent,
              ),
            ),
            foregroundColor: selected
                ? colors.onPrimaryContainer
                : colors.onSurface,
            backgroundColor: selected ? colors.primaryContainer : null,
            textStyle: theme.textTheme.labelMedium?.copyWith(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          onPressed: () {
            unawaited(HapticFeedback.selectionClick());
            onSelect();
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: selected ? colors.primary : tokens.border,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ExcludeSemantics(child: preview),
                ),
              ),
              const SizedBox(height: WowDesignTokens.space4),
              Text(label, maxLines: 1),
            ],
          ),
        ),
      ),
    );
  }
}
