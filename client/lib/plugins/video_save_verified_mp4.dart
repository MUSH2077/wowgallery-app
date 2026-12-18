import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'source_registry.dart';
import 'video_bounded_output.dart';
import 'video_publication.dart';
import 'video_save_copy_inspection.dart';
import 'video_save_duration.dart';
import 'video_save_input_inspection.dart';
import 'video_save_matroska_copy_inspection.dart';
import 'video_save_owned_file.dart';
import 'video_save_task_state.dart';
import 'video_save_track_staging.dart';
import 'video_save_workspace.dart';

class VideoSaveVerificationException implements Exception {
  const VideoSaveVerificationException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveVerificationException($code)';
}

/// Joins sealed media observations with the original private execution and
/// the actual bounded native output's settled receipt. Retain the workspace
/// and its inspection owners until publication has settled.
/// Creation does not grant publication: every write still needs a fresh Registry
/// preparation, matching source objects and live checks through its completion.
class VideoSaveVerifiedOutput {
  VideoSaveVerifiedOutput._(
    this.state,
    this.workspace,
    this.output,
    this._file,
    Iterable<VideoSaveInputReady> inputs,
    this._checkCopy,
    this._checkOwner,
    this._objects,
  ) : _inputs = List.unmodifiable(inputs);

  final VideoSaveTaskState state;
  final VideoSaveWorkspace workspace;
  final VideoBoundedOutputLease output;
  final VideoSaveOwnedFile _file;
  final List<VideoSaveInputReady> _inputs;
  final void Function() _checkCopy;
  final void Function() _checkOwner;
  final Map<SourceMediaKind, VideoSaveTrackEvidence> _objects;
  bool _revoked = false;

  static Future<VideoSaveVerifiedOutput> createMp4({
    required VideoSaveTaskState state,
    required VideoSaveWorkspace workspace,
    required VideoBoundedOutputLease output,
    required File merged,
    required List<VideoSaveInputReady> inputs,
    required SourceMediaCatalog catalog,
    required void Function() checkCurrent,
  }) async {
    final originals = List<VideoSaveInputReady>.unmodifiable(inputs);
    final file = await VideoSaveCopyInspection.inspectMp4Structure(
      staging: workspace.directory,
      file: merged,
      maxBytes: output.request.limitBytes,
      inputs: originals,
      checkCurrent: checkCurrent,
    );
    return _create(
      state: state,
      workspace: workspace,
      output: output,
      file: file,
      inputs: originals,
      container: 'mp4',
      catalog: catalog,
      checkCurrent: checkCurrent,
      checkCopy: () {
        for (final input in originals) {
          input.checkCurrent();
        }
      },
    );
  }

  static Future<VideoSaveVerifiedOutput> create({
    required VideoSaveTaskState state,
    required VideoSaveWorkspace workspace,
    required VideoBoundedOutputLease output,
    required VideoSaveCopyObservation copied,
    required SourceMediaCatalog catalog,
    required void Function() checkCurrent,
  }) async {
    for (final track in copied.tracks) {
      if (track.comparison.input.packetCount != track.input.track.sampleCount ||
          track.comparison.output.packetCount !=
              track.output.track.sampleCount ||
          track.comparison.input.payloadBytes !=
              track.input.track.payloadBytes ||
          track.comparison.output.payloadBytes !=
              track.output.track.payloadBytes ||
          track.output.owned.sha256 != copied.output.sha256 ||
          !path.equals(track.output.owned.filePath, copied.output.filePath)) {
        throw const VideoSaveVerificationException('tracks_mismatch');
      }
    }
    return _create(
      state: state,
      workspace: workspace,
      output: output,
      file: copied.output,
      inputs: copied.tracks.map((track) => track.input.readiness),
      container: 'mp4',
      catalog: catalog,
      checkCurrent: checkCurrent,
      checkCopy: () {
        for (final track in copied.tracks) {
          track.input.checkCurrent();
          track.output.checkCurrent();
        }
      },
    );
  }

