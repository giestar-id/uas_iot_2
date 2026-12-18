import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'camera_capture_mobile.dart'
    if (dart.library.js_interop) 'camera_capture_web.dart';

/// Opens live webcam capture on Web (Chrome/Edge) and native camera on Android.
Future<XFile?> capturePhotoFromCamera(
  BuildContext context, {
  int maxWidth = 640,
}) {
  return capturePhotoFromCameraImpl(context, maxWidth: maxWidth);
}
