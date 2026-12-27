import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/haptics.dart';
import 'package:wowgallery/core/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('old, corrupt and restored local preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = loadLocalAppPreferences(
      await SharedPreferences.getInstance(),
    );
    expect(prefs.hapticsEnabled, isTrue);
    final invalid = LocalAppPreferences.fromJson({
      'hapticsIntensity': 42,
      'hapticsEnabled': 'yes',
      'theme': false,
    }, prefs);
    expect(invalid.hapticsIntensity, HapticIntensity.medium);
    expect(invalid.theme, prefs.theme);
    final copy = LocalAppPreferences.fromJson(
      prefs
          .copyWith(
            hapticsEnabled: false,
            hapticsIntensity: HapticIntensity.strong,
          )
          .toJson(),
      prefs,
    );
    expect(copy.hapticsEnabled, isFalse);
    expect(copy.hapticsIntensity, HapticIntensity.strong);
  });
  test(
    'disabled produces zero platform calls, intensity maps the test button',
    () async {
      final events = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        events.add(call.arguments);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        WowHaptics.configure(enabled: true, intensity: HapticIntensity.medium);
      });
      WowHaptics.configure(enabled: false, intensity: HapticIntensity.strong);
      await WowHaptics.selectionClick();
      await WowHaptics.lightImpact();
      await WowHaptics.mediumImpact();
      await WowHaptics.heavyImpact();
      expect(events, isEmpty);
      for (final intensity in HapticIntensity.values) {
        WowHaptics.configure(enabled: true, intensity: intensity);
        await WowHaptics.lightImpact();
      }
      expect(events, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
      ]);
    },
  );
}
