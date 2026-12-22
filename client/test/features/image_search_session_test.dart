import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/features/image_search/image_search_session.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import '../plugins/image_search_codec_test.dart' as pixels;
import '../plugins/image_search_controller_test.dart' as search;
import '../plugins/media_work_session_test.dart' as media;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    root = media.root = await Directory.systemTemp.createTemp('search-ui-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
  });
  tearDownAll(() async {
    if (!root.absolute.path.startsWith(Directory.systemTemp.absolute.path) ||
        !root.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .last
            .startsWith('search-ui-')) {
      throw StateError('Unexpected test directory');
    }
    await root.delete(recursive: true);
  });

  test('review, recipient changes and close send no image', () async {
    final fixture = await search.fixture();
    final source = fixture.registry.platform as media.WorkPlatform;
    await source.file.writeAsBytes(image.encodePng(pixels.quadrants()));
    final session = ImageSearchSession(
      fixture.registry,
      fixture.work,
      page: 1,
      quality: 'original',
    );
    addTearDown(session.close);
    await session.prepare(['a', 'b']);
    expect(session.preview, isNotEmpty);
    expect(session.selection!.recipients.map((r) => r.instanceId), ['a', 'b']);
    expect(fixture.registry.calls, isEmpty);
    await session.prepare(['c']);
    expect(session.selection!.recipients.single.instanceId, 'c');
    expect(fixture.registry.calls, isEmpty);
    await session.close();
    expect(fixture.registry.calls, isEmpty);
    expect(
      await source.file.readAsBytes(),
      image.encodePng(pixels.quadrants()),
    );
  });
  test(
    'a receiving service failure leaves the original input reusable',
    () async {
      final fixture = await search.fixture();
      await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
        image.encodePng(pixels.quadrants()),
      );
      final package = fixture.registry.packages.bundled['engine']!;
      fixture.registry.packages.bundled['engine'] = SourcePackage(
        PluginManifest.fromJson({
          ...package.manifest.toJson(),
          'requiredHostCapabilities': [
            ...package.manifest.requiredHostCapabilities,
            'imageSearch.providerMetadata',
          ],
          'imageSearchProvider': {
            'category': 'artwork',
            'delivery': 'structured',
            'status': 'pending',
            'website': 'https://search.example/',
          },
        }),
        package.source,
      );
      final session = ImageSearchSession(
        fixture.registry,
        fixture.work,
        page: 1,
        quality: 'original',
      );
      addTearDown(session.close);
      await expectLater(session.prepare(['a']), throwsA(isA<Exception>()));
      expect(session.inputValid, isTrue);
      fixture.registry.packages.bundled['engine'] = package;
      await session.prepare(['b']);
      expect(session.preview, isNotEmpty);
      expect(session.selection!.recipients.single.instanceId, 'b');
      expect(fixture.registry.calls, isEmpty);
    },
  );
  test(
    'a new recipient choice during preparation is explicitly busy',
    () async {
      final fixture = await search.fixture();
      await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
        image.encodePng(pixels.quadrants()),
      );
      final session = ImageSearchSession(
        fixture.registry,
        fixture.work,
        page: 1,
        quality: 'original',
      );
      addTearDown(session.close);
      final preparing = session.prepare(['a']);
      expect(() => session.prepare(['b']), throwsStateError);
      await preparing;
      expect(session.selection!.recipients.single.instanceId, 'a');
      expect(fixture.registry.calls, isEmpty);
    },
  );

  test(
    'revoking the source clears the reviewed pixels and recipients',
    () async {
      final fixture = await search.fixture();
      await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
        image.encodePng(pixels.quadrants()),
      );
      final session = ImageSearchSession(
        fixture.registry,
        fixture.work,
        page: 1,
        quality: 'original',
      );
      addTearDown(session.close);
      await session.prepare(['a']);
      await fixture.registry.invalidateAccount('one');
      session.controller!.recheck();
      expect(session.preview, isNull);
      expect(session.selection, isNull);
      expect(session.error, isNotNull);
      expect(fixture.registry.calls, isEmpty);
    },
  );

  test('a listener can dispose and close while preparation notifies', () async {
    final fixture = await search.fixture();
    final session = ImageSearchSession(
      fixture.registry,
      fixture.work,
      page: 1,
      quality: 'original',
    );
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      session.addListener(session.dispose);
      await expectLater(session.prepare(['a']), throwsA(isA<Exception>()));
      await session.close();
      session.dispose();
      expect(errors, isEmpty);
    } finally {
      FlutterError.onError = previous;
      await session.close();
    }
  });

  test('close waits for the actual service consumer to stop reading', () async {
    final fixture = await search.fixture();
    await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
      image.encodePng(pixels.quadrants()),
    );
    final session = ImageSearchSession(
      fixture.registry,
      fixture.work,
      page: 1,
      quality: 'original',
    );
    addTearDown(session.close);
    await session.prepare(['a']);
    final submitted = session.submit();
    await fixture.registry.reached(1);
    var settled = false;
    final closing = session.close().then((_) => settled = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(settled, isFalse);
    } finally {
      fixture.registry.finishConsumers();
      await submitted;
      await closing;
    }
    expect(settled, isTrue);
  });

  test('Registry disposal releases an idle reviewed route consumer', () async {
    final fixture = await search.fixture();
    await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
      image.encodePng(pixels.quadrants()),
    );
    final session = ImageSearchSession(
      fixture.registry,
      fixture.work,
      page: 1,
      quality: 'original',
    );
    addTearDown(session.close);
    await session.prepare(['a']);
    await fixture.registry.disposeCache().timeout(const Duration(seconds: 3));
    expect(session.preview, isNull);
    expect(session.selection, isNull);
    expect(session.error, isNotNull);
    expect(fixture.registry.calls, isEmpty);
  });

  test(
    'pixels held by the crop route cannot be reauthorized after a source account change',
    () async {
      final fixture = await search.fixture();
      await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
        image.encodePng(pixels.quadrants()),
      );
      final session = ImageSearchSession(
        fixture.registry,
        fixture.work,
        page: 1,
        quality: 'original',
      );
      addTearDown(session.close);
      await session.prepare(['a']);
      final oldPixels = session.preview!;
      await session.clearReview();
      await fixture.registry.invalidateAccount('one');
      await expectLater(
        session.prepare(['a'], croppedPixels: oldPixels),
        throwsA(media.code('auth_changed')),
      );
      expect(session.selection, isNull);
      expect(fixture.registry.calls, isEmpty);
    },
  );
  test(
    'normal source and recipient renewals preserve the route authority across a crop review',
    () async {
      final fixture = await search.fixture();
      await (fixture.registry.platform as media.WorkPlatform).file.writeAsBytes(
        image.encodePng(pixels.quadrants()),
      );
      final session = ImageSearchSession(
        fixture.registry,
        fixture.work,
        page: 1,
        quality: 'original',
      );
      addTearDown(session.close);
      await session.prepare(['a']);
      final reviewed = session.preview!;
      await session.pauseForCrop();
      await fixture.registry.call('one', 'refreshAuth', {});
      await fixture.registry.call('a', 'refreshAuth', {});
      await session.prepare(['a'], croppedPixels: reviewed);
      expect(session.inputValid, isTrue);
      expect(session.selection!.recipients.single.instanceId, 'a');
      expect(fixture.registry.calls, isEmpty);
      final sending = session.submit();
      await fixture.registry.reached(1);
      fixture.registry.calls.single.done.complete(search.page(hit: false));
      await sending;
      expect(
        session.controller!.groups.single.status,
        ImageSearchGroupStatus.empty,
      );
    },
  );
}
