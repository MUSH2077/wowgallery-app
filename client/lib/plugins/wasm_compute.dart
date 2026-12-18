import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'plugin_runtime.dart';

const _channel = MethodChannel('io.wowgallery.wowgallery/source_platform');
int _nextComputation = 0;

/// Each invocation runs in an ephemeral Android process without source secrets.
Future<Object?> runWasmComputation(
  Map<String, dynamic> arguments,
  CancelToken cancel,
) async {
  if (!Platform.isAndroid) {
    throw const PluginExecutionException(
      '此平台尚不支持 WASM 计算',
      code: 'unsupported',
    );
  }
  if (cancel.isCancelled) {
    throw const PluginExecutionException('请求已取消', code: 'cancelled');
  }
  final id = '${++_nextComputation}';
  var finished = false;
  unawaited(
    cancel.whenCancel
        .then((_) async {
          if (!finished) {
            await _channel.invokeMethod<void>('cancelComputeWasm', {'id': id});
          }
        })
        .catchError((Object _) {
          /* Native timeout also tears down the bound process. */
        }),
  );
  try {
    final result = await _channel.invokeMethod<Object?>('computeWasm', {
      ...arguments,
      'id': id,
    });
    if (cancel.isCancelled) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    return result is String ? jsonDecode(result) : result;
  } on PlatformException catch (error) {
    throw PluginExecutionException('来源计算失败，请稍后重试', code: error.code);
  } finally {
    finished = true;
  }
}
