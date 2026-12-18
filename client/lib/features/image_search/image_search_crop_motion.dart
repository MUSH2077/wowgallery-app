import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

/// Read-only compatibility shim for the exactly pinned pro_image_editor 13.5.0.
/// Its Done/undo/reset paths do not share a public animation-ready signal.
/// Observe both SDK-owned controllers; never change or dispose them. Upgrading
/// the pin requires the partial-rotation, reset and cancellation regressions.
class ImageSearchCropMotion {
  ImageSearchCropMotion(CropRotateEditorState editor)
    // ignore: invalid_use_of_protected_member
    : _rotation = editor.rotateCtrl,
      // ignore: invalid_use_of_protected_member
      _scale = editor.scaleCtrl {
    changes = Listenable.merge([_rotation, _scale]);
  }

  final AnimationController _rotation, _scale;
  late final Listenable changes;
  bool get isAnimating => _rotation.isAnimating || _scale.isAnimating;
}
