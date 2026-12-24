import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'editor_proof_optics.dart';

const _strengthKey = 'wowgalleryFilterStrength';
final _presets = [
  PresetFilters.none,
  PresetFilters.clarendon,
  PresetFilters.kelvin,
  PresetFilters.lark,
  PresetFilters.gingham,
  PresetFilters.moon,
];

typedef _FilterStep = ({FilterModel filter, double opacity});

class _FilterHistory {
  final undo = <_FilterStep>[];
  final redo = <_FilterStep>[];
  _FilterStep? pending;
  _FilterStep? current;

  _FilterStep read(FilterEditorState e) =>
      (filter: e.selectedFilter, opacity: e.filterOpacity);

  void sync(FilterEditorState e) {
    final prev = current;
    current = read(e);
    if (prev != null && current != prev) {
      undo.add(prev);
      redo.clear();
      pending = null;
    }
  }

  void start(FilterEditorState e) {
    pending = read(e);
  }

  void finish(FilterEditorState e) {
    final prev = pending;
    pending = null;
    current = read(e);
    if (prev == null || prev == current) return;
    undo.add(prev);
    redo.clear();
  }

  void change(FilterEditorState e, VoidCallback action) {
    start(e);
    action();
    finish(e);
  }

  void move(FilterEditorState e, bool backwards) {
    final source = backwards ? undo : redo;
    if (source.isEmpty) return;
    (backwards ? redo : undo).add(read(e));
    final step = source.removeLast();
    current = step;
    pending = null;
    e.setFilter(step.filter);
    e.setFilterOpacity(step.opacity);
  }
}

final _filterHistories = Expando<_FilterHistory>();
_FilterHistory _filterHistoryFor(FilterEditorState e) =>
    (_filterHistories[e] ??= _FilterHistory())..sync(e);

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
        appBar: (editor, stream) => ReactiveAppbar(
          stream: stream,
          builder: (context) {
            final history = _filterHistoryFor(editor);
            return editorFlowSubAppBar(
              context,
              title: ht('hImageEditorFilters'),
              icon: Icons.filter_vintage_outlined,
              onClose: editor.close,
              onDone: editor.done,
              showHistory: true,
              onUndo: history.undo.isEmpty
                  ? null
                  : () => history.move(editor, true),
              onRedo: history.redo.isEmpty
                  ? null
                  : () => history.move(editor, false),
            );
          },
        ),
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
        : const Duration(milliseconds: 300),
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
    final history = _filterHistoryFor(editor);
    final c = EditorOptics(context);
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
    // live image and ruler need the SDK's per-update filter notifications.
    final height = 76 + textHeight * 1.4;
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
        onSelectFilter: (model) =>
            history.change(editor, () => editor.setFilter(model)),
        previewImageSize: const Size.square(44),
        listHeight: height,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.bed,
        border: Border(top: BorderSide(color: c.edge, width: 0.6)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EditorPrecisionRuler(
                sliderKey: const ValueKey('editor-filter-strength'),
                label: label,
                valueText: hasFilter ? percent(strength) : '—',
                value: hasFilter ? strength : 0,
                min: 0,
                max: 1,
                origin: 1,
                divisions: 100,
                semanticFormat: (value) => '$label ${percent(value)}',
                onChangeStart: hasFilter ? (_) => history.start(editor) : null,
                onChanged: hasFilter ? editor.setFilterOpacity : null,
                onChangeEnd: hasFilter ? (_) => history.finish(editor) : null,
                onReset: hasFilter && strength != 1.0
                    ? () => history.change(
                        editor,
                        () => editor.setFilterOpacity(1.0),
                      )
                    : null,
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
    final c = EditorOptics(context);
    return Semantics(
      selected: selected,
      child: WowPressScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onSelect();
          },
          child: AnimatedContainer(
            duration: editorMotion(context, 160),
            constraints: const BoxConstraints(minWidth: 56, minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? c.capsuleFill : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? c.edge : Colors.transparent,
                width: 0.7,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: editorMotion(context, 160),
                  padding: const EdgeInsets.all(1.5),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: selected ? c.ink : c.edge,
                      width: selected ? 1.8 : 0.9,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: ExcludeSemantics(child: preview),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? c.ink : c.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
