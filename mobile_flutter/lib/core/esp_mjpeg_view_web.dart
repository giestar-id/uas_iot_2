import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

int _mjpegViewSeq = 0;

Widget buildEspMjpegViewImpl({
  required String streamUrl,
  Map<String, String>? headers,
  required Widget placeholder,
}) {
  return _WebMjpegStreamWidget(
    streamUrl: streamUrl,
    placeholder: placeholder,
  );
}

class _WebMjpegStreamWidget extends StatefulWidget {
  final String streamUrl;
  final Widget placeholder;

  const _WebMjpegStreamWidget({
    required this.streamUrl,
    required this.placeholder,
  });

  @override
  State<_WebMjpegStreamWidget> createState() => _WebMjpegStreamWidgetState();
}

class _WebMjpegStreamWidgetState extends State<_WebMjpegStreamWidget> {
  late final String _viewType;
  late final web.HTMLImageElement _img;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _mjpegViewSeq++;
    _viewType = 'esp32-mjpeg-stream-$_mjpegViewSeq';
    _img = web.HTMLImageElement()
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover'
      ..style.display = 'block'
      ..src = widget.streamUrl;

    _img.onLoad.listen((_) {
      if (mounted && !_loaded) {
        setState(() => _loaded = true);
      }
    });
    _img.onError.listen((_) {
      if (mounted && _loaded) {
        setState(() => _loaded = false);
      }
    });

    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => _img,
    );
  }

  @override
  void didUpdateWidget(covariant _WebMjpegStreamWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamUrl != widget.streamUrl) {
      _loaded = false;
      _img.src = widget.streamUrl;
    }
  }

  @override
  void dispose() {
    // Hentikan stream MJPEG secara bersih agar tidak menyisakan koneksi terbuka di browser
    _img.src = '';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        HtmlElementView(viewType: _viewType),
        if (!_loaded) widget.placeholder,
      ],
    );
  }
}
