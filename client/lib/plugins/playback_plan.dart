import 'dart:math';

/// Session-only history. Looking backwards never draws another random item.
class PlaybackOrder<T extends Object> {
  PlaybackOrder({Random? random}) : _random = random ?? Random();
  final Random _random;
  List<T> _source = [];
  final List<T> _trail = [];
  int _cursor = 0;
  final List<T> _deck = [];

  void reset() {
    _source = [];
    _trail.clear();
    _deck.clear();
    _cursor = 0;
  }

  T? move(
    List<T> items,
    T current, {
    required String order,
    required bool wrap,
    int delta = 1,
  }) {
    final i = items.indexOf(current);
    if (i < 0 || delta.abs() != 1 || items.toSet().length != items.length) {
      return null;
    }
    if (order != 'shuffle') {
      reset();
      final next = i + (order == 'reverse' ? -delta : delta);
      return !wrap && (next < 0 || next >= items.length)
          ? null
          : items[next % items.length];
    }
    if (_trail.isEmpty ||
        _trail[_cursor] != current ||
        items.length != _source.length ||
        items.indexed.any((e) => _source[e.$1] != e.$2)) {
      reset();
      _source = List.of(items);
      _trail.add(current);
      _deck.addAll(items.where((e) => e != current));
      _deck.shuffle(_random);
    }
    if (delta < 0) return _cursor == 0 ? null : _trail[--_cursor];
    if (_cursor + 1 < _trail.length) return _trail[++_cursor];
    if (_deck.isEmpty) {
      if (!wrap) return null;
      _deck.addAll(items);
      _deck.shuffle(_random);
      if (items.length > 1 && _deck.last == current) {
        _deck.insert(0, _deck.removeLast());
      }
    }
    _trail.add(_deck.removeLast());
    if (_trail.length > items.length * 2) _trail.removeAt(0);
    _cursor = _trail.length - 1;
    return _trail.last;
  }
}

/// A single rule per session. The clock advances through pauses and buffering.
/// Completion tokens identify an occurrence, so a seek and EOF cannot both count.
class SleepCountdown {
  SleepCountdown({Duration Function()? now}) : _now = now ?? _elapsed;
  static final _clock = Stopwatch()..start();
  static Duration _elapsed() => _clock.elapsed;
  final Duration Function() _now;
  Duration? _deadline;
  Duration? _bootOffset;

  Duration get _time => _now() + (_bootOffset ?? Duration.zero);
  int? get bootDeadlineMs =>
      _bootOffset == null ? null : _deadline?.inMilliseconds;

  /// Rebase the first deadline once. Subsequent Android samples include time
  /// asleep, even when the process clock and periodic callbacks were suspended.
  void sampleBootTime(Duration elapsed) {
    if (elapsed.isNegative) return;
    final offset = elapsed - _now();
    if (_bootOffset == null && _deadline != null) {
      _deadline = _deadline! + offset;
    }
    _bootOffset = offset;
  }

  int? episodes;
  bool currentOnly = false;
  Object? _last;
  Duration? get remaining {
    if (_deadline == null) return null;
    final value = _deadline! - _time;
    return value.isNegative ? Duration.zero : value;
  }

  bool get active => _deadline != null || episodes != null;
  void cancel() {
    _deadline = null;
    episodes = null;
    currentOnly = false;
    _last = null;
  }

  void setMinutes(int value) {
    RangeError.checkValueInInterval(value, 1, 240);
    cancel();
    _deadline = _time + Duration(minutes: value);
  }

  void addTen() {
    if (_deadline != null) _deadline = _deadline! + const Duration(minutes: 10);
  }

  void setEpisodes(int value, {bool thisItem = false}) {
    RangeError.checkValueInInterval(value, 1, 20);
    cancel();
    episodes = thisItem ? 1 : value;
    currentOnly = thisItem;
  }

  bool expire() {
    if (remaining != Duration.zero) return false;
    cancel();
    return true;
  }

  bool finish(Object occurrence) {
    if (expire()) return true;
    if (episodes == null || _last == occurrence) return false;
    _last = occurrence;
    episodes = episodes! - 1;
    if (episodes != 0) return false;
    cancel();
    return true;
  }
}
