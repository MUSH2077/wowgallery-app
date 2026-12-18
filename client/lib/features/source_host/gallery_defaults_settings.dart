import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import 'gallery_controls.dart';
import 'gallery_settings_body.dart';

class GalleryDefaultsSettings extends StatelessWidget {
  const GalleryDefaultsSettings(
    this.registry, {
    required this.reader,
    super.key,
  });
  final SourceRegistry registry;
  final bool reader;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          ht(reader ? 'hImagesAndReading504' : 'hBrowsingAndCards332'),
        ),
      ),
      body: GallerySettingsBody(
        registry,
        sections: reader
            ? [
                GalleryDisplaySection.quality,
                GalleryDisplaySection.reading,
                GalleryDisplaySection.progress,
              ]
            : [
                GalleryDisplaySection.layout,
                GalleryDisplaySection.cards,
                GalleryDisplaySection.preview,
                GalleryDisplaySection.sharing,
              ],
      ),
    );
  }
}
