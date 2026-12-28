import 'settings_metadata.dart';
import '../../plugins/playback_capabilities.dart';
import 'settings_location.dart';
import 'settings_search_catalog.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_state.dart';
import 'gallery_controls.dart';
import 'gallery_danmaku.dart';
import 'source_widgets.dart';
import 'settings_template.dart';
import 'visual_browsing_studios.dart';
import '../../shared/widgets/wow_toast.dart';

class VideoSettings extends StatefulWidget {
  const VideoSettings(
    this.registry, {
    this.instanceId,
    this.initialCatalogSettingsAvailable = false,
    super.key,
  });
  final SourceRegistry registry;
  final String? instanceId;

  /// A validated capability from the same source settings page. It only
  /// decides which local preferences are displayed before live metadata.
  final bool initialCatalogSettingsAvailable;

  @override
  State<VideoSettings> createState() => _VideoSettingsState();
}

class _VideoSettingsState extends State<VideoSettings> {
  late final _settings = VideoState(widget.registry.store.preferences);
  late final _initialCatalogScope = _catalogScope();
  Object? _catalogScope() {
    final id = widget.instanceId;
    if (id == null) return null;
    final registry = widget.registry;
    final instance = registry.store.metadata(id);
    if (instance == null ||
        !instance.enabled ||
        !registry.packages.isEnabled(instance.pluginId)) {
      return null;
    }
    return (
      registry,
      id,
      registry.browseSessionContext(id),
      registry.packages.activationEpoch(instance.pluginId),
    );
  }

