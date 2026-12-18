import 'dart:convert';
import 'dart:async';
import 'local_write_queue.dart';
import 'package:flutter/foundation.dart';

enum DiagnosticPhase { operation, media }

class _Interaction {
  _Interaction(this.id, this.generation);
  final int id, generation;
  final accounts = <String, int>{};
}

enum DiagnosticOutcome {
  success,
  cancelled,
  accountChanged,
  auth,
  permission,
  network,
  storage,
  plugin,
  unknown,
}

class DiagnosticSpan {
  DiagnosticSpan(
    this.instance,
    this.operation,
    this.phase,
    this.generation,
    this.accountGeneration,
    this.interaction,
  ) : elapsed = Stopwatch()..start();
  final String instance, operation;
  final DiagnosticPhase phase;
  final int generation, accountGeneration;
  final int interaction;
  final Stopwatch elapsed;
}

class DiagnosticEvent {
  const DiagnosticEvent(
    this.at,
    this.instance,
    this.operation,
    this.phase,
    this.outcome,
    this.elapsedMs,
    this.cacheHit,
    this.errorCode,
    this.cancellationReason,
    this.interaction,
  );
  final DateTime at;
  final String instance, operation;
  final DiagnosticPhase phase;
  final DiagnosticOutcome outcome;
  final int elapsedMs;
  final bool cacheHit;
  final String? errorCode, cancellationReason;
  final int interaction;
}

/// Finite, local, opt-in metadata only. No payloads, URLs or native handles.
class HostDiagnostics extends ChangeNotifier {
  factory HostDiagnostics({
    bool enabled = false,
    int capacity = 200,
    Future<void> Function(bool)? persist,
  }) => HostDiagnostics._(enabled, capacity, persist);
  HostDiagnostics._(this._enabled, this.capacity, this.persist) {
    if (capacity < 1 || capacity > 1000) throw ArgumentError.value(capacity);
  }
  final int capacity;
  final Future<void> Function(bool)? persist;
  bool _enabled, _closed = false;
  int _generation = 0;
  int _interaction = 0;
  final Object _interactionKey = Object();
  final _accountGeneration = <String, int>{};
  final _events = <DiagnosticEvent>[];
  final _writes = LocalWriteQueue();
  bool get enabled => _enabled;
  List<DiagnosticEvent> get events => List.unmodifiable(_events);

  /// Only host-generated transient numbers can cross into an exported report.
  T runInteraction<T>(T Function() action) {
    if (!_enabled || _closed || Zone.current[_interactionKey] != null) {
      return action();
    }
    return runZoned(
      action,
      zoneValues: {_interactionKey: _Interaction(++_interaction, _generation)},
    );
  }

  Future<void> setEnabled(bool value) {
    return _writes.run(() async {
      if (_closed || value == _enabled) return;
      await persist?.call(value);
      if (_closed) return;
      _enabled = value;
      clear();
    });
  }

  void clear() {
    _generation++;
    _events.clear();
    if (!_closed) notifyListeners();
  }

  void clearInstance(String id) {
    _accountGeneration[id] = (_accountGeneration[id] ?? 0) + 1;
    _events.removeWhere((event) => event.instance == id);
    if (!_closed) notifyListeners();
  }

  DiagnosticSpan? begin(
    String instance,
    String operation,
    DiagnosticPhase phase,
  ) {
    if (!_enabled || _closed) return null;
    final interaction = Zone.current[_interactionKey] as _Interaction?;
    if (interaction != null &&
        (interaction.generation != _generation ||
            interaction.accounts.putIfAbsent(
                  instance,
                  () => _accountGeneration[instance] ?? 0,
                ) !=
                (_accountGeneration[instance] ?? 0))) {
      return null;
    }
    // A shape check alone could export an arbitrary alphanumeric secret as an
    // operation. Only host-known public operation names enter the report.
    const names = {
      'describe',
      'browse',
      'search',
      'getWork',
      'getMedia',
      'media',
      'creatorWorks',
      'getCreator',
      'getCreators',
      'creatorDetail',
      'relatedWorks',
      'comments',
      'commentReplies',
      'favorites',
      'following',
      'followingCreators',
      'likeInfo',
      'like',
      'followInfo',
      'follow',
      'favorite',
      'bookmark',
      'beginAuth',
      'completeAuth',
      'refreshAuth',
      'logout',
      'health',
      'readMedia',
      'resolveMedia',
      'collections',
      'collectionWorks',
      'listDirectory',
      'getSettings',
      'updateSettings',
      'getAccount',
      'subscriptions',
      'tasks',
    };
    final safe = names.contains(operation) ? operation : 'other';
    return DiagnosticSpan(
      instance,
      safe,
      phase,
      _generation,
      _accountGeneration[instance] ?? 0,
      interaction?.id ?? ++_interaction,
    );
  }

  void end(
    DiagnosticSpan? span,
    DiagnosticOutcome outcome, {
    bool current = true,
    bool cacheHit = false,
    String? errorCode,
    String? cancellationReason,
  }) {
    if (span == null ||
        !_enabled ||
        _closed ||
        !current ||
        span.generation != _generation ||
        span.accountGeneration != (_accountGeneration[span.instance] ?? 0)) {
      return;
    }
    span.elapsed.stop();
    _events.add(
      DiagnosticEvent(
        DateTime.now().toUtc(),
        span.instance,
        span.operation,
        span.phase,
        outcome,
        span.elapsed.elapsedMilliseconds,
        cacheHit,
        errorCode == null
            ? null
            : const {
                    'auth',
                    'auth_required',
                    'auth_changed',
                    'permission',
                    'forbidden',
                    'network',
                    'cancelled',
                    'timeout',
                    'disabled',
                    'unsupported',
                    'capability',
                    'media',
                    'storage',
                    'plugin',
                    'not_found',
                    'rate_limited',
                  }.contains(errorCode) ||
                  RegExp(r'^http_[1-5][0-9]{2}$').hasMatch(errorCode)
            ? errorCode
            : 'other',
        outcome != DiagnosticOutcome.cancelled
            ? null
            : const {
                'unspecified',
                'selectionChanged',
                'accountChanged',
                'offscreen',
                'background',
                'disposed',
                'timeout',
              }.contains(cancellationReason)
            ? cancellationReason
            : 'unspecified',
        span.interaction,
      ),
    );
    if (_events.length > capacity) {
      _events.removeRange(0, _events.length - capacity);
    }
    notifyListeners();
  }

  String export() {
    final aliases = <String, String>{};
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'wowgallery-diagnostics',
      'version': 1,
      'events': [
        for (final event in _events)
          {
            'at': event.at.toIso8601String(),
            'instance': aliases.putIfAbsent(
              event.instance,
              () => 'instance-${aliases.length + 1}',
            ),
            'operation': event.operation,
            'phase': event.phase.name,
            'outcome': event.outcome.name,
            'elapsedMs': event.elapsedMs,
            'cacheHit': event.cacheHit,
            'interaction': event.interaction,
            if (event.errorCode != null) 'errorCode': event.errorCode,
            if (event.cancellationReason != null)
              'cancellationReason': event.cancellationReason,
          },
      ],
    });
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    _events.clear();
    super.dispose();
  }
}
