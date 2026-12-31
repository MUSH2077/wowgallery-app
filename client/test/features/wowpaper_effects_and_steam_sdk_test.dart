import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/wowpaper/wallpaper_queue_state.dart';

void main() {
  test('WallpaperClip preserves and clamps extended video FX fields', () {
    final clip = WallpaperClip.fromJson({
      'id': 'clip-1',
      'asset': 'asset-1',
      'title': 'Demo',
      'video': true,
      'sourceDurationMs': 15000,
      'startMs': 1000,
      'endMs': 8000,
      'scale': 10.0,
      'rotationDeg': 90,
      'muted': false,
      'flipHorizontal': true,
      'blur': 30.0,
      'exposure': -2.0,
      'contrast': 2.5,
      'saturation': -1.0,
      'warmth': 0.5,
      'tint': -0.3,
      'hue': -90.0,
      'vignette': 1.2,
      'invertColors': true,
    });
    expect(clip.scale, 6.0);
    expect(clip.rotationDeg, 90.0);
    expect(clip.muted, isFalse);
    expect(clip.flipHorizontal, isTrue);
    expect(clip.blur, 24.0);
    expect(clip.exposure, -1.0);
    expect(clip.contrast, 1.8);
    expect(clip.saturation, 0.0);
    expect(clip.warmth, 0.5);
    expect(clip.tint, -0.3);
    expect(clip.hue, -45.0);
    expect(clip.vignette, 0.8);
    expect(clip.invertColors, isTrue);
    expect(clip.hasCustomFraming, isTrue);
    expect(clip.hasVisualEffects, isTrue);

    final args = clip.toUpdateArgs();
    expect(args['muted'], isFalse);
    expect(args['flipHorizontal'], isTrue);
    expect(args['invertColors'], isTrue);
    expect(args['blur'], 24.0);
  });

  test('PluginManifest enforces steamWorkshop capability requirements', () {
    Map<String, dynamic> base({
      List<String> permissions = const [
        'http',
        'auth',
        'secrets',
        'steamWorkshop',
      ],
      List<String> caps = const [
        'steam.workshopClient',
        'media.wallpaperPackage',
      ],
    }) => {
      'id': 'wallpaper-engine',
      'name': 'Wallpaper Engine',
      'version': '0.1.0',
      'sdkMajor': 1,
      'sdk': {'min': '1.25.0', 'maxExclusive': '2.0.0'},
      'publisher': 'wowgallery.sites',
      'entry': 'main.dart',
      'category': 'online',
      'permissions': permissions,
      'domains': ['steamcommunity.com'],
      'requiredHostCapabilities': caps,
    };

    final valid = PluginManifest.fromJson(base());
    expect(valid.permissions, contains('steamWorkshop'));
    expect(valid.requiredHostCapabilities, contains('steam.workshopClient'));
    expect(valid.requiredHostCapabilities, contains('media.wallpaperPackage'));

    expect(
      () => PluginManifest.fromJson(
        base(permissions: const ['http', 'steamWorkshop']),
      ),
      throwsFormatException,
    );
    expect(
      () =>
          PluginManifest.fromJson(base(caps: const ['media.wallpaperPackage'])),
      throwsFormatException,
    );
  });
}
