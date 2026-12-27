import 'browsing_experience_editor.dart';
import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'gallery_card_fields.dart';
import 'gallery_controls.dart';
import 'gallery_card_preview.dart';
import 'settings_template.dart';
import 'visual_browsing_studios.dart';
import '../../shared/widgets/wow_toast.dart';

class GallerySettingsBody extends StatefulWidget {
  const GallerySettingsBody(
    this.registry, {
    this.instanceId,
    required this.sections,
    this.qualities,
    this.cardFields = const [],
    this.description,
    this.extraChildren = const [],
    this.showVisualStudio = false,
    super.key,
  });
  final SourceRegistry registry;
  final String? instanceId;
  final List<GalleryDisplaySection> sections;
  final List<String>? qualities;
  final List<SourceBlock> cardFields;
  final SourceDescription? description;
  final List<Widget> extraChildren;
  final bool showVisualStudio;
  @override
  State<GallerySettingsBody> createState() => _GallerySettingsBodyState();
}

class _GallerySettingsBodyState extends State<GallerySettingsBody> {
  int? _draftWidth;
  bool _savingWidth = false;
  bool get _defaults => widget.instanceId == null;
  Map<String, dynamic> get _committed => _defaults
      ? widget.registry.gallery.defaultDisplay
      : widget.registry.gallery.display(widget.instanceId!);

  Future<void> _change(String key, dynamic value) async {
    if (key == 'columnWidth' && _savingWidth) return;
    if (key == 'columnWidth') setState(() => _savingWidth = true);
    try {
      if (_defaults) {
        await widget.registry.gallery.setDefaultDisplay(key, value);
      } else {
        await widget.registry.gallery.setDisplay(
          widget.instanceId!,
          key,
          value,
        );
      }
    } finally {
      if (mounted && key == 'columnWidth') {
        setState(() {
          _draftWidth = null;
          _savingWidth = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final values = {
          ..._committed,
          if (_draftWidth != null) 'columnWidth': _draftWidth,
        };
        final overrides = _defaults
            ? <String, dynamic>{}
            : widget.registry.gallery.displayOverrides(widget.instanceId!);
        return Column(
          children: [
            if (widget.sections.contains(GalleryDisplaySection.layout))
              GalleryCardPreview(values: values),
            Expanded(
              child: SettingsPageBody(
                children: [
                  if (widget.showVisualStudio &&
                      widget.sections.contains(GalleryDisplaySection.layout))
                    ListTile(
                      key: const ValueKey('open-card-editor'),
                      leading: const Icon(Icons.dashboard_customize_outlined),
                      title: Text(ht('hBrowsingAndCards332')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => BrowsingExperienceEditorScreen(
                            widget.registry,
                            instanceId: widget.instanceId,
                            description: widget.description,
                          ),
                        ),
                      ),
                    ),
                  if (widget.showVisualStudio &&
                      widget.sections.contains(
                        GalleryDisplaySection.imageViewer,
                      ))
                    VisualImageBrowsingPreview(values: values),
                  if (widget.showVisualStudio &&
                      widget.sections.contains(
                        GalleryDisplaySection.mangaReading,
                      ))
                    VisualMangaBrowsingPreview(values: values),
                  if (!_defaults) ...[
                    SettingsGroup(
                      '',
                      footer: ht('hCompactInheritanceHint'),
                      children: [
                        ListTile(
                          title: Text(ht('hBrowseResetGroup')),
                          leading: const Icon(Icons.restore),
                          onTap: () async {
                            try {
                              await widget.registry.gallery
                                  .resetDisplayKeys(widget.instanceId!, {
                                    for (final section in widget.sections)
                                      ...galleryDisplaySectionKeys[section]!,
                                    if (widget.cardFields.isNotEmpty)
                                      'cardFields',
                                  });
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
                        ),
                      ],
                    ),
                  ],
                  for (final section in widget.sections) ...[
                    GalleryDisplayControls(
                      widget.registry,
                      widget.instanceId ?? '',
                      defaults: _defaults,
                      compact: true,
                      reader: true,
                      fullscreen: !widget.sections.contains(
                        GalleryDisplaySection.layout,
                      ),
                      section: section,
                      qualities: widget.qualities,
                      valuesOverride: values,
                      overridesOverride: overrides,
                      onChanged: _change,
                      sliderEnabled: !_savingWidth,
                      onPreviewChanged: (_, value) =>
                          setState(() => _draftWidth = value as int),
                    ),
                    if (section == GalleryDisplaySection.cards &&
                        widget.cardFields.isNotEmpty)
                      SettingsGroup(
                        ht('hBrowsingAndCards332'),
                        children: [
                          for (final field in widget.cardFields)
                            settingsSwitchTile(
                              title: Text(field.label),
                              value: galleryCardFieldVisible(field, values),
                              onChanged: (value) async {
                                try {
                                  await widget.registry.gallery.setCardField(
                                    widget.instanceId!,
                                    field.id,
                                    value,
                                  );
                                } catch (_) {
                                  if (!context.mounted) return;
                                  showWowToast(
                                    context,
                                    ht(
                                      'hCouldNotSaveDisplaySettingsTryAgain539',
                                    ),
                                    tone: WowToastTone.error,
                                  );
                                }
                              },
                            ),
                        ],
                      ),
                  ],
                  ...widget.extraChildren,
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
