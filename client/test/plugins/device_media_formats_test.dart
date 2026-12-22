import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/device_media_formats.dart';

import 'dash_media_description_test.dart' as fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/video');
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test(
    'a DASH track with unknown range cannot acquire confirmed display support',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'decoder': true, 'display': true},
          );
      final raw = fixture.track('video')..['hdrType'] = null;
      final support = await DeviceMediaFormats.query(
        SourceDashTrack.fromJson(raw),
      );
      expect(support.decoder, isTrue);
      expect(support.display, isNull);
      expect(support.advertisedSupported, isNull);
      expect(support.outputVerified, isFalse);
    },
  );

  test(
    'metadata capabilities need no resource and unknown range cannot enable HDR',
    () async {
      MethodCall? received;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            received = call;
            return {'decoder': true, 'display': true, 'video': true};
          });
      final support = await DeviceMediaFormats.queryFormat(
        SourceMediaFormat.fromJson({
          'id': '32-avc',
          'kind': 'video',
          'mimeType': 'video/mp4',
          'codecs': 'avc1.64001E',
          'width': 852,
          'height': 480,
          'frameRate': '23.810',
        }),
      );
      expect(received!.arguments, {
        'codecs': 'avc1.64001E',
        'width': 852,
        'height': 480,
        'frameRate': '23.810',
      });
      expect(support.decoder, true);
      expect(support.display, null);
      expect(support.advertisedSupported, null);
      expect(support.outputVerified, false);
    },
  );

  test(
    'checks the exact selected format without disclosing its resource',
    () async {
      MethodCall? received;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            received = call;
            return {'decoder': true, 'display': true};
          });
      final track = fixture.track('video')..['hdrType'] = 'hdr10';
      final support = await DeviceMediaFormats.query(
        SourceDashTrack.fromJson(track),
      );
      expect(received!.method, 'formatSupport');
      expect(received!.arguments, {
        'codecs': 'avc1.640028',
        'width': 1920,
        'height': 1080,
        'hdrType': 'hdr10',
      });
      expect(support.advertisedSupported, isTrue);
      expect(support.outputVerified, isFalse);
    },
  );

  test(
    'audio metadata keeps its actual profile and queries audio capabilities',
    () async {
      MethodCall? received;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            received = call;
            return {'decoder': true, 'display': true, 'video': false};
          });
      final format = SourceMediaFormat.fromJson({
        'id': '30216-heaac',
        'kind': 'audio',
        'mimeType': 'audio/mp4',
        'codecs': 'mp4a.40.5',
        'sampleRate': 48000,
        'channels': 2,
      });
      final result = await DeviceMediaFormats.queryFormat(format);
      expect(received!.arguments, {
        'codecs': 'mp4a.40.5',
        'sampleRate': 48000,
        'channels': 2,
        'hdrType': 'sdr',
      });
      expect(format.toJson().containsKey('hdrType'), false);
      expect(result.advertisedSupported, true);
      expect(result.outputVerified, false);
    },
  );

  test(
    'missing codecs remain unknown without guessing a native request',
    () async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            calls++;
            return {'decoder': true, 'display': true};
          });
      final result = await DeviceMediaFormats.queryFormat(
        SourceMediaFormat.fromJson({
          'id': 'future',
          'kind': 'video',
          'width': 1920,
          'height': 1080,
        }),
      );
      expect(calls, 0);
      expect(result.advertisedSupported, null);
      expect(result.outputVerified, false);
    },
  );

  test(
    'metadata rejects a native codec role conflicting with its declaration',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'decoder': true, 'display': true, 'video': false},
          );
      await expectLater(
        DeviceMediaFormats.queryFormat(
          SourceMediaFormat.fromJson({
            'id': 'conflict',
            'kind': 'video',
            'mimeType': 'video/mp4',
            'codecs': 'mp4a.40.2',
            'width': 852,
            'height': 480,
            'hdrType': 'sdr',
          }),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'older native replies cannot qualify a metadata format without its role',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'decoder': true, 'display': true},
          );
      final result = await DeviceMediaFormats.queryFormat(
        SourceMediaFormat.fromJson({
          'id': 'unknown',
          'kind': 'video',
          'mimeType': 'video/mp4',
          'codecs': 'avc1.64001E',
          'width': 852,
          'height': 480,
          'hdrType': 'sdr',
        }),
      );
      expect(result.advertisedSupported, null);
    },
  );

  test(
    'a known video role still rejects an audio declaration when capabilities are unknown',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'decoder': null, 'display': null, 'video': true},
          );
      await expectLater(
        DeviceMediaFormats.queryFormat(
          SourceMediaFormat.fromJson({
            'id': 'reverse-conflict',
            'kind': 'audio',
            'mimeType': 'audio/mp4',
            'codecs': 'avc1.64001E',
          }),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'missing native information stays unknown rather than enabling HDR',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);
      final support = await DeviceMediaFormats.query(
        SourceDashTrack.fromJson(fixture.track('video')),
      );
      expect(support.advertisedSupported, isNull);
      expect(support.outputVerified, isFalse);
    },
  );
}
