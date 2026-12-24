part of 'source_registry.dart';

/// A temporary chooser copy tied to the current source, account and video.
class SelectedCommentImage {
  SelectedCommentImage._(this._input, this._work, this._binding)
    : preview = ResizeImage(FileImage(_input._file), width: 256);

  final SelectedImageSearchInput _input;
  final WorkRef _work;
  final String _binding;
  final ImageProvider preview;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await preview.evict();
    } finally {
      await _input.close();
    }
  }
}

class _CommentUploadAttempt {
  _CommentUploadAttempt({
    required this.work,
    required this.binding,
    required this.operation,
    required this.package,
    required this.target,
    required this.pageOrigin,
    required this.fileField,
    required this.fields,
    required this.images,
  });

  final WorkRef work;
  final String binding, operation, fileField;
  final SourcePackage package;
  final Uri target, pageOrigin;
  final Map<String, String> fields;
  final Map<String, SelectedCommentImage> images;
  final consumed = <String>{};
}

extension SourceCommentImages on SourceRegistry {
  Future<SelectedCommentImage?> pickCommentImage(WorkRef work) async {
    final binding = browseSessionContext(work.instanceId);
    final input = await pickImageSearchInput();
    if (input == null) return null;
    if (binding != browseSessionContext(work.instanceId) ||
        !const {'image/jpeg', 'image/png'}.contains(input.mimeType) ||
        input.bytes > 10 * 1024 * 1024) {
      await input.close();
      throw const PluginExecutionException(
        '请选择不超过 10 MB 的 JPEG 或 PNG 图片',
        code: 'input_permission',
      );
    }
    return SelectedCommentImage._(input, work, binding);
  }

  /// The picker does no network I/O. Only this explicit send creates upload
  /// handles, and a handle can be consumed once during the guarded write.
  Future<Map<String, dynamic>> sendCommentWithImages(
    WorkRef work,
    Map<String, dynamic> parameters,
    List<SelectedCommentImage> images,
  ) async {
    final input = List<SelectedCommentImage>.of(images, growable: false);
    final binding = browseSessionContext(work.instanceId);
    final instance = store.find(work.instanceId);
    final source = await package(instance.pluginId);
    final editor = (await describe(instance)).commentEditor;
    final configuration = jsonMap(editor['imageUpload']);
    final limit = configuration['limit'];
    final prefix = editor['workIdPrefix'];
    final operation = editor['operation'];
    if (editor['enabled'] != true ||
        operation is! String ||
        parameters['id'] != work.id ||
        parameters['parentId'] != null ||
        !source.manifest.permissions.contains('commentUpload') ||
        !source.manifest.requiredHostCapabilities.contains(
          'comments.imageUpload',
        ) ||
        (prefix is String && !work.id.startsWith(prefix)) ||
        limit is! int ||
        limit < 1 ||
        limit > 9 ||
        input.isEmpty ||
        input.length > limit ||
        input.toSet().length != input.length ||
        input.any(
          (image) =>
              image._closed ||
              image._work.id != work.id ||
              image._work.instanceId != work.instanceId ||
              image._binding != binding ||
              !identical(image._input.registry, this),
        ) ||
        browseSessionContext(work.instanceId) != binding) {
      _commentGrantDenied();
    }
    final declaration = SourceImageUploadTarget.fromJson(configuration);
    final target = declaration.origin.replace(path: declaration.path);
    final pageOrigin = SourceImageUploadTarget.fromJson({
      'origin': configuration['pageOrigin'],
      'path': '/',
    }).origin;
    final fileField = configuration['fileField'];
    final fields = jsonMap(configuration['fields']);
    final formKey = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$');
    if (fileField is! String ||
        !formKey.hasMatch(fileField) ||
        fields.length > 8 ||
        fields.containsKey(fileField) ||
        fields.containsKey('csrf') ||
        fields.entries.any(
          (v) =>
              !formKey.hasMatch(v.key) ||
              v.value is! String ||
              (v.value as String).length > 256,
        )) {
      _commentGrantDenied();
    }
    bridge.checkUri(source.manifest, instance, target, allowUserSlots: false);
    bridge.checkUri(
      source.manifest,
      instance,
      pageOrigin,
      allowUserSlots: false,
    );
    final random = Random.secure();
    final handles = <String, SelectedCommentImage>{};
    for (final image in input) {
      final handle = base64UrlEncode(
        List.generate(24, (_) => random.nextInt(256)),
      );
      handles[handle] = image;
    }
    final attempt = _CommentUploadAttempt(
      work: work,
      binding: binding,
      operation: operation,
      package: source,
      target: target,
      pageOrigin: pageOrigin,
      fileField: fileField,
      fields: fields.cast<String, String>(),
      images: handles,
    );
    for (final handle in handles.keys) {
      _commentUploadAttempts[handle] = attempt;
    }
    try {
      return await call(work.instanceId, operation, {
        ...parameters,
        '_commentUploadHandles': handles.keys.toList(),
      });
    } finally {
      for (final handle in handles.keys) {
        _commentUploadAttempts.remove(handle);
      }
    }
  }

