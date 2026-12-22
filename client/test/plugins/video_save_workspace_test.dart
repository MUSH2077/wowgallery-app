import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';

import 'video_save_selection_test.dart' show catalog;

void main() {
  test(
    'native output guard only reads the original workspace and rejects closed ownership',
    () async {
      final fixture = await _WorkspaceCase.create();
      final workspace = await fixture.open();
      final checkpoint = File('${workspace.directory.path}/checkpoint.json');
      final before = await checkpoint.readAsString();
      var checks = 0;
      await workspace.verifyForNativeOutput(
        checkCurrent: () {
          checks++;
        },
      );
      expect(checks, greaterThan(1));
      expect(await checkpoint.readAsString(), before);
      await workspace.close();
      await expectLater(
        workspace.verifyForNativeOutput(checkCurrent: () {}),
        workspaceError('closed'),
      );
    },
  );
  test(
    'native output guard observes changed checkpoint and late source revocation',
    () async {
      final fixture = await _WorkspaceCase.create();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      var current = true;
      final pending = workspace.verifyForNativeOutput(
        checkCurrent: () {
          if (!current) throw StateError('revoked');
        },
      );
      current = false;
      await expectLater(pending, throwsStateError);
      final checkpoint = File('${workspace.directory.path}/checkpoint.json');
      await checkpoint.writeAsString('${await checkpoint.readAsString()} ');
      await expectLater(
        workspace.verifyForNativeOutput(checkCurrent: () {}),
        workspaceError('checkpoint_changed'),
      );
    },
  );
  test(
    'queued native output guard uses the latest state after workspace writes',
    () async {
      final fixture = await _WorkspaceCase.create();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      final binding = workspace.bindTrack(
        SourceMediaKind.video,
        fixture.object,
      );
      var current = true, checks = 0;
      final waiting = workspace.verifyForNativeOutput(
        checkCurrent: () {
          checks++;
          if (!current) throw StateError('queued revoked');
        },
      );
      expect(checks, 0);
      current = false;
      await binding;
      await expectLater(waiting, throwsStateError);
      await workspace.verifyForNativeOutput(checkCurrent: () {});
    },
  );
  test(
    'default transfer preparation retains bindTrack exact descriptor JSON comparison',
    () async {
      final fixture = await _WorkspaceCase.create();
      final track = await fixture.seed();
      final receipt = File('${track.parent.path}/checkpoint.json');
      final checkpoint =
          jsonDecode(await receipt.readAsString()) as Map<String, dynamic>;
      final object =
          checkpoint['tracks']['video']['object'] as Map<String, dynamic>;
      checkpoint['tracks']['video']['object'] =
          Map<String, dynamic>.fromEntries(object.entries.toList().reversed);
      await receipt.writeAsString(jsonEncode(checkpoint), flush: true);
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      await expectLater(
        workspace.bindTrack(SourceMediaKind.video, fixture.object),
        workspaceError('object_changed'),
      );
      await expectLater(
        workspace.prepareTrackTransfer(SourceMediaKind.video, fixture.object),
        workspaceError('object_changed'),
      );
    },
  );
  test(
    'a failed same-response tail cannot leave ordinary append authority behind',
    () async {
      final fixture = await _WorkspaceCase.create();
      await fixture.seed();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      final candidate = _renewed(fixture.object);
      final transfer = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        candidate,
      );
      Stream<List<int>> interrupted() async* {
        yield [1, 2, 3, 4];
        throw const SocketException('owned response interrupted');
      }

      await expectLater(
        transfer.consume(interrupted(), write: (_, writer) => writer()),
        throwsA(isA<SocketException>()),
      );
      await expectLater(
        workspace.append(SourceMediaKind.video, Uint8List.fromList([5])),
        workspaceError('invalid_chunk'),
      );
      // Its four checkpointed bytes belong to one verified candidate response.
      expect(await workspace.bindTrack(SourceMediaKind.video, candidate), 4);
      expect(await workspace.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
        4,
      ]);
    },
  );
  for (final corrupt in [false, true]) {
    test(
      'large retained prefixes compare every byte across 64 KiB boundaries with corrupt=$corrupt',
      () async {
        final fixture = await _WorkspaceCase.create(length: 131100);
        final bytes = List.generate(131100, (i) => i % 251);
        final prior = await fixture.open();
        await prior.bindTrack(SourceMediaKind.video, fixture.object);
        await prior.append(
          SourceMediaKind.video,
          Uint8List.fromList(bytes.sublist(0, 60000)),
        );
        await prior.append(
          SourceMediaKind.video,
          Uint8List.fromList(bytes.sublist(60000, 100000)),
        );
        await prior.close();
        final workspace = await fixture.open();
        addTearDown(workspace.close);
        final transfer = await workspace.prepareTrackCandidate(
          SourceMediaKind.video,
          _renewed(fixture.object),
        );
        final response = List<int>.from(bytes);
        if (corrupt) response[99999] ^= 255;
        final pending = transfer.consume(
          Stream.fromIterable([
            response.sublist(0, 70000),
            response.sublist(70000),
          ]),
          write: (_, writer) => writer(),
        );
        if (corrupt) {
          await expectLater(pending, workspaceError('object_changed'));
          expect(
            await workspace.file(SourceMediaKind.video).readAsBytes(),
            bytes.sublist(0, 100000),
          );
        } else {
          await pending;
          expect(
            await workspace.file(SourceMediaKind.video).readAsBytes(),
            bytes,
          );
        }
      },
    );
  }
  for (final mismatch in [0, 2]) {
    test(
      'a candidate compares retained prefix byte $mismatch before rebind',
      () async {
        final fixture = await _WorkspaceCase.create();
        final original = await fixture.seed();
        final workspace = await fixture.open();
        final candidate = _renewed(fixture.object);
        final transfer = await workspace.prepareTrackCandidate(
          SourceMediaKind.video,
          candidate,
        );
        final bytes = [1, 2, 3, 4, 5, 6, 7, 8]..[mismatch] = 99;
        await expectLater(
          transfer.consume(
            Stream.fromIterable([bytes.sublist(0, 2), bytes.sublist(2)]),
            write: (_, writer) => writer(),
          ),
          workspaceError('object_changed'),
        );
        expect(await original.readAsBytes(), [1, 2, 3]);
        await workspace.close();
        final restored = await fixture.open();
        addTearDown(restored.close);
        expect(
          await restored.bindTrack(SourceMediaKind.video, fixture.object),
          3,
        );
        await expectLater(
          restored.bindTrack(SourceMediaKind.video, candidate),
          workspaceError('object_changed'),
        );
      },
    );
  }
  test('an incomplete retained prefix never commits a new candidate', () async {
    final fixture = await _WorkspaceCase.create();
    await fixture.seed();
    final workspace = await fixture.open();
    addTearDown(workspace.close);
    final candidate = _renewed(fixture.object);
    final transfer = await workspace.prepareTrackCandidate(
      SourceMediaKind.video,
      candidate,
    );
    await expectLater(
      transfer.consume(Stream.value([1, 2]), write: (_, writer) => writer()),
      workspaceError('response_length'),
    );
    expect(await workspace.bindTrack(SourceMediaKind.video, fixture.object), 3);
    await expectLater(
      workspace.bindTrack(SourceMediaKind.video, candidate),
      workspaceError('object_changed'),
    );
  });
  for (final changed in [
    'length',
    'initialization',
    'index',
    'weak fresh',
    'weak retained',
  ]) {
    test(
      'candidate refuses changed $changed before truncation or checkpoint adoption',
      () async {
        final fixture = await _WorkspaceCase.create();
        final old = changed == 'weak retained'
            ? VideoSaveObject(
                length: 8,
                initializationSha256: 'b' * 64,
                indexSha256: 'c' * 64,
                etag: 'W/"original"',
                validatorScopeSha256: 'd' * 64,
              )
            : fixture.object;
        final seed = await fixture.open();
        await seed.bindTrack(SourceMediaKind.video, old);
        await seed.append(SourceMediaKind.video, Uint8List.fromList([1, 2, 3]));
        await seed.close();
        final track = seed.file(SourceMediaKind.video);
        await track.writeAsBytes([99], mode: FileMode.append, flush: true);
        final workspace = await fixture.open();
        addTearDown(workspace.close);
        final candidate = VideoSaveObject(
          length: changed == 'length' ? 9 : 8,
          initializationSha256: (changed == 'initialization' ? 'f' : 'b') * 64,
          indexSha256: (changed == 'index' ? 'f' : 'c') * 64,
          etag: changed == 'weak fresh' ? 'W/"new"' : '"new"',
          validatorScopeSha256: 'e' * 64,
        );
        await expectLater(
          workspace.prepareTrackCandidate(SourceMediaKind.video, candidate),
          workspaceError(
            changed.startsWith('weak')
                ? 'resume_unavailable'
                : 'object_changed',
          ),
        );
        expect(await track.readAsBytes(), [1, 2, 3, 99]);
      },
    );
  }
  for (final changed in ['context', 'checkpoint', 'file length']) {
    test(
      'a candidate cannot adopt a late prefix after $changed changes',
      () async {
        final fixture = await _WorkspaceCase.create();
        final track = await fixture.seed();
        var current = true;
        final workspace = await fixture.open(isCurrent: () => current);
        addTearDown(workspace.close);
        final transfer = await workspace.prepareTrackCandidate(
          SourceMediaKind.video,
          _renewed(fixture.object),
        );
        Stream<List<int>> response() async* {
          yield [1, 2];
          if (changed == 'context') current = false;
          if (changed == 'file length') {
            await track.writeAsBytes([99], mode: FileMode.append, flush: true);
          }
          if (changed == 'checkpoint') {
            final receipt = File('${workspace.directory.path}/checkpoint.json');
            final json =
                jsonDecode(await receipt.readAsString())
                    as Map<String, dynamic>;
            json['owner'] = 'f' * 64;
            await receipt.writeAsString(jsonEncode(json), flush: true);
          }
          yield [3, 4, 5, 6, 7, 8];
        }

        await expectLater(
          transfer.consume(response(), write: (_, writer) => writer()),
          workspaceError(switch (changed) {
            'context' => 'auth_changed',
            'checkpoint' => 'checkpoint_changed',
            _ => 'invalid_track_file',
          }),
        );
        expect(
          await track.readAsBytes(),
          changed == 'file length' ? [1, 2, 3, 99] : [1, 2, 3],
        );
      },
    );
  }
  test(
    'a replacement preparation cannot reuse an older comparison token',
    () async {
      final fixture = await _WorkspaceCase.create();
      await fixture.seed();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      final stale = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        _renewed(fixture.object),
      );
      final fresh = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        _renewed(fixture.object),
      );
      await expectLater(
        stale.consume(
          Stream.value([1, 2, 3, 4, 5, 6, 7, 8]),
          write: (_, writer) => writer(),
        ),
        workspaceError('invalid_transfer'),
      );
      await fresh.consume(
        Stream.value([1, 2, 3, 4, 5, 6, 7, 8]),
        write: (_, writer) => writer(),
      );
      expect(await workspace.file(SourceMediaKind.video).length(), 8);
    },
  );
  test(
    'a transfer waits for response cancellation before releasing owned handles',
    () async {
      final fixture = await _WorkspaceCase.create();
      await fixture.seed();
      final workspace = await fixture.open();
      final transfer = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        _renewed(fixture.object),
      );
      final listening = Completer<void>(),
          cancelled = Completer<void>(),
          acknowledge = Completer<void>();
      late final StreamController<List<int>> response;
      response = StreamController<List<int>>(
        onListen: () {
          listening.complete();
          response.add([1]);
        },
        onCancel: () async {
          cancelled.complete();
          await acknowledge.future;
        },
      );
      final pending = expectLater(
        transfer.consume(response.stream, write: (_, writer) => writer()),
        workspaceError('invalid_transfer'),
      );
      await listening.future;
      var closed = false;
      final closing = transfer.close().then((_) => closed = true);
      await cancelled.future;
      expect(closed, isFalse);
      acknowledge.complete();
      await closing;
      await pending;
      await workspace.close();
      expect(
        await VideoSaveWorkspace.removeOwned(fixture.root, fixture.binding),
        isTrue,
      );
    },
  );
  test(
    'a transfer cannot trust a budget callback that never performs its writer',
    () async {
      final fixture = await _WorkspaceCase.create();
      await fixture.seed();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      final transfer = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        fixture.object,
      );
      await expectLater(
        transfer.consume(
          Stream.value([1, 2, 3, 4, 5, 6, 7, 8]),
          write: (_, writer) async {},
        ),
        workspaceError('invalid_transfer'),
      );
      expect(await workspace.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
      ]);
    },
  );
  test(
    'a renewed candidate compares its complete retained prefix before atomic rebind and same-stream tail',
    () async {
      final fixture = await _WorkspaceCase.create();
      await fixture.seed();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      final candidate = VideoSaveObject(
        length: 8,
        initializationSha256: 'b' * 64,
        indexSha256: 'c' * 64,
        etag: '"renewed"',
        validatorScopeSha256: 'e' * 64,
      );
      final transfer = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        candidate,
      );
      expect([transfer.received, transfer.remainingBytes], [3, 5]);
      await expectLater(
        workspace.bindTrack(SourceMediaKind.video, candidate),
        workspaceError('object_changed'),
      );
      // The rejected strict bind does not replace the candidate's original owner.
      final fresh = await workspace.prepareTrackCandidate(
        SourceMediaKind.video,
        candidate,
      );
      await fresh.consume(
        Stream.fromIterable([
          [1, 2],
          [3, 4, 5],
          [6, 7, 8],
        ]),
        write: (_, writer) => writer(),
      );
      expect(await workspace.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
      ]);
      await workspace.close();
      final restarted = await fixture.open();
      addTearDown(restarted.close);
      expect(await restarted.bindTrack(SourceMediaKind.video, candidate), 8);
      await expectLater(
        fresh.consume(
          Stream.value([1, 2, 3, 4, 5, 6, 7, 8]),
          write: (_, writer) => writer(),
        ),
        workspaceError('transfer_used'),
      );
    },
  );
  test('a narrower execution guard survives awaited private writes', () async {
    final fixture = await _WorkspaceCase.create();
    final original = await fixture.seed();
    final workspace = await fixture.open();
    addTearDown(workspace.close);
    await workspace.bindTrack(SourceMediaKind.video, fixture.object);
    var current = true;
    final pending = workspace.append(
      SourceMediaKind.video,
      Uint8List.fromList([9]),
      checkCurrent: () {
        if (!current) throw StateError('revoked');
      },
    );
    current = false;
    await expectLater(pending, throwsStateError);
    expect(await original.readAsBytes(), [1, 2, 3]);
  });
  test('a strong ETag alone cannot establish a resumable resource', () {
    final object = VideoSaveObject(
      length: 8,
      initializationSha256: 'b' * 64,
      indexSha256: 'c' * 64,
      etag: '"same-version"',
    );
    expect(object.resumable, isFalse);
  });

  test(
    'an older unscoped checkpoint retains its bytes without resuming',
    () async {
      final fixture = await _WorkspaceCase.create();
      final original = await fixture.seed();
      await original.writeAsBytes([99], mode: FileMode.append, flush: true);
      final receipt = File('${original.parent.path}/checkpoint.json');
      final data =
          jsonDecode(await receipt.readAsString()) as Map<String, dynamic>;
      final oldObject =
          data['tracks']['video']['object'] as Map<String, dynamic>;
      oldObject.remove('validatorScopeSha256');
      await receipt.writeAsString(jsonEncode(data), flush: true);
      final unscoped = VideoSaveObject.fromJson(oldObject);
      final resumed = await fixture.open();
      addTearDown(resumed.close);
      await expectLater(
        resumed.bindTrack(SourceMediaKind.video, unscoped),
        workspaceError('resume_unavailable'),
      );
      expect(await original.readAsBytes(), [1, 2, 3, 99]);
    },
  );

  for (final invalid in [
    true,
    7,
    'ab',
    'g' * 64,
    'https://media.example/private?token=secret',
  ]) {
    test(
      'an invalid resource scope cannot enter an object checkpoint: $invalid',
      () {
        expect(
          () => VideoSaveObject.fromJson({
            'length': 8,
            'initializationSha256': 'b' * 64,
            'indexSha256': 'c' * 64,
            'etag': '"original"',
            'validatorScopeSha256': invalid,
          }),
          throwsFormatException,
        );
      },
    );
  }

  test('a null resource scope remains unknown with a strong ETag', () {
    final object = VideoSaveObject.fromJson({
      'length': 8,
      'initializationSha256': 'b' * 64,
      'indexSha256': 'c' * 64,
      'etag': '"original"',
      'validatorScopeSha256': null,
    });
    expect(object.resumable, isFalse);
  });

  test(
    'a restored private journal resumes and cancels only its own job',
    () async {
      final fixture = await _WorkspaceCase.create();
      final original = await fixture.seed();
      final stored = jsonDecode(jsonEncode(fixture.binding.toPrivateJson()));
      final restored = VideoSaveBinding.fromPrivateJson(
        Map<String, dynamic>.from(stored as Map),
      );
      final resumed = await VideoSaveWorkspace.open(
        fixture.root,
        restored,
        isCurrent: () => true,
      );
      expect(await resumed.bindTrack(SourceMediaKind.video, fixture.object), 3);
      expect(await resumed.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
      ]);
      await resumed.close();
      expect(
        await VideoSaveWorkspace.removeOwned(fixture.root, restored),
        isTrue,
      );
      expect(await original.exists(), isFalse);
    },
  );

  test(
    'a public task reference cannot cancel an earlier private job',
    () async {
      final fixture = await _WorkspaceCase.create();
      final original = await fixture.seed();
      final imported = VideoSaveBinding(
        taskId: fixture.binding.taskId,
        principalHash: fixture.binding.principalHash,
        selection: fixture.binding.selection,
      );
      expect(
        await VideoSaveWorkspace.removeOwned(fixture.root, imported),
        isFalse,
      );
      expect(await original.readAsBytes(), [1, 2, 3]);
    },
  );

  for (final field in ['task', 'selection']) {
    test(
      'an altered private $field cannot reuse the stored execution',
      () async {
        final fixture = await _WorkspaceCase.create();
        final original = await fixture.seed();
        final data = fixture.binding.toPrivateJson();
        if (field == 'task') {
          data['taskId'] = 'renamed-job';
        } else {
          data['selection'] = VideoSaveSelection.fromSelection(
            SourceMediaSelection.choose(
              catalog(codec: 'hev1.1.6.L120.90'),
              videoId: 'video-80',
              audioId: 'audio-high',
            ),
          ).toJson();
        }
        final changed = VideoSaveBinding.fromPrivateJson(data);
        await expectLater(
          VideoSaveWorkspace.open(fixture.root, changed, isCurrent: () => true),
          workspaceError('owner_changed'),
        );
        await expectLater(
          VideoSaveWorkspace.removeOwned(fixture.root, changed),
          workspaceError('owner_changed'),
        );
        expect(await original.readAsBytes(), [1, 2, 3]);
      },
    );
  }

  for (final change in <String, Map<String, dynamic>>{
    'schema': {'schema': 2},
    'missing execution': {'executionId': null},
    'empty execution': {'executionId': ''},
    'short execution': {'executionId': 'ab'},
    'path execution': {'executionId': '../private-track'},
    'numeric execution': {'executionId': 7},
    'uppercase execution': {'executionId': 'A' * 64},
    'unknown field': {'unexpected': 'value'},
    'invalid principal': {'principalHash': 'account'},
    'invalid task': {'taskId': '../other-job'},
  }.entries) {
    test('a ${change.key} private owner is rejected', () async {
      final fixture = await _WorkspaceCase.create();
      expect(
        () => VideoSaveBinding.fromPrivateJson({
          ...fixture.binding.toPrivateJson(),
          ...change.value,
        }),
        throwsFormatException,
      );
      expect(
        () => VideoSaveBinding.fromPrivateJson(
          fixture.binding.selection.toJson(),
        ),
        throwsFormatException,
      );
    });
  }

  test(
    'a new job with an imported public task ID cannot claim private track bytes',
    () async {
      final fixture = await _WorkspaceCase.create();
      final original = await fixture.seed();
      final imported = VideoSaveBinding(
        taskId: fixture.binding.taskId,
        principalHash: fixture.binding.principalHash,
        selection: fixture.binding.selection,
      );
      final fresh = await VideoSaveWorkspace.open(
        fixture.root,
        imported,
        isCurrent: () => true,
      );
      addTearDown(fresh.close);
      expect(await fresh.bindTrack(SourceMediaKind.video, fixture.object), 0);
      expect(fresh.directory.path, isNot(original.parent.path));
      expect(await original.readAsBytes(), [1, 2, 3]);
    },
  );

  for (final corrupt in ['not-json', 'invalid-track']) {
    test(
      'a $corrupt checkpoint is rejected without leaking its content',
      () async {
        final fixture = await _WorkspaceCase.create();
        final track = await fixture.seed();
        final receipt = File('${track.parent.path}/checkpoint.json');
        await receipt.writeAsString(
          corrupt == 'not-json'
              ? 'private-checkpoint-value'
              : '{"schema":1,"owner":"${fixture.binding.digest}","tracks":{"video":{}}}',
          flush: true,
        );
        await expectLater(fixture.open(), workspaceError('invalid_checkpoint'));
        await expectLater(
          VideoSaveWorkspace.removeOwned(fixture.root, fixture.binding),
          workspaceError('invalid_checkpoint'),
        );
        expect(await track.readAsBytes(), [1, 2, 3]);
      },
    );
  }

  for (final changed in [
    'size',
    'initialization',
    'index',
    'validator',
    'resource',
  ]) {
    test(
      'changed $changed refuses to splice or truncate the original track',
      () async {
        final fixture = await _WorkspaceCase.create();
        final track = await fixture.seed();
        await track.writeAsBytes([99], mode: FileMode.append, flush: true);
        final resumed = await fixture.open();
        addTearDown(resumed.close);
        final object = VideoSaveObject(
          length: changed == 'size' ? 9 : 8,
          initializationSha256: (changed == 'initialization' ? 'd' : 'b') * 64,
          indexSha256: (changed == 'index' ? 'd' : 'c') * 64,
          etag: changed == 'validator' ? '"replacement"' : '"original"',
          validatorScopeSha256: (changed == 'resource' ? 'e' : 'd') * 64,
        );
        await expectLater(
          resumed.bindTrack(SourceMediaKind.video, object),
          workspaceError('object_changed'),
        );
        expect(await track.readAsBytes(), [1, 2, 3, 99]);
      },
    );
  }

  for (final validator in <String?>[null, 'W/"weak"']) {
    test('a $validator validator cannot authorize a nonempty resume', () async {
      final fixture = await _WorkspaceCase.create();
      final object = VideoSaveObject(
        length: 8,
        initializationSha256: 'b' * 64,
        indexSha256: 'c' * 64,
        etag: validator,
        validatorScopeSha256: 'd' * 64,
      );
      final first = await fixture.open();
      await first.bindTrack(SourceMediaKind.video, object);
      await first.append(SourceMediaKind.video, Uint8List.fromList([1, 2, 3]));
      final track = first.file(SourceMediaKind.video);
      await first.close();
      final resumed = await fixture.open();
      addTearDown(resumed.close);
      await expectLater(
        resumed.bindTrack(SourceMediaKind.video, object),
        workspaceError('resume_unavailable'),
      );
      expect(await track.readAsBytes(), [1, 2, 3]);
    });
  }

  test(
    'a missing committed prefix cannot silently restart as an empty file',
    () async {
      final fixture = await _WorkspaceCase.create();
      final track = await fixture.seed();
      await track.delete();
      final resumed = await fixture.open();
      addTearDown(resumed.close);
      await expectLater(
        resumed.bindTrack(SourceMediaKind.video, fixture.object),
        workspaceError('invalid_track_file'),
      );
      expect(await track.exists(), isFalse);
    },
  );

  test(
    'revocation stops queued bytes and prevents acquiring a live task',
    () async {
      final fixture = await _WorkspaceCase.create();
      var current = true;
      final first = await fixture.open(isCurrent: () => current);
      await first.bindTrack(SourceMediaKind.video, fixture.object);
      await first.append(SourceMediaKind.video, Uint8List.fromList([1, 2, 3]));
      await expectLater(fixture.open(), workspaceError('busy'));
      final queued = first.append(
        SourceMediaKind.video,
        Uint8List.fromList([4, 5]),
      );
      current = false;
      await expectLater(queued, workspaceError('auth_changed'));
      expect(await first.file(SourceMediaKind.video).readAsBytes(), [1, 2, 3]);
      await first.close();
      final next = await fixture.open();
      addTearDown(next.close);
      expect(await next.bindTrack(SourceMediaKind.video, fixture.object), 3);
      await expectLater(
        first.append(SourceMediaKind.video, Uint8List.fromList([9])),
        workspaceError('closed'),
      );
    },
  );

  test(
    'an externally replaced checkpoint cannot authorize appending or cleanup',
    () async {
      final fixture = await _WorkspaceCase.create();
      final workspace = await fixture.open();
      await workspace.bindTrack(SourceMediaKind.video, fixture.object);
      await workspace.append(
        SourceMediaKind.video,
        Uint8List.fromList([1, 2, 3]),
      );
      final receipt = File('${workspace.directory.path}/checkpoint.json');
      final original = await receipt.readAsString();
      await receipt.writeAsString(
        original.replaceFirst(fixture.binding.digest, 'd' * 64),
        flush: true,
      );
      await expectLater(
        workspace.append(SourceMediaKind.video, Uint8List.fromList([4])),
        workspaceError('checkpoint_changed'),
      );
      await workspace.close();
      await expectLater(
        VideoSaveWorkspace.removeOwned(fixture.root, fixture.binding),
        workspaceError('owner_changed'),
      );
      expect(await workspace.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
      ]);
    },
  );

  test(
    'cleanup preflights unknown entries before removing any owned data',
    () async {
      final fixture = await _WorkspaceCase.create();
      final track = await fixture.seed();
      final unexpected = File('${track.parent.path}/keep.txt');
      await unexpected.writeAsString('unrelated');
      await expectLater(
        VideoSaveWorkspace.removeOwned(fixture.root, fixture.binding),
        workspaceError('unowned_files'),
      );
      expect(await track.readAsBytes(), [1, 2, 3]);
      expect(await unexpected.readAsString(), 'unrelated');
      await unexpected.delete();
      expect(
        await VideoSaveWorkspace.removeOwned(fixture.root, fixture.binding),
        isTrue,
      );
    },
  );

  test(
    'a directory link cannot substitute the private task or cleanup target',
    () async {
      final fixture = await _WorkspaceCase.create();
      final first = await fixture.open();
      final task = first.directory;
      await first.close();
      final retained = await fixture.root.createTemp('retained-');
      final marker = File('${retained.path}/keep.txt');
      await marker.writeAsString('retained');
      await File('${task.path}/checkpoint.json').delete();
      await task.delete();
      final link = Link(task.path);
      await link.create(retained.absolute.path);
      addTearDown(link.delete);
      await expectLater(fixture.open(), workspaceError('invalid_directory'));
      await expectLater(
        VideoSaveWorkspace.removeOwned(fixture.root, fixture.binding),
        workspaceError('invalid_directory'),
      );
      expect(await marker.readAsString(), 'retained');
    },
  );

  test(
    'an empty committed track can recover before its file was created',
    () async {
      final fixture = await _WorkspaceCase.create();
      final original = await fixture.open();
      await original.bindTrack(SourceMediaKind.video, fixture.object);
      final track = original.file(SourceMediaKind.video);
      await original.close();
      await track.delete();
      final resumed = await fixture.open();
      addTearDown(resumed.close);
      expect(await resumed.bindTrack(SourceMediaKind.video, fixture.object), 0);
      await resumed.append(SourceMediaKind.video, Uint8List.fromList([1, 2]));
      expect(await track.readAsBytes(), [1, 2]);
    },
  );

  test(
    'queued append owns its bytes before the producer reuses a buffer',
    () async {
      final fixture = await _WorkspaceCase.create();
      final workspace = await fixture.open();
      addTearDown(workspace.close);
      await workspace.bindTrack(SourceMediaKind.video, fixture.object);
      final buffer = Uint8List.fromList([1, 2, 3]);
      final saving = workspace.append(SourceMediaKind.video, buffer);
      buffer[0] = 99;
      await saving;
      expect(await workspace.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
      ]);
    },
  );

  test(
    'cancel requires an inactive owned task and preserves other tasks',
    () async {
      final parent = await Directory(
        '.dart_tool/video-save-tests',
      ).create(recursive: true);
      final root = await parent.createTemp('cancel-');
      addTearDown(() => root.delete(recursive: true));
      final choice = VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          catalog(),
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      );
      final binding = VideoSaveBinding(
        taskId: 'task-1',
        principalHash: 'a' * 64,
        selection: choice,
      );
      final other = VideoSaveBinding(
        taskId: 'task-2',
        principalHash: 'a' * 64,
        selection: choice,
      );
      final object = VideoSaveObject(
        length: 8,
        initializationSha256: 'b' * 64,
        indexSha256: 'c' * 64,
        etag: '"original"',
        validatorScopeSha256: 'd' * 64,
      );
      final first = await VideoSaveWorkspace.open(
        root,
        binding,
        isCurrent: () => true,
      );
      await first.bindTrack(SourceMediaKind.video, object);
      await first.append(SourceMediaKind.video, Uint8List.fromList([1, 2, 3]));
      await expectLater(
        VideoSaveWorkspace.removeOwned(root, binding),
        throwsA(
          isA<VideoSaveWorkspaceException>().having(
            (error) => error.code,
            'code',
            'busy',
          ),
        ),
      );
      final directory = first.directory;
      await first.close();
      final second = await VideoSaveWorkspace.open(
        root,
        other,
        isCurrent: () => true,
      );
      await second.bindTrack(SourceMediaKind.video, object);
      await second.append(SourceMediaKind.video, Uint8List.fromList([7, 8]));
      final retained = second.file(SourceMediaKind.video);
      await second.close();
      await expectLater(
        VideoSaveWorkspace.removeOwned(
          root,
          VideoSaveBinding.fromPrivateJson({
            ...binding.toPrivateJson(),
            'principalHash': 'd' * 64,
          }),
        ),
        throwsA(
          isA<VideoSaveWorkspaceException>().having(
            (error) => error.code,
            'code',
            'owner_changed',
          ),
        ),
      );
      expect(await VideoSaveWorkspace.removeOwned(root, binding), isTrue);
      expect(await directory.exists(), isFalse);
      expect(await retained.readAsBytes(), [7, 8]);
    },
  );

  test(
    'restart discards only the uncommitted tail of a matching track',
    () async {
      final parent = await Directory(
        '.dart_tool/video-save-tests',
      ).create(recursive: true);
      final root = await parent.createTemp('tail-');
      addTearDown(() => root.delete(recursive: true));
      final choice = VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          catalog(),
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      );
      final binding = VideoSaveBinding(
        taskId: 'task-1',
        principalHash: 'a' * 64,
        selection: choice,
      );
      final object = VideoSaveObject(
        length: 8,
        initializationSha256: 'b' * 64,
        indexSha256: 'c' * 64,
        etag: '"original"',
        validatorScopeSha256: 'd' * 64,
      );
      final first = await VideoSaveWorkspace.open(
        root,
        binding,
        isCurrent: () => true,
      );
      await first.bindTrack(SourceMediaKind.video, object);
      await first.append(SourceMediaKind.video, Uint8List.fromList([1, 2, 3]));
      final track = first.file(SourceMediaKind.video);
      await first.close();
      await track.writeAsBytes([99, 98], mode: FileMode.append, flush: true);
      final resumed = await VideoSaveWorkspace.open(
        root,
        binding,
        isCurrent: () => true,
      );
      addTearDown(resumed.close);
      expect(await resumed.bindTrack(SourceMediaKind.video, object), 3);
      expect(await track.readAsBytes(), [1, 2, 3]);
    },
  );

  test(
    'committed track bytes resume only in the original private binding',
    () async {
      final parent = await Directory(
        '.dart_tool/video-save-tests',
      ).create(recursive: true);
      final root = await parent.createTemp('workspace-');
      addTearDown(() => root.delete(recursive: true));
      final choice = VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          catalog(),
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      );
      final binding = VideoSaveBinding(
        taskId: 'task-1',
        principalHash: 'a' * 64,
        selection: choice,
      );
      final object = VideoSaveObject(
        length: 8,
        initializationSha256: 'b' * 64,
        indexSha256: 'c' * 64,
        etag: '"original"',
        validatorScopeSha256: 'd' * 64,
      );
      final first = await VideoSaveWorkspace.open(
        root,
        binding,
        isCurrent: () => true,
      );
      expect(await first.bindTrack(SourceMediaKind.video, object), 0);
      await first.append(SourceMediaKind.video, Uint8List.fromList([1, 2, 3]));
      final track = first.file(SourceMediaKind.video);
      await first.close();

      final resumed = await VideoSaveWorkspace.open(
        root,
        binding,
        isCurrent: () => true,
      );
      expect(await resumed.bindTrack(SourceMediaKind.video, object), 3);
      expect(await resumed.file(SourceMediaKind.video).readAsBytes(), [
        1,
        2,
        3,
      ]);
      await resumed.close();
      await expectLater(
        VideoSaveWorkspace.open(
          root,
          VideoSaveBinding.fromPrivateJson({
            ...binding.toPrivateJson(),
            'principalHash': 'd' * 64,
          }),
          isCurrent: () => true,
        ),
        throwsA(
          isA<VideoSaveWorkspaceException>().having(
            (error) => error.code,
            'code',
            'owner_changed',
          ),
        ),
      );
      expect(await track.readAsBytes(), [1, 2, 3]);
    },
  );
}

