import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wowgallery/core/preference_store.dart';

class RejectingPreferenceStore extends InMemorySharedPreferencesStore {
  RejectingPreferenceStore() : super.empty();
  @override
  Future<bool> setValue(String type, String key, Object value) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'failed opt-in commit reloads the optimistic preferences cache',
    () async {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = RejectingPreferenceStore();
      final preferences = await SharedPreferences.getInstance();
      await expectLater(
        commitLocalPreference(preferences, 'opt_in', true),
        throwsStateError,
      );
      expect(preferences.getBool('opt_in'), isNot(true));
      expect(
        (await SharedPreferences.getInstance()).getBool('opt_in'),
        isNot(true),
      );
    },
  );
}