  static Future<VideoSaveVerifiedOutput> createMatroska({
    required VideoSaveTaskState state,
    required VideoSaveWorkspace workspace,
    required VideoBoundedOutputLease output,
    required VideoSaveMatroskaCopyObservation copied,
    required SourceMediaCatalog catalog,
    required void Function() checkCurrent,
  }) async {
    copied.checkCurrent();
    for (final track in copied.tracks) {
      if (track.comparison.input.packetCount != track.input.track.sampleCount ||
          track.comparison.output.packetCount !=
              track.input.track.sampleCount ||
          track.comparison.input.payloadBytes !=
              track.input.track.payloadBytes ||
          track.comparison.output.payloadBytes !=
              track.input.track.payloadBytes ||
          track.comparison.matroskaPresentationEndMilliseconds == null) {
        throw const VideoSaveVerificationException('tracks_mismatch');
      }
    }
    return _create(
      state: state,
      workspace: workspace,
      output: output,
      file: copied.output,
      inputs: copied.tracks.map((track) => track.input.readiness),
      container: 'mkv',
      catalog: catalog,
      checkCurrent: checkCurrent,
      checkCopy: copied.checkCurrent,
    );
  }

  static Future<VideoSaveVerifiedOutput> _create({
    required VideoSaveTaskState state,
    required VideoSaveWorkspace workspace,
    required VideoBoundedOutputLease output,
    required VideoSaveOwnedFile file,
    required Iterable<VideoSaveInputReady> inputs,
    required String container,
    required SourceMediaCatalog catalog,
    required void Function() checkCurrent,
    required void Function() checkCopy,
  }) async {
    final objects = <SourceMediaKind, VideoSaveTrackEvidence>{};
    final proof = VideoSaveVerifiedOutput._(
      state,
      workspace,
      output,
      file,
      inputs,
      checkCopy,
      checkCurrent,
      objects,
    );
    proof._check();
    if (state.binding.digest != workspace.binding.digest ||
        state.nativeOutput == null ||
        state.publication != null ||
        state.binding.selection.container != container ||
        jsonEncode(state.nativeOutput!.toPrivateJson()) !=
            jsonEncode(output.request.toPrivateJson()) ||
        {
          VideoSaveTaskPhase.cancelled,
          VideoSaveTaskPhase.cancelling,
          VideoSaveTaskPhase.acknowledged,
        }.contains(state.phase)) {
      throw const VideoSaveVerificationException('execution_mismatch');
    }
    final selected = state.binding.selection;
    final expected = <SourceMediaKind, SourceMediaFormat>{
      SourceMediaKind.video: selected.video,
      if (selected.audio != null) SourceMediaKind.audio: selected.audio!,
    };
    if (proof._inputs.length != expected.length) {
      throw const VideoSaveVerificationException('tracks_mismatch');
    }
    for (final source in proof._inputs) {
      final kind = source.track.kind;
      if (objects.containsKey(kind) ||
          !expected.containsKey(kind) ||
          source.sourceObject == null ||
          source.sourceObject!.length != source.owned.length ||
          !path.equals(source.owned.filePath, workspace.file(kind).path) ||
          jsonEncode(source.selected.toJson()) !=
              jsonEncode(expected[kind]!.toJson())) {
        throw const VideoSaveVerificationException('tracks_mismatch');
      }
      objects[kind] = (
        object: source.sourceObject!,
        sha256: source.owned.sha256,
      );
    }
    proof._catalog(catalog);
    await proof.verify();
    return proof;
  }

  void _check() {
    if (_revoked) throw const VideoSaveVerificationException('revoked');
    try {
      _checkOwner();
      _checkCopy();
    } catch (_) {
      _revoked = true;
      rethrow;
    }
  }