class _WorkspaceCase {
  _WorkspaceCase(this.root, this.binding, this.object);
  final Directory root;
  final VideoSaveBinding binding;
  final VideoSaveObject object;

  static Future<_WorkspaceCase> create({int length = 8}) async {
    final parent = await Directory(
      '.dart_tool/video-save-tests',
    ).create(recursive: true);
    final root = await parent.createTemp('workspace-');
    addTearDown(() => root.delete(recursive: true));
    return _WorkspaceCase(
      root,
      VideoSaveBinding(
        taskId: 'task-1',
        principalHash: 'a' * 64,
        selection: VideoSaveSelection.fromSelection(
          SourceMediaSelection.choose(
            catalog(),
            videoId: 'video-80',
            audioId: 'audio-high',
          ),
        ),
      ),
      VideoSaveObject(
        length: length,
        initializationSha256: 'b' * 64,
        indexSha256: 'c' * 64,
        etag: '"original"',
        validatorScopeSha256: 'd' * 64,
      ),
    );
  }

  Future<VideoSaveWorkspace> open({bool Function()? isCurrent}) =>
      VideoSaveWorkspace.open(
        root,
        binding,
        isCurrent: isCurrent ?? () => true,
      );

  Future<File> seed() async {
    final workspace = await open();
    try {
      await workspace.bindTrack(SourceMediaKind.video, object);
      await workspace.append(
        SourceMediaKind.video,
        Uint8List.fromList([1, 2, 3]),
      );
      return workspace.file(SourceMediaKind.video);
    } finally {
      await workspace.close();
    }
  }
}

VideoSaveObject _renewed(VideoSaveObject object) => VideoSaveObject(
  length: object.length,
  initializationSha256: object.initializationSha256,
  indexSha256: object.indexSha256,
  etag: '"renewed"',
  validatorScopeSha256: 'e' * 64,
);

Matcher workspaceError(String code) => throwsA(
  isA<VideoSaveWorkspaceException>().having(
    (error) => error.code,
    'code',
    code,
  ),
);
