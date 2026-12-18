import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'preferences.dart';

Locale resolveUiLocale(String preference, List<Locale> systemLocales) {
  if (preference == 'zh-Hans' ||
      preference == 'system' &&
          systemLocales.isNotEmpty &&
          systemLocales.first.languageCode == 'zh') {
    return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
  }
  return const Locale('en');
}

final effectiveLocaleProvider = Provider<Locale>(
  (ref) => resolveUiLocale(
    ref.watch(
      localPreferencesProvider.select((value) => value.localePreference),
    ),
    WidgetsBinding.instance.platformDispatcher.locales,
  ),
);

String uiLocaleCode(Locale locale) =>
    locale.languageCode == 'zh' ? 'zh-Hans' : 'en';
