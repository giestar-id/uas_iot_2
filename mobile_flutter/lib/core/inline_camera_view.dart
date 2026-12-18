import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'inline_camera_view_mobile.dart'
    if (dart.library.js_interop) 'inline_camera_view_web.dart';

/// Live camera preview embedded directly inline inside a page (no popup dialog),
/// with an "Ambil Foto" button that returns captured JPEG XFile via [onCaptured].
class InlineCameraView extends StatelessWidget {
  final ValueChanged<XFile> onCaptured;
  final bool busy;
  final int maxWidth;

  const InlineCameraView({
    super.key,
    required this.onCaptured,
    this.busy = false,
    this.maxWidth = 640,
  });

  @override
  Widget build(BuildContext context) {
    return buildInlineCameraViewImpl(
      onCaptured: onCaptured,
      busy: busy,
      maxWidth: maxWidth,
    );
  }
}
