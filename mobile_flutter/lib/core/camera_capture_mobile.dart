import 'package:camera/camera.dart' hide XFile;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'app_theme.dart';

Future<XFile?> capturePhotoFromCameraImpl(
  BuildContext context, {
  int maxWidth = 640,
}) async {
  return Navigator.of(context).push<XFile?>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _MobileLiveCameraScreen(maxWidth: maxWidth),
    ),
  );
}

class _MobileLiveCameraScreen extends StatefulWidget {
  final int maxWidth;

  const _MobileLiveCameraScreen({required this.maxWidth});

  @override
  State<_MobileLiveCameraScreen> createState() =>
      _MobileLiveCameraScreenState();
}

class _MobileLiveCameraScreenState extends State<_MobileLiveCameraScreen>
    with WidgetsBindingObserver {
  final ImagePicker _picker = ImagePicker();
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;
  CameraController? _controller;
  bool _initializing = true;
  bool _capturing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCameras();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      controller.dispose();
      _controller = null;
    } else if (state == AppLifecycleState.resumed && _cameras.isNotEmpty) {
      _startController(_cameras[_selectedCameraIndex]);
    }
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
      // Pilih kamera depan sebagai default untuk absensi wajah jika tersedia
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
        _error = 'Gagal mengakses kamera perangkat.\n($e)';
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
        _error =
            'Kamera live tidak dapat dimulai. Pastikan izin kamera sudah diizinkan.\n($e)';
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _initializing || _capturing) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    await _startController(_cameras[_selectedCameraIndex]);
  }

  Future<void> _capturePhoto() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _capturing ||
        _initializing) {
      return;
    }
    setState(() => _capturing = true);
    try {
      final shot = await controller.takePicture();
      if (!mounted) return;
      Navigator.of(context).pop(shot);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _error = 'Gagal mengambil foto: $e';
      });
    }
  }

  Future<void> _pickFromGallery() async {
    final file = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: widget.maxWidth.toDouble(),
    );
    if (!mounted) return;
    if (file != null) {
      Navigator.of(context).pop(file);
    }
  }

  Future<void> _fallbackNativeCamera() async {
    final file = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: widget.maxWidth.toDouble(),
    );
    if (!mounted) return;
    if (file != null) {
      Navigator.of(context).pop(file);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final isReady =
        controller != null && controller.value.isInitialized && !_initializing;

    return Scaffold(
      backgroundColor: const Color(0xFF0B1220),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        foregroundColor: Colors.white,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626),
                borderRadius: BorderRadius.circular(99),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fiber_manual_record, size: 9, color: Colors.white),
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
            const SizedBox(width: 10),
            const Text(
              'Kamera Absensi',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        actions: [
          if (_cameras.length > 1)
            IconButton(
              tooltip: 'Ganti Kamera Depan/Belakang',
              onPressed: _switchCamera,
              icon: const Icon(Icons.cameraswitch_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    color: const Color(0xFF111827),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (isReady)
                          Center(
                            child: AspectRatio(
                              aspectRatio: 1 / controller.value.aspectRatio,
                              child: CameraPreview(controller),
                            ),
                          ),
                        if (isReady) _buildFaceGuideOverlay(),
                        if (_initializing)
                          const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(color: Colors.white),
                                SizedBox(height: 12),
                                Text(
                                  'Membuka kamera live...',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.videocam_off_rounded,
                                    color: Colors.white70,
                                    size: 42,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _error!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      FilledButton.icon(
                                        onPressed: _initCameras,
                                        icon: const Icon(Icons.refresh_rounded),
                                        label: const Text('Coba Lagi'),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(
                                            color: Colors.white38,
                                          ),
                                        ),
                                        onPressed: _fallbackNativeCamera,
                                        icon: const Icon(Icons.camera_rounded),
                                        label: const Text('Kamera Bawaan'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white30),
                    ),
                    onPressed: _capturing ? null : _pickFromGallery,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Galeri'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                      ),
                      onPressed: (!isReady || _capturing) ? null : _capturePhoto,
                      icon: _capturing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.camera_alt_rounded),
                      label: Text(_capturing ? 'Mengambil...' : 'Ambil Foto'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFaceGuideOverlay() {
    return IgnorePointer(
      child: Stack(
        children: [
          Center(
            child: Container(
              width: 220,
              height: 270,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(130),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.78),
                  width: 2.5,
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: const Text(
                  'Posisikan wajah di dalam bingkai lalu tekan Ambil Foto',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
