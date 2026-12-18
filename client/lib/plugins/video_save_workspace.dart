import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../core/local_write_queue.dart';
import 'video_save_selection.dart';
import 'host_native_process_identity.dart';

class VideoSaveWorkspaceException implements Exception {
  const VideoSaveWorkspaceException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveWorkspaceException($code)';
}

Future<String> _readVideoOwnedText(
  File file,
  int maxBytes, {
  void Function()? checkCurrent,
}) async {
  checkCurrent?.call();
  final bytes = <int>[];
  await for (final chunk in file.openRead(0, maxBytes + 1)) {
    checkCurrent?.call();
    if (chunk.length > maxBytes - bytes.length) {
      throw const VideoSaveWorkspaceException('invalid_checkpoint');
    }
    bytes.addAll(chunk);
  }
  checkCurrent?.call();
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw const VideoSaveWorkspaceException('invalid_checkpoint');
  }
}

/// Private ownership; this digest must never become a public download grant.
class VideoSaveBinding {
  factory VideoSaveBinding({
    required String taskId,
    required String principalHash,
    required VideoSaveSelection selection,
  }) {
    final random = Random.secure();
    final executionId = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return VideoSaveBinding._(
      taskId: taskId,
      principalHash: principalHash,
      selection: selection,
      executionId: executionId,
    );
  }

  /// Read only from the host's private job journal, never settings/import data.
  /// Public references and even a matching principal cannot recreate this ID.
  factory VideoSaveBinding.fromPrivateJson(Map<String, dynamic> json) {
    if (json.length != 5 ||
        json['schema'] != 1 ||
        json['taskId'] is! String ||
        json['principalHash'] is! String ||
        json['executionId'] is! String ||
        json['selection'] is! Map) {
      throw const FormatException('Invalid private video save owner');
    }
    return VideoSaveBinding._(
      taskId: json['taskId'],
      principalHash: json['principalHash'],
      selection: VideoSaveSelection.fromJson(jsonMap(json['selection'])),
      executionId: json['executionId'],
    );
  }

  VideoSaveBinding._({
    required this.taskId,
    required this.principalHash,
    required this.selection,
    required this.executionId,
  }) {
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,128}$').hasMatch(taskId) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(principalHash) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(executionId)) {
      throw const FormatException('Invalid video save owner');
    }
  }
  final String taskId, principalHash, executionId;
  final VideoSaveSelection selection;
  Map<String, dynamic> toPrivateJson() => {
    'schema': 1,
    'taskId': taskId,
    'principalHash': principalHash,
    'executionId': executionId,
    'selection': selection.toJson(),
  };
  String get _directoryName =>
      sha256.convert(utf8.encode(executionId)).toString();
  String get digest => sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'task': taskId,
            'principal': principalHash,
            'execution': executionId,
            'selection': selection.toJson(),
          }),
        ),
      )
      .toString();
}

/// Actual object evidence obtained under a fresh guarded source execution.
/// Addresses and credentials are deliberately absent. This is not DRM proof.
class VideoSaveObject {
  VideoSaveObject({
    required this.length,
    required this.initializationSha256,
    required this.indexSha256,
    this.etag,
    this.validatorScopeSha256,
  }) {
    if (length <= 0 ||
        length > 9007199254740991 ||
        ![
          initializationSha256,
          indexSha256,
          if (validatorScopeSha256 != null) validatorScopeSha256!,
        ].every((value) => RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) ||
        etag != null &&
            !RegExp(r'^(?:W/)?"[\x21\x23-\x7e]{1,510}"$').hasMatch(etag!)) {
      throw const FormatException('Invalid video object fingerprint');
    }
  }
  factory VideoSaveObject.fromJson(Map<String, dynamic> json) {
    if (json.length != 4 + (json.containsKey('validatorScopeSha256') ? 1 : 0) ||
        json['length'] is! int ||
        json['initializationSha256'] is! String ||
        json['indexSha256'] is! String ||
        !json.containsKey('etag') ||
        json['etag'] != null && json['etag'] is! String ||
        json['validatorScopeSha256'] != null &&
            json['validatorScopeSha256'] is! String) {
      throw const FormatException('Invalid video object checkpoint');
    }
    return VideoSaveObject(
      length: json['length'],
      initializationSha256: json['initializationSha256'],
      indexSha256: json['indexSha256'],
      etag: json['etag'],
      validatorScopeSha256: json['validatorScopeSha256'],
    );
  }
  final int length;
  final String initializationSha256, indexSha256;
  final String? etag;
  // The controlled transfer must derive this from its actual final authorized
  // resource and representation. ETags are not globally scoped content hashes.
  final String? validatorScopeSha256;
  bool get resumable =>
      validatorScopeSha256 != null && etag != null && !etag!.startsWith('W/');
  Map<String, dynamic> toJson() => {
    'length': length,
    'initializationSha256': initializationSha256,
    'indexSha256': indexSha256,
    'etag': etag,
    if (validatorScopeSha256 != null)
      'validatorScopeSha256': validatorScopeSha256,
  };
}

/// Host-only attribution token. Capture/bind require the original source lease;
/// local recovery checks deliberately do not call a source authorization guard.
class VideoSaveNativeInspectionOwner {
  VideoSaveNativeInspectionOwner._(
    this._workspace,
    this.nativeProcessStamp,
    this._checkpoint,
  );
  final VideoSaveWorkspace _workspace;
  final String nativeProcessStamp, _checkpoint;
  static const maxPackets = 1048575,
      packetBytes = 512,
      metadataBytes = 4096,
      journalBytes = 2048;
  static bool allowedInput(String relative) =>
      {'video.part', 'audio.part'}.contains(relative) ||
      RegExp(r'^mux-[0-9a-f]{64}/partial\.(mp4|mkv)$').hasMatch(relative);
  static bool allowedReport(String name) =>
      RegExp(r'^native-inspection-[A-Za-z0-9_-]{1,64}$').hasMatch(name);

  Future<VideoSaveNativeInspectionBinding> bind({
    required Directory staging,
    required File input,
    required void Function() checkCurrent,
  }) => _workspace._run(checkCurrent, () async {
    await _workspace._guard();
    if (_workspace._expected != _checkpoint) {
      throw const VideoSaveWorkspaceException('checkpoint_changed');
    }
    final root = await staging.resolveSymbolicLinks();
    _workspace._check();
    if (root != _workspace.directory.path ||
        path.normalize(staging.absolute.path) != root) {
      throw const VideoSaveWorkspaceException('invalid_inspection_owner');
    }
    final raw = path.normalize(input.absolute.path);
    final type = await FileSystemEntity.type(raw, followLinks: false);
    _workspace._check();
    if (type != FileSystemEntityType.file) {
      throw const VideoSaveWorkspaceException('invalid_inspection_input');
    }
    final actual = await File(raw).resolveSymbolicLinks();
    _workspace._check();
    final relative = path
        .relative(actual, from: root)
        .replaceAll(path.separator, '/');
    if (actual != raw || !allowedInput(relative)) {
      throw const VideoSaveWorkspaceException('invalid_inspection_input');
    }
    await _workspace._guard();
    return VideoSaveNativeInspectionBinding._(this, relative);
  });
}

