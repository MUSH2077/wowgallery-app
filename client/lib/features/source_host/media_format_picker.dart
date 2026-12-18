import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../plugins/device_media_formats.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';

/// Selects actual catalog members; this does not grant playback or saving.
class SourceMediaFormatPicker extends StatefulWidget {
  const SourceMediaFormatPicker({
    required this.registry,
    required this.catalog,
    required this.onSelected,
    this.initialSelection,
    this.ownerCancellation,
    this.onProfileMenuRoute,
    this.reusePreparedProfiles = false,
    this.forSaving = false,
    super.key,
  });

  final SourceRegistry registry;
  final SourceMediaCatalog catalog;
  final SourceMediaSelection? initialSelection;
  final PluginCancellation? ownerCancellation;

  /// Starts from the current playback catalog and uses its available offers
  /// when selecting a profile. Saving and fresh selectors use live reads.
  final bool reusePreparedProfiles;

  /// Storage retains offered codecs independently of this device's playback.
  final bool forSaving;
  final ValueChanged<SourceMediaSelection> onSelected;
  final ValueChanged<PopupRoute<dynamic>>? onProfileMenuRoute;

  @override
  State<SourceMediaFormatPicker> createState() => _MediaFormatPickerState();
}

class _MediaFormatPickerState extends State<SourceMediaFormatPicker> {
  late SourceMediaCatalog _catalog;
  PluginCancellation? _requestCancellation, _catalogCancellation;
  Map<(SourceMediaKind, String), DeviceMediaFormatSupport> _support = {};
  final _explicit = <SourceMediaKind, SourceMediaFormat>{};
  String? _videoId, _audioId, _profileId;
  Object? _error;
  bool _loading = true;
  bool _explicitNoAudio = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _catalog = widget.catalog;
    _profileId = _initialProfile;
    unawaited(_load(initial: widget.initialSelection));
  }

  @override
  void didUpdateWidget(SourceMediaFormatPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry ||
        oldWidget.catalog != widget.catalog ||
        oldWidget.initialSelection != widget.initialSelection ||
        oldWidget.ownerCancellation != widget.ownerCancellation ||
        oldWidget.forSaving != widget.forSaving ||
        oldWidget.reusePreparedProfiles != widget.reusePreparedProfiles) {
      _cancelOwned();
      _catalog = widget.catalog;
      _profileId = _initialProfile;
      _loading = true;
      _error = null;
      _videoId = _audioId = null;
      _support = {};
      _explicit.clear();
      _explicitNoAudio = false;
      unawaited(_load(initial: widget.initialSelection));
    }
  }

  Future<void> _load({SourceMediaSelection? initial}) async {
    final generation = ++_generation;
    final catalog = _catalog, registry = widget.registry;
    try {
      widget.ownerCancellation?.check();
      registry.checkMediaCatalogCurrent(catalog);
      if (initial != null) {
        registry.checkMediaCatalogCurrent(initial.catalog);
        final previous = initial.catalog.ref, current = catalog.ref;
        if (previous.work.instanceId != current.work.instanceId ||
            previous.work.id != current.work.id ||
            previous.id != current.id ||
            previous.quality != current.quality ||
            previous.variantId != current.variantId) {
          throw PluginExecutionException(
            ht('hDownloadTargetChanged'),
            code: 'auth_changed',
          );
        }
        _explicit[SourceMediaKind.video] = initial.video;
        _explicitNoAudio = initial.audio == null;
        if (initial.audio case final audio?) {
          _explicit[SourceMediaKind.audio] = audio;
        }
      }
      final support = <(SourceMediaKind, String), DeviceMediaFormatSupport>{};
      for (final format in [...catalog.videoFormats, ...catalog.audioFormats]) {
        final result = await DeviceMediaFormats.queryFormat(format);
        if (!mounted || generation != _generation) return;
        widget.ownerCancellation?.check();
        registry.checkMediaCatalogCurrent(catalog);
        support[(format.kind, format.id)] = result;
      }
      if (!mounted || generation != _generation) return;
      final compatible =
          catalog.videoFormats
              .where(
                (format) =>
                    format.hdrType == 'sdr' &&
                    format.codecs?.toLowerCase().startsWith('avc') == true &&
                    _matchesProfile(catalog, format) &&
                    (widget.forSaving ||
                        support[(format.kind, format.id)]
                                ?.advertisedSupported ==
                            true),
              )
              .toList()
            ..sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
      final audio = catalog.audioFormats.where(
        (format) =>
            format.codecs?.toLowerCase().startsWith('mp4a.40.') == true &&
            (widget.forSaving ||
                support[(format.kind, format.id)]?.advertisedSupported == true),
      );
      String? retain(List<SourceMediaFormat> formats, SourceMediaKind kind) =>
          formats
              .where(
                (format) =>
                    mapEquals(format.toJson(), _explicit[kind]?.toJson()) &&
                    (widget.forSaving ||
                        support[(kind, format.id)]?.advertisedSupported !=
                            false) &&
                    (kind != SourceMediaKind.video ||
                        _matchesProfile(catalog, format)),
              )
              .firstOrNull
              ?.id;
      setState(() {
        _support = support;
        _videoId = _explicit.containsKey(SourceMediaKind.video)
            ? retain(catalog.videoFormats, SourceMediaKind.video)
            : compatible.firstOrNull?.id;
        _audioId = _explicitNoAudio
            ? null
            : _explicit.containsKey(SourceMediaKind.audio)
            ? retain(catalog.audioFormats, SourceMediaKind.audio)
            : audio.firstOrNull?.id;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  String? get _initialProfile =>
      widget.catalog.requestedProfileId ??
      (widget.reusePreparedProfiles
          ? widget.initialSelection?.video.profileId
          : null);

  bool _matchesProfile(SourceMediaCatalog catalog, SourceMediaFormat format) {
    final profile =
        catalog.requestedProfileId ??
        (widget.reusePreparedProfiles ? _profileId : null);
    return profile == null || profile == format.profileId;
  }

  Future<void> _requestProfile(String? profileId) async {
    if (profileId == null || _loading) return;
    final generation = ++_generation;
    final registry = widget.registry, previous = _catalog;
    final owner = widget.ownerCancellation;
    final cancellation = PluginCancellation();
    _requestCancellation = cancellation;
    setState(() {
      _loading = true;
      _error = null;
      _profileId = profileId;
      _videoId = _audioId = null;
      _support = {};
    });
    try {
      owner?.check();
      registry.checkMediaCatalogCurrent(previous);
      final initial = widget.catalog;
      if (widget.reusePreparedProfiles &&
          registry.hasPreparedPlaybackProfile(initial, profileId: profileId)) {
        // A different offered profile can use this catalog with no HTTP read.
        // The actual launch will still claim and authorize its private pair.
        _catalogCancellation?.cancel(
          reason: PluginCancellationReason.selectionChanged,
        );
        _catalogCancellation = null;
        _requestCancellation = null;
        _catalog = initial;
        await _load();
        return;
      }
      if (owner != null) {
        unawaited(
          owner.whenCancelled.then((_) {
            cancellation.cancel(
              reason: owner.reason ?? PluginCancellationReason.unspecified,
            );
          }),
        );
      }
      final next = await registry.mediaCatalog(
        previous.ref,
        profileId: profileId,
        cancellation: cancellation,
      );
      if (!mounted || generation != _generation) return;
      registry.checkMediaCatalogCurrent(previous);
      registry.checkMediaCatalogCurrent(next);
      _catalogCancellation?.cancel(
        reason: PluginCancellationReason.selectionChanged,
      );
      _catalogCancellation = cancellation;
      _requestCancellation = null;
      _catalog = next;
      await _load();
    } catch (error) {
      cancellation.cancel();
      if (!mounted || generation != _generation) return;
      _requestCancellation = null;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _cancelOwned() {
    _requestCancellation?.cancel(reason: PluginCancellationReason.disposed);
    _catalogCancellation?.cancel(reason: PluginCancellationReason.disposed);
    _requestCancellation = _catalogCancellation = null;
  }

  @override
  void dispose() {
    _generation++;
    _cancelOwned();
    super.dispose();
  }

  void _choose(SourceMediaFormat format) {
    try {
      widget.ownerCancellation?.check();
      widget.registry.checkMediaCatalogCurrent(_catalog);
      setState(() {
        _explicit[format.kind] = format;
        if (format.kind == SourceMediaKind.video) {
          _videoId = format.id;
        } else {
          _explicitNoAudio = false;
          _audioId = format.id;
        }
      });
    } catch (error) {
      setState(() => _error = error);
    }
  }

  void _apply() {
    try {
      widget.ownerCancellation?.check();
      widget.registry.checkMediaCatalogCurrent(_catalog);
      final selection = SourceMediaSelection.choose(
        _catalog,
        videoId: _videoId!,
        audioId: _audioId,
      );
      // A completed read has no open transport. Its intent must outlive this
      // sheet when returned; playback still has its own revocable cancellation.
      final owned = _catalogCancellation;
      _catalogCancellation = null;
      try {
        widget.onSelected(selection);
      } catch (_) {
        _catalogCancellation = owned;
        rethrow;
      }
    } catch (error) {
      setState(() => _error = error);
    }
  }

  void _chooseNoAudio() {
    try {
      widget.ownerCancellation?.check();
      widget.registry.checkMediaCatalogCurrent(_catalog);
      setState(() {
        _explicit.remove(SourceMediaKind.audio);
        _explicitNoAudio = true;
        _audioId = null;
      });
    } catch (error) {
      setState(() => _error = error);
    }
  }

  Widget _track(SourceMediaFormat format) {
    final video = format.kind == SourceMediaKind.video;
    final selected = (video ? _videoId : _audioId) == format.id;
    final supported = _support[(format.kind, format.id)]?.advertisedSupported;
    final enabled =
        !_loading &&
        _error == null &&
        (widget.forSaving || supported != false) &&
        (!video || _matchesProfile(_catalog, format));
    final details = <String>[
      if (video)
        switch (format.hdrType) {
          'sdr' => 'SDR',
          'hdr10' => 'HDR10',
          'hlg' => 'HLG',
          'dolbyVision' => 'Dolby Vision',
          _ => ht('hMediaDynamicRangeUnknown'),
        },
      if (format.sampleRate != null) '${format.sampleRate} Hz',
      if (format.bitRate != null)
        '${HostStrings.decimal(format.bitRate! / 1000, 0)} kb/s',
      if (supported == null) ht('hMediaSupportUnknown'),
      if (supported == false) ht('hMediaUnsupported'),
    ];
    return Semantics(
      selected: selected,
      child: ListTile(
        key: ValueKey((video ? 'media-video' : 'media-audio', format.id)),
        selected: selected,
        enabled: enabled,
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_off,
        ),
        title: Text(
          [
            _codecLabel(format.codecs),
            if (video)
              format.height != null
                  ? '${format.height}p'
                  : ht('hMediaDimensionsUnknown'),
          ].join(' · '),
        ),
        subtitle: details.isEmpty ? null : Text(details.join(' · ')),
        onTap: enabled ? () => _choose(format) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final catalog = _catalog;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            children: [
              _heading(context, ht('hMediaFormatsTitle')),
              if (widget.forSaving)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(ht('hVideoSaveSeparatePlayback')),
                ),
              if (catalog.profiles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: DropdownButton<String>(
                    key: const ValueKey('media-profile'),
                    isExpanded: true,
                    itemHeight: null,
                    value: catalog.profiles.any((p) => p.id == _profileId)
                        ? _profileId
                        : null,
                    hint: Text(ht('hMediaProfile')),
                    items: [
                      for (final profile in catalog.profiles)
                        DropdownMenuItem(
                          value: profile.id,
                          child: Builder(
                            builder: (itemContext) {
                              // Flutter builds these items both in the button
                              // and in the popup, each with its own route.
                              final observe = widget.onProfileMenuRoute;
                              if (observe != null) {
                                final route = ModalRoute.of(itemContext);
                                if (route is PopupRoute<dynamic>) {
                                  observe(route);
                                }
                              }
                              return Text(profile.label);
                            },
                          ),
                        ),
                    ],
                    onChanged: _loading ? null : _requestProfile,
                  ),
                ),
              if (catalog.profiles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(ht('hMediaProfilesNote')),
                ),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(renderError(_error!)),
                ),
              if (catalog.requestedProfileId != null &&
                  catalog.requestedProfileAvailable != true)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(ht('hMediaProfileUnavailable')),
                ),
              _heading(context, ht('hMediaVideoTrack')),
              if (!_loading &&
                  _explicit.containsKey(SourceMediaKind.video) &&
                  _videoId == null)
                _unavailable(),
              ...catalog.videoFormats.map(_track),
              _heading(context, ht('hMediaAudioTrack')),
              if (!_loading &&
                  (_explicit.containsKey(SourceMediaKind.audio) &&
                          _audioId == null ||
                      _explicitNoAudio && catalog.hasAudio != false))
                _unavailable(),
              ...catalog.audioFormats.map(_track),
              if (catalog.hasAudio == false)
                ListTile(
                  key: const ValueKey('media-audio-none'),
                  selected: !_explicit.containsKey(SourceMediaKind.audio),
                  leading: Icon(
                    !_explicit.containsKey(SourceMediaKind.audio)
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  title: Text(ht('hMediaNoAudio')),
                  onTap: !_loading && _error == null ? _chooseNoAudio : null,
                )
              else if (catalog.audioFormats.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(ht('hMediaNoAudioAvailable')),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('media-apply'),
                onPressed:
                    !_loading &&
                        _error == null &&
                        _videoId != null &&
                        (_audioId != null ||
                            catalog.hasAudio == false &&
                                !_explicit.containsKey(SourceMediaKind.audio))
                    ? _apply
                    : null,
                child: Text(ht('hMediaApplySelection')),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _unavailable() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Text(ht('hMediaSelectionUnavailable')),
  );
}

String _codecLabel(String? codec) {
  final value = codec?.toLowerCase() ?? '';
  if (value.startsWith('avc')) return 'H.264';
  if (value.startsWith('hev') || value.startsWith('hvc')) return 'H.265';
  if (value.startsWith('dvh')) return 'Dolby Vision';
  if (value.startsWith('av01')) return 'AV1';
  if (value.startsWith('vp09')) return 'VP9';
  if (value.startsWith('mp4a.40.')) return 'AAC';
  if (value == 'flac') return 'FLAC';
  if (value == 'ec-3') return 'Dolby Digital Plus';
  if (value == 'ac-3') return 'Dolby Digital';
  return codec ?? ht('hMediaSupportUnknown');
}
