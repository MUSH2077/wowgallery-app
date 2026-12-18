import 'dart:convert';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'video_publication.dart';
import 'video_bounded_output.dart';
import 'video_save_workspace.dart';
import 'host_native_process_identity.dart';

enum VideoSaveTaskPhase {
  staging,
  inspecting,
  merging,
  verifying,
  publishing,
  publicationUnknown,
  nativeUnknown,
  acknowledged,
  cancelling,
  cancelled,
}

class VideoSaveTaskRecoveryException implements Exception {
  const VideoSaveTaskRecoveryException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveTaskRecoveryException($code)';
}

/// Immutable private history, never native-exit, cleanup or source authority.
class VideoSaveRetiredNativeAttempt {
  VideoSaveRetiredNativeAttempt._(
    this.nativeProcessStamp,
    this.phase,
    this.nativeOutput,
    this.retiredByProcessStamp,
  ) {
    if (![
          nativeProcessStamp,
          retiredByProcessStamp,
        ].every((v) => RegExp(r'^[0-9a-f]{64}$').hasMatch(v)) ||
        nativeProcessStamp == retiredByProcessStamp ||
        !_resumable(phase) ||
        nativeOutput != null &&
            nativeOutput!.processStamp != nativeProcessStamp) {
      throw const FormatException('Invalid retired native attempt');
    }
  }
  factory VideoSaveRetiredNativeAttempt.fromPrivateJson(
    Map<String, dynamic> raw,
  ) {
    if (raw.length != 5 ||
        raw['schema'] is! int ||
        raw['schema'] != 1 ||
        raw['nativeProcessStamp'] is! String ||
        raw['retiredByProcessStamp'] is! String ||
        raw['phase'] is! String ||
        !raw.containsKey('nativeOutput') ||
        raw['nativeOutput'] != null && raw['nativeOutput'] is! Map) {
      throw const FormatException('Invalid retired native attempt');
    }
    final phase = VideoSaveTaskPhase.values
        .where((v) => v.name == raw['phase'])
        .firstOrNull;
    if (phase == null) {
      throw const FormatException('Invalid retired native phase');
    }
    return VideoSaveRetiredNativeAttempt._(
      raw['nativeProcessStamp'],
      phase,
      raw['nativeOutput'] == null
          ? null
          : VideoBoundedOutputRequest.fromPrivateJson(
              jsonMap(raw['nativeOutput']),
            ),
      raw['retiredByProcessStamp'],
    );
  }
  final String nativeProcessStamp, retiredByProcessStamp;
  final VideoSaveTaskPhase phase;
  final VideoBoundedOutputRequest? nativeOutput;
  Map<String, dynamic> toPrivateJson() => {
    'schema': 1,
    'nativeProcessStamp': nativeProcessStamp,
    'phase': phase.name,
    'nativeOutput': nativeOutput?.toPrivateJson(),
    'retiredByProcessStamp': retiredByProcessStamp,
  };
}

bool _resumable(VideoSaveTaskPhase phase) => {
  VideoSaveTaskPhase.staging,
  VideoSaveTaskPhase.inspecting,
  VideoSaveTaskPhase.merging,
  VideoSaveTaskPhase.verifying,
  VideoSaveTaskPhase.nativeUnknown,
}.contains(phase);

