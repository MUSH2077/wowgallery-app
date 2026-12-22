import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test(
    'signed plugin text follows locale and keeps business values intact',
    () {
      final messages = PluginLocalization.fromJson({
        'defaultLocale': 'zh-Hans',
        'locales': {
          'zh-Hans': {'home': '首页', 'saved': '已保存 {count} 项'},
          'en': {'home': 'Home', 'saved': 'Saved {count} items'},
        },
      });
      expect(messages.text('home', locale: 'en', fallback: '首页'), 'Home');
      expect(messages.text('home', locale: 'fr', fallback: '首页'), 'Home');
      expect(messages.text('missing', locale: 'en', fallback: '旧插件'), '旧插件');
      final value = messages.declaration({
        'label': '已保存 3 项',
        'labelKey': 'saved',
        'labelArgs': {'count': 3},
        'operation': 'favorite',
        'value': '中文内容',
      }, 'en');
      expect(value['label'], 'Saved 3 items');
      expect(value['operation'], 'favorite');
      expect(value['value'], '中文内容');
      var locale = 'zh-Hans';
      final description = SourceDescription.fromJson(
        {
          'entries': [
            {'id': 'home', 'label': '首页', 'labelKey': 'home'},
          ],
          'operations': ['browse'],
        },
        localization: messages,
        uiLocale: () => locale,
      );
      expect(description.capabilities.entries.first['label'], '首页');
      locale = 'en';
      expect(description.capabilities.entries.first['label'], 'Home');
      expect(description.capabilities.entries.first['id'], 'home');
    },
  );
}
