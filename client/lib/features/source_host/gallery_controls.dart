import 'settings_location.dart';
import 'manga_reader_options.dart';
import 'settings_search_catalog.dart';
import '../../shared/widgets/gallery_setting_row.dart';
import '../../core/host_strings.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/reader_progress.dart';
import '../../shared/widgets/gallery_card_color.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';

/// Host-owned result conditions have an explicit identity, separate from source declarations.
class HostBrowseControls {
  static const keys = {'localAi', 'localAnimation'};
  static List<Map<String, dynamic>> get fields => [
    {
      'type': 'group',
      'label': ht('hBrowseLoadedScope'),
      'children': [
        {
          'key': 'localAi',
          'type': 'boolean',
          'label': ht('hHideAiLoadedResults593'),
        },
        {
          'key': 'localAnimation',
          'type': 'select',
          'label': ht('hAnimationFilterLoadedResults181'),
          'default': 'all',
          'options': [
            {'value': 'all', 'label': ht('hAll400')},
            {'value': 'only', 'label': ht('hAnimationsOnly655')},
            {'value': 'exclude', 'label': ht('hExcludeAnimations359')},
          ],
        },
      ],
    },
  ];
}

class GalleryConditionSummary extends StatelessWidget {
  const GalleryConditionSummary({
    required this.fields,
    required this.values,
    required this.onChanged,
    this.hiddenKeys = const {},
    super.key,
  });
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> values;
  final void Function(String, dynamic) onChanged;
  final Set<String> hiddenKeys;

  static Iterable<Map<String, dynamic>> selectedFields(
    List<Map<String, dynamic>> fields,
    Map<String, dynamic> values,
    Set<String> hiddenKeys,
  ) => BrowseControls.leafFields(fields).where(
    (field) =>
        !hiddenKeys.contains(field['key']) &&
        values[field['key']] != null &&
        (values[field['key']] != false || field['type'] != 'boolean') &&
        !_sameDefault(field, values[field['key']]) &&
        values[field['key']] != '' &&
        (values[field['key']] is! List ||
            (values[field['key']] as List).isNotEmpty),
  );

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final field in selectedFields(fields, values, hiddenKeys))
        InputChip(
          label: Text(
            '${field['label'] ?? field['key']}: ${_label(field, values[field['key']])}',
          ),
          deleteButtonTooltipMessage: ht('hBrowseRemoveCondition'),
          onDeleted: () => onChanged('${field['key']}', field['default']),
        ),
    ],
  );
  String _label(Map<String, dynamic> field, dynamic value) {
    String label(dynamic v) =>
        '${jsonMaps(field['options']).where((o) => o['value'] == v).firstOrNull?['label'] ?? v}';
    return value is List ? value.map(label).join(', ') : label(value);
  }

  static bool _sameDefault(Map<String, dynamic> field, dynamic value) {
    final fallback = field['default'];
    if (field['type'] == 'multiselect' && value is List && fallback is List) {
      final a = value.toSet(), b = fallback.toSet();
      return a.length == b.length && a.containsAll(b);
    }
    return value is List || fallback is List
        ? jsonEncode(value) == jsonEncode(fallback)
        : value == fallback;
  }
}

