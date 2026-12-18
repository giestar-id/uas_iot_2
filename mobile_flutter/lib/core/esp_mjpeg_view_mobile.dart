import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

Widget buildEspMjpegViewImpl({
  required String streamUrl,
  Map<String, String>? headers,
  required Widget placeholder,
}) {
  return _MobileMjpegStreamWidget(
    streamUrl: streamUrl,
    headers: headers,
    placeholder: placeholder,
  );
}

class _MobileMjpegStreamWidget extends StatefulWidget {
  final String streamUrl;
  final Map<String, String>? headers;
  final Widget placeholder;

  const _MobileMjpegStreamWidget({
    required this.streamUrl,
    this.headers,
    required this.placeholder,
  });

  @override
  State<_MobileMjpegStreamWidget> createState() =>
      _MobileMjpegStreamWidgetState();
}

class _MobileMjpegStreamWidgetState extends State<_MobileMjpegStreamWidget> {
  HttpClient? _client;
  StreamSubscription<List<int>>? _sub;
  Uint8List? _currentFrame;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void didUpdateWidget(covariant _MobileMjpegStreamWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamUrl != widget.streamUrl) {
      _disconnect();
      _connect();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _disconnect();
    super.dispose();
  }

  void _disconnect() {
    _sub?.cancel();
    _sub = null;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> _connect() async {
    if (_disposed) return;
    _disconnect();

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    _client = client;

    try {
      final req = await client.getUrl(Uri.parse(widget.streamUrl));
      widget.headers?.forEach(req.headers.set);
      final resp = await req.close();
      if (_disposed || resp.statusCode != 200) {
        _scheduleReconnect();
        return;
      }

      final buffer = <int>[];
      int jpegStart = -1;

      _sub = resp.listen(
        (chunk) {
          if (_disposed) return;
          buffer.addAll(chunk);

          // Ekstrak frame JPEG utuh (0xFFD8 .. 0xFFD9) langsung dari stream TCP
          while (true) {
            if (jpegStart < 0) {
              jpegStart = _indexOfMarker(buffer, 0xFF, 0xD8, 0);
              if (jpegStart < 0) {
                if (buffer.length > 2) {
                  buffer.removeRange(0, buffer.length - 1);
                }
                break;
              }
              if (jpegStart > 0) {
                buffer.removeRange(0, jpegStart);
                jpegStart = 0;
              }
            }

            final jpegEnd = _indexOfMarker(buffer, 0xFF, 0xD9, jpegStart + 2);
            if (jpegEnd < 0) {
              // Cegah kebocoran buffer jika frame korup
              if (buffer.length > 1024 * 1024) {
                buffer.clear();
                jpegStart = -1;
              }
              break;
            }

            final frame = Uint8List.fromList(buffer.sublist(0, jpegEnd + 2));
            buffer.removeRange(0, jpegEnd + 2);
            jpegStart = -1;

            if (mounted) {
              setState(() => _currentFrame = frame);
            }
          }
        },
        onError: (_) => _scheduleReconnect(),
        onDone: _scheduleReconnect,
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  int _indexOfMarker(List<int> data, int b1, int b2, int start) {
    final limit = data.length - 1;
    for (var i = start; i < limit; i++) {
      if (data[i] == b1 && data[i + 1] == b2) {
        return i;
      }
    }
    return -1;
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (!_disposed) _connect();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_currentFrame == null) {
      return widget.placeholder;
    }
    return Image.memory(
      _currentFrame!,
      fit: BoxFit.cover,
      gaplessPlayback: true,
    );
  }
}
