import 'package:flutter/material.dart';

import 'esp_mjpeg_view_mobile.dart'
    if (dart.library.js_interop) 'esp_mjpeg_view_web.dart';

/// Smooth 30+ FPS MJPEG live viewer backed by a single persistent HTTP stream
/// (`GET /api/v1/camera/esp/stream`), avoiding choppy per-frame polling.
class EspMjpegView extends StatelessWidget {
  final String streamUrl;
  final Map<String, String>? headers;
  final Widget placeholder;

  const EspMjpegView({
    super.key,
    required this.streamUrl,
    this.headers,
    required this.placeholder,
  });

  @override
  Widget build(BuildContext context) {
    return buildEspMjpegViewImpl(
      streamUrl: streamUrl,
      headers: headers,
      placeholder: placeholder,
    );
  }
}
