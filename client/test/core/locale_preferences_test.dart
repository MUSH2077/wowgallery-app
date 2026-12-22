import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/localization.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/core/host_strings.dart';

void main() {
  test('localized counts accept numeric strings and preserve other values', () {
    final original = HostStrings.locale;
    addTearDown(() => HostStrings.locale = original);
    for (final language in ['en', 'zh']) {
      HostStrings.locale = Locale(language);
      expect(HostStrings.value('126857'), '126,857');
      expect(HostStrings.value(1000), '1,000');
      expect(HostStrings.value('ID-123'), 'ID-123');
      expect(HostStrings.value('NaN'), 'NaN');
      expect(HostStrings.value(null), '');
    }
  });
  test('UI locale follows Chinese systems and falls back to English', () {
    expect(
      resolveUiLocale('system', const [Locale('zh', 'TW')]),
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    );
    expect(resolveUiLocale('system', const [Locale('fr')]), const Locale('en'));
    expect(resolveUiLocale('en', const [Locale('zh')]), const Locale('en'));
  });
  test(
    'locale and data saving survive settings serialization without changing identities',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final original = loadLocalAppPreferences(prefs);
      final restored = LocalAppPreferences.fromJson(
        original.copyWith(localePreference: 'en', dataSaver: true).toJson(),
        original,
      );
      expect(restored.localePreference, 'en');
      expect(restored.dataSaver, isTrue);
      expect(
        restored.downloadFileNameTemplate,
        original.downloadFileNameTemplate,
      );
      expect(original.localePreference, 'system');
      expect(original.dataSaver, isFalse);
    },
  );
}
