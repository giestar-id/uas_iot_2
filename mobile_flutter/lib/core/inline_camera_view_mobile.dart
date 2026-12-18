import 'package:camera/camera.dart' hide XFile;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

Widget buildInlineCameraViewImpl({
  required ValueChanged<XFile> onCaptured,
  required bool busy,
  required int maxWidth,
}) {
  return _MobileInlineCameraView(
    onCaptured: onCaptured,
    busy: busy,
    maxWidth: maxWidth,
  );
}

class _MobileInlineCameraView extends StatefulWidget {
  final ValueChanged<XFile> onCaptured;
  final bool busy;
  final int maxWidth;

  const _MobileInlineCameraView({
    required this.onCaptured,
    required this.busy,
    required this.maxWidth,
  });

  @override
  State<_MobileInlineCameraView> createState() =>
      _MobileInlineCameraViewState();
}

class _MobileInlineCameraViewState extends State<_MobileInlineCameraView> {
  final ImagePicker _picker = ImagePicker();
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;
  CameraController? _controller;
  bool _initializing = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCameras();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initCameras() async {
    setState(() {
      _initializing = true;
      _error = null;
    });
    try {
      final cams = await availableCameras();
      if (!mounted) return;
      if (cams.isEmpty) {
        setState(() {
          _initializing = false;
          _error = 'Kamera tidak ditemukan pada perangkat ini.';
        });
        return;
      }
      final frontIndex = cams.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      _cameras = cams;
      _selectedCameraIndex = frontIndex >= 0 ? frontIndex : 0;
      await _startController(_cameras[_selectedCameraIndex]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = 'Gagal membuka kamera perangkat.\n($e)';
      });
    }
  }

  Future<void> _startController(CameraDescription camera) async {
    setState(() {
      _initializing = true;
      _error = null;
    });
    final prev = _controller;
    _controller = null;
    await prev?.dispose();

    final controller = CameraController(
      camera,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _initializing = false;
      });
    } catch (e) {
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = 'Kamera tidak dapat dimulai.\n($e)';
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _initializing || widget.busy) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    await _startController(_cameras[_selectedCameraIndex]);
  }

  Future<void> _captureNow() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _initializing ||
        widget.busy) {
      return;
    }
    try {
      final shot = await controller.takePicture();
      if (!mounted) return;
      widget.onCaptured(shot);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Gagal mengambil foto: $e');
    }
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
    final controller = _controller;
    final isReady =
        controller != null && controller.value.isInitialized && !_initializing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
                if (isReady) CameraPreview(controller),
                if (isReady && _cameras.length > 1)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _switchCamera,
                      icon: const Icon(Icons.cameraswitch_rounded, size: 18),
                    ),
                  ),
                if (_initializing)
                  const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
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
                      onPressed: _initCameras,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Coba Lagi'),
                    )
                  : FilledButton.icon(
                      onPressed: (!isReady || widget.busy) ? null : _captureNow,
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