class VideoSaveNativeInspectionBinding {
  VideoSaveNativeInspectionBinding._(this._owner, this.inputRelativePath);
  final VideoSaveNativeInspectionOwner _owner;
  final String inputRelativePath;
  VideoSaveNativeInspectionScope forReport(Directory report) {
    final name = path.basename(report.path),
        root = _owner._workspace.directory.path;
    if (!VideoSaveNativeInspectionOwner.allowedReport(name) ||
        path.normalize(report.absolute.path) != path.join(root, name)) {
      throw const VideoSaveWorkspaceException('invalid_directory');
    }
    return VideoSaveNativeInspectionScope._(this, report);
  }
}

/// Read-only local validation. This token never proves producer exit or deletes
/// files; the owning inspector/cold-cleanup path must establish that separately.
class VideoSaveNativeInspectionScope {
  VideoSaveNativeInspectionScope._(this._binding, this.directory);
  final VideoSaveNativeInspectionBinding _binding;
  final Directory directory;
  Map<String, dynamic> toPrivateJson() {
    final owner = _binding._owner, workspace = owner._workspace;
    return {
      'executionId': workspace.binding.executionId,
      'bindingSha256': workspace.binding.digest,
      'nativeProcessStamp': owner.nativeProcessStamp,
      'workspacePathSha256': sha256
          .convert(utf8.encode(workspace.directory.path))
          .toString(),
      'inputRelativePath': _binding.inputRelativePath,
      'reportDirectoryName': path.basename(directory.path),
    };
  }

  Future<void> verifyForWrite(String? expectedJournal) =>
      _verify(expectedJournal, requireLease: true);
  Future<void> verifyForRemoval(String expectedJournal) =>
      _verify(expectedJournal, requireLease: false);
  Future<void> verifyEmptyForRemoval() => _verify(null, requireLease: false);
  void checkWriteLease() {
    final workspace = _binding._owner._workspace;
    if (workspace._closed ||
        !VideoSaveWorkspace._active.contains(workspace._key)) {
      throw const VideoSaveWorkspaceException('closed');
    }
  }

  Future<void> _verify(
    String? expectedJournal, {
    required bool requireLease,
  }) async {
    final owner = _binding._owner, workspace = owner._workspace;
    void guard() {
      if (requireLease) checkWriteLease();
    }

    Future<T> io<T>(Future<T> Function() action) async {
      guard();
      final result = await action();
      guard();
      return result;
    }

    Future<void> checkOwner() async {
      for (final dir in [workspace._root, workspace.directory, directory]) {
        final type = await io(
          () => FileSystemEntity.type(dir.path, followLinks: false),
        );
        final actual = await io(dir.resolveSymbolicLinks);
        if (type != FileSystemEntityType.directory || actual != dir.path) {
          throw const VideoSaveWorkspaceException('invalid_directory');
        }
      }
      final manifest = workspace._manifest;
      final type = await io(
        () => FileSystemEntity.type(manifest.path, followLinks: false),
      );
      if (type != FileSystemEntityType.file ||
          await io(manifest.length) > VideoSaveWorkspace._journalLimit ||
          await io(
                () => _readVideoOwnedText(
                  manifest,
                  VideoSaveWorkspace._journalLimit,
                  checkCurrent: guard,
                ),
              ) !=
              owner._checkpoint) {
        throw const VideoSaveWorkspaceException('checkpoint_changed');
      }
    }

    await checkOwner();
    if (requireLease) {
      final input = File(
        path.joinAll([
          workspace.directory.path,
          ..._binding.inputRelativePath.split('/'),
        ]),
      );
      if (await io(
                () => FileSystemEntity.type(input.path, followLinks: false),
              ) !=
              FileSystemEntityType.file ||
          await io(input.resolveSymbolicLinks) != input.path) {
        throw const VideoSaveWorkspaceException('invalid_inspection_input');
      }
    }
    var count = 0, hasState = false;
    guard();
    await for (final child in directory.list(followLinks: false)) {
      guard();
      if (++count > 3 ||
          !{
            'state.json',
            'stream.txt',
            'packets.txt',
          }.contains(path.basename(child.path)) ||
          await io(
                () => FileSystemEntity.type(child.path, followLinks: false),
              ) !=
              FileSystemEntityType.file ||
          await io(child.resolveSymbolicLinks) != child.path ||
          expectedJournal == null) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
      if (path.basename(child.path) == 'state.json') {
        hasState = true;
        final state = File(child.path);
        if (await io(state.length) >
                VideoSaveNativeInspectionOwner.journalBytes ||
            await io(
                  () => _readVideoOwnedText(
                    state,
                    VideoSaveNativeInspectionOwner.journalBytes,
                    checkCurrent: guard,
                  ),
                ) !=
                expectedJournal) {
          throw const VideoSaveWorkspaceException(
            'inspection_checkpoint_changed',
          );
        }
      }
    }
    guard();
    if (expectedJournal != null && !hasState) {
      throw const VideoSaveWorkspaceException('inspection_checkpoint_changed');
    }
    await checkOwner();
  }
}

class _VideoCleanupSnapshot {
  final files = <String, FileStat>{}, directories = <String, FileStat>{};
  final inspectionStates = <String, String>{};
  final processStamps = <String>{};
  bool same(_VideoCleanupSnapshot other) {
    bool entries(Map<String, FileStat> a, Map<String, FileStat> b) =>
        a.length == b.length &&
        a.entries.every(
          (entry) =>
              b.containsKey(entry.key) && sameStat(entry.value, b[entry.key]!),
        );
    return entries(files, other.files) &&
        entries(directories, other.directories) &&
        inspectionStates.length == other.inspectionStates.length &&
        inspectionStates.entries.every(
          (entry) => other.inspectionStates[entry.key] == entry.value,
        );
  }

  static bool sameStat(FileStat a, FileStat b) =>
      a.type == b.type &&
      a.size == b.size &&
      a.mode == b.mode &&
      a.modified == b.modified &&
      a.changed == b.changed;
}

class _OwnedInspectionRecord {
  _OwnedInspectionRecord(
    this.files,
    this.statePath,
    this.encoded,
    this.processStamp,
  );
  final Map<String, FileStat> files;
  final String statePath, encoded, processStamp;
}