/// Host-private recovery data. Neither JSON import nor these phase labels grant
/// source access, native settlement or publication. The queue persists this
/// owner before creating files and keeps the same identity after an unknown RPC.
class VideoSaveTaskState {
  VideoSaveTaskState._(
    this.binding,
    this.nativeProcessStamp,
    this.phase,
    this.publication, [
    this.nativeOutput,
    List<VideoSaveRetiredNativeAttempt> retired = const [],
  ]) : retiredNativeAttempts = List.unmodifiable(retired) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(nativeProcessStamp)) {
      throw const FormatException('Invalid native process identity');
    }
    if (retired.length > maxRetiredNativeAttempts) {
      throw const FormatException('Native retirement history limit');
    }
    String? previous;
    final retiredIds = <String>{};
    for (final entry in retired) {
      final old = entry.nativeOutput;
      if (previous != null && previous != entry.nativeProcessStamp ||
          old != null &&
              (old.executionId != binding.executionId ||
                  old.bindingSha256 != binding.digest ||
                  old.container != binding.selection.container ||
                  old.attemptId == nativeOutput?.attemptId ||
                  !retiredIds.add(old.attemptId))) {
        throw const FormatException(
          'Retired attempt belongs to another execution',
        );
      }
      previous = entry.retiredByProcessStamp;
    }
    if (previous != null && previous != nativeProcessStamp) {
      throw const FormatException('Invalid native retirement chain');
    }
    final output = nativeOutput;
    if (output != null &&
        (output.executionId != binding.executionId ||
            output.bindingSha256 != binding.digest ||
            output.processStamp != nativeProcessStamp ||
            output.container != binding.selection.container)) {
      throw const FormatException('Native output belongs to another execution');
    }
    final request = publication;
    if (request != null &&
        (request.identity.executionId != binding.executionId ||
            request.identity.bindingSha256 != binding.digest ||
            request.mimeType != binding.selection.mimeType)) {
      throw const FormatException('Publication belongs to another execution');
    }
    if ({
          VideoSaveTaskPhase.publishing,
          VideoSaveTaskPhase.publicationUnknown,
          VideoSaveTaskPhase.acknowledged,
        }.contains(phase) &&
        request == null) {
      throw const FormatException(
        'Publication request must be persisted first',
      );
    }
  }
  factory VideoSaveTaskState.begin(
    VideoSaveBinding binding, {
    required String nativeProcessStamp,
  }) => VideoSaveTaskState._(
    binding,
    nativeProcessStamp,
    VideoSaveTaskPhase.staging,
    null,
  );

  factory VideoSaveTaskState.fromPrivateJson(Map<String, dynamic> value) {
    final legacy =
        value['schema'] is int && value['schema'] == 1 && value.length == 5;
    final withOutput =
        value['schema'] is int &&
        value['schema'] == 2 &&
        value.length == 6 &&
        value['nativeOutput'] is Map;
    final withHistory =
        value['schema'] is int &&
        value['schema'] == 3 &&
        value.length == 7 &&
        value.containsKey('nativeOutput') &&
        (value['nativeOutput'] == null || value['nativeOutput'] is Map) &&
        value['retiredNativeAttempts'] is List &&
        (value['retiredNativeAttempts'] as List).isNotEmpty &&
        (value['retiredNativeAttempts'] as List).length <=
            maxRetiredNativeAttempts;
    if ((!legacy && !withOutput && !withHistory) ||
        value['binding'] is! Map ||
        value['nativeProcessStamp'] is! String ||
        value['phase'] is! String ||
        !value.containsKey('publication') ||
        value['publication'] != null && value['publication'] is! Map) {
      throw const FormatException('Invalid private video task');
    }
    final phase = VideoSaveTaskPhase.values
        .where((phase) => phase.name == value['phase'])
        .firstOrNull;
    if (phase == null) {
      throw const FormatException('Unknown private video phase');
    }
    return VideoSaveTaskState._(
      VideoSaveBinding.fromPrivateJson(jsonMap(value['binding'])),
      value['nativeProcessStamp'],
      phase,
      value['publication'] == null
          ? null
          : VideoPublicationRequest.fromPrivateJson(
              jsonMap(value['publication']),
            ),
      (withOutput || withHistory) && value['nativeOutput'] != null
          ? VideoBoundedOutputRequest.fromPrivateJson(
              jsonMap(value['nativeOutput']),
            )
          : null,
      withHistory
          ? (value['retiredNativeAttempts'] as List).map((entry) {
              if (entry is! Map) {
                throw const FormatException('Invalid retired native entry');
              }
              return VideoSaveRetiredNativeAttempt.fromPrivateJson(
                jsonMap(entry),
              );
            }).toList()
          : const [],
    );
  }

  final VideoSaveBinding binding;
  final String nativeProcessStamp;
  final VideoSaveTaskPhase phase;
  final VideoPublicationRequest? publication;
  final VideoBoundedOutputRequest? nativeOutput;
  static const maxRetiredNativeAttempts = 32;
  final List<VideoSaveRetiredNativeAttempt> retiredNativeAttempts;

  /// Bookkeeping only. Caller must compare-and-persist this exact transition
  /// against its previous private state before a fresh guarded source resume.
  /// JSON parsing, phase labels and this history never authorize file cleanup.
  Future<VideoSaveTaskState> retirePreviousNativeProcess({
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    if (publication != null) {
      throw const VideoSaveTaskRecoveryException('publication_retained');
    }
    if (!_resumable(phase)) {
      throw const VideoSaveTaskRecoveryException('not_resumable');
    }
    if (retiredNativeAttempts.length >= maxRetiredNativeAttempts) {
      throw const VideoSaveTaskRecoveryException('history_limit');
    }
    final actual = await HostNativeProcessIdentity.read();
    checkCurrent();
    if (actual.stamp == nativeProcessStamp) {
      throw const VideoSaveTaskRecoveryException('native_process_unchanged');
    }
    return VideoSaveTaskState._(
      binding,
      actual.stamp,
      VideoSaveTaskPhase.staging,
      null,
      null,
      [
        ...retiredNativeAttempts,
        VideoSaveRetiredNativeAttempt._(
          nativeProcessStamp,
          phase,
          nativeOutput,
          actual.stamp,
        ),
      ],
    );
  }

  VideoSaveTaskState withPhase(VideoSaveTaskPhase next) {
    if ((phase == VideoSaveTaskPhase.acknowledged ||
            phase == VideoSaveTaskPhase.cancelled) &&
        next != phase) {
      throw const FormatException('Settled video task cannot restart');
    }
    return VideoSaveTaskState._(
      binding,
      nativeProcessStamp,
      next,
      publication,
      nativeOutput,
      retiredNativeAttempts,
    );
  }

  /// Persist before allocation. This records identity only: the native manager
  /// independently checks predecessor closure, live session and file ownership.
  VideoSaveTaskState withNativeOutput(
    VideoBoundedOutputRequest request, {
    VideoBoundedOutputReceipt? previousClosed,
  }) {
    if (retiredNativeAttempts.any(
      (entry) => entry.nativeOutput?.attemptId == request.attemptId,
    )) {
      throw const FormatException('Retired native output cannot be replayed');
    }
    if (publication != null ||
        phase == VideoSaveTaskPhase.acknowledged ||
        phase == VideoSaveTaskPhase.cancelled ||
        phase == VideoSaveTaskPhase.cancelling) {
      throw const FormatException(
        'Settled or publishing output cannot restart',
      );
    }
    final previous = nativeOutput;
    if (previous != null) {
      final same =
          jsonEncode(previous.toPrivateJson()) ==
          jsonEncode(request.toPrivateJson());
      if (same) return this;
      if (previousClosed == null ||
          previousClosed.phase != 'closed' ||
          !previousClosed.proxyReleased ||
          previousClosed.sessionId != null &&
              previousClosed.nativeReturnCode == null ||
          jsonEncode(previousClosed.request.toPrivateJson()) !=
              jsonEncode(previous.toPrivateJson()) ||
          request.previousClosedHandle != previousClosed.handle ||
          request.attemptId == previous.attemptId) {
        throw const FormatException(
          'Original native output has not been settled',
        );
      }
    } else if (request.previousClosedHandle != null) {
      throw const FormatException('Native output predecessor is not recorded');
    }
    return VideoSaveTaskState._(
      binding,
      nativeProcessStamp,
      VideoSaveTaskPhase.merging,
      publication,
      request,
      retiredNativeAttempts,
    );
  }

  VideoSaveTaskState withPublication(VideoPublicationRequest request) {
    if (phase == VideoSaveTaskPhase.acknowledged ||
        phase == VideoSaveTaskPhase.cancelled ||
        publication != null &&
            jsonEncode(publication!.toPrivateJson()) !=
                jsonEncode(request.toPrivateJson())) {
      throw const FormatException(
        'Private publication request cannot be replaced',
      );
    }
    return VideoSaveTaskState._(
      binding,
      nativeProcessStamp,
      VideoSaveTaskPhase.publishing,
      request,
      nativeOutput,
      retiredNativeAttempts,
    );
  }

  Map<String, dynamic> toPrivateJson() => {
    'schema': retiredNativeAttempts.isNotEmpty
        ? 3
        : nativeOutput == null
        ? 1
        : 2,
    'binding': binding.toPrivateJson(),
    'nativeProcessStamp': nativeProcessStamp,
    'phase': phase.name,
    'publication': publication?.toPrivateJson(),
    if (nativeOutput != null || retiredNativeAttempts.isNotEmpty)
      'nativeOutput': nativeOutput?.toPrivateJson(),
    if (retiredNativeAttempts.isNotEmpty)
      'retiredNativeAttempts': retiredNativeAttempts
          .map((e) => e.toPrivateJson())
          .toList(),
  };
}
