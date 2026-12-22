import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/video_state.dart';

void main() {
  test(
    'catalog defaults inherit per source without replacing legacy quality',
    () async {
      SharedPreferences.setMockInitialValues({
        VideoState.preferencesKey: '{"defaults":{"version":"lowest"}}',
      });
      final state = VideoState(await SharedPreferences.getInstance());
      expect(state.preferences('one')['formatHeight'], 1080);
      expect(state.preferences('one')['formatAudio'], 'aac');
      await state.set(null, 'formatHeight', 720);
      await state.set('one', 'formatAudio', 'highest');
      expect(state.preferences('one')['formatHeight'], 720);
      expect(state.preferences('one')['formatAudio'], 'highest');
      expect(state.preferences('two')['formatAudio'], 'aac');
      expect(state.preferences('one')['version'], 'lowest');
      await state.set('one', 'formatAudio', null);
      expect(state.preferences('one')['formatAudio'], 'aac');
    },
  );

  test(
    'video overrides inherit independently and do not rewrite image settings',
    () async {
      SharedPreferences.setMockInitialValues({'image-quality': 'original'});
      final prefs = await SharedPreferences.getInstance();
      final state = VideoState(prefs);
      await state.set(null, 'muted', false);
      await state.set('x.one', 'speed', 1.5);
      expect(state.preferences('x.one')['muted'], false);
      expect(state.preferences('x.one')['speed'], 1.5);
      await state.set(null, 'speed', 2.0);
      expect(state.preferences('x.one')['speed'], 1.5);
      expect(state.preferences('db.one')['speed'], 2.0);
      await state.set('x.one', 'speed', null);
      expect(state.preferences('x.one')['speed'], 2.0);
      expect(prefs.getString('image-quality'), 'original');
    },
  );
  test(
    'progress is bounded, account isolated, and disabled for looping or history-off',
    () async {
      SharedPreferences.setMockInitialValues({});
      final state = VideoState(await SharedPreferences.getInstance());
      for (var i = 0; i < 502; i++) {
        await state.saveProgress(
          'instance',
          'account',
          'work$i',
          'asset',
          const Duration(seconds: 3),
        );
      }
      expect(state.progressCount, 500);
      expect(state.progress('instance', 'other', 'work501', 'asset'), isNull);
      expect(
        state.progress('instance', 'account', 'work501', 'asset'),
        const Duration(seconds: 3),
      );
      await state.saveProgress(
        'instance',
        'account',
        'loop',
        'asset',
        const Duration(seconds: 4),
        loop: true,
      );
      await state.saveProgress(
        'instance',
        'account',
        'off',
        'asset',
        const Duration(seconds: 4),
        recordHistory: false,
      );
      expect(state.progress('instance', 'account', 'loop', 'asset'), isNull);
      expect(state.progress('instance', 'account', 'off', 'asset'), isNull);
      await state.clearProgress('instance');
      expect(state.progressCount, 0);
    },
  );
}