Future<_OwnedInspectionRecord> _readOwnedInspection(
  Directory task,
  Directory report, {
  String? expectedExecutionId,
  required String expectedBindingSha256,
  void Function()? checkCurrent,
}) async {
  Future<T> io<T>(Future<T> Function() action) async {
    checkCurrent?.call();
    final value = await action();
    checkCurrent?.call();
    return value;
  }

  final name = path.basename(report.path);
  if (!VideoSaveNativeInspectionOwner.allowedReport(name) ||
      path.dirname(report.path) != task.path ||
      await io(() => FileSystemEntity.type(report.path, followLinks: false)) !=
          FileSystemEntityType.directory ||
      await io(report.resolveSymbolicLinks) != report.path) {
    throw const VideoSaveWorkspaceException('unowned_files');
  }
  final children = <String, FileStat>{};
  var count = 0;
  checkCurrent?.call();
  await for (final child in report.list(followLinks: false)) {
    checkCurrent?.call();
    if (++count > 3 ||
        !{
          'state.json',
          'stream.txt',
          'packets.txt',
        }.contains(path.basename(child.path)) ||
        await io(() => FileSystemEntity.type(child.path, followLinks: false)) !=
            FileSystemEntityType.file ||
        await io(child.resolveSymbolicLinks) != child.path) {
      throw const VideoSaveWorkspaceException('unowned_files');
    }
    children[child.path] = await io(child.stat);
  }
  checkCurrent?.call();
  late String processStamp;
  final statePath = path.join(report.path, 'state.json'),
      stateStat = children[path.join(report.path, 'state.json')];
  if (stateStat == null ||
      stateStat.size < 1 ||
      stateStat.size > VideoSaveNativeInspectionOwner.journalBytes) {
    throw const VideoSaveWorkspaceException('invalid_inspection_checkpoint');
  }
  final state = await _readVideoOwnedText(
    File(statePath),
    VideoSaveNativeInspectionOwner.journalBytes,
    checkCurrent: checkCurrent,
  );
  try {
    final data = jsonMap(jsonDecode(state)), owner = jsonMap(data['owner']);
    if (jsonEncode(data) != state ||
        data['schema'] is! int ||
        data['schema'] != 2 ||
        data.length != (data.containsKey('sessionId') ? 7 : 6) ||
        owner.length != 6 ||
        !{
          'owned',
          'waiting_native',
          'starting',
          'running',
          'native_completed',
          'native_not_submitted',
          'native_outcome_unknown',
        }.contains(data['phase']) ||
        !{'video', 'audio'}.contains(data['role']) ||
        data['expectedPackets'] is! int ||
        data['producerMaxBytes'] is! int ||
        data['expectedPackets'] < 1 ||
        data['expectedPackets'] > VideoSaveNativeInspectionOwner.maxPackets ||
        data['producerMaxBytes'] !=
            VideoSaveNativeInspectionOwner.metadataBytes +
                (data['expectedPackets'] + 1) *
                    VideoSaveNativeInspectionOwner.packetBytes ||
        data.containsKey('sessionId') &&
            (data['sessionId'] is! int ||
                data['sessionId'] < 1 ||
                data['sessionId'] > 9007199254740991) ||
        owner['executionId'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(owner['executionId']) ||
        expectedExecutionId != null &&
            owner['executionId'] != expectedExecutionId ||
        sha256.convert(utf8.encode(owner['executionId'])).toString() !=
            path.basename(task.path) ||
        owner['bindingSha256'] != expectedBindingSha256 ||
        owner['workspacePathSha256'] !=
            sha256.convert(utf8.encode(task.path)).toString() ||
        owner['reportDirectoryName'] != name ||
        owner['inputRelativePath'] is! String ||
        !VideoSaveNativeInspectionOwner.allowedInput(
          owner['inputRelativePath'],
        ) ||
        owner['nativeProcessStamp'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(owner['nativeProcessStamp'])) {
      throw const FormatException('Invalid inspection ownership');
    }
    final packetBound =
        (data['expectedPackets'] + 1) *
        VideoSaveNativeInspectionOwner.packetBytes;
    for (final child in children.entries) {
      final leaf = path.basename(child.key);
      final bound = leaf == 'state.json'
          ? VideoSaveNativeInspectionOwner.journalBytes
          : leaf == 'stream.txt'
          ? VideoSaveNativeInspectionOwner.metadataBytes
          : packetBound;
      if (child.value.size < 0 || child.value.size > bound) {
        throw const FormatException('Invalid report bounds');
      }
    }
    processStamp = owner['nativeProcessStamp'];
  } on FormatException {
    throw const VideoSaveWorkspaceException('invalid_inspection_checkpoint');
  } on TypeError {
    throw const VideoSaveWorkspaceException('invalid_inspection_checkpoint');
  }

  checkCurrent?.call();
  return _OwnedInspectionRecord(children, statePath, state, processStamp);
}

/// Owned private tracks only. The queue retains this workspace when paused;
/// controlled transfer, staging budgets, file verification and publication are
/// separate responsibilities. No plugin receives these paths or filesystem API.
class VideoSaveWorkspace {
  VideoSaveWorkspace._(
    this._root,
    this.directory,
    this._key,
    this.binding,
    this.isCurrent,
  );
  static final _active = <String>{};
  static const _journalLimit = 64 * 1024;
  final Directory _root;
  final Directory directory;
  final String _key;
  final VideoSaveBinding binding;
  final bool Function() isCurrent;
  final _writes = LocalWriteQueue();
  bool _closed = false;
  void Function()? _operationCheck;
  String? _expected;
  Map<String, dynamic> _journal = {};
  final _bound = <String>{};
  final _transfers = <VideoSaveTrackTransfer>{};
  final _trackTransfers = <String, VideoSaveTrackTransfer>{};
  bool _closeSettled = false;
  File get _manifest => File(path.join(directory.path, 'checkpoint.json'));

  static String _leaseKey(Directory task) =>
      Platform.isWindows ? task.path.toLowerCase() : task.path;

  static Map<String, dynamic> _decodeCheckpoint(String encoded) {
    try {
      final data = jsonMap(jsonDecode(encoded));
      if (data['schema'] != 1 ||
          data.length != 3 ||
          data['tracks'] is! Map ||
          data['owner'] is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(data['owner'])) {
        throw const VideoSaveWorkspaceException('invalid_checkpoint');
      }
      for (final entry in jsonMap(data['tracks']).entries) {
        if (!{'video', 'audio'}.contains(entry.key) || entry.value is! Map) {
          throw const VideoSaveWorkspaceException('invalid_checkpoint');
        }
        final track = jsonMap(entry.value);
        final object = VideoSaveObject.fromJson(jsonMap(track['object']));
        if (track.length != 2 ||
            track['received'] is! int ||
            track['received'] < 0 ||
            track['received'] > object.length) {
          throw const VideoSaveWorkspaceException('invalid_checkpoint');
        }
      }
      return data;
    } on FormatException {
      throw const VideoSaveWorkspaceException('invalid_checkpoint');
    } on TypeError {
      throw const VideoSaveWorkspaceException('invalid_checkpoint');
    }
  }

  static Future<Directory?> _resolveRoot(
    Directory root, {
    required bool create,
  }) async {
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (!create) {
        return null;
      }
      await root.create(recursive: true);
    }
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const VideoSaveWorkspaceException('invalid_directory');
    }
    return Directory(await root.resolveSymbolicLinks());
  }

  /// Read-only startup fence across this private video root. Run once when the
  /// queue's resource lifetime opens, before any new native producer starts.
  /// It needs no account credentials and never removes or adopts a report.
  static Future<void> verifyNoCurrentNativeInspectionsInRoot(
    Directory root, {
    required void Function() checkCurrent,
  }) async {
    Future<T> io<T>(Future<T> Function() action) async {
      checkCurrent();
      final value = await action();
      checkCurrent();
      return value;
    }

    final type = await io(
      () => FileSystemEntity.type(root.path, followLinks: false),
    );
    if (type == FileSystemEntityType.notFound) return;
    final normalized = path.normalize(root.absolute.path);
    Future<void> rootGuard() async {
      if (await io(
                () => FileSystemEntity.type(normalized, followLinks: false),
              ) !=
              FileSystemEntityType.directory ||
          await io(() => Directory(normalized).resolveSymbolicLinks()) !=
              normalized) {
        throw const VideoSaveWorkspaceException('invalid_directory');
      }
    }

    await rootGuard();
    final actual = await io(HostNativeProcessIdentity.read);
    var entries = 0;
    void node() {
      checkCurrent();
      if (++entries > 65536) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
    }

    Future<void> regular(FileSystemEntity file) async {
      if (await io(
                () => FileSystemEntity.type(file.path, followLinks: false),
              ) !=
              FileSystemEntityType.file ||
          await io(file.resolveSymbolicLinks) != file.path) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
    }

    await for (final item in Directory(normalized).list(followLinks: false)) {
      node();
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(path.basename(item.path)) ||
          await io(
                () => FileSystemEntity.type(item.path, followLinks: false),
              ) !=
              FileSystemEntityType.directory ||
          await io(item.resolveSymbolicLinks) != item.path) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
      final task = Directory(item.path),
          manifest = File(path.join(item.path, 'checkpoint.json'));
      await regular(manifest);
      final encoded = await io(
        () => _readVideoOwnedText(
          manifest,
          _journalLimit,
          checkCurrent: checkCurrent,
        ),
      );
      final checkpoint = _decodeCheckpoint(encoded);
      var taskEntries = 0;
      await for (final child in task.list(followLinks: false)) {
        node();
        if (++taskEntries > 1024) {
          throw const VideoSaveWorkspaceException('unowned_files');
        }
        final name = path.basename(child.path),
            type = await io(
              () => FileSystemEntity.type(child.path, followLinks: false),
            );
        if ({
          'checkpoint.json',
          'checkpoint.tmp',
          'video.part',
          'audio.part',
        }.contains(name)) {
          await regular(child);
          continue;
        }
        if (name.startsWith('native-inspection-')) {
          final record = await _readOwnedInspection(
            task,
            Directory(child.path),
            expectedBindingSha256: checkpoint['owner'],
            checkCurrent: checkCurrent,
          );
          for (var i = 0; i < record.files.length; i++) {
            node();
          }
          if (record.processStamp == actual.stamp) {
            throw const VideoSaveWorkspaceException('native_process_unchanged');
          }
          continue;
        }
        if (type != FileSystemEntityType.directory ||
            !RegExp(r'^mux-[A-Za-z0-9_-]{1,64}$').hasMatch(name) ||
            await io(child.resolveSymbolicLinks) != child.path) {
          throw const VideoSaveWorkspaceException('unowned_files');
        }
        var muxEntries = 0;
        await for (final output in Directory(
          child.path,
        ).list(followLinks: false)) {
          node();
          if (++muxEntries > 4 ||
              !{
                'partial.mp4',
                'partial.mkv',
                'complete.mp4',
                'complete.mkv',
              }.contains(path.basename(output.path))) {
            throw const VideoSaveWorkspaceException('unowned_files');
          }
          await regular(output);
        }
        checkCurrent();
      }
      await regular(manifest);
      if (await io(
                () => _readVideoOwnedText(
                  manifest,
                  _journalLimit,
                  checkCurrent: checkCurrent,
                ),
              ) !=
              encoded ||
          await io(task.resolveSymbolicLinks) != task.path) {
        throw const VideoSaveWorkspaceException('checkpoint_changed');
      }
      await rootGuard();
    }
    await rootGuard();
  }

  /// Local cancellation is independent of login. It needs the original private
  /// owner binding and never opens a track or grants a source operation. The
  /// caller must settle transfer/native work and release its lease first.
  static Future<bool> removeOwned(
    Directory root,
    VideoSaveBinding binding,
  ) async {
    final resolved = await _resolveRoot(root, create: false);
    if (resolved == null) return false;
    final task = Directory(path.join(resolved.path, binding._directoryName));
    final key = _leaseKey(task);
    if (!_active.add(key)) {
      throw const VideoSaveWorkspaceException('busy');
    }
    try {
      Future<void> checkDirectory() async {
        if (await FileSystemEntity.type(task.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw const VideoSaveWorkspaceException('invalid_directory');
        }
        final actual = await task.resolveSymbolicLinks();
        if (!path.isWithin(resolved.path, actual) ||
            !path.equals(path.dirname(actual), resolved.path)) {
          throw const VideoSaveWorkspaceException('invalid_directory');
        }
      }

      if (await FileSystemEntity.type(task.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return false;
      }
      await checkDirectory();
      if (await task.list(followLinks: false).isEmpty) {
        await task.delete();
        return true;
      }
      final manifest = File(path.join(task.path, 'checkpoint.json'));
      if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await manifest.length() > _journalLimit) {
        throw const VideoSaveWorkspaceException('invalid_checkpoint');
      }
      final encoded = await _readVideoOwnedText(manifest, _journalLimit);
      final saved = _decodeCheckpoint(encoded);
      if (saved['owner'] != binding.digest) {
        throw const VideoSaveWorkspaceException('owner_changed');
      }
      Future<void> checkOwner() async {
        await checkDirectory();
        if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
                FileSystemEntityType.file ||
            await manifest.length() > _journalLimit ||
            await _readVideoOwnedText(manifest, _journalLimit) != encoded) {
          throw const VideoSaveWorkspaceException('checkpoint_changed');
        }
      }

      Future<_VideoCleanupSnapshot> collect() async {
        await checkOwner();
        final result = _VideoCleanupSnapshot();
        var count = 0;
        Future<FileStat> fileStat(FileSystemEntity file) async {
          if (await FileSystemEntity.type(file.path, followLinks: false) !=
                  FileSystemEntityType.file ||
              await file.resolveSymbolicLinks() != file.path) {
            throw const VideoSaveWorkspaceException('unowned_files');
          }
          return file.stat();
        }

        await for (final item in task.list(followLinks: false)) {
          if (++count > 1024) {
            throw const VideoSaveWorkspaceException('unowned_files');
          }
          final name = path.basename(item.path),
              type = await FileSystemEntity.type(item.path, followLinks: false);
          if (type == FileSystemEntityType.file &&
              {
                'video.part',
                'audio.part',
                'checkpoint.json',
                'checkpoint.tmp',
              }.contains(name)) {
            final stat = await fileStat(item);
            if (name != 'checkpoint.json') result.files[item.path] = stat;
            continue;
          }
          final inspection = VideoSaveNativeInspectionOwner.allowedReport(name);
          if (type != FileSystemEntityType.directory ||
              !(inspection ||
                  RegExp(r'^mux-[a-zA-Z0-9_-]{1,64}$').hasMatch(name)) ||
              await item.resolveSymbolicLinks() != item.path ||
              path.dirname(item.path) != task.path) {
            throw const VideoSaveWorkspaceException('unowned_files');
          }
          final directory = Directory(item.path);
          if (inspection) {
            final record = await _readOwnedInspection(
              task,
              directory,
              expectedExecutionId: binding.executionId,
              expectedBindingSha256: binding.digest,
            );
            result.files.addAll(record.files);
            result.processStamps.add(record.processStamp);
            result.inspectionStates[record.statePath] = record.encoded;
            result.directories[directory.path] = await directory.stat();
            continue;
          }
          final children = <String, FileStat>{};
          var childCount = 0;
          await for (final child in directory.list(followLinks: false)) {
            final childName = path.basename(child.path);
            if (++childCount > 4 ||
                !{
                  'partial.mp4',
                  'partial.mkv',
                  'complete.mp4',
                  'complete.mkv',
                }.contains(childName)) {
              throw const VideoSaveWorkspaceException('unowned_files');
            }
            children[child.path] = await fileStat(child);
          }
          result.files.addAll(children);
          result.directories[directory.path] = await directory.stat();
        }
        await checkOwner();
        return result;
      }

      final before = await collect();
      if (before.processStamps.isNotEmpty) {
        final actual = await HostNativeProcessIdentity.read();
        if (before.processStamps.contains(actual.stamp)) {
          throw const VideoSaveWorkspaceException('native_process_unchanged');
        }
      }
      final after = await collect();
      if (!before.same(after)) {
        throw const VideoSaveWorkspaceException('cleanup_changed');
      }
      // Complete-set preflight twice before deleting anything. Retain inner
      // state receipts after their payload and the outer checkpoint last.
      final paths = [
        ...before.files.keys.where(
          (file) => !before.inspectionStates.containsKey(file),
        ),
        ...before.inspectionStates.keys,
      ];
      for (final target in paths) {
        final file = File(target);
        await checkOwner();
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
                FileSystemEntityType.file ||
            await file.resolveSymbolicLinks() != file.path ||
            !_VideoCleanupSnapshot.sameStat(
              before.files[target]!,
              await file.stat(),
            ) ||
            before.inspectionStates.containsKey(target) &&
                await _readVideoOwnedText(
                      file,
                      VideoSaveNativeInspectionOwner.journalBytes,
                    ) !=
                    before.inspectionStates[target]) {
          throw const VideoSaveWorkspaceException('unowned_files');
        }
        await file.delete();
      }
      for (final target in before.directories.keys) {
        final directory = Directory(target);
        await checkOwner();
        if (await FileSystemEntity.type(directory.path, followLinks: false) !=
                FileSystemEntityType.directory ||
            await directory.resolveSymbolicLinks() != directory.path ||
            !await directory.list(followLinks: false).isEmpty) {
          throw const VideoSaveWorkspaceException('invalid_directory');
        }
        await directory.delete();
      }
      await checkOwner();
      await manifest.delete();
      await task.delete();
      return true;
    } finally {
      _active.remove(key);
    }
  }

  static Future<VideoSaveWorkspace> open(
    Directory root,
    VideoSaveBinding binding, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) {
      throw const VideoSaveWorkspaceException('auth_changed');
    }
    final resolved = (await _resolveRoot(root, create: true))!;
    final task = Directory(path.join(resolved.path, binding._directoryName));
    final key = _leaseKey(task);
    if (!_active.add(key)) {
      throw const VideoSaveWorkspaceException('busy');
    }
    final workspace = VideoSaveWorkspace._(
      resolved,
      task,
      key,
      binding,
      isCurrent,
    );
    try {
      final taskType = await FileSystemEntity.type(
        task.path,
        followLinks: false,
      );
      if (taskType == FileSystemEntityType.notFound) {
        await task.create();
      }
      await workspace._checkDirectory();
      final manifestType = await FileSystemEntity.type(
        workspace._manifest.path,
        followLinks: false,
      );
      if (manifestType == FileSystemEntityType.notFound) {
        if (await task.list(followLinks: false).isEmpty != true) {
          throw const VideoSaveWorkspaceException('unowned_files');
        }
        await workspace._save({
          'schema': 1,
          'owner': binding.digest,
          'tracks': <String, dynamic>{},
        });
      } else {
        if (manifestType != FileSystemEntityType.file ||
            await workspace._manifest.length() > _journalLimit) {
          throw const VideoSaveWorkspaceException('invalid_checkpoint');
        }
        final encoded = await workspace._manifest.readAsString();
        final data = _decodeCheckpoint(encoded);
        if (data['owner'] != binding.digest) {
          throw const VideoSaveWorkspaceException('owner_changed');
        }
        workspace._journal = data;
        workspace._expected = encoded;
        await workspace._guard();
      }
      return workspace;
    } catch (_) {
      _active.remove(key);
      rethrow;
    }
  }

  void _check() {
    if (_closed) {
      throw const VideoSaveWorkspaceException('closed');
    }
    if (!isCurrent()) {
      throw const VideoSaveWorkspaceException('auth_changed');
    }
    _operationCheck?.call();
  }

  // The controlled source execution can narrow the workspace's lifetime for
  // one serialized operation, including checks inside awaited journal writes.
  Future<T> _run<T>(
    void Function()? checkCurrent,
    Future<T> Function() action,
  ) => _writes.run(() async {
    _operationCheck = checkCurrent;
    try {
      _check();
      final value = await action();
      _check();
      return value;
    } finally {
      _operationCheck = null;
    }
  });

  Future<void> _checkDirectory() async {
    _check();
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    _check();
    if (type != FileSystemEntityType.directory) {
      throw const VideoSaveWorkspaceException('invalid_directory');
    }
    final resolved = await directory.resolveSymbolicLinks();
    _check();
    if (!path.isWithin(_root.path, resolved) ||
        !path.equals(path.dirname(resolved), _root.path)) {
      throw const VideoSaveWorkspaceException('invalid_directory');
    }
    _check();
  }

  Future<void> _guard() async {
    await _checkDirectory();
    _check();
    final type = await FileSystemEntity.type(
      _manifest.path,
      followLinks: false,
    );
    _check();
    if (_expected == null) {
      if (type != FileSystemEntityType.notFound) {
        throw const VideoSaveWorkspaceException('checkpoint_changed');
      }
    } else {
      if (type != FileSystemEntityType.file) {
        throw const VideoSaveWorkspaceException('checkpoint_changed');
      }
      final length = await _manifest.length();
      _check();
      if (length > _journalLimit) {
        throw const VideoSaveWorkspaceException('checkpoint_changed');
      }
      final encoded = await _manifest.readAsString();
      _check();
      if (encoded != _expected) {
        throw const VideoSaveWorkspaceException('checkpoint_changed');
      }
    }
    _check();
  }

  Future<void> _save(Map<String, dynamic> value) async {
    final encoded = jsonEncode(value);
    if (utf8.encode(encoded).length > _journalLimit) {
      throw const VideoSaveWorkspaceException('invalid_checkpoint');
    }
    await _guard();
    final temporary = File(path.join(directory.path, 'checkpoint.tmp'));
    final type = await FileSystemEntity.type(
      temporary.path,
      followLinks: false,
    );
    _check();
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const VideoSaveWorkspaceException('invalid_checkpoint');
    }
    await temporary.writeAsString(encoded, flush: true);
    _check();
    await _guard();
    await temporary.rename(_manifest.path);
    _expected = encoded;
    _journal = value;
    _check();
  }

  String _track(SourceMediaKind kind) {
    if (kind != SourceMediaKind.video && kind != SourceMediaKind.audio ||
        kind == SourceMediaKind.audio && binding.selection.audio == null) {
      throw const VideoSaveWorkspaceException('invalid_track');
    }
    return kind.name;
  }

  File file(SourceMediaKind kind) =>
      File(path.join(directory.path, '${_track(kind)}.part'));

  /// Read-only ownership/lifetime check for a host native output request.
  /// This establishes neither source saving permission nor media completeness.
  Future<void> verifyForNativeOutput({required void Function() checkCurrent}) =>
      _run(checkCurrent, _guard);

  Future<VideoSaveNativeInspectionOwner> captureNativeInspectionOwner({
    required void Function() checkCurrent,
  }) => _run(checkCurrent, () async {
    await _guard();
    final actual = await HostNativeProcessIdentity.read();
    await _guard();
    return VideoSaveNativeInspectionOwner._(this, actual.stamp, _expected!);
  });

  /// Read-only warm-start fence. Phase labels and old Dart quiet leases do not
  /// prove a producer ended in this same native process.
  Future<void> verifyNoCurrentNativeInspections({
    required void Function() checkCurrent,
  }) => _run(checkCurrent, () async {
    await _guard();
    final actual = await HostNativeProcessIdentity.read();
    await _guard();
    var count = 0;
    await for (final item in directory.list(followLinks: false)) {
      _check();
      if (++count > 1024) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
      if (!path.basename(item.path).startsWith('native-inspection-')) continue;
      final record = await _readOwnedInspection(
        directory,
        Directory(item.path),
        expectedExecutionId: binding.executionId,
        expectedBindingSha256: binding.digest,
        checkCurrent: _check,
      );
      _check();
      if (record.processStamp == actual.stamp) {
        throw const VideoSaveWorkspaceException('native_process_unchanged');
      }
    }
    await _guard();
  });

  Future<int> bindTrack(
    SourceMediaKind kind,
    VideoSaveObject object, {
    void Function()? checkCurrent,
  }) => _run(checkCurrent, () async {
    await _guard();
    final key = _track(kind), tracks = jsonMap(_journal['tracks']);
    final old = jsonMap(tracks[key]);
    _replaceTransfer(key);
    final target = file(kind);
    var received = 0;
    if (old.isNotEmpty) {
      if (jsonEncode(old['object']) != jsonEncode(object.toJson())) {
        throw const VideoSaveWorkspaceException('object_changed');
      }
      received = old['received'] as int;
      if (received > 0 && !object.resumable) {
        throw const VideoSaveWorkspaceException('resume_unavailable');
      }
    } else {
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
      // Attribute the empty track before creating its file. A crash between
      // these steps can then resume without adopting an unowned file.
      await _save({
        ..._journal,
        'tracks': {
          ...tracks,
          key: {'object': object.toJson(), 'received': 0},
        },
      });
    }
    final type = await FileSystemEntity.type(target.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && received == 0) {
      await _guard();
      await target.create();
    } else if (type != FileSystemEntityType.file ||
        await target.length() < received) {
      throw const VideoSaveWorkspaceException('invalid_track_file');
    }
    if (await target.length() > received) {
      final output = await target.open(mode: FileMode.append);
      try {
        await _guard();
        await output.truncate(received);
        await output.flush();
      } finally {
        await output.close();
      }
    }
    await _guard();
    _bound.add(key);
    return received;
  });

  Future<void> append(
    SourceMediaKind kind,
    Uint8List bytes, {
    void Function()? checkCurrent,
  }) => _append(kind, bytes, checkCurrent: checkCurrent);

  Future<void> _append(
    SourceMediaKind kind,
    Uint8List bytes, {
    void Function()? checkCurrent,
    VideoSaveTrackTransfer? transfer,
  }) {
    if (bytes.isEmpty || bytes.length > 64 * 1024) {
      return Future.error(const VideoSaveWorkspaceException('invalid_chunk'));
    }
    // A streaming producer may recycle its buffer as soon as it hands it off.
    // Own only the bounded chunk before entering the asynchronous write queue.
    final chunk = Uint8List.fromList(bytes);
    return _run(checkCurrent, () async {
      await _guard();
      final key = _track(kind), tracks = jsonMap(_journal['tracks']);
      final track = jsonMap(tracks[key]);
      if (transfer == null && _trackTransfers.containsKey(key)) {
        throw const VideoSaveWorkspaceException('busy');
      }
      if (transfer != null) {
        await _guardTransfer(transfer);
        if (!transfer._committed) {
          throw const VideoSaveWorkspaceException('invalid_transfer');
        }
      }
      if (!_bound.contains(key)) {
        throw const VideoSaveWorkspaceException('invalid_chunk');
      }
      final object = VideoSaveObject.fromJson(jsonMap(track['object']));
      final received = track['received'] as int;
      if (received + chunk.length > object.length) {
        throw const VideoSaveWorkspaceException('object_length');
      }
      final target = file(kind);
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await target.length() != received) {
        throw const VideoSaveWorkspaceException('invalid_track_file');
      }
      final output = await target.open(mode: FileMode.append);
      try {
        await _guard();
        await output.writeFrom(chunk);
        await output.flush();
        await _guard();
        await _save({
          ..._journal,
          'tracks': {
            ...tracks,
            key: {...track, 'received': received + chunk.length},
          },
        });
        if (transfer != null) {
          transfer._checkpoint = jsonEncode({
            ...track,
            'received': received + chunk.length,
          });
        }
      } finally {
        await output.close();
      }
    });
  }

  Future<void> close() async {
    if (_closeSettled) {
      return;
    }
    _closed = true;
    await _writes.settled;
    final transfers = _transfers.toList();
    for (final transfer in transfers) {
      transfer._revoked = true;
    }
    for (final transfer in transfers) {
      await transfer._closeResources();
      await transfer._done?.future;
      _detachTransfer(transfer);
    }
    _active.remove(_key);
    _closeSettled = true;
  }

  void _replaceTransfer(String key) {
    final previous = _trackTransfers[key];
    if (previous != null && previous._started && !previous._resourcesClosed) {
      throw const VideoSaveWorkspaceException('busy');
    }
    if (previous != null) {
      previous._revoked = true;
      _trackTransfers.remove(key);
      _transfers.remove(previous);
    }
  }

  void _detachTransfer(VideoSaveTrackTransfer transfer) {
    _transfers.remove(transfer);
    if (identical(_trackTransfers[transfer._key], transfer)) {
      _trackTransfers.remove(transfer._key);
      // A failed/aborted stream must not leave authority for a different
      // producer to append its tail. New transfers or an explicit strict bind
      // must establish their own guarded context again.
      _bound.remove(transfer._key);
    }
  }

  /// Strict object identity, including the actual authorized scope and ETag.
  /// Unlike bindTrack, this transient transfer cannot append before comparing
  /// every retained byte against its single fresh full response.
  Future<VideoSaveTrackTransfer> prepareTrackTransfer(
    SourceMediaKind kind,
    VideoSaveObject object, {
    void Function()? checkCurrent,
  }) => _prepareTransfer(kind, object, false, checkCurrent);

  /// Host-only candidate path. Stable object fingerprints and the private
  /// owner stay fixed; a new strong validator/scope is committed only by the
  /// transfer's actual full-prefix comparison, never a caller-supplied verdict.
  Future<VideoSaveTrackTransfer> prepareTrackCandidate(
    SourceMediaKind kind,
    VideoSaveObject object, {
    void Function()? checkCurrent,
  }) => _prepareTransfer(kind, object, true, checkCurrent);

  Future<VideoSaveTrackTransfer> _prepareTransfer(
    SourceMediaKind kind,
    VideoSaveObject object,
    bool candidate,
    void Function()? checkCurrent,
  ) => _run(checkCurrent, () async {
    await _guard();
    final key = _track(kind), old = jsonMap(jsonMap(_journal['tracks'])[key]);
    var received = 0;
    if (old.isNotEmpty) {
      final saved = VideoSaveObject.fromJson(jsonMap(old['object']));
      final changed = jsonEncode(old['object']) != jsonEncode(object.toJson());
      if (changed &&
          (!candidate ||
              saved.length != object.length ||
              saved.initializationSha256 != object.initializationSha256 ||
              saved.indexSha256 != object.indexSha256)) {
        throw const VideoSaveWorkspaceException('object_changed');
      }
      received = old['received'] as int;
      if ((received > 0 || changed) &&
          (!saved.resumable || !object.resumable)) {
        throw const VideoSaveWorkspaceException('resume_unavailable');
      }
    }
    _replaceTransfer(key);
    _bound.remove(key);
    final target = file(kind);
    await _guard();
    final type = await FileSystemEntity.type(target.path, followLinks: false);
    _check();
    if (old.isEmpty) {
      if (type != FileSystemEntityType.notFound) {
        throw const VideoSaveWorkspaceException('unowned_files');
      }
    } else if (type == FileSystemEntityType.notFound && received == 0) {
      // A prior zero-byte attribution may precede physical file creation.
    } else {
      if (type != FileSystemEntityType.file) {
        throw const VideoSaveWorkspaceException('invalid_track_file');
      }
      final length = await target.length();
      _check();
      if (length < received) {
        throw const VideoSaveWorkspaceException('invalid_track_file');
      }
      if (length > received) {
        await _guard();
        final output = await target.open(mode: FileMode.append);
        try {
          await _guard();
          await output.truncate(received);
          _check();
          await output.flush();
          _check();
        } finally {
          await output.close();
        }
      }
    }
    await _guard();
    final transfer = VideoSaveTrackTransfer._(
      this,
      kind,
      object,
      received,
      jsonEncode(old),
      checkCurrent,
    );
    _trackTransfers[key] = transfer;
    _transfers.add(transfer);
    return transfer;
  });

  Future<void> _guardTransfer(VideoSaveTrackTransfer transfer) async {
    transfer._check();
    await _guard();
    transfer._check();
    if (jsonEncode(jsonMap(jsonMap(_journal['tracks'])[transfer._key])) !=
        transfer._checkpoint) {
      throw const VideoSaveWorkspaceException('checkpoint_changed');
    }
  }

  Future<void> _commitTransfer(
    VideoSaveTrackTransfer transfer,
  ) => _run(transfer._checkCurrent, () async {
    await _guardTransfer(transfer);
    if (transfer._compared != transfer.received || transfer._retained != null) {
      throw const VideoSaveWorkspaceException('invalid_transfer');
    }
    final target = file(transfer._kind);
    final type = await FileSystemEntity.type(target.path, followLinks: false);
    transfer._check();
    if (type == FileSystemEntityType.notFound && transfer.received == 0) {
      // Attribute before creation. A crash cannot adopt an unowned file.
    } else if (type != FileSystemEntityType.file ||
        await target.length() != transfer.received) {
      throw const VideoSaveWorkspaceException('invalid_track_file');
    }
    transfer._check();
    final tracks = jsonMap(_journal['tracks']);
    final next = {
      'object': transfer._object.toJson(),
      'received': transfer.received,
    };
    await _save({
      ..._journal,
      'tracks': {...tracks, transfer._key: next},
    });
    transfer._checkpoint = jsonEncode(next);
    transfer._check();
    if (type == FileSystemEntityType.notFound) {
      await _guardTransfer(transfer);
      await target.create();
      transfer._check();
    }
    await _guardTransfer(transfer);
    _bound.add(transfer._key);
    transfer._committed = true;
  });
}

