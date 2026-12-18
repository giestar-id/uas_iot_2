import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

int _inlineWebcamCounter = 0;

Widget buildInlineCameraViewImpl({
  required ValueChanged<XFile> onCaptured,
  required bool busy,
  required int maxWidth,
}) {
  return _WebInlineCameraView(
    onCaptured: onCaptured,
    busy: busy,
    maxWidth: maxWidth,
  );
}

class _VideoDeviceOption {
  final String deviceId;
  final String label;

  const _VideoDeviceOption({required this.deviceId, required this.label});
}

class _WebInlineCameraView extends StatefulWidget {
  final ValueChanged<XFile> onCaptured;
  final bool busy;
  final int maxWidth;

  const _WebInlineCameraView({
    required this.onCaptured,
    required this.busy,
    required this.maxWidth,
  });

  @override
  State<_WebInlineCameraView> createState() => _WebInlineCameraViewState();
}

class _WebInlineCameraViewState extends State<_WebInlineCameraView> {
  final ImagePicker _picker = ImagePicker();
  late final String _viewType;
  late final web.HTMLVideoElement _videoElement;
  web.MediaStream? _stream;
  List<_VideoDeviceOption> _devices = [];
  String? _selectedDeviceId;
  bool _starting = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _inlineWebcamCounter++;
    _viewType = 'smart-attendance-inline-cam-$_inlineWebcamCounter';
    _videoElement = web.HTMLVideoElement()
      ..autoplay = true
      ..muted = true
      ..playsInline = true
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover'
      ..style.borderRadius = '12px'
      ..style.transform = 'scaleX(-1)';

    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => _videoElement,
    );

    _startCamera();
  }

  Future<void> _refreshVideoDevices() async {
    try {
      final raw = await web.window.navigator.mediaDevices
          .enumerateDevices()
          .toDart;
      final list = <_VideoDeviceOption>[];
      var idx = 1;
      for (final d in raw.toDart) {
        if (d.kind == 'videoinput' && d.deviceId.isNotEmpty) {
          final label = d.label.trim().isNotEmpty ? d.label.trim() : 'Kamera $idx';
          list.add(_VideoDeviceOption(deviceId: d.deviceId, label: label));
          idx++;
        }
      }
      if (!mounted) return;
      setState(() {
        _devices = list;
        if (_selectedDeviceId == null && list.isNotEmpty) {
          _selectedDeviceId = list.first.deviceId;
        }
      });
    } catch (_) {
      // Abaikan jika browser membatasi enumerateDevices
    }
  }

  Future<void> _startCamera({String? deviceId}) async {
    _stopStream(_stream);
    _stream = null;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      web.MediaStream stream;
      try {
        final videoMap = <String, Object>{
          'width': {'ideal': 640},
          'height': {'ideal': 480},
        };
        if (deviceId != null && deviceId.isNotEmpty) {
          videoMap['deviceId'] = {'exact': deviceId};
        } else {
          videoMap['facingMode'] = 'user';
        }
        final constraints = web.MediaStreamConstraints(
          audio: false.toJS,
          video: videoMap.jsify()!,
        );
        stream = await web.window.navigator.mediaDevices
            .getUserMedia(constraints)
            .toDart;
      } catch (_) {
        final fallbackConstraints = web.MediaStreamConstraints(
          audio: false.toJS,
          video: (deviceId != null && deviceId.isNotEmpty)
              ? {'deviceId': {'exact': deviceId}}.jsify()!
              : true.toJS,
        );
        stream = await web.window.navigator.mediaDevices
            .getUserMedia(fallbackConstraints)
            .toDart;
      }
      if (!mounted) {
        _stopStream(stream);
        return;
      }
      _stream = stream;
      _videoElement.srcObject = stream;
      await _videoElement.play().toDart;
      await _refreshVideoDevices();
      if (!mounted) return;
      setState(() => _starting = false);
    } catch (e) {
      await _refreshVideoDevices();
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error =
            'Kamera laptop tidak dapat dibuka. Pastikan izin kamera di browser aktif dan tidak dipakai aplikasi lain.\n($e)';
      });
    }
  }

  void _stopStream(web.MediaStream? stream) {
    if (stream == null) return;
    final tracks = stream.getTracks().toDart;
    for (final track in tracks) {
      track.stop();
    }
  }

  @override
  void dispose() {
    _stopStream(_stream);
    _videoElement.srcObject = null;
    super.dispose();
  }

  void _captureNow() {
    if (widget.busy || _starting || _error != null) return;
    final vw = _videoElement.videoWidth;
    final vh = _videoElement.videoHeight;
    if (vw <= 0 || vh <= 0) return;

    int targetW = vw;
    int targetH = vh;
    if (vw > widget.maxWidth) {
      targetW = widget.maxWidth;
      targetH = ((vh * widget.maxWidth) / vw).round();
    }

    final canvas = web.HTMLCanvasElement()
      ..width = targetW
      ..height = targetH;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    ctx.drawImage(_videoElement, 0, 0, targetW, targetH);

    final dataUrl = canvas.toDataURL('image/jpeg', 0.88.toJS);
    final base64Part = dataUrl.split(',').last;
    final bytes = base64Decode(base64Part);

    final file = XFile.fromData(
      bytes,
      name: 'kamera_${DateTime.now().millisecondsSinceEpoch}.jpg',
      mimeType: 'image/jpeg',
    );
    widget.onCaptured(file);
  }

  Future<void> _pickFromGallery() async {
    if (widget.busy) return;
    final file = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: widget.maxWidth.toDouble(),
    );
    if (!mounted || file == null) return;
    widget.onCaptured(file);
  }

  @override
  Widget build(BuildContext context) {
    final isLive = !_starting && _error == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_devices.length > 1) ...[
          DropdownButtonFormField<String>(
            initialValue: _selectedDeviceId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Pilih Sumber Kamera',
              isDense: true,
              prefixIcon: Icon(Icons.videocam_outlined, size: 18),
            ),
            items: _devices
                .map(
                  (d) => DropdownMenuItem(
                    value: d.deviceId,
                    child: Text(d.label, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (val) {
              if (val == null) return;
              setState(() => _selectedDeviceId = val);
              _startCamera(deviceId: val);
            },
          ),
          const SizedBox(height: 10),
        ],
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF111827),
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_error == null) HtmlElementView(viewType: _viewType),
                if (isLive)
                  IgnorePointer(
                    child: Stack(
                      children: [
                        Positioned(
                          top: 10,
                          left: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.fiber_manual_record,
                                  size: 8,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'LIVE',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Center(
                          child: Container(
                            width: 170,
                            height: 210,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.78),
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_starting)
                  const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: Colors.white),
                        SizedBox(height: 10),
                        Text(
                          'Membuka kamera laptop...',
                          style: TextStyle(color: Colors.white, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: widget.busy ? null : _pickFromGallery,
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: const Text('Galeri'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _error != null
                  ? FilledButton.icon(
                      onPressed: () => _startCamera(deviceId: _selectedDeviceId),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Coba Lagi'),
                    )
                  : FilledButton.icon(
                      onPressed: (_starting || widget.busy) ? null : _captureNow,
                      icon: widget.busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.camera_alt_rounded, size: 18),
                      label: Text(
                        widget.busy ? 'Memproses Absensi...' : 'Ambil Foto',
                      ),
                    ),
            ),
          ],
        ),
      ],
    );
  }
}
