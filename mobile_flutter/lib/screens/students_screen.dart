import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/settings_provider.dart';
import '../models/ml_status.dart';
import '../models/student.dart';
import '../services/attendance_api_service.dart';
import 'student_form_screen.dart';

class StudentsScreen extends StatefulWidget {
  final VoidCallback onOpenSettings;

  const StudentsScreen({super.key, required this.onOpenSettings});

  @override
  State<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends State<StudentsScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<Student> _students = [];
  MlStatus? _mlStatus;
  String? _detectedUnregisteredRfid;
  String _selectedClass = 'ALL';
  bool _loading = true;
  bool _syncing = false;
  String? _error;
  Timer? _rfidTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAll();
      _pollPendingRfid();
      _rfidTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _pollPendingRfid(),
      );
    });
  }

  @override
  void dispose() {
    _rfidTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pollPendingRfid() async {
    if (!mounted) return;
    try {
      final uid = await _api().getLastUnregisteredRfid();
      if (!mounted) return;
      if (uid != _detectedUnregisteredRfid) {
        setState(() => _detectedUnregisteredRfid = uid);
      }
    } catch (_) {
      // Abaikan gangguan polling sementara
    }
  }

  AttendanceApiService _api() {
    final settings = context.read<SettingsProvider>();
    return AttendanceApiService(
      baseUrl: settings.baseUrl,
      apiKey: settings.apiKey,
    );
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = _api();
      final results = await Future.wait([
        api.getStudents(search: _searchController.text.trim()),
        api.getMlStatus(),
      ]);
      if (!mounted) return;
      setState(() {
        _students = results[0] as List<Student>;
        _mlStatus = results[1] as MlStatus;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _syncFaceRecognition() async {
    setState(() => _syncing = true);
    try {
      final res = await _api().trainMlModel();
      if (!mounted) return;
      await _loadAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Pengenalan wajah diperbarui untuk ${res.numClasses} siswa.',
          ),
          backgroundColor: AppColors.successFg,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$e'),
          backgroundColor: AppColors.dangerFg,
        ),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openForm([Student? student, String? initialRfidUid]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => StudentFormScreen(
          student: student,
          initialRfidUid: initialRfidUid,
        ),
      ),
    );
    if (changed == true) {
      await _loadAll();
      await _pollPendingRfid();
    }
  }

  Future<void> _confirmDelete(Student student) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Data Siswa?'),
        content: Text(
          'Data ${student.name} (Kelas ${student.className}) beserta foto wajahnya akan dihapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.dangerFg),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _api().deleteStudent(student.id);
      if (!mounted) return;
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final classes = _students
        .map((s) => s.className)
        .where((c) => c.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    if (_selectedClass != 'ALL' && !classes.contains(_selectedClass)) {
      _selectedClass = 'ALL';
    }
    final visibleStudents = _selectedClass == 'ALL'
        ? _students
        : _students.where((s) => s.className == _selectedClass).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Data Siswa'),
        actions: [
          IconButton(
            tooltip: 'Segarkan',
            onPressed: _loadAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Pengaturan Koneksi',
            onPressed: widget.onOpenSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Tambah Siswa'),
      ),
      body: ResponsiveBody(
        child: RefreshIndicator(
          onRefresh: _loadAll,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 92),
            children: [
              if (_detectedUnregisteredRfid != null &&
                  _detectedUnregisteredRfid!.isNotEmpty) ...[
                _buildUnregisteredRfidBanner(_detectedUnregisteredRfid!),
                const SizedBox(height: 10),
              ],
              if (_mlStatus != null) _buildFaceSystemBanner(_mlStatus!),
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Cari nama atau NIS siswa...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchController.clear();
                            _loadAll();
                          },
                          icon: const Icon(Icons.close_rounded),
                        )
                      : null,
                ),
                onSubmitted: (_) => _loadAll(),
                onChanged: (_) => setState(() {}),
              ),
              if (classes.length > 1) ...[
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('Semua Kelas'),
                        selected: _selectedClass == 'ALL',
                        selectedColor: AppColors.primarySoft,
                        onSelected: (_) =>
                            setState(() => _selectedClass = 'ALL'),
                      ),
                      ...classes.map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: ChoiceChip(
                            label: Text('Kelas $c'),
                            selected: _selectedClass == c,
                            selectedColor: AppColors.primarySoft,
                            onSelected: (_) =>
                                setState(() => _selectedClass = c),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Card(
                  color: AppColors.dangerBg,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'Gagal memuat data siswa. Pastikan server sekolah aktif.',
                      style: const TextStyle(color: AppColors.dangerFg),
                    ),
                  ),
                )
              else if (visibleStudents.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(28),
                    child: Column(
                      children: [
                        Icon(Icons.school_outlined,
                            size: 36, color: AppColors.muted),
                        SizedBox(height: 8),
                        Text(
                          'Belum ada data siswa',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Tekan tombol "Tambah Siswa" untuk mendaftarkan siswa baru.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ...visibleStudents.map(_buildStudentCard),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUnregisteredRfidBanner(String uid) {
    return Card(
      color: AppColors.rfidBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.rfidFg.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.nfc_rounded, color: AppColors.rfidFg, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Kartu RFID Terdeteksi: $uid',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.rfidFg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Kartu belum terdaftar. Ketuk Daftarkan untuk langsung mengisi nama siswa.',
                    style: TextStyle(fontSize: 12, color: AppColors.ink),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.rfidFg,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onPressed: () => _openForm(null, uid),
              child: const Text('Daftarkan'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFaceSystemBanner(MlStatus ml) {
    final needsSync = !ml.isReady ||
        ml.totalStoredEmbeddings != ml.totalSamples ||
        ml.eligibleStudentsCount != ml.numClasses;

    return Card(
      color: needsSync ? AppColors.warnBg : AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: needsSync
              ? AppColors.warnFg.withValues(alpha: 0.35)
              : AppColors.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              needsSync
                  ? Icons.face_retouching_natural_rounded
                  : Icons.verified_user_rounded,
              color: needsSync ? AppColors.warnFg : AppColors.successFg,
              size: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    needsSync
                        ? 'Perbarui Pengenalan Wajah'
                        : 'Pengenalan Wajah Siap',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: needsSync ? AppColors.warnFg : AppColors.ink,
                    ),
                  ),
                  Text(
                    needsSync
                        ? 'Tekan perbarui setelah menambah foto siswa baru.'
                        : '${ml.numClasses} siswa siap dikenali otomatis oleh kamera.',
                    style: TextStyle(
                      fontSize: 12,
                      color: needsSync ? AppColors.warnFg : AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _syncing ? null : _syncFaceRecognition,
              style: FilledButton.styleFrom(
                backgroundColor:
                    needsSync ? AppColors.warnFg : AppColors.primary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              child: _syncing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Perbarui'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStudentCard(Student s) {
    final faceReady = s.faceSampleCount >= 2;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openForm(s),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: AppColors.primarySoft,
                  child: Text(
                    s.name.isNotEmpty ? s.name[0].toUpperCase() : '?',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Kelas ${s.className} • NIS ${s.nis}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _InfoPill(
                            icon: Icons.face_rounded,
                            label: faceReady
                                ? 'Wajah Siap (${s.faceSampleCount} foto)'
                                : 'Foto Wajah (${s.faceSampleCount})',
                            fg: faceReady ? AppColors.faceFg : AppColors.muted,
                            bg: faceReady ? AppColors.faceBg : AppColors.surface,
                          ),
                          _InfoPill(
                            icon: Icons.badge_rounded,
                            label: s.hasRfid
                                ? 'Kartu: ${s.rfidUid}'
                                : 'Belum Ada Kartu',
                            fg: s.hasRfid ? AppColors.rfidFg : AppColors.muted,
                            bg: s.hasRfid ? AppColors.rfidBg : AppColors.surface,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Hapus siswa',
                  onPressed: () => _confirmDelete(s),
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.muted,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color fg;
  final Color bg;

  const _InfoPill({
    required this.icon,
    required this.label,
    required this.fg,
    required this.bg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