  Future<Map<String, dynamic>> _sendScopedCommentImage(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution,
  ) async {
    final handle = arguments['handle'], csrf = arguments['csrf'];
    final cookie = arguments['cookie'],
        handles = parameters['_commentUploadHandles'];
    final attempt = _commentUploadAttempts[handle];
    if (handle is! String ||
        attempt == null ||
        attempt.work.instanceId != instance.id ||
        attempt.work.id != parameters['id'] ||
        parameters['parentId'] != null ||
        operation != attempt.operation ||
        attempt.package.manifest.id != source.manifest.id ||
        attempt.package.manifest.version != source.manifest.version ||
        attempt.package.source != source.source ||
        !source.manifest.permissions.contains('commentUpload') ||
        !source.manifest.requiredHostCapabilities.contains(
          'comments.imageUpload',
        ) ||
        handles is! List ||
        !listEquals(handles, attempt.images.keys.toList()) ||
        arguments.length != 3 ||
        csrf is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(csrf) ||
        cookie is! String ||
        cookie.isEmpty ||
        cookie.length > 32768 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(cookie)) {
      _commentGrantDenied();
    }
    final image = attempt.images[handle]!;
    void check() {
      checkExecution();
      if (!identical(_commentUploadAttempts[handle], attempt) ||
          browseSessionContext(instance.id) != attempt.binding ||
          image._closed ||
          cancel.isCancelled ||
          _cacheDisposal != null) {
        _commentGrantDenied();
      }
      image._input._check();
      bridge.checkUri(
        source.manifest,
        instance,
        attempt.target,
        allowUserSlots: false,
      );
    }

    check();
    if (!attempt.consumed.add(handle)) _commentGrantDenied();

    // The existing bounded encoder strips source metadata. A short-lived copy
    // is encoded separately, leaving the chooser receipt available for retry.
    final session = MediaWorkSession.selectedImage(this, image._input);
    try {
      return await session.use((file, _, _) async {
        final accepted = SourceImageSearchDescription.fromJson({
          'acceptedMimeTypes': ['image/jpeg', 'image/png'],
          'maxBytes': SourceImageSearchLimits.maxUploadBytes,
          'maxWidth': 4096,
          'maxHeight': 4096,
          'uploadTargets': [
            {'origin': attempt.target.origin, 'path': attempt.target.path},
          ],
        });
        final prepared = await prepareImageSearchImage(session, accepted);
        check();
        final encoding = await prepared.encoding;
        final part = await MultipartFile.fromFile(
          file.path,
          filename: encoding.mimeType == 'image/png'
              ? 'comment.png'
              : 'comment.jpg',
          contentType: DioMediaType.parse(encoding.mimeType),
        );
        check();
        final result = await bridge.request(source.manifest, instance, {
          'url': attempt.target.toString(),
          'method': 'POST',
          'data': FormData.fromMap({
            ...attempt.fields,
            'csrf': csrf,
            attempt.fileField: part,
          }),
          'headers': {
            'Cookie': cookie,
            'Origin': attempt.pageOrigin.origin,
            'Referer': attempt.pageOrigin.replace(path: '/').toString(),
          },
          'responseType': 'json',
          'maxBytes': 64 * 1024,
          'redirectPolicy': 'reject',
        }, cancel);
        check();
        return {...result, 'bytes': prepared.bytes};
      });
    } finally {
      await session._closeCopyPreservingSelection();
    }
  }
}

Never _commentGrantDenied() => throw const PluginExecutionException(
  'Comment image upload grant is invalid or expired',
  code: 'upload_grant',
);
