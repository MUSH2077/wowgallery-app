import 'package:flutter/foundation.dart';

class MeasurementCancelled implements Exception {
  const MeasurementCancelled();
}

class MeasurementToken {
  bool _cancelled = false;
  void cancel() => _cancelled = true;
  void check() {
    if (_cancelled) throw const MeasurementCancelled();
  }
}

/// A finite local read with one active request. Existing valid data survives
/// refresh failures; invalidating identity removes it before another read.
class LocalSnapshot<T> extends ChangeNotifier {
  LocalSnapshot(this.load);
  final Future<T> Function(MeasurementToken) load;
  T? data;
  Object? error;
  DateTime? measuredAt;
  bool loading = false, _closed = false;
  bool needsRefresh = true;
  bool _readAgain = false;
  MeasurementToken? _token;
  Future<void>? _pending;
  Future<void> refresh({bool invalidate = false}) {
    if (_closed) return Future.value();
    if (invalidate) {
      cancel();
      data = null;
      measuredAt = null;
    }
    if (_pending != null) return _pending!;
    _readAgain = false;
    final token = _token = MeasurementToken();
    loading = true;
    error = null;
    final result = Future<void>.microtask(() => _read(token));
    _pending = result;
    notifyListeners();
    return result;
  }

  Future<void> _read(MeasurementToken token) async {
    try {
      final value = await load(token);
      token.check();
      if (_closed || !identical(token, _token)) return;
      data = value;
      needsRefresh = false;
      measuredAt = DateTime.now();
    } on MeasurementCancelled {
      // Cancellation is not a failed measurement.
    } catch (e) {
      if (!_closed && identical(token, _token)) error = e;
    } finally {
      if (!_closed && identical(token, _token)) {
        loading = false;
        _pending = null;
        notifyListeners();
        if (_readAgain) refresh();
      }
    }
  }

  void cancel() {
    if (loading) needsRefresh = true;
    _token?.cancel();
    _token = null;
    _pending = null;
    loading = false;
    _readAgain = false;
  }

  void markChanged() {
    needsRefresh = true;
    if (loading) _readAgain = true;
  }

  void invalidate() {
    cancel();
    data = null;
    needsRefresh = true;
    measuredAt = null;
    error = null;
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    cancel();
    _closed = true;
    super.dispose();
  }
}
