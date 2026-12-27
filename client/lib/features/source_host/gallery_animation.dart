import '../../core/design_tokens.dart';
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../plugins/animation_frames.dart';
import '../../plugins/animation_preroll.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_playback_trace.dart';
import 'source_widgets.dart';

/// Reads a retained cache file. Sends the first validated frame while the
/// same worker checks the rest of the archive in manifest order.
List<Uint8List> decodeSourceAnimation(
  ({String path, List<String> names, SendPort firstFrame}) input,
) {
  final decoded = <Uint8List>[];
  for (final frame in readAnimationFrames(
    File(input.path).readAsBytesSync(),
    input.names,
  )) {
    if (decoded.isEmpty) {
      input.firstFrame.send(TransferableTypedData.fromList([frame]));
    }
    decoded.add(frame);
  }
  return decoded;
}

class SourceAnimation extends StatefulWidget {
  const SourceAnimation(
    this.registry,
    this.work, {
    this.showControls = true,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final bool showControls;
  @override
  State<SourceAnimation> createState() => _SourceAnimationState();
}

class _SourceAnimationState extends State<SourceAnimation> {
  List<Uint8List>? _frames;
  List<Uint8List> _prerollFrames = [];
  List<Duration> _delays = [];
  Uint8List? _firstFrame;
  CancelToken? _read;
  ReceivePort? _framePort;
  AnimationPreroll? _preroll;
  VideoPlaybackTrace? _trace;
  bool _visibleFrame = false;
  bool _visibleMotion = false;
  Uint8List? _decodedFrame;
  Timer? _timer;
  int _index = 0;
  bool _playing = true;
  Object? _error;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(SourceAnimation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.instanceId != widget.work.instanceId ||
        oldWidget.work.id != widget.work.id ||
        !identical(oldWidget.registry, widget.registry)) {
      _timer?.cancel();
      _frames = null;
      _prerollFrames = [];
      _firstFrame = null;
      _error = null;
      _index = 0;
      _playing = true;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    _read?.cancel();
    _framePort?.close();
    _preroll?.close();
    final read = _read = CancelToken();
    final trace = _trace = VideoPlaybackTrace('pixiv_animation');
    _visibleFrame = false;
    _visibleMotion = false;
    _decodedFrame = null;
    final registry = widget.registry;
    final work = widget.work;
    final sourceContext = registry.browseSessionContext(work.instanceId);
    bool current() =>
        mounted &&
        !read.isCancelled &&
        registry.browseSessionContext(work.instanceId) == sourceContext;
    try {
      final animation = jsonMap(work.data['animation']);
      final frames = jsonMaps(animation['frames']);
      if (frames.isEmpty || frames.length > 2000) {
        throw FormatException(ht('hTooManyAnimationFrames183'));
      }
      final names = [for (final frame in frames) '${frame['file']}'];
      _delays = [
        for (final frame in frames)
          Duration(
            milliseconds: ((frame['delayMs'] as num?)?.toInt() ?? 100).clamp(
              10,
              655350,
            ),
          ),
      ];
      final ref = AssetRef(work.ref, 'animation', quality: 'animation');
      final hint = jsonMap(animation['resource']);
      final File archive;
      if (names.length >= 2 && hint['kind'] == 'http') {
        final preroll = _preroll = AnimationPreroll(
          names,
          trace: trace,
          onFrames: (ready) {
            if (!current()) return;
            setState(() => _prerollFrames.addAll(ready));
            _next();
          },
        );
        try {
          archive = await registry.readAnimationArchive(
            ref,
            hint: hint,
            cancellation: read,
            preroll: preroll,
          );
        } finally {
          preroll.close();
          if (identical(_preroll, preroll)) _preroll = null;
        }
      } else {
        archive = await registry.media(ref, hint: hint, cancellation: read);
      }
      if (!current()) return;
      trace.mark('archive_complete');
      final lease = registry.retainMedia(archive);
      final port = _framePort = ReceivePort();
      try {
        if (await archive.length() > 80 * 1024 * 1024) {
          throw FormatException(ht('hAnimationFileIsTooLarge182'));
        }
        if (!current()) return;
        port.listen((message) {
          if (!current() || _prerollFrames.isNotEmpty) return;
          final first = (message as TransferableTypedData)
              .materialize()
              .asUint8List();
          setState(() => _firstFrame = first);
        });
        final decoded = await compute(decodeSourceAnimation, (
          path: archive.path,
          names: names,
          firstFrame: port.sendPort,
        ));
        if (!current()) return;
        // Reuse the bytes already handed to Image.memory for frame zero.
        if (_firstFrame case final first?) decoded[0] = first;
        // The complete archive owns the frame bytes. A locally verified
        // provisional entry may not be the one selected by its directory.
        setState(() {
          _frames = decoded;
          _firstFrame = null;
          _prerollFrames = [];
        });
        trace.mark('archive_frames_ready', count: decoded.length);
        _next();
      } finally {
        port.close();
        if (identical(_framePort, port)) _framePort = null;
        lease.release();
      }
    } catch (error) {
      if (current()) {
        _timer?.cancel();
        setState(() {
          _firstFrame = null;
          _prerollFrames = [];
          _index = 0;
          _error = error;
        });
      }
    }
  }

  void _next() {
    final frames = _frames ?? _prerollFrames;
    if (!_playing ||
        _timer?.isActive == true ||
        frames.length < 2 ||
        !identical(_decodedFrame, frames[_index]) ||
        (_frames == null && _index + 1 == frames.length)) {
      return;
    }
    _timer = Timer(_delays[_index], () {
      if (mounted) {
        setState(
          () => _index = (_index + 1) % (_frames ?? _prerollFrames).length,
        );
        _next();
      }
    });
  }

  @override
  void dispose() {
    _read?.cancel();
    _framePort?.close();
    _preroll?.close();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final frames = _frames ?? _prerollFrames;
    final frame = frames.elementAtOrNull(_index) ?? _firstFrame;
    final read = _read;
    return _error != null
        ? SourceFailure(
            _error!,
            retry: () {
              setState(() => _error = null);
              _load();
            },
          )
        : frame == null
        ? Stack(
            fit: StackFit.expand,
            children: [
              if (widget.work.assets.isNotEmpty)
                SourceArtwork(
                  widget.registry,
                  widget.work,
                  quality: 'preview',
                  coverFit: BoxFit.contain,
                  showBadges: false,
                ),
              const Center(child: CircularProgressIndicator()),
            ],
          )
        : Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                frame,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                frameBuilder: (_, image, decoded, _) {
                  if (decoded != null && identical(read, _read)) {
                    final kind = _prerollFrames.isEmpty ? 'full' : 'preroll';
                    if (!_visibleFrame) {
                      _visibleFrame = true;
                      _trace?.mark('visible_frame', kind: kind);
                    }
                    if (_index != 0 && !_visibleMotion) {
                      _visibleMotion = true;
                      _trace?.mark('visible_motion', kind: kind);
                    }
                    // A slow JPEG decode must not be overtaken by its display
                    // timer. Start that frame's delay once it is ready to paint.
                    _decodedFrame = frame;
                    _next();
                  }
                  return image;
                },
              ),
              if (frames.isNotEmpty)
                Positioned(
                  bottom: 10,
                  right: 10,
                  child: IgnorePointer(
                    ignoring: !widget.showControls,
                    child: AnimatedOpacity(
                      opacity: widget.showControls ? 1 : 0,
                      duration: WowDesignTokens.fastMotion,
                      child: Material(
                        color: const Color(0xAA141418),
                        shape: CircleBorder(
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.18),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: IconButton(
                          color: Colors.white,
                          tooltip: _playing
                              ? ht('hPauseAnimation620')
                              : ht('hPlayAnimation76'),
                          onPressed: () {
                            setState(() => _playing = !_playing);
                            if (!_playing) _timer?.cancel();
                            _next();
                          },
                          icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
  }
}