/// Keeps source-declared loaded filters and host controls under their real scope,
/// without merging their keys or change callbacks.
class GalleryScopedConditionSummary extends StatelessWidget {
  const GalleryScopedConditionSummary({
    required this.fields,
    required this.values,
    required this.hostValues,
    required this.onChanged,
    required this.onHostChanged,
    this.hiddenKeys = const {},
    super.key,
  });

  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> values, hostValues;
  final void Function(String, dynamic) onChanged, onHostChanged;
  final Set<String> hiddenKeys;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final selected = GalleryConditionSummary.selectedFields(
      fields,
      values,
      hiddenKeys,
    ).toList();
    final hostSelected = GalleryConditionSummary.selectedFields(
      HostBrowseControls.fields,
      hostValues,
      const {},
    ).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final loaded in [false, true])
          if (selected.any((field) => BrowseControls.loaded(field) == loaded) ||
              (loaded && hostSelected.isNotEmpty))
            WowOptionSectionCard(
              title: ht(loaded ? 'hBrowseLoadedScope' : 'hBrowseSourceQuery'),
              icon: loaded ? Icons.tune_rounded : Icons.cloud_outlined,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GalleryConditionSummary(
                    fields: selected
                        .where(
                          (field) => BrowseControls.loaded(field) == loaded,
                        )
                        .toList(),
                    values: values,
                    onChanged: onChanged,
                  ),
                  if (loaded && hostSelected.isNotEmpty) ...[
                    if (selected.any((field) => BrowseControls.loaded(field)))
                      const SizedBox(height: 6),
                    GalleryConditionSummary(
                      fields: hostSelected,
                      values: hostValues,
                      onChanged: onHostChanged,
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }
}

/// Split nested source groups without changing keys, defaults or callbacks.
/// Host filters keep their own namespace even if the source uses the same key.
class GalleryScopedFields extends StatelessWidget {
  const GalleryScopedFields({
    required this.fields,
    required this.values,
    required this.onChanged,
    this.hiddenKeys = const {},
    this.hostValues = const {},
    this.onHostChanged,
    super.key,
  });
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> values, hostValues;
  final void Function(String, dynamic) onChanged;
  final void Function(String, dynamic)? onHostChanged;
  final Set<String> hiddenKeys;

  List<Map<String, dynamic>> _scoped(
    List<Map<String, dynamic>> fields,
    bool loaded,
  ) {
    final items = <Map<String, dynamic>>[];
    for (final field in fields) {
      if (field['hidden'] == true || hiddenKeys.contains(field['key'])) {
        continue;
      }
      if (field['type'] == 'group') {
        final children = _scoped(jsonMaps(field['children']), loaded);
        if (children.isNotEmpty) items.add({...field, 'children': children});
      } else if (BrowseControls.loaded(field) == loaded) {
        items.add(field);
      }
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final remote = _scoped(fields, false), local = _scoped(fields, true);
    final host = onHostChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (remote.isNotEmpty)
          WowOptionSectionCard(
            title: ht('hServerConditions'),
            icon: Icons.cloud_outlined,
            child: GalleryFields(
              path: 'remote',
              fields: remote,
              values: values,
              onChanged: onChanged,
            ),
          ),
        if (local.isNotEmpty || host != null)
          WowOptionSectionCard(
            title: ht('hLocalConditions'),
            icon: Icons.tune_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (local.isNotEmpty)
                  GalleryFields(
                    path: 'loaded',
                    fields: local,
                    values: values,
                    onChanged: onChanged,
                  ),
                if (host != null)
                  GalleryFields(
                    path: 'host',
                    fields: BrowseControls.leafFields(
                      HostBrowseControls.fields,
                    ).toList(),
                    values: hostValues,
                    onChanged: host,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class GalleryFields extends StatelessWidget {
  const GalleryFields({
    required this.fields,
    required this.values,
    required this.onChanged,
    this.hiddenKeys = const {},
    this.path = '',
    super.key,
  });
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> values;
  final void Function(String, dynamic) onChanged;
  final Set<String> hiddenKeys;
  final String path;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Column(
      children: [
        for (final (index, field) in fields.indexed)
          if (!hiddenKeys.contains(field['key']))
            _field(context, field, '$path/$index'),
      ],
    );
  }

  Widget _field(BuildContext context, Map<String, dynamic> field, String path) {
    if (field['type'] == 'group') {
      return ExpansionTile(
        key: PageStorageKey('browse-group:$path'),
        title: Text('${field['label'] ?? ''}'),
        initiallyExpanded: true,
        children: [
          GalleryFields(
            fields: jsonMaps(field['children']),
            values: values,
            onChanged: onChanged,
            hiddenKeys: hiddenKeys,
            path: path,
          ),
        ],
      );
    }
    final key = '${field['key']}';
    final label =
        '${field['label'] ?? key}${BrowseControls.loaded(field) ? ht('rExtraLoadedResults7') : ''}';
    final value = values[key] ?? field['default'];
    final options = jsonMaps(field['options']);
    if (const ['tristate', 'multiselect'].contains(field['type'])) {
      final multi = field['type'] == 'multiselect';
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final option in options)
                  FilterChip(
                    label: Text(
                      '${option['label'] ?? (option['state'] == 'ignore'
                              ? ht('hBrowseIgnore')
                              : option['state'] == 'include'
                              ? ht('hBrowseInclude')
                              : option['state'] == 'exclude'
                              ? ht('hBrowseExclude')
                              : option['value'])}',
                    ),
                    selected: multi
                        ? (value is List && value.contains(option['value']))
                        : value == option['value'],
                    onSelected: (selected) {
                      if (!multi) {
                        onChanged(key, option['value']);
                        return;
                      }
                      final choices = {...(value is List ? value : const [])};
                      selected
                          ? choices.add(option['value'])
                          : choices.remove(option['value']);
                      onChanged(key, choices.toList());
                    },
                  ),
              ],
            ),
          ],
        ),
      );
    }
    if (field['type'] == 'orderedIds') {
      final items = (value as List? ?? []).map((v) => '$v').toList();
      return Column(
        children: [
          Text(ht('hText32', [label, items.length])),
          if (items.length == 1)
            ListTile(title: Text(ht('hWork687', [items.single])))
          else if (items.length > 1)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                primary: false,
                itemCount: items.length,
                itemBuilder: (context, index) => ListTile(
                  key: ValueKey(items[index]),
                  title: Text(ht('hWork687', [items[index]])),
                  trailing: const Icon(Icons.drag_handle),
                ),
                onReorderItem: (oldIndex, newIndex) {
                  final item = items.removeAt(oldIndex);
                  items.insert(newIndex, item);
                  onChanged(key, items);
                },
              ),
            ),
        ],
      );
    }
    if (field['type'] == 'tags') {
      return GalleryTagInput(
        label: label,
        value: '$value' == 'null' ? '' : '$value',
        candidates: (values[field['candidatesKey']] as List? ?? [])
            .map((v) => '$v')
            .toList(),
        onChanged: (v) => onChanged(key, v),
      );
    }
    if (field['type'] == 'boolean') {
      return SwitchListTile(
        title: Text(label),
        subtitle: field['hint'] == null ? null : Text('${field['hint']}'),
        value: value == true,
        onChanged: (v) => onChanged(key, v),
      );
    }
    if (field['type'] == 'select') {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: DropdownButtonFormField<String>(
          key: ValueKey('$key:$value'),
          isExpanded: true,
          initialValue: options.any((o) => '${o['value']}' == '$value')
              ? '$value'
              : null,
          decoration: InputDecoration(labelText: label),
          // Keep menu-row semantics and sizing containers in the popup.
          // The closed IndexedStack only needs the visible item's label.
          selectedItemBuilder: (_) => [
            for (final option in options)
              Builder(
                builder: (context) => Visibility.of(context)
                    ? Text(
                        '${option['label']}',
                        overflow: TextOverflow.ellipsis,
                      )
                    : const SizedBox.shrink(),
              ),
          ],
          items: [
            for (final option in options)
              DropdownMenuItem(
                value: '${option['value']}',
                child: Text(
                  '${option['label']}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) => onChanged(key, v),
        ),
      );
    }
    if (field['type'] == 'date') {
      return Column(
        children: [
          ListTile(
            title: Text(label),
            subtitle: Text(
              value == null || '$value'.isEmpty ? ht('hNoLimit84') : '$value',
            ),
            trailing: value == null
                ? const Icon(Icons.calendar_month)
                : IconButton(
                    tooltip: ht('hClearDate381'),
                    icon: const Icon(Icons.clear),
                    onPressed: () => onChanged(key, null),
                  ),
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime.tryParse('$value') ?? now,
                firstDate: DateTime(2007),
                lastDate: now,
              );
              if (picked != null) {
                onChanged(key, picked.toIso8601String().substring(0, 10));
              }
            },
          ),
          if (jsonMaps(field['presets']).isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final preset in jsonMaps(field['presets']))
                    ActionChip(
                      label: Text('${preset['label']}'),
                      onPressed: () {
                        final now = DateUtils.dateOnly(DateTime.now());
                        onChanged(
                          key,
                          now
                              .subtract(
                                Duration(days: (preset['days'] as num).toInt()),
                              )
                              .toIso8601String()
                              .substring(0, 10),
                        );
                        if (field['rangeEnd'] != null) {
                          onChanged(
                            '${field['rangeEnd']}',
                            now.toIso8601String().substring(0, 10),
                          );
                        }
                      },
                    ),
                  ActionChip(
                    label: Text(ht('hNoLimit84')),
                    onPressed: () {
                      onChanged(key, null);
                      if (field['rangeEnd'] != null) {
                        onChanged('${field['rangeEnd']}', null);
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.all(8),
      child: GalleryQueryText(
        key: ValueKey('field-$key'),
        field: field,
        label: label,
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

class GalleryQueryText extends StatefulWidget {
  const GalleryQueryText({
    required this.field,
    required this.label,
    this.value,
    required this.onChanged,
    super.key,
  });
  final Map<String, dynamic> field;
  final String label;
  final dynamic value;
  final void Function(String, dynamic) onChanged;
  @override
  State<GalleryQueryText> createState() => _GalleryQueryTextState();
}

class _GalleryQueryTextState extends State<GalleryQueryText> {
  late final _text = TextEditingController(
    text: widget.value == null ? '' : '${widget.value}',
  );
  @override
  void didUpdateWidget(GalleryQueryText oldWidget) {
    super.didUpdateWidget(oldWidget);
    final text = widget.value == null ? '' : '${widget.value}';
    if (_text.text != text && oldWidget.value != widget.value) {
      _text.text = text;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _text,
      keyboardType: switch (widget.field['type']) {
        'number' => TextInputType.number,
        'multiline' => TextInputType.multiline,
        _ => TextInputType.text,
      },
      minLines: widget.field['type'] == 'multiline' ? 5 : 1,
      maxLines: widget.field['type'] == 'multiline' ? 12 : 1,
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.field['hint'] as String?,
      ),
      textInputAction: widget.field['type'] == 'multiline'
          ? TextInputAction.newline
          : TextInputAction.done,
      onChanged: (v) => widget.onChanged(
        '${widget.field['key']}',
        v.isEmpty
            ? null
            : widget.field['type'] == 'number'
            ? int.tryParse(v)
            : v,
      ),
    );
  }
}

enum GalleryDisplaySection {
  layout,
  cards,
  preview,
  quality,
  reading,
  progress,
  sharing,
  imageQuality,
  imageViewer,
  mangaQuality,
  mangaReading,
}

const galleryDisplaySectionKeys = {
  GalleryDisplaySection.layout: {
    'layout',
    'densityPortrait',
    'densityLandscape',
    'columnsPortrait',
    'columnsLandscape',
    'columnWidth',
  },
  GalleryDisplaySection.cards: {
    'cardStyle',
    'showTitle',
    'showCreator',
    'showBadges',
    'showMediaBadges',
    'showSourceBadge',
    'showLocalStatus',
    'coverFit',
    'showTime',
    'showVideoDuration',
    'showVideoViews',
    'showVideoDanmaku',
    'cardSlots',
    'cardSlotDirections',
    'restrictedMask',
  },
  GalleryDisplaySection.preview: {'videoPreviewMode'},
  GalleryDisplaySection.quality: {
    'previewQuality',
    'detailQuality',
    'mangaQuality',
    'fullscreenQuality',
  },
  GalleryDisplaySection.imageQuality: {
    'previewQuality',
    'detailQuality',
    'fullscreenQuality',
  },
  GalleryDisplaySection.mangaQuality: {'mangaQuality', 'fullscreenQuality'},
  GalleryDisplaySection.reading: {
    'detailLayout',
    'longPressSaveDirect',
    'readerMode',
    'readerFit',
    'readerDoubleTap',
    'readerDoubleTapScale',
    'readerPageNumber',
    'readerBackground',
    'readerPageGap',
    'readerAnimateTurn',
    'readerInvertVolume',
    'readerEdgeWidth',
    'readerVolumeKeys',
    'readerTapZones',
    'readerKeepScreenOn',
  },
  GalleryDisplaySection.imageViewer: {
    'readerBackground',
    'readerDoubleTap',
    'readerDoubleTapScale',
    'readerPageNumber',
    'longPressSaveDirect',
  },
  GalleryDisplaySection.mangaReading: {
    'detailLayout',
    'readerMode',
    'readerFit',
    'readerPageGap',
    'readerAnimateTurn',
    'readerInvertVolume',
    'readerEdgeWidth',
    'readerVolumeKeys',
    'readerTapZones',
    'readerKeepScreenOn',
  },
  GalleryDisplaySection.progress: {'readerRememberProgress'},
  GalleryDisplaySection.sharing: {'shareTemplate'},
};

class GalleryDisplayControls extends StatelessWidget {
  const GalleryDisplayControls(
    this.registry,
    this.instanceId, {
    this.grid = true,
    this.reader = false,
    this.fullscreen = false,
    this.section,
    this.qualities,
    this.valuesOverride,
    this.onChanged,
    this.defaults = false,
    this.overridesOverride,
    this.onReset,
    this.compact = false,
    this.onPreviewChanged,
    this.sliderEnabled = true,
    this.showSensitiveContentControl = true,
    this.showMangaReading = true,
    this.mangaSheet = false,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final bool grid,
      reader,
      fullscreen,
      compact,
      sliderEnabled,
      showSensitiveContentControl,
      showMangaReading,
      mangaSheet;
  final void Function(String, dynamic)? onPreviewChanged;
  final GalleryDisplaySection? section;
  final List<String>? qualities;
  final Map<String, dynamic>? valuesOverride;
  final Future<void> Function(String, dynamic)? onChanged;
  final bool defaults;
  final Map<String, dynamic>? overridesOverride;
  final Future<void> Function(String?)? onReset;
  bool includes(GalleryDisplaySection value) =>
      section == null || section == value;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: registry.gallery,
      builder: (context, _) {
        final values =
            valuesOverride ??
            (defaults
                ? registry.gallery.defaultDisplay
                : registry.gallery.display(instanceId));
        final overrides =
            overridesOverride ??
            (defaults || valuesOverride != null
                ? <String, dynamic>{}
                : registry.gallery.displayOverrides(instanceId));
        Widget inheritance(String key) =>
            compact ||
                defaults ||
                valuesOverride != null && overridesOverride == null
            ? const SizedBox.shrink()
            : ListTile(
                dense: true,
                title: Text(
                  ht(
                    overrides.containsKey(key)
                        ? 'hBrowseSourceOverride'
                        : 'hBrowseFollowGlobal',
                  ),
                ),
                trailing: overrides.containsKey(key)
                    ? IconButton(
                        tooltip: ht('hBrowseResetInheritance'),
                        icon: const Icon(Icons.restore),
                        onPressed: () async {
                          try {
                            await (onReset == null
                                ? registry.gallery.resetDisplay(instanceId, key)
                                : onReset!(key));
                          } catch (_) {
                            if (context.mounted) {
                              showWowToast(
                                context,
                                ht('hCouldNotSaveDisplaySettingsTryAgain539'),
                                tone: WowToastTone.error,
                              );
                            }
                          }
                        },
                      )
                    : null,
              );
        final density =
            MediaQuery.orientationOf(context) == Orientation.landscape
            ? 'densityLandscape'
            : 'densityPortrait';
        Future<void> change(String key, dynamic value) async {
          try {
            await (onChanged == null
                ? defaults
                      ? registry.gallery.setDefaultDisplay(key, value)
                      : registry.gallery.setDisplay(instanceId, key, value)
                : onChanged!(key, value));
          } catch (_) {
            if (context.mounted) {
              showWowToast(
                context,
                ht('hCouldNotSaveDisplaySettingsTryAgain539'),
                tone: WowToastTone.error,
              );
            }
          }
        }

        Future<void> reset(String key) async {
          try {
            await (onReset == null
                ? registry.gallery.resetDisplay(instanceId, key)
                : onReset!(key));
          } catch (_) {
            if (context.mounted) {
              showWowToast(
                context,
                ht('hCouldNotSaveDisplaySettingsTryAgain539'),
                tone: WowToastTone.error,
              );
            }
          }
        }

        if (mangaSheet) {
          return MangaReaderOptions(
            values: values,
            overridden: overrides.keys.toSet(),
            change: change,
            reset: reset,
          );
        }

        Widget setting(String key, Widget child) => SettingAnchor(
          'gallery:${gallerySettingId(key)}',
          hint: defaults
              ? HostStrings.messages.hSettingsSearchAppDefaults
              : ht(
                  overrides.containsKey(key)
                      ? 'hBrowseSourceOverride'
                      : 'hBrowseFollowGlobal',
                ),
          child: GallerySettingReset(
            key: ValueKey('display-setting:$key'),
            overridden: overrides.containsKey(key),
            onReset: compact && !defaults ? () => reset(key) : null,
            child: child,
          ),
        );
        Widget choice<T>(
          String key,
          String title,
          Map<T, String> options,
          T value,
        ) => compact
            ? setting(
                key,
                GalleryCompactChoice<T>(
                  title: title,
                  value: value,
                  options: options,
                  overridden: overrides.containsKey(key),
                  onChanged: (v) => change(key, v),
                ),
              )
            : Column(
                children: [
                  GalleryOptionChoice<T>(
                    title: title,
                    value: value,
                    options: options,
                    onChanged: (v) => change(key, v),
                  ),
                  inheritance(key),
                ],
              );
        Widget textChoice(
          String key,
          String title,
          Map<String, String> options,
        ) => choice(key, title, options, '${values[key]}');
        Widget toggle(String key, String title, {String? subtitle}) => setting(
          key,
          Column(
            children: [
              SwitchListTile(
                title: gallerySettingLabel(
                  title,
                  compact && overrides.containsKey(key),
                ),
                subtitle: subtitle == null ? null : Text(subtitle),
                value: values[key] == true,
                onChanged: (v) => change(key, v),
              ),
              inheritance(key),
            ],
          ),
        );
        final quality = {
          for (final q in {
            'medium': ht('hStandard69'),
            'large': ht('hHighQuality213'),
            'original': ht('hOriginal606'),
          }.entries)
            if (qualities == null || qualities!.contains(q.key)) q.key: q.value,
        };
        final bodyContent = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!compact &&
                onReset != null &&
                section == GalleryDisplaySection.layout)
              TextButton(
                onPressed: () async {
                  try {
                    await onReset!(null);
                  } catch (_) {
                    if (context.mounted) {
                      showWowToast(
                        context,
                        ht('hCouldNotSaveDisplaySettingsTryAgain539'),
                        tone: WowToastTone.error,
                      );
                    }
                  }
                },
                child: Text(ht('hBrowseResetGroup')),
              ),
            if (grid && includes(GalleryDisplaySection.layout)) ...[
              textChoice('layout', gallerySettingTitle('layout'), {
                'masonry': ht('hMasonry372'),
                'grid': ht('hGrid236'),
                'image': ht('hImagesOnly126'),
                'list': ht('hList322'),
                'post': ht('hPostFeed'),
                'timeline': ht('hTimelineLayout'),
              }),
              setting(
                density,
                compact
                    ? GalleryCompactChoice<String>(
                        title: gallerySettingTitle('density'),
                        value: '${values[density]}',
                        options: {
                          'compact': ht('hCompact285'),
                          'balanced': ht('hBalanced292'),
                          'comfortable': ht('hRelaxed299'),
                        },
                        overridden: overrides.containsKey(density),
                        onChanged: (v) async {
                          final colKey = density == 'densityLandscape'
                              ? 'columnsLandscape'
                              : 'columnsPortrait';
                          await change(colKey, 0);
                          await change('columnWidth', 0);
                          await change(density, v);
                        },
                      )
                    : Column(
                        children: [
                          GalleryOptionChoice<String>(
                            title: gallerySettingTitle('density'),
                            value: '${values[density]}',
                            options: {
                              'compact': ht('hCompact285'),
                              'balanced': ht('hBalanced292'),
                              'comfortable': ht('hRelaxed299'),
                            },
                            onChanged: (v) async {
                              final colKey = density == 'densityLandscape'
                                  ? 'columnsLandscape'
                                  : 'columnsPortrait';
                              await change(colKey, 0);
                              await change('columnWidth', 0);
                              await change(density, v);
                            },
                          ),
                          inheritance(density),
                        ],
                      ),
              ),
              choice<int>(
                density == 'densityLandscape'
                    ? 'columnsLandscape'
                    : 'columnsPortrait',
                gallerySettingTitle('columns'),
                {
                  0: ht('hAutomatic676'),
                  1: '1',
                  2: '2',
                  3: '3',
                  4: '4',
                  5: '5',
                  6: '6',
                },
                (values[density == 'densityLandscape'
                                ? 'columnsLandscape'
                                : 'columnsPortrait']
                            as num? ??
                        0)
                    .toInt(),
              ),
              ListTile(
                title: Text(ht('hCurrentLayout152')),
                subtitle: Text(
                  (values[density == 'densityLandscape'
                                      ? 'columnsLandscape'
                                      : 'columnsPortrait']
                                  as num? ??
                              0) >
                          0
                      ? ht('hManualColumnsTakePriorityNarrowScreensMay456')
                      : (values['columnWidth'] as num? ?? 0) > 0
                      ? ht('hUseTargetColumnWidthDensityPreferenceIs445')
                      : ht('hAutomaticColumnsFollowDensityForTheCurrent678'),
                ),
              ),
              setting(
                'columnWidth',
                Column(
                  children: [
                    ListTile(
                      title: gallerySettingLabel(
                        gallerySettingTitle('columnWidth'),
                        compact && overrides.containsKey('columnWidth'),
                      ),
                      subtitle: Text(
                        ht('hMinimumCardWidthOnNarrowScreens8', [
                          values['columnWidth'] == 0
                              ? ht('rFollowDensity467')
                              : '${values['columnWidth']} dp',
                        ]),
                      ),
                    ),
                    Slider(
                      min: 120,
                      max: 320,
                      divisions: 20,
                      value:
                          ((values['columnWidth'] as num? ?? 0) == 0
                                  ? 190.0
                                  : (values['columnWidth'] as num).toDouble())
                              .clamp(120, 320),
                      onChanged: !sliderEnabled
                          ? null
                          : (v) {
                              if (compact && onPreviewChanged != null) {
                                onPreviewChanged!('columnWidth', v.round());
                              } else {
                                change('columnWidth', v.round());
                              }
                            },
                      onChangeEnd: compact && onPreviewChanged != null
                          ? (v) => change('columnWidth', v.round())
                          : null,
                    ),
                  ],
                ),
              ),
              inheritance('columnWidth'),
              TextButton(
                onPressed: !sliderEnabled
                    ? null
                    : () => change('columnWidth', 0),
                child: Text(ht('hTargetColumnWidthFollowsDensity354')),
              ),
            ],
            if (grid && includes(GalleryDisplaySection.cards)) ...[
              setting(
                'cardStyle',
                GalleryCardStylePicker(
                  value: '${values['cardStyle'] ?? 'standard'}',
                  onChanged: (next) => change('cardStyle', next),
                ),
              ),
              for (final field in {
                'showTitle': gallerySettingTitle('showTitle'),
                'showCreator': gallerySettingTitle('showCreator'),
                'showMediaBadges': gallerySettingTitle('showMediaBadges'),
                'showSourceBadge': gallerySettingTitle('showSourceBadge'),
                'showLocalStatus': gallerySettingTitle('showLocalStatus'),
                'showTime': gallerySettingTitle('showTime'),
                'restrictedMask': gallerySettingTitle('restrictedMask'),
              }.entries)
                if (field.key != 'restrictedMask' ||
                    showSensitiveContentControl &&
                        (compact || valuesOverride == null))
                  toggle(field.key, field.value),
            ],
            if (includes(GalleryDisplaySection.cards))
              textChoice('coverFit', gallerySettingTitle('coverFit'), {
                'cover': ht('hBrowseCoverCrop'),
                'contain': ht('hBrowseCoverContain'),
              }),
            if (grid && includes(GalleryDisplaySection.preview))
              textChoice(
                'videoPreviewMode',
                gallerySettingTitle('videoPreviewMode'),
                {
                  'cover': ht('hVideoPreviewCover'),
                  'playback': ht('hVideoPreviewPlayback'),
                },
              ),
            if ((includes(GalleryDisplaySection.quality) ||
                    section == GalleryDisplaySection.imageQuality ||
                    section == GalleryDisplaySection.mangaQuality) &&
                quality.length > 1) ...[
              if (grid &&
                  (includes(GalleryDisplaySection.quality) ||
                      section == GalleryDisplaySection.imageQuality))
                textChoice(
                  'previewQuality',
                  gallerySettingTitle('previewQuality'),
                  quality,
                ),
              if (reader &&
                  (includes(GalleryDisplaySection.quality) ||
                      section == GalleryDisplaySection.imageQuality))
                textChoice(
                  'detailQuality',
                  gallerySettingTitle('detailQuality'),
                  quality,
                ),
              if (reader &&
                  (includes(GalleryDisplaySection.quality) ||
                      section == GalleryDisplaySection.mangaQuality))
                textChoice(
                  'mangaQuality',
                  gallerySettingTitle('mangaQuality'),
                  quality,
                ),
              if (reader || fullscreen)
                textChoice(
                  'fullscreenQuality',
                  gallerySettingTitle('fullscreenQuality'),
                  quality,
                ),
            ],
            if ((includes(GalleryDisplaySection.quality) ||
                    section == GalleryDisplaySection.imageQuality ||
                    section == GalleryDisplaySection.mangaQuality) &&
                quality.length <= 1)
              ListTile(
                title: Text(
                  quality.isEmpty
                      ? ht('hQualityOptionsNotDeclared245')
                      : ht('hResource36', [quality.values.single]),
                ),
                subtitle: Text(
                  quality.isEmpty
                      ? ht('hKeepTheExistingQualityPreferenceAndLet55')
                      : ht('hThisSourceHasNoSeparateHighQuality132'),
                ),
              ),
            if (fullscreen &&
                (includes(GalleryDisplaySection.reading) ||
                    section == GalleryDisplaySection.imageViewer)) ...[
              if (section != GalleryDisplaySection.imageViewer)
                ListTile(
                  title: Text(
                    ht('hViewerGeneralGroup'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              textChoice(
                'readerBackground',
                gallerySettingTitle('readerBackground'),
                {
                  'black': ht('hBrowseReaderBlack'),
                  'theme': ht('hBrowseReaderTheme'),
                },
              ),
              toggle('readerDoubleTap', gallerySettingTitle('readerDoubleTap')),
              textChoice(
                'readerDoubleTapScale',
                gallerySettingTitle('readerDoubleTapScale'),
                const {'2.0': '2.0×', '2.5': '2.5×', '3.0': '3.0×'},
              ),
              toggle(
                'readerPageNumber',
                gallerySettingTitle('readerPageNumber'),
              ),
            ],
            if ((reader || fullscreen) &&
                (includes(GalleryDisplaySection.reading) ||
                    section == GalleryDisplaySection.imageViewer))
              toggle(
                'longPressSaveDirect',
                gallerySettingTitle('longPressSaveDirect'),
                subtitle: gallerySettingHint('longPressSaveDirect'),
              ),
            if (showMangaReading &&
                (reader || fullscreen) &&
                (includes(GalleryDisplaySection.reading) ||
                    section == GalleryDisplaySection.mangaReading)) ...[
              if (section != GalleryDisplaySection.mangaReading)
                ListTile(
                  title: Text(
                    ht('hMangaReaderGroup'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  subtitle: Text(ht('hMangaReaderScopeNote')),
                )
              else
                ListTile(
                  dense: true,
                  subtitle: Text(ht('hMangaReaderScopeNote')),
                ),
              if (reader)
                textChoice(
                  'detailLayout',
                  gallerySettingTitle('detailLayout'),
                  {
                    'vertical': ht('hVerticalContinuous679'),
                    'horizontal': ht('hHorizontalPages243'),
                  },
                ),
              if (fullscreen) ...[
                textChoice('readerMode', gallerySettingTitle('readerMode'), {
                  'ltr': ht('hBrowseReaderLtr'),
                  'rtl': ht('hBrowseReaderRtl'),
                  'vertical': ht('hBrowseReaderVertical'),
                  'continuous': ht('hBrowseReaderContinuous'),
                }),
                textChoice('readerFit', gallerySettingTitle('readerFit'), {
                  'screen': ht('hBrowseReaderScreen'),
                  'width': ht('hBrowseReaderWidth'),
                  'height': ht('hBrowseReaderHeight'),
                }),
                textChoice(
                  'readerPageGap',
                  gallerySettingTitle('readerPageGap'),
                  mangaGapChoices(),
                ),
                toggle(
                  'readerAnimateTurn',
                  gallerySettingTitle('readerAnimateTurn'),
                ),
                toggle(
                  'readerVolumeKeys',
                  gallerySettingTitle('readerVolumeKeys'),
                  subtitle: gallerySettingHint('readerVolumeKeys'),
                ),
                toggle(
                  'readerInvertVolume',
                  gallerySettingTitle('readerInvertVolume'),
                ),
                textChoice(
                  'readerEdgeWidth',
                  gallerySettingTitle('readerEdgeWidth'),
                  mangaEdgeChoices,
                ),
                toggle(
                  'readerTapZones',
                  gallerySettingTitle('readerTapZones'),
                  subtitle: gallerySettingHint('readerTapZones'),
                ),
                toggle(
                  'readerKeepScreenOn',
                  gallerySettingTitle('readerKeepScreenOn'),
                  subtitle: gallerySettingHint('readerKeepScreenOn'),
                ),
              ],
            ],
            if (fullscreen &&
                (includes(GalleryDisplaySection.reading) ||
                    section == GalleryDisplaySection.imageViewer))
              ListTile(
                title: Text(ht('hFullscreenImagePreview409')),
                subtitle: Text(ht('hOpenTheSelectedImageAndSwipeTo141')),
              ),
            if (showMangaReading &&
                (reader || fullscreen) &&
                includes(GalleryDisplaySection.progress)) ...[
              if (section == null)
                ListTile(title: Text(ht('hBrowseReaderProgressGroup'))),
              toggle(
                'readerRememberProgress',
                gallerySettingTitle('readerRememberProgress'),
              ),
              SettingAnchor(
                'gallery:readerClear',
                child: ListTile(
                  title: Text(gallerySettingTitle('readerClear')),
                  subtitle: Text(gallerySettingHint('readerClear')!),
                  leading: const Icon(Icons.delete_outline),
                  onTap: () async {
                    final confirmed = await showWowConfirmDialog(
                      context: context,
                      title: ht('hBrowseReaderClear'),
                      message: ht('hBrowseReaderClearConfirm'),
                      confirmLabel: ht('hBrowseReaderClear'),
                      destructive: true,
                    );
                    if (confirmed != true) return;
                    try {
                      await ReaderProgressStore(
                        registry.store.preferences,
                      ).clear(instance: defaults ? null : instanceId);
                    } catch (_) {
                      if (context.mounted) {
                        showWowToast(
                          context,
                          ht('hBrowsePreferenceSaveFailed'),
                          tone: WowToastTone.error,
                        );
                      }
                    }
                  },
                ),
              ),
            ],
            if (reader && includes(GalleryDisplaySection.sharing))
              setting(
                'shareTemplate',
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: GalleryPreferenceText(
                    value: '${values['shareTemplate']}',
                    overridden: overrides.containsKey('shareTemplate'),
                    onChanged: (v) => change('shareTemplate', v),
                  ),
                ),
              ),
            if (reader && includes(GalleryDisplaySection.sharing))
              inheritance('shareTemplate'),
          ],
        );
        if (section == null) return bodyContent;
        final sectionTitle = switch (section!) {
          GalleryDisplaySection.layout => ht('hBrowseLayoutGroup'),
          GalleryDisplaySection.cards => ht('hBrowseCardGroup'),
          GalleryDisplaySection.preview => ht('hBrowsePreviewGroup'),
          GalleryDisplaySection.quality ||
          GalleryDisplaySection.imageQuality ||
          GalleryDisplaySection.mangaQuality => ht('hBrowseQualityGroup'),
          GalleryDisplaySection.reading => ht('hBrowseReadingGroup'),
          GalleryDisplaySection.imageViewer => ht('hViewerGeneralGroup'),
          GalleryDisplaySection.mangaReading => ht('hMangaReaderGroup'),
          GalleryDisplaySection.progress => ht('hBrowseReaderProgressGroup'),
          GalleryDisplaySection.sharing => ht('hBrowseSharingGroup'),
        };
        final sectionIcon = switch (section!) {
          GalleryDisplaySection.layout => Icons.grid_view_rounded,
          GalleryDisplaySection.cards => Icons.style_outlined,
          GalleryDisplaySection.preview => Icons.play_circle_outline_rounded,
          GalleryDisplaySection.quality ||
          GalleryDisplaySection.imageQuality ||
          GalleryDisplaySection.mangaQuality => Icons.hd_outlined,
          GalleryDisplaySection.reading ||
          GalleryDisplaySection.imageViewer => Icons.photo_outlined,
          GalleryDisplaySection.mangaReading => Icons.menu_book_outlined,
          GalleryDisplaySection.progress => Icons.bookmark_outline_rounded,
          GalleryDisplaySection.sharing => Icons.share_outlined,
        };
        return WowOptionSectionCard(
          title: sectionTitle,
          icon: sectionIcon,
          child: bodyContent,
        );
      },
    );
  }
}

/// Visual 3-card selector for PixEz-style card appearances:
/// `standard`, `dynamicColor`, and `frostedOverlay`.
class GalleryCardStylePicker extends StatelessWidget {
  const GalleryCardStylePicker({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final options = [
      ('standard', isZh ? '经典' : 'Classic', isZh ? '纯色底栏' : 'Solid bar'),
      ('dynamicColor', isZh ? '动态取色' : 'Dynamic', isZh ? '随图配色' : 'Tinted'),
      ('frostedOverlay', isZh ? '模糊卡片' : 'Frosted', isZh ? '毛玻璃叠加' : 'Glass'),
    ];

    Widget miniCard(String id) {
      final seed = sampleCardSeedColor(id == 'dynamicColor' ? 1 : 0);
      final surface = id == 'dynamicColor'
          ? (dark ? const Color(0xFF3A2431) : const Color(0xFFFBE9F2))
          : (dark ? const Color(0xFF1F242E) : Colors.white);
      final borderColor = id == 'dynamicColor'
          ? seed.withValues(alpha: 0.55)
          : scheme.outlineVariant.withValues(alpha: 0.65);

      return Container(
        height: 54,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: borderColor, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: id == 'frostedOverlay'
            ? Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          seed.withValues(alpha: 0.85),
                          const Color(0xFF6366F1).withValues(alpha: 0.72),
                        ],
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: 18,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.36),
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.28),
                            width: 0.5,
                          ),
                        ),
                      ),
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: 28,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            seed.withValues(alpha: 0.82),
                            seed.withValues(alpha: 0.35),
                          ],
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Container(
                    height: 18,
                    width: double.infinity,
                    color: surface,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 28,
                      height: 4,
                      decoration: BoxDecoration(
                        color:
                            (id == 'dynamicColor'
                                    ? seed
                                    : scheme.onSurfaceVariant)
                                .withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isZh ? '卡片样式' : 'Card style',
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Builder(
                    builder: (_) {
                      final (id, title, hint) = options[i];
                      final selected = value == id;
                      return Semantics(
                        selected: selected,
                        button: true,
                        label: '$title $hint',
                        child: InkWell(
                          key: ValueKey('card-style-option:$id'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => onChanged(id),
                          child: AnimatedContainer(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.primary.withValues(
                                      alpha: dark ? 0.14 : 0.08,
                                    )
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary
                                    : scheme.outlineVariant.withValues(
                                        alpha: 0.55,
                                      ),
                                width: selected ? 1.4 : 0.7,
                              ),
                            ),
                            child: Column(
                              children: [
                                Stack(
                                  children: [
                                    miniCard(id),
                                    if (selected)
                                      Positioned(
                                        right: 4,
                                        top: 4,
                                        child: Container(
                                          width: 16,
                                          height: 16,
                                          decoration: BoxDecoration(
                                            color: scheme.primary,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.check_rounded,
                                            size: 11,
                                            color: scheme.onPrimary,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                                Text(
                                  hint,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class GalleryPreferenceText extends StatefulWidget {
  const GalleryPreferenceText({
    required this.value,
    required this.overridden,
    required this.onChanged,
    super.key,
  });
  final String value;
  final bool overridden;
  final ValueChanged<String> onChanged;
  @override
  State<GalleryPreferenceText> createState() => _GalleryPreferenceTextState();
}

class _GalleryPreferenceTextState extends State<GalleryPreferenceText> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  @override
  void didUpdateWidget(GalleryPreferenceText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.overridden && !widget.overridden || !_focus.hasFocus) &&
        _controller.text != widget.value) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: _controller,
    focusNode: _focus,
    maxLines: 3,
    decoration: InputDecoration(
      labelText: gallerySettingTitle('shareTemplate'),
      helperText: gallerySettingHint('shareTemplate'),
    ),
    onChanged: widget.onChanged,
  );
}

class GalleryTagInput extends StatefulWidget {
  const GalleryTagInput({
    required this.label,
    required this.value,
    required this.candidates,
    required this.onChanged,
    super.key,
  });
  final String label, value;
  final List<String> candidates;
  final ValueChanged<String> onChanged;
  @override
  State<GalleryTagInput> createState() => _GalleryTagInputState();
}

class _GalleryTagInputState extends State<GalleryTagInput> {
  final _text = TextEditingController();
  List<String> get _selected => widget.value
      .split(RegExp('[,，\n]'))
      .map((v) => v.trim())
      .where((v) => v.isNotEmpty)
      .toSet()
      .toList();
  void _add() {
    final values = {
      ..._selected,
      ..._text.text
          .split(RegExp('[,，\n]'))
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty),
    };
    widget.onChanged(values.join(', '));
    _text.clear();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.label, style: Theme.of(context).textTheme.titleMedium),
          Wrap(
            spacing: 8,
            children: [
              for (final tag in {..._selected, ...widget.candidates})
                FilterChip(
                  label: Text(tag),
                  selected: _selected.contains(tag),
                  onSelected: (v) {
                    final values = _selected;
                    if (v) {
                      values.add(tag);
                    } else {
                      values.remove(tag);
                    }
                    widget.onChanged(values.join(', '));
                  },
                ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  decoration: InputDecoration(
                    labelText: ht('hAddTag479'),
                    hintText: ht('hSeparateMultipleTagsWithCommas191'),
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              IconButton(
                tooltip: ht('hAddTag479'),
                onPressed: _add,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
