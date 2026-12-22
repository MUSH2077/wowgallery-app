import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/saved_download_files.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

SourceDownload saved({
  String? uri = 'content://media/external_primary/images/media/12',
  String status = 'completed',
}) => SourceDownload(
  id: 'saved',
  ref: const AssetRef(WorkRef('sample.one', 'work'), 'page-2'),
  fileName: 'sample.png',
  mimeType: 'image/png',
  localUri: uri,
  status: status,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'prepareSavedDownloadOpen' => 'open-token',
        'stageSavedDownload' => {
          'token': 'share-token',
          'path': '/owned/staged',
          'mime': 'image/png',
          'name': 'actual.png',
        },
        _ => null,
      };
    });
  });
  tearDown(
    () => messenger.setMockMethodCallHandler(sourcePlatformChannel, null),
  );

  test('thumbnail supplies the existing local record identity', () async {
    await const SavedDownloadFiles().thumbnail(saved());
    expect(calls.single.method, 'thumbnailSavedDownload');
    expect(calls.single.arguments, {
      'uri': saved().localUri,
      'displayName': saved().fileName,
      'mimeType': saved().mimeType,
    });
  });

  test(
    'limited access is reported without opening or redownloading media',
    () async {
      messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'saved_thumbnail_access');
      });
      final result = await const SavedDownloadFiles().thumbnail(saved());
      expect(result.bytes, isNull);
      expect(result.needsMediaAccess, isTrue);
      expect(calls.map((call) => call.method), ['thumbnailSavedDownload']);
    },
  );

  for (final uri in <String?>[
    null,
    'https://example.com/file?token=secret',
    'file:///private/a.png',
    '/private/a.png',
    'content://other/files/1',
    'content://media/external/file/1',
    'content://media/external/images/media/1?token=secret',
    'content://media/external/images/media/1#secret',
  ]) {
    test(
      'reject unsupported recorded destination $uri before any platform call',
      () async {
        await expectLater(
          const SavedDownloadFiles().perform(
            saved(uri: uri),
            share: true,
            current: () => true,
          ),
          throwsA(isA<PlatformException>()),
        );
        expect(calls, isEmpty);
      },
    );
  }
  test('only completed records may export local files', () async {
    await expectLater(
      const SavedDownloadFiles().perform(
        saved(status: 'running'),
        share: false,
        current: () => true,
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, isEmpty);
  });
  test(
    'open passes only URI to preparation and a one-shot token to commit',
    () async {
      expect(
        await const SavedDownloadFiles().perform(
          saved(),
          share: false,
          current: () => true,
        ),
        'opened',
      );
      expect(calls.map((c) => c.method), [
        'prepareSavedDownloadOpen',
        'openSavedDownload',
        'releaseSavedDownload',
      ]);
      expect(calls.first.arguments, {'uri': saved().localUri});
      expect(calls[1].arguments, {'token': 'open-token'});
    },
  );
  for (final share in [false, true]) {
    test(
      'late preparation after page or record changes never launches ${share ? 'share' : 'open'}',
      () async {
        final gate = Completer<void>();
        var current = true, shared = false;
        messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
          calls.add(call);
          if (call.method.startsWith('prepare') ||
              call.method.startsWith('stage')) {
            await gate.future;
            return share
                ? {
                    'token': 'late',
                    'path': '/owned/staged',
                    'mime': 'image/png',
                    'name': 'a.png',
                  }
                : 'late';
          }
          return null;
        });
        final action = SavedDownloadFiles(
          shareFile: (_) async {
            shared = true;
            return const ShareResult('', ShareResultStatus.success);
          },
        ).perform(saved(), share: share, current: () => current);
        await Future<void>.delayed(Duration.zero);
        current = false;
        gate.complete();
        expect(await action, 'stale');
        expect(shared, isFalse);
        expect(calls.map((c) => c.method), [
          share ? 'stageSavedDownload' : 'prepareSavedDownloadOpen',
          'releaseSavedDownload',
        ]);
      },
    );
  }
  for (final status in ShareResultStatus.values) {
    test(
      'share reports $status honestly and releases only its staging token',
      () async {
        ShareParams? params;
        final service = SavedDownloadFiles(
          shareFile: (value) async {
            params = value;
            return ShareResult('', status);
          },
        );
        expect(
          await service.perform(saved(), share: true, current: () => true),
          switch (status) {
            ShareResultStatus.success => 'shared',
            ShareResultStatus.dismissed => 'cancelled',
            ShareResultStatus.unavailable => 'unknown',
          },
        );
        expect(params!.files!.single.path, '/owned/staged');
        expect(params!.fileNameOverrides, ['actual.png']);
        expect(params!.text, isNull);
        expect(params!.uri, isNull);
        expect(calls.last.arguments, {'token': 'share-token'});
      },
    );
  }
  test('receiver failure still releases the temporary copy', () async {
    final service = SavedDownloadFiles(
      shareFile: (_) => throw PlatformException(code: 'no_receiver'),
    );
    await expectLater(
      service.perform(saved(), share: true, current: () => true),
      throwsA(isA<PlatformException>()),
    );
    expect(calls.last.method, 'releaseSavedDownload');
  });
  test(
    'missing/revoked/no receiver errors are not replaced with fake success',
    () async {
      messenger.setMockMethodCallHandler(
        sourcePlatformChannel,
        (call) async => throw PlatformException(code: 'saved_file_unavailable'),
      );
      await expectLater(
        const SavedDownloadFiles().perform(
          saved(),
          share: true,
          current: () => true,
        ),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'saved_file_unavailable',
          ),
        ),
      );
    },
  );
}
