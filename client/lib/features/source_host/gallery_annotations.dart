import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'gallery_rich_text.dart';

class GalleryAnnotatedImage extends StatelessWidget {
  const GalleryAnnotatedImage(
    this.file,
    this.size,
    this.notes, {
    this.displaySize,
    this.imageProvider,
    this.loadingPlaceholder,
    this.errorBuilder,
    super.key,
  });
  final File file;
  final Size size;
  final Size? displaySize;
  final ImageProvider? imageProvider;
  final Widget? loadingPlaceholder;
  final ImageErrorWidgetBuilder? errorBuilder;
  final List<SourceAnnotation> notes;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return SizedBox.fromSize(
      size: displaySize ?? size,
      child: FittedBox(
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            children: [
              Positioned.fill(
                child: Image(
                  image: imageProvider ?? FileImage(file),
                  fit: BoxFit.fill,
                  frameBuilder: loadingPlaceholder == null
                      ? null
                      : (_, child, frame, __) =>
                            frame == null ? loadingPlaceholder! : child,
                  errorBuilder: errorBuilder,
                ),
              ),
              for (final note in notes.where(
                (n) => n.fits(size.width, size.height),
              ))
                Positioned(
                  left: note.x!.toDouble(),
                  top: note.y!.toDouble(),
                  width: note.width!.toDouble(),
                  height: note.height!.toDouble(),
                  child: Semantics(
                    container: true,
                    button: true,
                    label: ht('hShowImageAnnotation113', [
                      notes.indexOf(note) + 1,
                    ]),
                    child: GestureDetector(
                      onTap: () => showWowFormSheet<void>(
                        context: context,
                        builder: (_) => SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: GalleryRichText(note.body),
                        ),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: .12),
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
