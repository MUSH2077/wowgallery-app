import '../support/experimental_playback.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import '../support/isolated/features/library/zero_copy_directory_link.dart';
import '../support/isolated/features/playback/audio_session_privacy.dart';
import 'package:wowgallery/features/playback/engine/dual_video_engine_router.dart';
import 'package:wowgallery/features/playback/engine/mpv_video_engine.dart';
import 'package:wowgallery/plugins/video_playback.dart';

class _MockVideoEngine extends ChangeNotifier
    implements VideoEngine, VideoEngineStartup {
  _MockVideoEngine({required this.backend, this.failInitialize = false});

  final VideoBackendKind backend;
  final bool failInitialize;
  bool released = false;
  Duration seekedTo = Duration.zero;
  Duration initialPos = Duration.zero;

  @override
  void setInitialPosition(Duration position) => initialPos = position;

  @override
  VideoPlayerValue get value => VideoPlayerValue(
    duration: const Duration(minutes: 10),
    position: seekedTo,
  );

  @override
  Widget get view => const SizedBox.shrink();

  @override
  Future<void> initialize() async {
    if (failInitialize) {
      throw StateError('Native codec unsupported');
    }
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {
    seekedTo = position;
  }

  @override
  Future<void> speed(double value) async {}

  @override
  Future<void> volume(double value) async {}

  @override
  Future<void> looping(bool value) async {}

  @override
  Future<void> release() async {
    released = true;
  }
}

void main() {
  group('T-14 DualVideoEngineRouter & Runtime Fallback', () {
    test(
      'routes standard MP4/HLS to native and MKV/FLV/ASS to trimmed mpv',
      () {
        const router = DualVideoEngineRouter(mpvAvailable: true);
        expect(
          router.selectBackend(
            VideoRoutingContext(
              uri: Uri.parse('https://cdn.example.com/a.mp4'),
            ),
          ),
          VideoBackendKind.nativeMedia3OrAvPlayer,
        );
        expect(
          router.selectBackend(
            VideoRoutingContext(
              uri: Uri.parse('https://cdn.example.com/live.m3u8'),
            ),
          ),
          VideoBackendKind.nativeMedia3OrAvPlayer,
        );
        expect(
          router.selectBackend(
            VideoRoutingContext(
              uri: Uri.parse('https://cdn.example.com/movie.mkv'),
            ),
          ),
          VideoBackendKind.trimmedMpv,
        );
        expect(
          router.selectBackend(
            VideoRoutingContext(
              uri: Uri.parse('https://cdn.example.com/a.mp4'),
              subtitleFormats: const ['ass'],
            ),
          ),
          VideoBackendKind.trimmedMpv,
        );
      },
    );

    test(
      'falls back automatically to trimmed mpv and preserves seek position on native decode failure',
      () async {
        final created = <_MockVideoEngine>[];
        final session = DualEnginePlaybackSession(
          router: const DualVideoEngineRouter(mpvAvailable: true),
          factory: (uri, backend) {
            final eng = _MockVideoEngine(
              backend: backend,
              failInitialize:
                  backend == VideoBackendKind.nativeMedia3OrAvPlayer,
            );
            created.add(eng);
            return eng;
          },
        );

        final chosen = await session.open(
          VideoRoutingContext(
            uri: Uri.parse('https://cdn.example.com/weird.mp4'),
          ),
          initialPosition: const Duration(seconds: 95),
        );
        expect(chosen, VideoBackendKind.trimmedMpv);
        expect(session.didFallback, isTrue);
        expect(created.length, 2);
        expect(created.first.released, isTrue);
        expect(created.last.seekedTo, const Duration(seconds: 95));
        await session.release();
      },
    );

    test(
      'createDualVideoEngine wires trimmedMpv to MpvVideoEngine without native init',
      () {
        final eng = createDualVideoEngine(
          Uri.parse('https://cdn.example.com/movie.mkv'),
          VideoBackendKind.trimmedMpv,
        );
        expect(eng, isA<MpvVideoEngine>());
        const probe = MpvProbeResult(
          available: true,
          apiVersion: '2.3',
          playerLifecyclePassed: true,
          elapsedMs: 12,
        );
        expect(probe.available, isTrue);
        expect(probe.apiVersion, '2.3');
        expect(probe.playerLifecyclePassed, isTrue);
      },
    );
  });

  group('T-15 AudioSessionPrivacy & ZeroCopyDirectoryLinkManager', () {
    test('redacts lock-screen metadata when privacy mode is enabled', () {
      final audio = AudioSessionPrivacyController();
      audio.setTrack(
        AudioTrackMetadata(
          id: 't1',
          title: 'Private Audiobook Ch.3',
          artist: 'Author X',
          artworkUri: Uri.parse('https://cdn.example.com/cover.webp'),
        ),
      );
      expect(audio.publicNotificationMetadata!.title, 'Private Audiobook Ch.3');
      expect(audio.publicNotificationMetadata!.redacted, isFalse);

      audio.setHideMediaDetailsOnLockScreen(true);
      expect(audio.publicNotificationMetadata!.redacted, isTrue);
      expect(audio.publicNotificationMetadata!.artworkUri, isNull);
      expect(
        audio.publicNotificationMetadata!.title,
        isNot(contains('Private')),
      );
    });

    test(
      'links local folder with zero copy, detects revocation, and relinks losslessly',
      () async {
        final grantedUris = <String>{'content://tree/primary:Books'};
        final manager = ZeroCopyDirectoryLinkManager(
          permissionChecker: (uri) async => grantedUris.contains(uri),
        );

        final linked = manager.linkInPlace(
          id: 'dir-books',
          uri: 'content://tree/primary:Books',
          displayName: 'Books',
          itemCount: 120,
          metadata: const {'stars': 18, 'lastReadId': 'book-7'},
        );
        expect(linked.copiedBytes, 0);
        expect(linked.status, DirectoryLinkStatus.active);

        // Simulate OS revoking permission.
        grantedUris.clear();
        final revoked = await manager.auditPermissions();
        expect(revoked.length, 1);
        expect(
          manager.byId('dir-books')!.status,
          DirectoryLinkStatus.permissionRevoked,
        );

        // Re-grant under moved path -> relink preserves stars & lastReadId.
        grantedUris.add('content://tree/primary:Archive/Books');
        final relinked = await manager.relinkDirectory(
          id: 'dir-books',
          newUri: 'content://tree/primary:Archive/Books',
        );
        expect(relinked.status, DirectoryLinkStatus.active);
        expect(relinked.itemCount, 120);
        expect(relinked.metadata['lastReadId'], 'book-7');
        expect(relinked.copiedBytes, 0);
      },
    );
  });
}
