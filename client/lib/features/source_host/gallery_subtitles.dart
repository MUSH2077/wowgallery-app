import '../../shared/widgets/wow_containers.dart';
import '../../core/design_tokens.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../core/network/system_proxy.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_playback.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

typedef SubtitleTrack = ({String id, String language, String label});
typedef SubtitleCue = ({int start, int end, String text});

/// Read-only media tied to one authorized asset and source context.
class GallerySubtitleSource {
  GallerySubtitleSource(this.registry, this.asset, this.operation)
    : _session = registry.browseSessionContext(asset.work.instanceId),
      _proxy = SystemProxyManager.instance.contextKey;

  final SourceRegistry registry;
  final AssetRef asset;
  final String operation, _session, _proxy;

  bool get current =>
      _session == registry.browseSessionContext(asset.work.instanceId) &&
      _proxy == SystemProxyManager.instance.contextKey;

  Future<Map<String, dynamic>> _read(
    PluginCancellation cancellation, {
    String? trackId,
  }) async {
    cancellation.check();
    if (!current) throw StateError('Subtitle source changed');
    final result = await registry.call(asset.work.instanceId, operation, {
      'assetId': asset.id,
      'workId': asset.work.id,
      if (trackId != null) 'trackId': trackId,
    }, cancellation: cancellation);
    cancellation.check();
    if (!current ||
        result['assetId'] != asset.id ||
        trackId != null && result['trackId'] != trackId) {
      throw const FormatException('Subtitle response is for another asset');
    }
    return result;
  }

  Future<List<SubtitleTrack>> tracks(PluginCancellation cancellation) async {
    final rows = (await _read(cancellation))['tracks'];
    if (rows is! List || rows.length > 64) {
      throw const FormatException('Invalid subtitle tracks');
    }
    final ids = <String>{};
    return [
      for (final row in jsonMaps(rows))
        if (row['id'] case final String id
            when id.isNotEmpty && id.length <= 80 && ids.add(id))
          if (row['language'] case final String language
              when language.isNotEmpty && language.length <= 32)
            if (row['label'] case final String label
                when label.isNotEmpty && label.length <= 120)
              (id: id, language: language, label: label),
    ];
  }

  Future<List<SubtitleCue>> cues(
    SubtitleTrack track,
    PluginCancellation cancellation,
  ) async {
    final rows = (await _read(cancellation, trackId: track.id))['cues'];
    if (rows is! List || rows.length > 10000) {
      throw const FormatException('Invalid subtitle timeline');
    }
    final cues = <SubtitleCue>[];
    for (final row in jsonMaps(rows)) {
      final start = row['startMs'], end = row['endMs'], text = row['text'];
      if (start is int &&
          end is int &&
          start >= 0 &&
          end > start &&
          end <= 86400000 &&
          text is String &&
          text.trim().isNotEmpty &&
          text.length <= 1000) {
        cues.add((start: start, end: end, text: text));
      }
    }
    return cues..sort((a, b) => a.start.compareTo(b.start));
  }
}

Future<SubtitleTrack?> chooseVideoSubtitle(
  BuildContext context,
  GallerySubtitleSource source,
  String? selectedLanguage, {
  bool sidePanel = false,
}) async {
  final cancellation = PluginCancellation();
  Future<List<SubtitleTrack>>? tracks;
  Widget buildBody(BuildContext sheetContext) =>
      FutureBuilder<List<SubtitleTrack>>(
        future: tracks ??= source.tracks(cancellation),
        builder: (context, snapshot) => ListView(
          shrinkWrap: !sidePanel,
          children: [
            ListTile(title: Text(ht('hPlayerSubtitles'))),
            if (sidePanel) const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.subtitles_off_outlined),
              title: Text(ht('hSettingsDisabled')),
              onTap: () => Navigator.pop(sheetContext, (
                id: '',
                language: '',
                label: '',
              )),
            ),
            if (snapshot.hasError)
              SourceFailure(snapshot.error!)
            else if (!snapshot.hasData)
              const LinearProgressIndicator()
            else if (snapshot.data!.isEmpty)
              ListTile(title: Text(ht('hPlayerNoSubtitles')))
            else
              for (final track in snapshot.data!)
                ListTile(
                  title: Text(track.label),
                  selected: track.language == selectedLanguage,
                  onTap: () {
                    if (source.current) Navigator.pop(sheetContext, track);
                  },
                ),
          ],
        ),
      );
  try {
    if (sidePanel) {
      return await Navigator.of(
        context,
      ).push(galleryPlayerPanel<SubtitleTrack>(context, buildBody));
    }
    return await showWowActionSheet<SubtitleTrack>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: buildBody(sheetContext)),
    );
  } finally {
    cancellation.cancel();
  }
}

class GallerySubtitles extends StatefulWidget {
  const GallerySubtitles({
    required this.source,
    required this.player,
    required this.language,
    required this.track,
    this.controlsVisible = false,
    this.fontSize = 16.0,
    this.background = true,
    super.key,
  });
  final GallerySubtitleSource source;
  final VideoPlaybackController player;
  final String language;
  final SubtitleTrack? track;
  final bool controlsVisible;
  final double fontSize;
  final bool background;

  @override
  State<GallerySubtitles> createState() => _GallerySubtitlesState();
}

class _GallerySubtitlesState extends State<GallerySubtitles> {
  final _cancellation = PluginCancellation();
  List<SubtitleCue> _cues = const [];
  List<int> _lastEnd = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final source = widget.source;
    try {
      final track =
          widget.track ??
          (await source.tracks(
            _cancellation,
          )).where((track) => track.language == widget.language).firstOrNull;
      if (track == null) return;
      final cues = await source.cues(track, _cancellation);
      if (!mounted || !source.current) return;
      var end = 0;
      setState(() {
        _cues = cues;
        // Prefix end times let a seek skip older overlapping captions too.
        _lastEnd = [
          for (final cue in cues) end = cue.end > end ? cue.end : end,
        ];
      });
    } catch (_) {
      if (!mounted || _cancellation.isCancelled || !source.current) return;
      showWowToast(
        context,
        ht('hPlayerSubtitlesUnavailable'),
        tone: WowToastTone.error,
      );
    }
  }

  @override
  void dispose() {
    _cancellation.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.player,
    builder: (context, _) {
      final position = widget.player.value?.position.inMilliseconds;
      if (position == null || widget.player.seeking || !widget.source.current) {
        return const SizedBox.shrink();
      }
      var lower = 0, upper = _cues.length;
      while (lower < upper) {
        final mid = (lower + upper) ~/ 2;
        if (_lastEnd[mid] <= position) {
          lower = mid + 1;
        } else {
          upper = mid;
        }
      }
      final lines = [
        for (var i = lower; i < _cues.length && _cues[i].start <= position; i++)
          if (_cues[i].end > position) _cues[i].text,
      ];
      if (lines.isEmpty) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: AnimatedPadding(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : WowDesignTokens.fastMotion,
          curve: WowDesignTokens.outQuintEnter,
          padding: EdgeInsets.fromLTRB(
            12,
            4,
            12,
            widget.controlsVisible ? 68 : 16,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.background
                  ? Colors.black.withValues(alpha: .72)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                lines.take(3).join('\n'),
                style: TextStyle(
                  color: Colors.white,
                  fontSize: widget.fontSize,
                  height: 1.3,
                ),
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      );
    },
  );
}
