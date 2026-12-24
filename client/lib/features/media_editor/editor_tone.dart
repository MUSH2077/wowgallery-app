import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'editor_proof_optics.dart';

typedef EditorTone = ({double highlights, double shadows});

const neutralEditorTone = (highlights: 0.0, shadows: 0.0);

/// The same tone operator renders the live controls, working bitmap and
/// original-pixel export. Its input is the host's normalized SDR raster.
class EditorToneRenderer {
  static final program = ui.FragmentProgram.fromAsset(
    'shaders/editor_tone.frag',
  );

  static Future<ui.Image> decode(Uint8List pixels) async {
    final codec = await ui.instantiateImageCodec(pixels);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List> apply(Uint8List pixels, EditorTone tone) async {
    if (tone == neutralEditorTone) return pixels;
    final fragment = (await program).fragmentShader();
    ui.Image? input, output;
    ui.Picture? picture;
    try {
      input = await decode(pixels);
      final recorder = ui.PictureRecorder();
      paint(
        Canvas(recorder),
        Size(input.width.toDouble(), input.height.toDouble()),
        input,
        fragment,
        tone,
      );
      picture = recorder.endRecording();
      output = await picture.toImage(input.width, input.height);
      final png = await output.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('Adjusted image encoding failed');
      return Uint8List.sublistView(png);
    } finally {
      picture?.dispose();
      output?.dispose();
      input?.dispose();
      fragment.dispose();
    }
  }

  static void paint(
    Canvas canvas,
    Size size,
    ui.Image image,
    ui.FragmentShader shader,
    EditorTone tone,
  ) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, tone.highlights)
      ..setFloat(3, tone.shadows)
      ..setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }
}

class EditorToneSheet extends StatefulWidget {
  const EditorToneSheet({
    super.key,
    required this.image,
    required this.shader,
    required this.initialTone,
  });

  final ui.Image image;
  final ui.FragmentShader shader;
  final EditorTone initialTone;

  @override
  State<EditorToneSheet> createState() => _EditorToneSheetState();
}

class _EditorToneSheetState extends State<EditorToneSheet> {
  late EditorTone _tone = widget.initialTone;
  final _history = <EditorTone>[];

  @override
  void dispose() {
    widget.shader.dispose();
    widget.image.dispose();
    super.dispose();
  }

  void _recordIfChanged() {
    final previous = _history.lastOrNull ?? widget.initialTone;
    if (previous != _tone) _history.add(_tone);
  }

  @override
  Widget build(BuildContext context) {
    final c = EditorOptics(context);
    final isModified = _tone != neutralEditorTone;
    return Material(
      color: c.bed,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: c.edge,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                children: [
                  Icon(Icons.tonality_rounded, size: 19, color: c.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ht('hImageEditorTonalRange'),
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isModified)
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: c.ink),
                      onPressed: () {
                        unawaited(HapticFeedback.selectionClick());
                        setState(() => _tone = neutralEditorTone);
                        _recordIfChanged();
                      },
                      icon: const Icon(Icons.restart_alt_rounded, size: 17),
                      label: Text(ht('hImageEditorCropRotateEditorReset')),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                height: 184,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.canvas,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  border: Border.all(color: c.edge),
                ),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: widget.image.width / widget.image.height,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: CustomPaint(
                        painter: _EditorTonePreview(
                          widget.image,
                          widget.shader,
                          _tone,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _control('hImageEditorHighlights', _tone.highlights, (value) {
                setState(
                  () => _tone = (highlights: value, shadows: _tone.shadows),
                );
              }),
              const SizedBox(height: 2),
              _control('hImageEditorShadows', _tone.shadows, (value) {
                setState(
                  () => _tone = (highlights: _tone.highlights, shadows: value),
                );
              }),
              const SizedBox(height: 12),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: c.ink,
                  foregroundColor: c.bed,
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                onPressed: () {
                  unawaited(HapticFeedback.selectionClick());
                  Navigator.of(context).pop(_history);
                },
                child: Text(
                  ht('hImageEditorTuneEditorDone'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _control(String key, double value, ValueChanged<double> change) {
    final label = ht(key);
    final scaled = (value * 100).round();
    final modified = scaled != 0;
    final valueText = '${scaled > 0 ? '+' : ''}${HostStrings.number(scaled)}';
    return EditorPrecisionRuler(
      sliderKey: ValueKey(key),
      label: label,
      valueText: valueText,
      value: value,
      min: -1,
      max: 1,
      origin: 0,
      divisions: 200,
      semanticFormat: (v) =>
          '$label ${HostStrings.number((v * 100).round())}',
      onChanged: change,
      onChangeEnd: (_) => _recordIfChanged(),
      onReset: modified
          ? () {
              change(0);
              _recordIfChanged();
            }
          : null,
    );
  }
}

class _EditorTonePreview extends CustomPainter {
  const _EditorTonePreview(this.image, this.shader, this.tone);

  final ui.Image image;
  final ui.FragmentShader shader;
  final EditorTone tone;

  @override
  void paint(Canvas canvas, Size size) =>
      EditorToneRenderer.paint(canvas, size, image, shader, tone);

  @override
  bool shouldRepaint(_EditorTonePreview oldDelegate) =>
      image != oldDelegate.image || tone != oldDelegate.tone;
}