  void _catalog(SourceMediaCatalog catalog) {
    _check();
    state.binding.selection.choose(catalog);
    if (!catalog.savingInspectionAvailable) {
      throw const VideoSaveVerificationException('source_conditions_unknown');
    }
    VideoSaveDurationPolicy.match(
      asset: catalog.saving?.assetDuration,
      playback: catalog.saving?.playbackDuration,
      selectedDuration: state.binding.selection.duration,
      presentations: [
        for (final input in _inputs)
          (
            ticks: input.track.presentationDurationTicks,
            scale: input.track.presentationTimescale,
          ),
      ],
      openEndedDurationMilliseconds: {
        if (state.binding.selection.container == 'mp4')
          for (final input in _inputs)
            if (input.track.roundedOpenEndedDurationMilliseconds
                case final end?)
              (
                ticks: input.track.presentationDurationTicks,
                scale: input.track.presentationTimescale,
              ): end,
      },
    );
    // MP4 copies have rational presentation equality; Matroska copies separately
    // bind all raw block clocks and the fixed writer's complete end declaration.
  }

  /// Rechecks the original native tombstone, no-writer workspace and every
  /// sealed file. Neither a caller exit code nor a phase label substitutes here.
  Future<void> verify() async {
    _check();
    await workspace.verifyForNativeOutput(checkCurrent: _check);
    _check();
    final receipt = await output.query();
    _check();
    if (receipt.phase != 'closed' ||
        !receipt.proxyReleased ||
        receipt.objectChanged ||
        receipt.revoked ||
        receipt.sessionId == null ||
        receipt.nativeReturnCode != 0 ||
        receipt.sizeBytes != _file.length ||
        _file.length > output.request.limitBytes ||
        !path.equals(receipt.path, _file.filePath)) {
      throw const VideoSaveVerificationException('native_output_unsettled');
    }
    for (final input in _inputs) {
      await input.owned.verify();
      _check();
    }
    await _file.verify();
    _check();
  }

  Future<VideoPublicationRequest> publicationRequest({
    required String displayName,
    String? sourceFolder,
  }) async {
    await verify();
    return VideoPublicationRequest(
      identity: VideoPublicationIdentity(
        executionId: state.binding.executionId,
        bindingSha256: state.binding.digest,
      ),
      path: _file.filePath,
      displayName: displayName,
      mimeType: state.binding.selection.mimeType,
      expectedBytes: _file.length,
      sha256: _file.sha256,
      sourceFolder: sourceFolder,
    );
  }

  /// Directly suitable for PublicationController.withFreshPermission. The
  /// original preparation is never revived after trusted credential renewal.
  Future<void> withFreshPermission(
    SourceRegistry registry,
    PreparedVideoSave original,
    VideoSaveTaskState owner,
    VideoPublicationRequest request,
    Future<void> Function(void Function() checkPermissionCurrent) action,
  ) async {
    _check();
    registry.checkVideoSaveExecutionCurrent(original);
    if (original.principalHash != state.binding.principalHash ||
        owner.binding.digest != state.binding.digest ||
        owner.phase != VideoSaveTaskPhase.publishing ||
        jsonEncode(owner.publication?.toPrivateJson()) !=
            jsonEncode(request.toPrivateJson()) ||
        jsonEncode(original.selection.toJson()) !=
            jsonEncode(state.binding.selection.toJson()) ||
        jsonEncode(owner.nativeOutput?.toPrivateJson()) !=
            jsonEncode(output.request.toPrivateJson()) ||
        request.identity.executionId != state.binding.executionId ||
        request.identity.bindingSha256 != state.binding.digest ||
        request.path != _file.filePath ||
        request.mimeType != state.binding.selection.mimeType ||
        request.expectedBytes != _file.length ||
        request.sha256 != _file.sha256) {
      throw const VideoSaveVerificationException('publication_mismatch');
    }
    final fresh = await registry.reprepareVideoSave(original);
    void check() {
      _check();
      registry.checkVideoSaveExecutionCurrent(original);
      fresh.checkCurrent();
    }

    check();
    _catalog(fresh.catalog);
    final matches = await registry.matchesVideoSaveObjects(
      fresh,
      expected: _objects,
      checkCurrent: check,
    );
    check();
    if (!matches) {
      throw const VideoSaveVerificationException('source_object_changed');
    }
    await verify();
    check();
    await action(check);
    check();
  }
}

/// Retained internal name for callers of the original MP4 factory.
typedef VideoSaveVerifiedMp4 = VideoSaveVerifiedOutput;
