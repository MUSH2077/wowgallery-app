import 'dart:async';
import 'package:flutter/material.dart';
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
    super.key,
  }) : hostScope = null;
  const GalleryBrowseDisplay.host(this.registry, this.hostScope, {super.key})
    : instanceId = null,
      qualities = null;
  final SourceRegistry registry;
  final String? instanceId, hostScope;
  final List<String>? qualities;
  @override
  State<GalleryBrowseDisplay> createState() => _GalleryBrowseDisplayState();
}

class _GalleryBrowseDisplayState extends State<GalleryBrowseDisplay> {
  bool _savingWidth = false;
  bool get _host => widget.hostScope != null;
  String get _scope => widget.hostScope ?? widget.instanceId!;
  List<GalleryDisplaySection> get _sections => [
    GalleryDisplaySection.layout,
    GalleryDisplaySection.cards,
    if (!_host) GalleryDisplaySection.preview,
    if (!_host) GalleryDisplaySection.quality,
  ];
  Set<String> get _resetKeys => {
    ...galleryDisplaySectionKeys[GalleryDisplaySection.layout]!,
    ...galleryDisplaySectionKeys[GalleryDisplaySection.cards]!.where(
      (key) => !_host || key != 'restrictedMask',
    ),
    if (!_host) ...{
      'previewQuality',
      ...galleryDisplaySectionKeys[GalleryDisplaySection.preview]!,
    },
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
    // Notify after the route's teardown, when surviving gallery listeners can
    // rebuild safely. Owner checks protect any newer session's preview.
    scheduleMicrotask(_clear);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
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
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                ht(
                  _host
                      ? 'hCompactHostInheritanceHint'
                      : 'hCompactInheritanceHint',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            ListTile(
              title: Text(ht('hBrowseResetGroup')),
              leading: const Icon(Icons.restore),
              enabled: !_savingWidth,
              onTap: () async {
                try {
                  await _reset(null);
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