/// A host-owned, one-response transfer, not a plugin capability or saved proof.
/// The controlled transport must first qualify headers and init/index metadata.
/// No API can mark a prefix compared or commit a caller-provided success flag.
class VideoSaveTrackTransfer {
  VideoSaveTrackTransfer._(
    this._workspace,
    this._kind,
    this._object,
    this.received,
    this._checkpoint,
    this._checkCurrent,
  );
  final VideoSaveWorkspace _workspace;
  final SourceMediaKind _kind;
  final VideoSaveObject _object;
  final void Function()? _checkCurrent;
  final int received;
  int get remainingBytes => _object.length - received;
  String get _key => _kind.name;
  String _checkpoint;
  int _compared = 0;
  bool _started = false,
      _resourcesClosed = false,
      _revoked = false,
      _committed = false;
  RandomAccessFile? _retained;
  StreamIterator<List<int>>? _iterator;
  Future<void>? _cancelFuture;
  Future<void>? _closingRetained;
  Completer<void>? _done;

  void _check() {
    _workspace._check();
    _checkCurrent?.call();
    if (_revoked || !identical(_workspace._trackTransfers[_key], this)) {
      throw const VideoSaveWorkspaceException('invalid_transfer');
    }
  }

  Future<void> _closeRetained() {
    if (_closingRetained != null) return _closingRetained!;
    final retained = _retained;
    if (retained == null) return Future.value();
    return _closingRetained = (() async {
      await retained.close();
      if (identical(_retained, retained)) _retained = null;
    })().whenComplete(() => _closingRetained = null);
  }

