import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/camera_capture.dart';
import '../core/settings_provider.dart';
import '../models/student.dart';
import '../services/attendance_api_service.dart';

class StudentFormScreen extends StatefulWidget {
  final Student? student;
  final String? initialRfidUid;

  const StudentFormScreen({
    super.key,
    this.student,
    this.initialRfidUid,
  });

  @override
  State<StudentFormScreen> createState() => _StudentFormScreenState();
}

class _StudentFormScreenState extends State<StudentFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nisController;
  late final TextEditingController _nameController;
  late final TextEditingController _classController;
  late final TextEditingController _rfidController;
  final ImagePicker _picker = ImagePicker();

  Student? _currentStudent;
  final List<XFile> _pendingPhotos = [];
  bool _saving = false;
  bool _fetchingRfid = false;
  bool _autoListenRfid = true;
  bool _uploadingFaces = false;
  bool _changed = false;
  String? _lastAutoFilledUid;
  Timer? _rfidPollTimer;

  bool get _isEdit => _currentStudent != null;

  @override
  void initState() {
    super.initState();
    _currentStudent = widget.student;
    _nisController = TextEditingController(text: _currentStudent?.nis ?? '');
    _nameController = TextEditingController(text: _currentStudent?.name ?? '');
    _classController =
        TextEditingController(text: _currentStudent?.className ?? '');
    final initRfid = _currentStudent?.rfidUid ?? widget.initialRfidUid ?? '';
    _rfidController = TextEditingController(text: initRfid);
    if (widget.initialRfidUid != null && widget.initialRfidUid!.isNotEmpty) {
      _lastAutoFilledUid = widget.initialRfidUid;
    }
    // Dengarkan otomatis kartu RFID baru dari RC522 saat form pendaftaran terbuka
    _autoListenRfid = !_isEdit || (_currentStudent?.rfidUid?.isEmpty ?? true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncRfidListener());
  }

  void _syncRfidListener() {
    _rfidPollTimer?.cancel();
    if (!_autoListenRfid) return;
    _pollUnregisteredRfid();
    _rfidPollTimer = Timer.periodic(
      const Duration(milliseconds: 1200),
      (_) => _pollUnregisteredRfid(),
    );
  }

  Future<void> _pollUnregisteredRfid() async {
    if (!mounted || !_autoListenRfid || _saving) return;
    try {
      final uid = await _api().getLastUnregisteredRfid();
      if (!mounted || uid == null || uid.isEmpty) return;
      if (uid != _lastAutoFilledUid && _rfidController.text.trim() != uid) {
        _lastAutoFilledUid = uid;
        setState(() {
          _rfidController.text = uid;
        });
        unawaited(HapticFeedback.mediumImpact());
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Kartu RFID terbaca: $uid — silakan isi nama siswa lalu Simpan.',
              ),
              backgroundColor: AppColors.successFg,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
            ),
          );
      }
    } catch (_) {
      // Abaikan gangguan polling sementara
    }
  }

  @override
  void dispose() {
    _rfidPollTimer?.cancel();
    _nisController.dispose();
    _nameController.dispose();
    _classController.dispose();
    _rfidController.dispose();
    super.dispose();
  }

  AttendanceApiService _api() {
    final settings = context.read<SettingsProvider>();
    return AttendanceApiService(
      baseUrl: settings.baseUrl,
      apiKey: settings.apiKey,
    );
  }

  Future<void> _fetchLastCard() async {
    setState(() => _fetchingRfid = true);
    try {
      final uid = await _api().getLastUnregisteredRfid();
      if (!mounted) return;
      if (uid == null || uid.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Belum ada kartu baru terbaca. Tempelkan kartu pelajar ke alat scan terlebih dahulu.',
            ),
          ),
        );
      } else {
        setState(() => _rfidController.text = uid);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nomor kartu berhasil diisi: $uid')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengambil nomor kartu: $e')),
      );
    } finally {
      if (mounted) setState(() => _fetchingRfid = false);
    }
  }

  Future<bool> _tryAutoSyncFaceModel() async {
    try {
      await _api().trainMlModel();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveStudent() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final rfidText = _rfidController.text.trim();
      var saved = _isEdit
          ? await _api().updateStudent(
              id: _currentStudent!.id,
              nis: _nisController.text.trim(),
              name: _nameController.text.trim(),
              className: _classController.text.trim(),
              rfidUid: rfidText.isEmpty ? null : rfidText,
              clearRfid: rfidText.isEmpty,
            )
          : await _api().createStudent(
              nis: _nisController.text.trim(),
              name: _nameController.text.trim(),
              className: _classController.text.trim(),
              rfidUid: rfidText.isEmpty ? null : rfidText,
            );

      String notice = 'Data ${saved.name} berhasil disimpan.';
      Color noticeColor = AppColors.successFg;

      // Jika guru sudah memilih foto saat tambah siswa, langsung unggah sekaligus.
      if (_pendingPhotos.isNotEmpty) {
        final uploadRes = await _api().uploadStudentFaces(
          studentId: saved.id,
          imageFiles: List<XFile>.from(_pendingPhotos),
          source: 'FLUTTER',
        );
        _pendingPhotos.clear();

        if (uploadRes.savedCount > 0) {
          final synced = await _tryAutoSyncFaceModel();
          notice = synced
              ? '${saved.name} & ${uploadRes.savedCount} foto tersimpan. Pengenalan wajah siap!'
              : '${saved.name} & ${uploadRes.savedCount} foto tersimpan.';
        } else {
          notice =
              'Data ${saved.name} tersimpan, tetapi wajah tidak terdeteksi pada foto yang dipilih.';
          noticeColor = AppColors.warnFg;
        }

        final updatedList = await _api().getStudents(search: saved.nis);
        final refreshed =
            updatedList.where((s) => s.id == saved.id).firstOrNull;
        if (refreshed != null) saved = refreshed;
      }

      if (!mounted) return;
      setState(() {
        _currentStudent = saved;
        _rfidController.text = saved.rfidUid ?? '';
        _changed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notice), backgroundColor: noticeColor),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'), backgroundColor: AppColors.dangerFg),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickFaces({required bool fromCamera}) async {
    final files = <XFile>[];
    if (fromCamera) {
      final photo = await capturePhotoFromCamera(context, maxWidth: 800);
      if (photo != null) files.add(photo);
    } else {
      final photos = await _picker.pickMultiImage(
        imageQuality: 85,
        maxWidth: 800,
      );
      files.addAll(photos);
    }
    if (files.isEmpty) return;

    // Jika siswa baru (belum disimpan ke server), simpan sementara di daftar pending.
    if (!_isEdit) {
      setState(() {
        _pendingPhotos.addAll(files);
      });
      return;
    }

    // Jika siswa sudah ada, langsung unggah ke server & sinkronkan pengenalan wajah.
    setState(() => _uploadingFaces = true);
    try {
      final res = await _api().uploadStudentFaces(
        studentId: _currentStudent!.id,
        imageFiles: files,
        source: 'FLUTTER',
      );
      bool synced = false;
      if (res.savedCount > 0) {
        synced = await _tryAutoSyncFaceModel();
      }

      final updatedList = await _api().getStudents(search: _currentStudent!.nis);
      if (!mounted) return;
      final refreshed =
          updatedList.where((s) => s.id == _currentStudent!.id).firstOrNull;
      setState(() {
        if (refreshed != null) _currentStudent = refreshed;
        _changed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.savedCount > 0
                ? (synced
                    ? '${res.savedCount} foto wajah disimpan & pengenalan wajah diperbarui.'
                    : '${res.savedCount} foto wajah disimpan.')
                : 'Wajah tidak terdeteksi pada foto yang dipilih.',
          ),
          backgroundColor:
              res.savedCount > 0 ? AppColors.successFg : AppColors.warnFg,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'), backgroundColor: AppColors.dangerFg),
      );
    } finally {
      if (mounted) setState(() => _uploadingFaces = false);
    }
  }

  Future<void> _clearFaces() async {
    if (_currentStudent == null) return;
    try {
      final deleted =
          await _api().deleteStudentFaces(studentId: _currentStudent!.id);
      await _tryAutoSyncFaceModel();
      final updatedList = await _api().getStudents(search: _currentStudent!.nis);
      if (!mounted) return;
      final refreshed =
          updatedList.where((s) => s.id == _currentStudent!.id).firstOrNull;
      setState(() {
        if (refreshed != null) _currentStudent = refreshed;
        _changed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$deleted foto wajah dihapus')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus foto: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final savedCount = _currentStudent?.faceSampleCount ?? 0;
    final totalBadgeCount = _isEdit ? savedCount : _pendingPhotos.length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEdit ? 'Profil Siswa' : 'Tambah Siswa Baru'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context, _changed),
          ),
        ),
        body: ResponsiveBody(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Identitas Siswa',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _nameController,
                          decoration: const InputDecoration(
                            labelText: 'Nama Lengkap',
                            hintText: 'Contoh: Aji Subekti',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Nama wajib diisi'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _nisController,
                                decoration: const InputDecoration(
                                  labelText: 'NIS',
                                  hintText: 'Nomor Induk',
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                        ? 'NIS wajib diisi'
                                        : null,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _classController,
                                decoration: const InputDecoration(
                                  labelText: 'Kelas',
                                  hintText: 'Contoh: X-IPA-1',
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                        ? 'Kelas wajib diisi'
                                        : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _rfidController,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            labelText: 'Kode Kartu RFID',
                            hintText: 'Tempel kartu ke RC522, kode otomatis masuk',
                            prefixIcon: const Icon(Icons.badge_outlined),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_rfidController.text.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Kosongkan kode kartu',
                                    onPressed: () {
                                      setState(() {
                                        _rfidController.clear();
                                        _lastAutoFilledUid = null;
                                      });
                                    },
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                  ),
                                IconButton(
                                  tooltip: 'Ambil kartu terakhir yang ditempel',
                                  onPressed: _fetchingRfid ? null : _fetchLastCard,
                                  icon: _fetchingRfid
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.sensors_rounded),
                                ),
                              ],
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            setState(() {
                              _autoListenRfid = !_autoListenRfid;
                            });
                            _syncRfidListener();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: _autoListenRfid
                                  ? AppColors.rfidBg
                                  : AppColors.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _autoListenRfid
                                    ? AppColors.rfidFg.withValues(alpha: 0.35)
                                    : AppColors.border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _autoListenRfid
                                      ? Icons.nfc_rounded
                                      : Icons.nfc_outlined,
                                  size: 16,
                                  color: _autoListenRfid
                                      ? AppColors.rfidFg
                                      : AppColors.muted,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _autoListenRfid
                                        ? 'Mode Scan RFID Otomatis Aktif — tempel kartu di alat RC522, kode langsung terisi'
                                        : 'Mode Scan RFID Otomatis Nonaktif (ketuk untuk mengaktifkan)',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: _autoListenRfid
                                          ? AppColors.rfidFg
                                          : AppColors.muted,
                                    ),
                                  ),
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
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.face_retouching_natural_rounded,
                              color: AppColors.faceFg, size: 22),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Foto Wajah untuk Absensi',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.faceBg,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              _isEdit
                                  ? '$totalBadgeCount foto'
                                  : '$totalBadgeCount dipilih',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.faceFg,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Tambahkan minimal 2–5 foto wajah siswa yang jelas (cahaya cukup) agar kamera dapat mengenali otomatis.',
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                      if (!_isEdit && _pendingPhotos.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: List.generate(_pendingPhotos.length, (i) {
                            final name = _pendingPhotos[i].name;
                            return InputChip(
                              avatar: const Icon(Icons.image_outlined, size: 15),
                              label: Text(
                                name.length > 20
                                    ? '${name.substring(0, 17)}...'
                                    : name,
                                style: const TextStyle(fontSize: 11),
                              ),
                              onDeleted: () =>
                                  setState(() => _pendingPhotos.removeAt(i)),
                            );
                          }),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: (_uploadingFaces || _saving)
                                  ? null
                                  : () => _pickFaces(fromCamera: true),
                              icon: const Icon(Icons.camera_alt_rounded,
                                  size: 18),
                              label: const Text('Ambil Foto'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: (_uploadingFaces || _saving)
                                  ? null
                                  : () => _pickFaces(fromCamera: false),
                              icon: _uploadingFaces
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.photo_library_rounded,
                                      size: 18),
                              label: const Text('Pilih Galeri'),
                            ),
                          ),
                        ],
                      ),
                      if (_isEdit && savedCount > 0) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _clearFaces,
                            child: const Text(
                              'Hapus semua foto wajah',
                              style: TextStyle(color: AppColors.dangerFg),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: (_saving || _uploadingFaces) ? null : _saveStudent,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_rounded),
                  label: Text(
                    _saving
                        ? 'Menyimpan...'
                        : (_isEdit
                            ? 'Simpan Perubahan'
                            : (_pendingPhotos.isNotEmpty
                                ? 'Simpan Siswa & ${_pendingPhotos.length} Foto'
                                : 'Simpan Data Siswa')),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
