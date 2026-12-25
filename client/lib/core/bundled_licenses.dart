import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

void registerBundledLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final item in <String, String>{
      'libsmb2 (component licensing)': 'libsmb2-COPYING.txt',
      'libsmb2 DCE/RPC (BSD-2-Clause)': 'libsmb2-DCE-RPC-BSD-2-Clause.txt',
      'libsmb2': 'libsmb2-LGPL-2.1.txt',
      'dart_smb2': 'dart_smb2-BSD-3-Clause.txt',
      'twitter-text': 'twitter-text-APACHE-2.0.txt',
      'mp4ff (adapted ISO metadata decoders)': 'mp4ff-MIT.txt',
      'Wowpaper Engine (video wallpaper)': 'wowpaper-engine-MIT.txt',
      'FFmpegKit min 2.2.3 / FFmpeg n8.1.2 / cpu_features':
          'ffmpeg-kit-min-2.2.3-NOTICES.txt',
      'pro_image_editor (bundled components)':
          'pro_image_editor-13.5.0-NOTICES.txt',
      'QuickJS (MIT)': 'quickjs-MIT.txt',
      'media_kit / libmpv (MIT & LGPL-2.1+)':
          'media_kit-and-libmpv-NOTICES.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        item.key,
      ], await rootBundle.loadString('assets/licenses/${item.value}'));
    }
  });
}