  Future<void> _closeResources() async {
    await _closeRetained();
    final iterator = _iterator;
    if (iterator != null) {
      await (_cancelFuture ??= iterator.cancel());
      _iterator = null;
    }
    _resourcesClosed = true;
  }

  /// Aborts without deleting checkpoint/files. Await before task cleanup.
  Future<void> close() async {
    _revoked = true;
    await _workspace._writes.settled;
    await _closeResources();
    await _done?.future;
    _workspace._detachTransfer(this);
  }

  Future<void> consume(
    Stream<List<int>> response, {
    required Future<void> Function(int bytes, Future<void> Function() writer)
    write,
  }) async {
    if (_started) throw const VideoSaveWorkspaceException('transfer_used');
    _started = true;
    _done = Completer<void>();
    try {
      await _workspace._run(_checkCurrent, () async {
        await _workspace._guardTransfer(this);
        if (received > 0) {
          final target = _workspace.file(_kind);
          if (await FileSystemEntity.type(target.path, followLinks: false) !=
              FileSystemEntityType.file) {
            throw const VideoSaveWorkspaceException('invalid_track_file');
          }
          _check();
          if (await target.length() != received) {
            throw const VideoSaveWorkspaceException('invalid_track_file');
          }
          _check();
          _retained = await target.open();
          _check();
          if (await _retained!.length() != received) {
            throw const VideoSaveWorkspaceException('invalid_track_file');
          }
          await _workspace._guardTransfer(this);
        }
      });
      _check();
      final iterator = _iterator = StreamIterator(response);
      var observed = 0;
      while (true) {
        _check();
        final more = await iterator.moveNext();
        _check();
        if (!more) break;
        final bytes = iterator.current;
        if (bytes.length > _object.length - observed) {
          throw const VideoSaveWorkspaceException('response_length');
        }
        observed += bytes.length;
        for (var offset = 0; offset < bytes.length;) {
          _check();
          var length = min(64 * 1024, bytes.length - offset);
          if (_compared < received) {
            length = min(length, received - _compared);
            final expected = Uint8List.fromList(
              bytes.sublist(offset, offset + length),
            );
            await _workspace._run(_checkCurrent, () async {
              await _workspace._guardTransfer(this);
              var compared = 0;
              while (compared < expected.length) {
                _check();
                final kept = await _retained!.read(expected.length - compared);
                _check();
                if (kept.isEmpty) {
                  throw const VideoSaveWorkspaceException('object_changed');
                }
                for (var i = 0; i < kept.length; i++) {
                  if (kept[i] != expected[compared + i]) {
                    throw const VideoSaveWorkspaceException('object_changed');
                  }
                }
                compared += kept.length;
              }
              _compared += length;
            });
          } else {
            if (!_committed) {
              await _closeRetained();
              _check();
              await _workspace._commitTransfer(this);
              _check();
            }
            final chunk = Uint8List.fromList(
              bytes.sublist(offset, offset + length),
            );
            var invoked = false;
            final expectedReceived = observed - bytes.length + offset + length;
            await write(length, () {
              if (invoked) {
                return Future.error(
                  const VideoSaveWorkspaceException('invalid_transfer'),
                );
              }
              invoked = true;
              return _workspace._append(
                _kind,
                chunk,
                checkCurrent: _checkCurrent,
                transfer: this,
              );
            });
            _check();
            if (!invoked) {
              throw const VideoSaveWorkspaceException('invalid_transfer');
            }
            await _workspace._run(_checkCurrent, () async {
              await _workspace._guardTransfer(this);
              if (jsonMap(
                    jsonMap(_workspace._journal['tracks'])[_key],
                  )['received'] !=
                  expectedReceived) {
                throw const VideoSaveWorkspaceException('invalid_transfer');
              }
            });
          }
          offset += length;
        }
        if (_compared == received && !_committed && observed > 0) {
          await _closeRetained();
          _check();
          await _workspace._commitTransfer(this);
          _check();
        }
      }
      _check();
      if (observed != _object.length || _compared != received || !_committed) {
        throw const VideoSaveWorkspaceException('response_length');
      }
    } finally {
      try {
        await _closeResources();
        _workspace._detachTransfer(this);
      } finally {
        _done!.complete();
      }
    }
    // Closing a producer is asynchronous too. Its late cancellation/cleanup
    // completion cannot make an obsolete source execution successful.
    _workspace._check();
    _checkCurrent?.call();
  }
}
