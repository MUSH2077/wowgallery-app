import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/error_message.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  final messages = <String, (String, String)>{
    'quality_unverified': (
      '无法确认图片实际质量，请更新来源插件后重试',
      'Image quality could not be verified. Update the source plugin and try again.',
    ),
    'quality': (
      '请求的图片质量不可用，请明确选择其他质量',
      'The requested image quality is unavailable. Explicitly select another quality.',
    ),
    'cancelled': ('工作会话已取消', 'The media working session was cancelled.'),
    'auth_changed': ('来源插件已变化', 'The source plugin changed.'),
    'media': ('图片读取不完整', 'The image input is incomplete.'),
    'space': (
      '临时工作空间不足或图片超过限制',
      'There is not enough temporary workspace, or the image exceeds the size limit.',
    ),
  };
  for (final locale in ['zh', 'en']) {
    test('working media errors render and round-trip in $locale', () {
      final previous = HostStrings.locale;
      addTearDown(() => HostStrings.locale = previous);
      HostStrings.locale = Locale(locale);
      for (final entry in messages.entries) {
        final error = PluginExecutionException(entry.value.$1, code: entry.key);
        final expected = locale == 'zh' ? entry.value.$1 : entry.value.$2;
        expect(renderError(error), expected);
        final captured = ErrorMessage.capture(error);
        expect(captured.key, isNotNull);
        expect(
          ErrorMessage.fromJson(captured.toJson(), error.message).render(),
          expected,
        );
      }
    });
  }
}
