/// Serializes read/modify/commit operations and releases the completed tail.
/// Retaining an already completed future would also retain its original Zone.
class LocalWriteQueue {
  Future<void>? _tail;
  Future<T> run<T>(Future<T> Function() action) {
    final before = _tail;
    final result = before == null
        ? Future<T>.sync(action)
        : before.then((_) => action());
    late final Future<void> barrier;
    void finish() {
      if (identical(_tail, barrier)) _tail = null;
    }

    barrier = result.then<void>(
      (_) => finish(),
      onError: (Object _, StackTrace __) => finish(),
    );
    _tail = barrier;
    return result;
  }

  Future<void> get settled async {
    while (_tail != null) {
      await _tail;
    }
  }
}
