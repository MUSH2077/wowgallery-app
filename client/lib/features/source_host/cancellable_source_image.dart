import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

/// SourceImage's opt-in route-owned image subscription. Cancellation detaches
/// immediately, including when the app cannot draw another disposal frame.
class CancellableSourceFileImage extends StatefulWidget {
  const CancellableSourceFileImage({
    required this.file,
    required this.cancellation,
    required this.fit,
    required this.onReady,
    required this.failureBuilder,
    this.cacheWidth,
    this.cacheHeight,
    this.firstFrameOnly = false,
    this.loading,
    super.key,
  });
  final File file;
  final CancelToken cancellation;
  final BoxFit fit;
  final int? cacheWidth, cacheHeight;
  final bool firstFrameOnly;
  final Widget? loading;
  final VoidCallback onReady;
  final Widget Function(Object, StackTrace?) failureBuilder;
  @override
  State<CancellableSourceFileImage> createState() =>
      _CancellableSourceFileImageState();
}

class _CancellableSourceFileImageState
    extends State<CancellableSourceFileImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _image;
  Object? _error;
  StackTrace? _stack;
  int _generation = 0;
  void _detach() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
    _image?.dispose();
    _image = null;
  }

  void _resolve() {
    final generation = ++_generation;
    _detach();
    _error = null;
    if (widget.cancellation.isCancelled) return;
    final token = widget.cancellation;
    unawaited(
      token.whenCancel.then((_) {
        if (!mounted || generation != _generation) return;
        ++_generation;
        _detach();
        setState(() {});
      }),
    );
    final provider = widget.cacheHeight != null
        ? ResizeImage(
            FileImage(widget.file),
            width: widget.cacheWidth,
            height: widget.cacheHeight,
            policy: ResizeImagePolicy.fit,
          )
        : ResizeImage.resizeIfNeeded(
            widget.cacheWidth,
            null,
            FileImage(widget.file),
          );
    _stream = provider.resolve(createLocalImageConfiguration(context));
    var synchronous = true;
    _listener = ImageStreamListener(
      (image, _) {
        if (!mounted || generation != _generation || token.isCancelled) {
          image.dispose();
          return;
        }
        _image?.dispose();
        _image = image;
        if (widget.firstFrameOnly && _stream != null && _listener != null) {
          _stream!.removeListener(_listener!);
          _stream = null;
          _listener = null;
        }
        widget.onReady();
        if (!synchronous) setState(() {});
      },
      onError: (Object error, StackTrace? stack) {
        if (!mounted || generation != _generation || token.isCancelled) return;
        _error = error;
        _stack = stack;
        if (!synchronous) setState(() {});
      },
    );
    _stream!.addListener(_listener!);
    synchronous = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(CancellableSourceFileImage old) {
    super.didUpdateWidget(old);
    if (old.file.path != widget.file.path ||
        old.cancellation != widget.cancellation ||
        old.cacheWidth != widget.cacheWidth ||
        old.cacheHeight != widget.cacheHeight ||
        old.firstFrameOnly != widget.firstFrameOnly) {
      _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cancellation.isCancelled) return const SizedBox.shrink();
    if (_error != null) return widget.failureBuilder(_error!, _stack);
    if (_image == null) {
      return widget.loading ?? const Center(child: CircularProgressIndicator());
    }
    return RawImage(
      image: _image!.image,
      scale: _image!.scale,
      fit: widget.fit,
    );
  }

  @override
  void dispose() {
    ++_generation;
    _detach();
    super.dispose();
  }
}
