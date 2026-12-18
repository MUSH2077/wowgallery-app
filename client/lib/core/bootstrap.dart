import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app.dart';
import 'preference_store.dart';
import 'network/system_proxy.dart';
import 'preferences.dart';
import '../plugins/android_video_startup.dart';

Future<Widget> bootstrapApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  installAndroidVideoStartup();
  LicenseRegistry.addLicense(() async* {
    for (final item in <String, String>{
      'libsmb2': 'libsmb2-LGPL-2.1.txt',
      'dart_smb2': 'dart_smb2-BSD-3-Clause.txt',
      'twitter-text': 'twitter-text-APACHE-2.0.txt',
      'mp4ff (adapted ISO metadata decoders)': 'mp4ff-MIT.txt',
      'Wowpaper Engine (video wallpaper)': 'wowpaper-engine-MIT.txt',
      'FFmpegKit min 2.2.3 / FFmpeg n8.1.2 / cpu_features':
          'ffmpeg-kit-min-2.2.3-NOTICES.txt',
      'pro_image_editor (bundled components)':
          'pro_image_editor-13.5.0-NOTICES.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        item.key,
      ], await rootBundle.loadString('assets/licenses/${item.value}'));
    }
  });
  final prefs = await SharedPreferences.getInstance();
  final preferences = loadLocalAppPreferences(prefs);
  await SystemProxyManager.instance.initialize(
    configuration: ProxyConfiguration(
      mode: preferences.proxyMode,
      manual: SystemProxySettings(
        host: preferences.manualProxyHost,
        port: preferences.manualProxyPort,
        exclusionList: preferences.proxyExclusions,
      ),
    ),
  );
  return ProviderScope(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    child: const WowGalleryApp(),
  );
}