  Future<void> _save(String key, dynamic value) async {
    try {
      await _settings.set(widget.instanceId, key, value);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      SettingsMetadataBuilder(registry: widget.registry, builder: _build);

  Widget _build(BuildContext context) {
    HostStrings.bind(context);
    final instanceId = widget.instanceId;
    final initialScope = _initialCatalogScope;
    final catalogSettings =
        offersVideoSetting(widget.registry, instanceId, VideoFeature.formats) ||
        (instanceId != null &&
            widget.initialCatalogSettingsAvailable &&
            initialScope != null &&
            initialScope == _catalogScope() &&
            widget.registry.cachedDescription(instanceId) == null);
    final subtitles = offersVideoSetting(
      widget.registry,
      instanceId,
      VideoFeature.subtitles,
    );
    final values = _settings.preferences(widget.instanceId);
    final overrides = widget.instanceId == null
        ? const <String, dynamic>{}
        : _settings.overrides(widget.instanceId!);
    String inheritance(String key) => widget.instanceId == null
        ? HostStrings.messages.hSettingsSearchAppDefaults
        : ht(
            overrides.containsKey(key)
                ? 'hBrowseSourceOverride'
                : 'hBrowseFollowGlobal',
          );
    Widget choice(String key, Widget dropdown) => LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 400 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        return ListTile(
          title: Text(ht(videoSettingLabels[key]!)),
          subtitle: stacked ? dropdown : null,
          trailing: stacked
              ? null
              : SizedBox(width: constraints.maxWidth * .45, child: dropdown),
        );
      },
    );
    String codecLabel(String codec) => switch (codec) {
      'avc' => ht('hVideoCodecAvc'),
      'hevc' => ht('hVideoCodecHevc'),
      'av1' => ht('hVideoCodecAv1'),
      _ => ht('hVideoCodecAuto'),
    };
    String communityModeLabel(String mode) => switch (mode) {
      'autoSkip' => ht('hVideoCommunityModeAutoSkip'),
      'off' => ht('hVideoCommunityModeOff'),
      _ => ht('hVideoCommunityModePrompt'),
    };
    String endActionLabel(String action) => switch (action) {
      'repeatAll' => ht('hVideoRepeatAll'),
      'loop' => ht('hVideoEndLoop'),
      'pause' => ht('hVideoEndPause'),
      _ => ht('hVideoEndNext'),
    };
    Widget control(String id, {String? hint, required Widget child}) {
      final name = id.split(':').last;
      return SettingAnchor(
        id,
        hint: hint,
        child: overrides.containsKey(name)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  child,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton.icon(
                      icon: const Icon(Icons.restore),
                      onPressed: () => _save(name, null),
                      label: Text(ht('hBrowseFollowGlobal')),
                    ),
                  ),
                ],
              )
            : child,
      );
    }

    final target = SettingsLocation.of(context)?.split(':').last;
    final mediaTab =
        target == 'version' || catalogVideoSettingLabels.containsKey(target);
    return DefaultTabController(
      initialIndex: mediaTab ? 1 : 0,
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          bottom: TabBar(
            tabs: [
              Tab(text: ht('hPlay75')),
              Tab(text: ht('hMediaFormatsTitle')),
            ],
          ),
          title: Text(
            widget.instanceId == null
                ? ht('hVideoBrowsing448')
                : ht('hVideoPreferencesForThisSite63'),
          ),
        ),
        body: TabBarView(
          children: [
            SettingsPageBody(
              children: [
                VisualVideoBrowsingPreview(
                  values: values,
                  previewMode:
                      '${(widget.instanceId == null ? widget.registry.gallery.defaultDisplay : widget.registry.gallery.display(widget.instanceId!))['videoPreviewMode'] ?? 'cover'}',
                ),
                SettingsGroup(
                  ht('hBrowsePreviewGroup'),
                  children: [
                    GalleryDisplayControls(
                      widget.registry,
                      widget.instanceId ?? '',
                      defaults: widget.instanceId == null,
                      compact: true,
                      section: GalleryDisplaySection.preview,
                    ),
                  ],
                ),
                SettingsGroup(
                  ht('hPlay75'),
                  children: [
                    for (final entry in videoSettingLabels.entries.where(
                      (entry) => {
                        'verticalFeed',
                        'muted',
                        'rememberProgress',
                        if (subtitles) 'subtitleBackground',
                      }.contains(entry.key),
                    ))
                      control(
                        'video:${entry.key}',
                        hint: inheritance(entry.key),
                        child: settingsSwitchTile(
                          title: Text(ht(entry.value)),
                          value: values[entry.key] == true,
                          onChanged: (v) => _save(entry.key, v),
                        ),
                      ),
                    if (instanceId == null)
                      control(
                        'video:autoPictureInPicture',
                        child: settingsSwitchTile(
                          title: Text(ht('hPlayerAutoPictureInPicture')),
                          value:
                              _settings.storage.getBool(
                                VideoState.autoPipKey,
                              ) ==
                              true,
                          onChanged: (enabled) async {
                            try {
                              if (!await _settings.storage.setBool(
                                VideoState.autoPipKey,
                                enabled,
                              )) {
                                throw StateError('画中画设置保存失败');
                              }
                              if (mounted) setState(() {});
                            } catch (e) {
                              if (context.mounted) {
                                showWowToast(
                                  context,
                                  sourceError(e),
                                  tone: WowToastTone.error,
                                );
                              }
                            }
                          },
                        ),
                      ),
                    for (final group in {
                      'backgroundAudio': {
                        'audible': 'hVideoAudible',
                        'manual': 'hVideoManual',
                        'off': 'hVideoDisabled',
                      },
                      'playOrder': {
                        'forward': 'hVideoForward',
                        'reverse': 'hVideoReverse',
                        'shuffle': 'hVideoShuffle',
                      },
                    }.entries)
                      control(
                        'video:${group.key}',
                        hint: inheritance(group.key),
                        child: choice(
                          group.key,
                          DropdownButton<String>(
                            isExpanded: true,
                            value: values[group.key] as String,
                            items: [
                              for (final option in group.value.entries)
                                DropdownMenuItem(
                                  value: option.key,
                                  child: Text(ht(option.value)),
                                ),
                            ],
                            onChanged: (value) => _save(group.key, value),
                          ),
                        ),
                      ),
                    if (subtitles)
                      control(
                        'video:subtitleScale',
                        hint: inheritance('subtitleScale'),
                        child: choice(
                          'subtitleScale',
                          DropdownButton<double>(
                            isExpanded: true,
                            value: (values['subtitleScale'] as num).toDouble(),
                            items: [
                              for (final scale in const [0.8, 1.0, 1.25, 1.5])
                                DropdownMenuItem(
                                  value: scale,
                                  child: Text('${(scale * 100).round()}%'),
                                ),
                            ],
                            onChanged: (value) => _save('subtitleScale', value),
                          ),
                        ),
                      ),
                    control(
                      'video:speed',
                      hint: inheritance('speed'),
                      child: choice(
                        'speed',
                        DropdownButton<double>(
                          isExpanded: true,
                          value: (values['speed'] as num).toDouble(),
                          items: [
                            for (final v in VideoState.speeds)
                              DropdownMenuItem(
                                value: v,
                                child: Text(ht('hText12', [v])),
                              ),
                          ],
                          onChanged: (v) => _save('speed', v),
                        ),
                      ),
                    ),
                    control(
                      'video:longPressSpeed',
                      hint: inheritance('longPressSpeed'),
                      child: choice(
                        'longPressSpeed',
                        DropdownButton<double>(
                          isExpanded: true,
                          value: (values['longPressSpeed'] as num).toDouble(),
                          items: [
                            for (final v in VideoState.longPressSpeeds)
                              DropdownMenuItem(
                                value: v,
                                child: Text(ht('hText12', [v])),
                              ),
                          ],
                          onChanged: (v) => _save('longPressSpeed', v),
                        ),
                      ),
                    ),
                    control(
                      'video:seekStepSeconds',
                      hint: inheritance('seekStepSeconds'),
                      child: choice(
                        'seekStepSeconds',
                        DropdownButton<int>(
                          isExpanded: true,
                          value: (values['seekStepSeconds'] as num).toInt(),
                          items: [
                            for (final s in VideoState.seekSteps)
                              DropdownMenuItem(
                                value: s,
                                child: Text(ht('hVideoSeekStepSeconds', [s])),
                              ),
                          ],
                          onChanged: (v) => _save('seekStepSeconds', v),
                        ),
                      ),
                    ),
                    control(
                      'video:endAction',
                      hint: inheritance('endAction'),
                      child: choice(
                        'endAction',
                        DropdownButton<String>(
                          isExpanded: true,
                          value: '${values['endAction']}',
                          items: [
                            for (final action in VideoState.endActions)
                              DropdownMenuItem(
                                value: action,
                                child: Text(endActionLabel(action)),
                              ),
                          ],
                          onChanged: (v) => _save('endAction', v),
                        ),
                      ),
                    ),
                  ],
                ),
                if (offersVideoSetting(
                  widget.registry,
                  instanceId,
                  VideoFeature.danmaku,
                ))
                  SettingsGroup(
                    ht('hVideoDanmakuGroup'),
                    children: [
                      control(
                        'video:danmakuDefaultOn',
                        hint: inheritance('danmakuDefaultOn'),
                        child: settingsSwitchTile(
                          title: Text(ht('hVideoDanmakuDefaultOn')),
                          subtitle: Text(ht('hVideoDanmakuDefaultOnHint')),
                          value: values['danmakuDefaultOn'] == true,
                          onChanged: (value) =>
                              _save('danmakuDefaultOn', value),
                        ),
                      ),
                      control(
                        'video:danmakuStyle',
                        child: ListTile(
                          title: Text(ht('hVideoDanmakuSettings')),
                          subtitle: Text(ht('hVideoDanmakuSettingsHint')),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => DanmakuSettingsScreen(
                                instanceId: instanceId,
                                preferences: widget.registry.store.preferences,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                if (offersVideoSetting(
                  widget.registry,
                  instanceId,
                  VideoFeature.segments,
                ))
                  SettingsGroup(
                    ht('hCommunitySegments'),
                    children: [
                      control(
                        'video:communitySegmentsMode',
                        hint: inheritance('communitySegmentsMode'),
                        child: choice(
                          'communitySegmentsMode',
                          DropdownButton<String>(
                            isExpanded: true,
                            value: '${values['communitySegmentsMode']}',
                            items: [
                              for (final mode
                                  in VideoState.communitySegmentModes)
                                DropdownMenuItem(
                                  value: mode,
                                  child: Text(communityModeLabel(mode)),
                                ),
                            ],
                            onChanged: (value) =>
                                _save('communitySegmentsMode', value),
                          ),
                        ),
                      ),
                    ],
                  ),
                SettingsGroup(
                  ht('hLocalManagement60'),
                  footer: ht(
                    'hExplicitInstanceSettingsOverrideAppDefaultsKeep441',
                  ),
                  children: [
                    if (widget.instanceId != null)
                      control(
                        'video:inherit',
                        child: ListTile(
                          leading: const Icon(Icons.restore),
                          title: Text(videoResetControl.title),
                          onTap: () async {
                            await DanmakuPreferences.inherit(
                              widget.registry.store.preferences,
                              widget.instanceId!,
                            );
                            for (final key in VideoState.defaults.keys) {
                              await _save(key, null);
                            }
                          },
                        ),
                      ),
                    control(
                      'video:clearProgress',
                      child: ListTile(
                        leading: Icon(
                          Icons.delete_outline,
                          color: WowDesignTokens.of(context).danger,
                        ),
                        title: Text(
                          ht(videoSettingLabels['clearProgress']!),
                          style: TextStyle(
                            color: WowDesignTokens.of(context).danger,
                          ),
                        ),
                        onTap: () async {
                          try {
                            await _settings.clearProgress(widget.instanceId);
                            if (context.mounted) {
                              showWowToast(
                                context,
                                ht('hPlaybackProgressCleared77'),
                                tone: WowToastTone.success,
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              showWowToast(
                                context,
                                sourceError(e),
                                tone: WowToastTone.error,
                              );
                            }
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
            SettingsPageBody(
              children: [
                SettingsGroup(
                  ht('hDefaultVersion350'),
                  children: [
                    control(
                      'video:version',
                      hint: inheritance('version'),
                      child: choice(
                        'version',
                        DropdownButton<String>(
                          isExpanded: true,
                          value: '${values['version']}',
                          items: [
                            DropdownMenuItem(
                              value: 'highest',
                              child: Text(ht('hHighestAvailable681')),
                            ),
                            DropdownMenuItem(
                              value: 'lowest',
                              child: Text(ht('hLowestAvailable680')),
                            ),
                          ],
                          onChanged: (v) => _save('version', v),
                        ),
                      ),
                    ),
                  ],
                ),
                if (catalogSettings)
                  SettingsGroup(
                    ht('hMediaFormatsTitle'),
                    children: [
                      control(
                        'video:formatHeight',
                        hint: inheritance('formatHeight'),
                        child: choice(
                          'formatHeight',
                          DropdownButton<int>(
                            isExpanded: true,
                            value: values['formatHeight'] as int,
                            items: [
                              for (final height in VideoState.formatHeights)
                                DropdownMenuItem(
                                  value: height,
                                  child: Text('${height}p'),
                                ),
                            ],
                            onChanged: (value) => _save('formatHeight', value),
                          ),
                        ),
                      ),
                      control(
                        'video:formatHeightCellular',
                        hint: inheritance('formatHeightCellular'),
                        child: choice(
                          'formatHeightCellular',
                          DropdownButton<int>(
                            isExpanded: true,
                            value: (values['formatHeightCellular'] as num)
                                .toInt(),
                            items: [
                              for (final height
                                  in VideoState.formatHeightsCellular)
                                DropdownMenuItem(
                                  value: height,
                                  child: Text(
                                    height == 0
                                        ? ht('hVideoResolutionSameAsWifi')
                                        : '${height}p',
                                  ),
                                ),
                            ],
                            onChanged: (value) =>
                                _save('formatHeightCellular', value),
                          ),
                        ),
                      ),
                      control(
                        'video:videoCodec',
                        hint: inheritance('videoCodec'),
                        child: choice(
                          'videoCodec',
                          DropdownButton<String>(
                            isExpanded: true,
                            value: '${values['videoCodec']}',
                            items: [
                              for (final codec in VideoState.videoCodecs)
                                DropdownMenuItem(
                                  value: codec,
                                  child: Text(codecLabel(codec)),
                                ),
                            ],
                            onChanged: (value) => _save('videoCodec', value),
                          ),
                        ),
                      ),
                      control(
                        'video:preferHdr',
                        hint: inheritance('preferHdr'),
                        child: settingsSwitchTile(
                          title: Text(ht('hVideoPreferHdr')),
                          subtitle: Text(ht('hVideoPreferHdrHint')),
                          value: values['preferHdr'] == true,
                          onChanged: (value) => _save('preferHdr', value),
                        ),
                      ),
                      control(
                        'video:formatAudio',
                        hint: inheritance('formatAudio'),
                        child: choice(
                          'formatAudio',
                          DropdownButton<String>(
                            isExpanded: true,
                            value: values['formatAudio'] as String,
                            items: [
                              for (final audio in VideoState.formatAudios)
                                DropdownMenuItem(
                                  value: audio,
                                  child: Text(
                                    ht(
                                      audio == 'aac'
                                          ? 'hVideoPreferAac'
                                          : 'hHighestAvailable681',
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (value) => _save('formatAudio', value),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
