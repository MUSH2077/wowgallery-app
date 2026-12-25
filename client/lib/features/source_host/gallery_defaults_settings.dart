import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import 'browsing_experience_editor.dart';
import 'gallery_controls.dart';
import 'gallery_settings_body.dart';
import 'settings_location.dart';

/// Layered browsing subpage modes so Feed/Cards, Image, Manga, and Sharing
/// stay cleanly separated instead of bundled into two monolithic pages.
enum GalleryDefaultsMode { feed, image, manga, sharing }

class GalleryDefaultsSettings extends StatelessWidget {
  const GalleryDefaultsSettings(
    this.registry, {
    this.mode,
    this.reader = false,
    super.key,
  });
  final SourceRegistry registry;
  final GalleryDefaultsMode? mode;
  final bool reader;

  GalleryDefaultsMode get _effectiveMode =>
      mode ?? (reader ? GalleryDefaultsMode.image : GalleryDefaultsMode.feed);

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final effective = _effectiveMode;
    if (effective == GalleryDefaultsMode.feed &&
        mode == GalleryDefaultsMode.feed &&
        SettingsLocation.of(context) == null) {
      return BrowsingExperienceEditorScreen(registry);
    }
    final title = switch (effective) {
      GalleryDefaultsMode.feed => isZh ? '列表与卡片' : 'Feed & Cards',
      GalleryDefaultsMode.image => isZh ? '图片浏览' : 'Image Browsing',
      GalleryDefaultsMode.manga => isZh ? '漫画浏览' : 'Manga Browsing',
      GalleryDefaultsMode.sharing => ht('hShareText203'),
    };
    final sections = switch (effective) {
      GalleryDefaultsMode.feed => const [
        GalleryDisplaySection.layout,
        GalleryDisplaySection.cards,
      ],
      GalleryDefaultsMode.image => const [
        GalleryDisplaySection.imageQuality,
        GalleryDisplaySection.imageViewer,
      ],
      GalleryDefaultsMode.manga => const [
        GalleryDisplaySection.mangaQuality,
        GalleryDisplaySection.mangaReading,
        GalleryDisplaySection.progress,
      ],
      GalleryDefaultsMode.sharing => const [
        GalleryDisplaySection.sharing,
      ],
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: GallerySettingsBody(
        registry,
        sections: sections,
        showVisualStudio: true,
      ),
    );
  }
}
