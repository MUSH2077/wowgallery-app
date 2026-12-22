import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'file sources keep Chinese and reserved names within the granted root',
    () {
      expect(
        guardedWebDavPath('/图库/100%?#.gif', '/图库'),
        '/%E5%9B%BE%E5%BA%93/100%25%3F%23.gif',
      );
      expect(guardedRelativePath('/图库/中文.gif', '/图库'), '/图库/中文.gif');
      for (final path in [
        '/图库/../private.jpg',
        '/图库/%2e%2e/private.jpg',
        '/图库/a%2fb.jpg',
        '/图库/a%5cb.jpg',
        '/outside/a.jpg',
      ]) {
        expect(
          () => guardedWebDavPath(path, '/图库'),
          throwsA(isA<PluginExecutionException>()),
        );
      }
      expect(
        () => guardedRelativePath('/a', '/../a'),
        throwsA(isA<PluginExecutionException>()),
      );
    },
  );
}
