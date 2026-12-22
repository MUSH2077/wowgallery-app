import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/ingestion_preferences.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_media_policy.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import '../features/source_host_test.dart' show fixture, FixtureRegistry;
import 'source_downloads_test.dart' show PausedQueue;

SourceDescription _source(List<String> uses, {String origin = 'remote'}) =>
    SourceDescription.fromJson({
      'operations': ['resolveMedia', 'getWork'],
      'mediaQualities': ['original'],
      'mediaPolicy': {
        'origin': origin,
        'kinds': ['image'],
        'uses': uses,
      },
    });

class _ReadOnly extends FixtureRegistry {
  _ReadOnly(super.store);
  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async => _source(['preview']);
}

void main() {
  final image = SourceMediaItem.fromJson({'id': 'p', 'mimeType': 'image/png'});
  test(
    'media declarations cannot enable device editing or offline work by inference',
    () {
      final preview = SourceMediaPolicy(_source(['preview']));
      expect(preview.forItem(image, SourceMediaUse.preview), isTrue);
      expect(preview.forItem(image, SourceMediaUse.download), isFalse);
      expect(declaredIngestionMediaTypes(preview.description), isEmpty);
      final file = _source(['download', 'offline', 'edit']);
      expect(declaredIngestionMediaTypes(file), [IngestionMediaType.image]);
      expect(
        SourceMediaPolicy(file).forItem(image, SourceMediaUse.edit),
        isFalse,
      );
      expect(
        SourceMediaPolicy(file).forItem(
          SourceMediaItem.fromJson({
            'id': 'p',
            'purposes': ['preview'],
          }),
          SourceMediaUse.download,
        ),
        isFalse,
      );
      expect(
        declaredIngestionMediaTypes(
          _source(['download', 'offline'], origin: 'device'),
        ),
        isEmpty,
      );
      expect(
        SourceMediaPolicy(
          SourceDescription.fromJson({'mediaPolicy': {}}),
        ).forItem(image, SourceMediaUse.preview),
        isFalse,
      );
    },
  );

  test('a translated GIF label never adds a new media class', () {
    final d = SourceDescription.fromJson({
      'operations': ['resolveMedia'],
      'mediaQualities': ['original'],
      'entries': [
        {'id': 'gif', 'label': 'GIF'},
      ],
      'filters': [
        {'key': 'name', 'label': 'animation'},
      ],
    });
    expect(declaredIngestionMediaTypes(d), [IngestionMediaType.image]);
  });

  test('a stream-only video version cannot be saved', () {
    final item = SourceMediaItem.fromJson({
      'id': 'cut',
      'mediaKind': 'video',
      'variants': [
        {
          'id': 'mp4',
          'mimeType': 'video/mp4',
          'purposes': ['playback'],
        },
      ],
    });
    const policy = SourceMediaPolicy(null);
    expect(policy.forItem(item, SourceMediaUse.preview), isTrue);
    expect(policy.forItem(item, SourceMediaUse.download), isFalse);
  });

  test(
    'cold metadata denial rolls back reserved references before persistence',
    () async {
      final registry = _ReadOnly((await fixture()).store);
      final store = SourceDownloadStore(registry.store.preferences);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'w',
        'assets': [image.data],
      });
      await expectLater(
        queue.enqueue(work),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(queue.value, isEmpty);
      expect(store.load(), isEmpty);
    },
  );
}
