import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import 'gallery_controls.dart';
import '../../shared/widgets/wow_toast.dart';

/// Compact settings for the real gallery behind the options sheet.
/// The session owns only a transient width; completed changes persist normally.
class GalleryBrowseDisplay extends StatefulWidget {
  const GalleryBrowseDisplay(
    this.registry,
    this.instanceId, {
    this.qualities,
    this.sections,
    super.key,
  }) : hostScope = null;
  const GalleryBrowseDisplay.host(
    this.registry,
    this.hostScope, {
    this.sections,
    super.key,
  }) : instanceId = null,
       qualities = null;
  final SourceRegistry registry;
  final String? instanceId, hostScope;
  final List<String>? qualities;

  /// Optional declarative subset of display sections relevant to this page.
  final List<GalleryDisplaySection>? sections;
  @override
  State<GalleryBrowseDisplay> createState() => _GalleryBrowseDisplayState();
}

class _GalleryBrowseDisplayState extends State<GalleryBrowseDisplay> {
  bool _savingWidth = false;
  bool get _host => widget.hostScope != null;
  String get _scope => widget.hostScope ?? widget.instanceId!;
  List<GalleryDisplaySection> get _sections =>
      widget.sections ??
      [
        GalleryDisplaySection.layout,
        GalleryDisplaySection.cards,
        if (!_host) GalleryDisplaySection.preview,
        if (!_host) GalleryDisplaySection.quality,
      ];
  Set<String> get _resetKeys => {
    for (final s in _sections)
      if (s == GalleryDisplaySection.quality)
        'previewQuality'
      else
        ...galleryDisplaySectionKeys[s]!.where(
          (key) => !_host || key != 'restrictedMask',
        ),
  };

  void _preview(String key, dynamic value) => widget.registry.gallery
      .previewColumnWidth(_scope, value as int, owner: this, host: _host);
  void _clear() => widget.registry.gallery.clearPreviewColumnWidth(
    _scope,
    owner: this,
    host: _host,
  );

  Future<void> _change(String key, dynamic value) async {
    if (key == 'columnWidth' && _savingWidth) return;
    if (key == 'columnWidth') setState(() => _savingWidth = true);
    try {
      if (_host) {
        await widget.registry.gallery.setHostDisplay(_scope, key, value);
      } else {
        await widget.registry.gallery.setDisplay(_scope, key, value);
      }
    } finally {
      if (key == 'columnWidth') {
        _clear();
        if (mounted) setState(() => _savingWidth = false);
      }
    }
  }

  Future<void> _reset(String? key) async {
    if (_savingWidth) return;
    _clear();
    if (_host) {
      if (key == null) {
        await widget.registry.gallery.resetHostDisplayKeys(_scope, _resetKeys);
      } else {
        await widget.registry.gallery.resetHostDisplay(_scope, key);
      }
    } else {
      if (key == null) {
        await widget.registry.gallery.resetDisplayKeys(_scope, _resetKeys);
      } else {
        await widget.registry.gallery.resetDisplay(_scope, key);
      }
    }
  }

  @override
  void dispose() {
    scheduleMicrotask(_clear);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final values = _host
            ? widget.registry.gallery.hostDisplay(_scope)
            : widget.registry.gallery.display(_scope);
        final overrides = _host
            ? widget.registry.gallery.hostDisplayOverrides(_scope)
            : widget.registry.gallery.displayOverrides(_scope);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: tokens.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  side: BorderSide(
                    color: tokens.border.withValues(alpha: 0.55),
                    width: 0.6,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: tokens.muted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ht(
                                _host
                                    ? 'hCompactHostInheritanceHint'
                                    : 'hCompactInheritanceHint',
                              ),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: tokens.muted),
                            ),
                          ),
                        ],
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton.icon(
                          onPressed: _savingWidth
                              ? null
                              : () async {
                                  try {
                                    await _reset(null);
                                  } catch (_) {
                                    if (context.mounted) {
                                      showWowToast(
                                        context,
                                        ht(
                                          'hCouldNotSaveDisplaySettingsTryAgain539',
                                        ),
                                        tone: WowToastTone.error,
                                      );
                                    }
                                  }
                                },
                          icon: const Icon(Icons.restore_rounded, size: 16),
                          label: Text(
                            ht('hBrowseResetGroup'),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            for (final section in _sections)
              GalleryDisplayControls(
                widget.registry,
                widget.instanceId ?? '',
                compact: true,
                showSensitiveContentControl: !_host,
                section: section,
                qualities: widget.qualities,
                valuesOverride: values,
                overridesOverride: overrides,
                sliderEnabled: !_savingWidth,
                onChanged: _change,
                onPreviewChanged: _preview,
                onReset: (key) => _reset(key),
              ),
          ],
        );
      },
    );
  }
}
