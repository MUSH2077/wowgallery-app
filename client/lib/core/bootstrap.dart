import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app.dart';
import 'bundled_licenses.dart';
import 'preference_store.dart';
import 'network/system_proxy.dart';
import 'preferences.dart';
import '../plugins/android_video_startup.dart';

Future<Widget> bootstrapApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  installAndroidVideoStartup();
  registerBundledLicenses();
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
