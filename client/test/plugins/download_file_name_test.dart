import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/download_file_name.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import '../features/source_host_test.dart' show fixture;
import 'source_downloads_test.dart' show PausedQueue;

void main() {
  test(
    'images animation archives GIF and video enqueue with the same preview rules',
    () async {
      final registry = await fixture();
      await registry.store.preferences.setString(
        'wowgallery_download_filename_template',
        '{source}_{workId}_{page}_{title}',
      );
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      final image = SourceWork.fromJson('sample.one', {
        'id': '42',
        'title': 'Sample',
        'assets': [
          for (var i = 0; i < 7; i++) {'id': 'p$i', 'mimeType': 'image/png'},
        ],
      });
      await queue.enqueue(image, assetIds: {'p6'});
      final animation = SourceWork.fromJson('sample.one', {
        'id': '43',
        'title': 'Sample',
        'animation': {'assetId': 'frames'},
        'assets': [],
      });
      await queue.enqueue(animation, format: 'gif');
      await queue.enqueue(animation, format: 'original');
      final video = SourceWork.fromJson('sample.one', {
        'id': '44',
        'title': 'Sample',
        'assets': [
          {'id': 'one', 'mimeType': 'image/jpeg'},
          {'id': 'two', 'mimeType': 'image/jpeg'},
          {
            'id': 'video',
            'mediaKind': 'video',
            'mimeType': 'video/mp4',
            'variants': [
              {
                'id': 'original',
                'mimeType': 'video/mp4',
                'purposes': ['download'],
              },
            ],
          },
        ],
      });
      await queue.enqueueVideo(video, 'video', 'original');
      expect(queue.value.map((task) => task.fileName), [
        'sample_42_7_Sample.png',
        'sample_43_1_Sample.gif',
        'sample_43_1_Sample.zip',
        'sample_44_3_Sample.mp4',
      ]);
    },
  );
  test(
    'real output sanitizes and preserves original asset numbering and extensions',
    () {
      final name = formatDownloadFileName(
        '{source}_{workId}_{page}_{title}.jpg',
        source: 'sample',
        workId: '42',
        page: 7,
        title: '晨光 / sample',
        mimeType: 'image/png',
      );
      expect(name.fileName, 'sample_42_7_晨光___sample.jpg.png');
      expect(name.truncated, isFalse);
      expect(
        formatDownloadFileName(
          '{title}',
          source: '',
          workId: '',
          page: 1,
          title: 'x' * 200,
          mimeType: 'video/mp4',
        ).fileName,
        '${'x' * 140}.mp4',
      );
    },
  );
  test(
    'draft validation distinguishes unknown unclosed empty and path input',
    () {
      expect(validateDownloadTemplate(''), DownloadTemplateProblem.empty);
      expect(
        validateDownloadTemplate('{unknown}'),
        DownloadTemplateProblem.unknownVariable,
      );
      expect(
        validateDownloadTemplate('{title'),
        DownloadTemplateProblem.unclosedVariable,
      );
      expect(
        validateDownloadTemplate('../{title}'),
        DownloadTemplateProblem.path,
      );
      expect(validateDownloadTemplate('***'), DownloadTemplateProblem.unusable);
      expect(validateDownloadTemplate('{source}_{workId}_{page}'), isNull);
    },
  );
}
