import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

/// One response per request. The owner supplies its own authorization and
/// byte budget. Track upstream cancellation even if Dio drops its Future.
class BufferedResponse {
  Stream<Uint8List>? _source;
  StreamSubscription<Uint8List>? _subscription;
  Future<void>? _cancelling;
  Timer? _flushTimer;
  bool _closing = false;

  Stream<Uint8List> bind(
    Stream<Uint8List> source,
    void Function(int) acceptBytes,
  ) {
    _source = source;
    late StreamController<Uint8List> controller;
    var buffer = Uint8List(8192), buffered = 0;
    var failed = false;
    void flush() {
      _flushTimer?.cancel();
      _flushTimer = null;
      if (!failed && !_closing && !controller.isClosed && buffered > 0) {
        controller.add(Uint8List.sublistView(buffer, 0, buffered));
        buffer = Uint8List(8192);
        buffered = 0;
      }
    }

    void closeAfterCancellation() {
      // This observer closes the wrapper, while finish retains and reports
      // any error from the actual upstream cancellation Future.
      unawaited(
        _cancelSource().then<void>(
          (_) {
            unawaited(controller.close());
          },
          onError: (Object _, StackTrace __) {
            unawaited(controller.close());
          },
        ),
      );
    }

    controller = StreamController<Uint8List>(
      onListen: () {
        if (_closing) {
          closeAfterCancellation();
        } else {
          _subscription = source.listen(
            (chunk) {
              if (failed || _closing) return;
              try {
                acceptBytes(chunk.length);
                var offset = 0;
                while (offset < chunk.length) {
                  final count = min(
                    buffer.length - buffered,
                    chunk.length - offset,
                  );
                  buffer.setRange(buffered, buffered + count, chunk, offset);
                  buffered += count;
                  offset += count;
                  if (buffered == buffer.length) {
                    controller.add(buffer);
                    buffer = Uint8List(8192);
                    buffered = 0;
                  }
                }
                if (buffered > 0) {
                  _flushTimer ??= Timer(
                    const Duration(milliseconds: 100),
                    flush,
                  );
                }
              } catch (error, stack) {
                failed = true;
                controller.addError(error, stack);
                closeAfterCancellation();
              }
            },
            onError: (Object error, StackTrace stack) {
              if (failed || _closing) return;
              flush();
              failed = true;
              controller.addError(error, stack);
              closeAfterCancellation();
            },
            onDone: () {
              flush();
              unawaited(controller.close());
            },
          );
        }
      },
      onPause: () => _subscription?.pause(),
      onResume: () => _subscription?.resume(),
      onCancel: _cancelSource,
    );
    return controller.stream;
  }

  void stop() {
    _closing = true;
  }

  Future<void> cancel() {
    stop();
    return _cancelSource();
  }

  Future<void> _cancelSource() => _cancelling ??= () async {
    _flushTimer?.cancel();
    _flushTimer = null;
    await (_subscription ?? _source?.listen((_) {}))?.cancel();
  }();
}
