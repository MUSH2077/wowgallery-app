import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'animation_frames.dart';
import 'package:dio/dio.dart';
import 'package:image/image.dart' as img;

/// GIF timing is expressed in centiseconds. Carry the rounding error forward.
Uint8List encodeAnimationGif(List<int> zip, List<Map<String, dynamic>> frames) {
  if (zip.length > 80 * 1024 * 1024 || frames.isEmpty || frames.length > 2000) {
    throw const FormatException('动图超过导出限制（80 MB / 2000 帧）');
  }
  final contents = readAnimationFrames(
    zip,
    frames.map((frame) => '${frame['file']}').toList(),
  ).iterator;
  final encoder = img.GifEncoder(repeat: 0);
  var pixels = 0, elapsedMs = 0, elapsedTicks = 0;
  int? width, height;
  for (final frame in frames) {
    if (!contents.moveNext()) throw const FormatException('动图帧缺失');
    final content = contents.current;
    final decoder = img.findDecoderForData(content);
    final info = decoder?.startDecode(content);
    if (info == null || info.width < 1 || info.height < 1) {
      throw const FormatException('无法识别动图帧');
    }
    final size = info.width * info.height;
    pixels += size;
    if (size > 16000000 || pixels > 256000000) {
      throw const FormatException('动图像素过多，请导出 ZIP');
    }
    width ??= info.width;
    height ??= info.height;
    if (info.width != width || info.height != height) {
      throw const FormatException('动图帧尺寸不一致');
    }
    final image = decoder!.decodeFrame(0);
    if (image == null) throw const FormatException('无法解码动图帧');
    final delay = (frame['delayMs'] as num?)?.toInt() ?? 100;
    if (delay < 10 || delay > 655350) throw const FormatException('动图帧延迟无效');
    elapsedMs += delay;
    final targetTicks = (elapsedMs / 10).round();
    encoder.addFrame(image, duration: targetTicks - elapsedTicks);
    elapsedTicks = targetTicks;
  }
  final output = encoder.finish();
  if (output == null || output.length > 128 * 1024 * 1024) {
    throw const FormatException('GIF 导出文件过大，请导出 ZIP');
  }
  return output;
}

void _encodeWorker(Map<String, dynamic> input) {
  final port = input['port'] as SendPort;
  try {
    final bytes = encodeAnimationGif(
      File(input['zip'] as String).readAsBytesSync(),
      (input['frames'] as List).cast<Map<String, dynamic>>(),
    );
    File(input['output'] as String).writeAsBytesSync(bytes, flush: true);
    port.send({'ok': true});
  } catch (error) {
    port.send({'error': error is FormatException ? error.message : 'GIF 编码失败'});
  }
}

/// A dedicated, killable isolate keeps expensive encoding off the UI thread.
Future<File> exportAnimationGif(
  File zip,
  List<Map<String, dynamic>> frames,
  File output,
  CancelToken cancellation,
) async {
  if (cancellation.isCancelled) throw cancellation.cancelError!;
  final receive = ReceivePort();
  final completion = Completer<void>();
  Isolate? isolate;
  final subscription = receive.listen((message) {
    if (completion.isCompleted) return;
    if (message is Map && message['ok'] == true) {
      completion.complete();
    } else {
      completion.completeError(
        FormatException(message is Map ? '${message['error']}' : 'GIF 编码中断'),
      );
    }
  });
  try {
    isolate = await Isolate.spawn(
      _encodeWorker,
      {
        'port': receive.sendPort,
        'zip': zip.path,
        'frames': frames,
        'output': output.path,
      },
      onExit: receive.sendPort,
      onError: receive.sendPort,
    );
    unawaited(
      cancellation.whenCancel.then((error) {
        if (!completion.isCompleted) completion.completeError(error);
      }),
    );
    await completion.future;
    if (cancellation.isCancelled) throw cancellation.cancelError!;
    return output;
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    await subscription.cancel();
    receive.close();
    if (cancellation.isCancelled && await output.exists()) {
      await output.delete();
    }
  }
}
