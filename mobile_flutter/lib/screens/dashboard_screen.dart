import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/camera_capture.dart';
import '../core/settings_provider.dart';
import '../models/attendance.dart';
import '../models/ml_status.dart';
import '../models/student.dart';
import '../services/attendance_api_service.dart';
import '../widgets/ml_analysis_section.dart';

class DashboardScreen extends StatefulWidget {
  final VoidCallback onOpenSettings;
  final bool autoLoad;

  const DashboardScreen({
    super.key,
    required this.onOpenSettings,
    this.autoLoad = true,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  AttendanceSummary? _summary;
  List<Student> _allStudents = [];
  AttendanceActionResult? _lastAction;
  LastFacePhotoMeta? _lastPhotoMeta;
  EspCameraStatus? _espStatus;
  MlEvaluation? _mlEval;
  bool _retrainingMl = false;
  bool _submittingFace = false;
  String _cameraSource = 'ESP'; // 'ESP' atau 'LAPTOP'
  final Set<int> _knownLogIds = <int>{};
  bool _initializedRealtimeWatch = false;
  int _lastSeenEventId = 0;
  bool _loading = true;
  bool _showAbsentTab = false;
  String _selectedClass = 'ALL';
  String? _error;
  Timer? _timer;
  String? _lastBaseUrl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = context.watch<SettingsProvider>();
    if (widget.autoLoad && _lastBaseUrl != settings.baseUrl) {
      _lastBaseUrl = settings.baseUrl;
      _loadData();
    } else if (!widget.autoLoad && _loading) {
      _loading = false;
    }
    _syncAutoRefresh(widget.autoLoad && settings.autoRefresh);
  }

  void _syncAutoRefresh(bool enabled) {
    _timer?.cancel();
    if (enabled) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (mounted) _loadData(silent: true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  AttendanceApiService _api() {
    final settings = context.read<SettingsProvider>();
    return AttendanceApiService(
      baseUrl: settings.baseUrl,
      apiKey: settings.apiKey,
    );
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final api = _api();
      final shouldFetchMl = !silent || _mlEval == null;
      final results = await Future.wait([
        api.getSummary(),
        api.getStudents(),
        api.getRecentDeviceEvents(limit: 5),
        api.getLastFacePhotoMeta(),
        api.getEspCameraStatus(),
        if (shouldFetchMl) api.getMlEvaluation(),
      ]);
      if (!mounted) return;
      final summary = results[0] as AttendanceSummary;
      final students = results[1] as List<Student>;
      final events = results[2] as List<DeviceEventItem>;
      final photoMeta = results[3] as LastFacePhotoMeta;
      final espStatus = results[4] as EspCameraStatus;
      final mlEval = shouldFetchMl ? results[5] as MlEvaluation : _mlEval;

      AttendanceActionResult? incomingAction;
      String? snackText;

      if (!_initializedRealtimeWatch) {
        _initializedRealtimeWatch = true;
        for (final log in summary.recentLogs) {
          if (log.id != null) _knownLogIds.add(log.id!);
        }
        if (events.isNotEmpty) {
          _lastSeenEventId = events.first.id;
        }
      } else {
        // 1. Deteksi siswa baru yang baru saja HADIR (misal dari ESP32-S3-CAM / RFID)
        AttendanceLog? newestLog;
        for (final log in summary.recentLogs) {
          if (log.id != null && !_knownLogIds.contains(log.id!)) {
            newestLog ??= log;
            _knownLogIds.add(log.id!);
          }
        }
        if (newestLog != null) {
          incomingAction = AttendanceActionResult(
            ok: true,
            code: 'SUCCESS',
            message: 'Absensi berhasil dicatat',
            attendance: newestLog,
            hardwareFeedback: const HardwareFeedback(
              led: 'green',
              buzzer: 'success',
            ),
          );
          final via = newestLog.method == 'FACE' ? 'Wajah' : 'Kartu';
          snackText = '${newestLog.name} tercatat HADIR via $via';
        }

        // 2. Deteksi percobaan gagal/duplikat terbaru dari perangkat (abaikan NO_FACE_DETECTED berulang)
        if (events.isNotEmpty && events.first.id > _lastSeenEventId) {
          final newerEvents = events
              .where((e) => e.id > _lastSeenEventId)
              .toList();
          _lastSeenEventId = events.first.id;
          if (incomingAction == null) {
            final meaningful = newerEvents.where(
              (e) =>
                  e.resultCode == 'DUPLICATE_ATTENDANCE' ||
                  e.resultCode == 'UNKNOWN_FACE' ||
                  e.resultCode == 'UNREGISTERED_CARD' ||
                  e.resultCode == 'MODEL_NOT_READY',
            );
            if (meaningful.isNotEmpty) {
              final ev = meaningful.first;
              AttendanceLog? matchedLog;
              if (ev.resultCode == 'DUPLICATE_ATTENDANCE' && ev.detail != null) {
                final idMatch =
                    RegExp(r'student_id=(\d+)').firstMatch(ev.detail!);
                final sid = idMatch != null ? int.tryParse(idMatch.group(1)!) : null;
                if (sid != null) {
                  matchedLog = summary.recentLogs
                      .where((l) => l.studentId == sid)
                      .firstOrNull;
                }
              }
              incomingAction = AttendanceActionResult(
                ok: false,
                code: ev.resultCode,
                message: ev.detail ?? ev.resultCode,
                attendance: matchedLog,
                hardwareFeedback: HardwareFeedback(
                  led: 'red',
                  buzzer: ev.resultCode == 'DUPLICATE_ATTENDANCE'
                      ? 'duplicate'
                      : 'error',
                ),
                detail: ev.detail,
              );
            }
          }
        }
      }

      setState(() {
        _summary = summary;
        _allStudents = students;
        _lastPhotoMeta = photoMeta;
        _espStatus = espStatus;
        _mlEval = mlEval;
        if (incomingAction != null) {
          _lastAction = incomingAction;
        }
        _loading = false;
        _error = null;
      });

      if (incomingAction != null) {
        unawaited(_playHapticForBuzzer(incomingAction.hardwareFeedback));
      }
      if (snackText != null && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(snackText),
              backgroundColor: AppColors.successFg,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
            ),
          );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _selectEspMode() async {
    if (_submittingFace) return;
    setState(() {
      _cameraSource = 'ESP';
      _submittingFace = true;
    });
    try {
      final api = _api();
      final freshStatus = await api.getEspCameraStatus();
      if (!mounted) return;
      setState(() => _espStatus = freshStatus);

      if (!freshStatus.online || !freshStatus.hasFrame) {
        final notFoundResult = AttendanceActionResult(
          ok: false,
          code: 'NO_ESP_FRAME',
          message: 'Kamera ESP32-S3-CAM tidak terdeteksi',
          attendance: null,
          hardwareFeedback: const HardwareFeedback(led: 'red', buzzer: 'error'),
          detail:
              'Pastikan ESP32-S3-CAM menyala, terhubung ke jaringan Wi-Fi yang sama, dan mengirim foto ke server.',
        );
        setState(() {
          _lastAction = notFoundResult;
          _submittingFace = false;
        });
        unawaited(_playHapticForBuzzer(notFoundResult.hardwareFeedback));
        _showFeedbackSnack(
          'Kamera ESP32-S3-CAM tidak terdeteksi. Pastikan ESP menyala & terhubung Wi-Fi.',
          isError: true,
        );
        return;
      }

      final res = await api.captureEspFrameAttendance();
      if (!mounted) return;
      await _handleFaceSubmitResult(res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submittingFace = false);
      _showFeedbackSnack(
        'Kamera ESP tidak terdeteksi / gagal menghubungi server: $e',
        isError: true,
      );
    }
  }

  Future<void> _captureWithLaptopCamera() async {
    if (_submittingFace) return;
    setState(() => _cameraSource = 'LAPTOP');

    final photo = await capturePhotoFromCamera(context, maxWidth: 640);
    if (!mounted || photo == null) return;

    setState(() => _submittingFace = true);
    try {
      final res = await _api().submitFaceAttendance(
        photo,
        deviceId: 'laptop-webcam-1',
      );
      if (!mounted) return;
      await _handleFaceSubmitResult(res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submittingFace = false);
      _showFeedbackSnack('Gagal mengirim foto ke server: $e', isError: true);
    }
  }

  Future<void> _handleFaceSubmitResult(AttendanceActionResult res) async {
    if (res.attendance?.id != null) {
      _knownLogIds.add(res.attendance!.id!);
    }
    setState(() {
      _lastAction = res;
      _submittingFace = false;
    });
    unawaited(_playHapticForBuzzer(res.hardwareFeedback));
    final title = _friendlyActionTitle(res);
    final accText = res.confidence != null
        ? ' (${(res.confidence! * 100).toStringAsFixed(1)}%)'
        : '';
    _showFeedbackSnack(
      '$title$accText',
      isError: !res.ok && res.code != 'DUPLICATE_ATTENDANCE',
      isWarning: res.code == 'DUPLICATE_ATTENDANCE',
    );
    await _loadData(silent: true);
  }

  void _showFeedbackSnack(
    String text, {
    bool isError = false,
    bool isWarning = false,
  }) {
    if (!mounted) return;
    final bg = isError
        ? AppColors.dangerFg
        : (isWarning ? AppColors.warnFg : AppColors.successFg);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          backgroundColor: bg,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _retrainMlModel() async {
    if (_retrainingMl) return;
    setState(() => _retrainingMl = true);
    try {
      final api = _api();
      final result = await api.trainMlModel(testSize: 0.20, cParam: 1.0);
      final evalData = await api.getMlEvaluation();
      if (!mounted) return;
      setState(() {
        _mlEval = evalData;
        _retrainingMl = false;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(result.message),
            backgroundColor: AppColors.successFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() => _retrainingMl = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Gagal melatih model: $e'),
            backgroundColor: AppColors.dangerFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _playHapticForBuzzer(HardwareFeedback feedback) async {
    switch (feedback.buzzer.toLowerCase()) {
      case 'success':
        await HapticFeedback.mediumImpact();
        break;
      case 'duplicate':
        await HapticFeedback.lightImpact();
        await Future<void>.delayed(const Duration(milliseconds: 130));
        await HapticFeedback.lightImpact();
        break;
      default:
        await HapticFeedback.heavyImpact();
        break;
    }
  }

  String? _extractNameFromDuplicate(AttendanceActionResult res) {
    if (res.attendance != null && res.attendance!.name.trim().isNotEmpty) {
      return res.attendance!.name.trim();
    }
    final text = res.detail ?? res.message;
    final parenMatch = RegExp(r'\(([^)]+)\)').firstMatch(text);
    if (parenMatch != null && (parenMatch.group(1)?.trim().isNotEmpty ?? false)) {
      return parenMatch.group(1)!.trim();
    }
    final idMatch = RegExp(r'student_id=(\d+)').firstMatch(text);
    final sid = idMatch != null ? int.tryParse(idMatch.group(1)!) : null;
    if (sid != null) {
      final st = _allStudents.where((s) => s.id == sid).firstOrNull;
      if (st != null && st.name.trim().isNotEmpty) return st.name.trim();
    }
    return null;
  }

  String _friendlyActionTitle(AttendanceActionResult res) {
    switch (res.code) {
      case 'SUCCESS':
        return '${res.attendance?.name ?? 'Siswa'} tercatat HADIR';
      case 'DUPLICATE_ATTENDANCE':
        final name = _extractNameFromDuplicate(res);
        if (name != null) {
          return '$name sudah HADIR hari ini';
        }
        return 'Siswa sudah tercatat HADIR hari ini';
      case 'UNKNOWN_FACE':
        return 'Wajah belum dikenali';
      case 'NO_FACE_DETECTED':
        return 'Wajah tidak terlihat di foto';
      case 'UNREGISTERED_CARD':
        return 'Kartu pelajar belum terdaftar';
      case 'MODEL_NOT_READY':
        return 'Pengenalan wajah belum siap';
      case 'NO_ESP_FRAME':
        return 'Kamera ESP32-S3-CAM tidak terdeteksi';
      default:
        return res.message;
    }
  }

  String _friendlyActionSubtitle(AttendanceActionResult res) {
    switch (res.code) {
      case 'SUCCESS':
        final via = res.attendance?.method == 'FACE'
            ? 'Absen Wajah'
            : 'Kartu Pelajar';
        final kelas = (res.attendance?.className ?? '').isNotEmpty
            ? 'Kelas ${res.attendance!.className} • '
            : '';
        return '$kelas$via • Pukul ${res.attendance?.formattedTime ?? '-'}';
      case 'DUPLICATE_ATTENDANCE':
        final name = _extractNameFromDuplicate(res);
        if (res.attendance != null) {
          final via = res.attendance!.method == 'FACE' ? 'Wajah' : 'Kartu';
          return '${res.attendance!.name} sebelumnya sudah tercatat HADIR via $via pukul ${res.attendance!.formattedTime}';
        }
        final raw = res.detail ?? res.message;
        final viaMatch = RegExp(r'via\s+(FACE|RFID)').firstMatch(raw);
        final timeMatch = RegExp(r'T(\d{2}:\d{2}:\d{2})').firstMatch(raw);
        if (name != null && viaMatch != null) {
          final via = viaMatch.group(1) == 'FACE' ? 'Wajah' : 'Kartu';
          final jam = timeMatch != null ? ' pukul ${timeMatch.group(1)}' : '';
          return '$name sebelumnya sudah tercatat HADIR via $via$jam';
        }
        return name != null
            ? '$name sudah melakukan absensi pada hari ini.'
            : 'Siswa ini sudah melakukan absensi pada hari ini.';
      case 'UNKNOWN_FACE':
        return 'Pastikan pencahayaan cukup atau tambahkan foto siswa di menu Siswa.';
      case 'NO_FACE_DETECTED':
        return 'Arahkan wajah ke kamera dengan posisi jelas lalu coba lagi.';
      case 'UNREGISTERED_CARD':
        return 'Hubungkan kartu ini ke nama siswa melalui menu Siswa.';
      case 'MODEL_NOT_READY':
        return 'Buka menu Siswa lalu tekan "Perbarui Data Wajah" terlebih dahulu.';
      case 'NO_ESP_FRAME':
        return 'Pastikan ESP32-S3-CAM menyala, terhubung ke Wi-Fi yang sama, dan diarahkan ke IP server backend.';
      default:
        return res.message;
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final classes = _allStudents
        .map((s) => s.className)
        .where((c) => c.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    if (_selectedClass != 'ALL' && !classes.contains(_selectedClass)) {
      _selectedClass = 'ALL';
    }

    final filteredStudents = _selectedClass == 'ALL'
        ? _allStudents
        : _allStudents.where((s) => s.className == _selectedClass).toList();
    final allLogs = _summary?.recentLogs ?? [];
    final filteredLogs = _selectedClass == 'ALL'
        ? allLogs
        : allLogs.where((l) => l.className == _selectedClass).toList();

    final presentIds = filteredLogs.map((l) => l.studentId).toSet();
    final absentStudents =
        filteredStudents.where((s) => !presentIds.contains(s.id)).toList();

    final totalCount = filteredStudents.length;
    final presentCount = filteredLogs.length;
    final absentCount = absentStudents.length;
    final faceCount = filteredLogs.where((l) => l.method == 'FACE').length;
    final cardCount = filteredLogs.where((l) => l.method == 'RFID').length;
    final rate = totalCount > 0 ? (presentCount / totalCount) : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Presensi Sekolah'),
        actions: [
          IconButton(
            tooltip: 'Segarkan data',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Pengaturan Koneksi',
            onPressed: widget.onOpenSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: ResponsiveBody(
        child: RefreshIndicator(
          onRefresh: _loadData,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              // Greeting & Tanggal Indonesia
              Text(
                '${greetingByHour(now.hour)}, Bapak/Ibu Guru',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                formatIndonesianDate(now),
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.muted,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 14),

              if (_error != null) ...[
                _buildConnectionBanner(_error!),
                const SizedBox(height: 12),
              ],

              if (_loading && _summary == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 64),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                // Hero Card Ringkasan Kehadiran
                _buildAttendanceHeroCard(
                  total: totalCount,
                  present: presentCount,
                  absent: absentCount,
                  faceCount: faceCount,
                  cardCount: cardCount,
                  rate: rate,
                ),
                const SizedBox(height: 12),

                // Pilihan 2 Sumber Kamera: ESP vs Kamera Laptop
                _buildCameraModeCard(),

                if (_lastAction != null) ...[
                  const SizedBox(height: 12),
                  _buildFriendlyNotification(_lastAction!),
                ],

                if (_lastPhotoMeta != null &&
                    _lastPhotoMeta!.hasPhoto &&
                    _lastPhotoMeta!.captureId > 0) ...[
                  const SizedBox(height: 12),
                  _buildLastSentPhotoCard(_lastPhotoMeta!),
                ],

                // Filter Kelas (jika ada lebih dari 1 kelas)
                if (classes.length > 1) ...[
                  const SizedBox(height: 16),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _ClassChip(
                          label: 'Semua Kelas',
                          selected: _selectedClass == 'ALL',
                          onTap: () => setState(() => _selectedClass = 'ALL'),
                        ),
                        ...classes.map(
                          (c) => Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: _ClassChip(
                              label: 'Kelas $c',
                              selected: _selectedClass == c,
                              onTap: () => setState(() => _selectedClass = c),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // Switch Sudah Hadir vs Belum Hadir
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _SegmentButton(
                          label: 'Sudah Hadir ($presentCount)',
                          selected: !_showAbsentTab,
                          onTap: () => setState(() => _showAbsentTab = false),
                        ),
                      ),
                      Expanded(
                        child: _SegmentButton(
                          label: 'Belum Hadir ($absentCount)',
                          selected: _showAbsentTab,
                          onTap: () => setState(() => _showAbsentTab = true),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                if (!_showAbsentTab) ...[
                  if (filteredLogs.isEmpty)
                    _buildEmptyCard(
                      icon: Icons.how_to_reg_outlined,
                      title: 'Belum ada siswa yang tercatat hadir',
                      subtitle:
                          'Siswa yang absen lewat kamera atau kartu pelajar akan langsung tampil di sini.',
                    )
                  else
                    ...filteredLogs.map(_buildPresentTile),
                ] else ...[
                  if (absentStudents.isEmpty)
                    _buildEmptyCard(
                      icon: Icons.celebration_outlined,
                      title: 'Semua siswa sudah hadir!',
                      subtitle:
                          'Seluruh siswa pada kelas yang dipilih telah tercatat hadir hari ini.',
                    )
                  else
                    ...absentStudents.map(_buildAbsentTile),
                ],

                // Seksi Analisis Machine Learning, Pola Klasterisasi & Confusion Matrix
                MlAnalysisSection(
                  evaluation: _mlEval,
                  retraining: _retrainingMl,
                  onRetrain: _retrainMlModel,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraModeCard() {
    final espOnline = _espStatus?.online ?? false;
    final espHasFrame = _espStatus?.hasFrame ?? false;
    final isEspMode = _cameraSource == 'ESP';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.videocam_outlined,
                size: 18,
                color: AppColors.primary,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Sumber Kamera Absensi',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: espOnline ? AppColors.successBg : AppColors.dangerBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: espOnline
                        ? AppColors.successFg.withValues(alpha: 0.25)
                        : AppColors.dangerFg.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color:
                            espOnline ? AppColors.successFg : AppColors.dangerFg,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      espOnline ? 'ESP Online' : 'ESP Tidak Terdeteksi',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color:
                            espOnline ? AppColors.successFg : AppColors.dangerFg,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: isEspMode
                    ? FilledButton.icon(
                        onPressed: _submittingFace ? null : _selectEspMode,
                        icon: const Icon(Icons.sensors_rounded, size: 18),
                        label: Text(
                          espHasFrame ? 'Kamera ESP (Cek)' : 'Kamera ESP',
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    : OutlinedButton.icon(
                        onPressed: _submittingFace ? null : _selectEspMode,
                        icon: const Icon(Icons.sensors_rounded, size: 18),
                        label: Text(
                          espHasFrame ? 'Kamera ESP (Cek)' : 'Kamera ESP',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: !isEspMode
                    ? FilledButton.icon(
                        onPressed:
                            _submittingFace ? null : _captureWithLaptopCamera,
                        icon: _submittingFace
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.camera_alt_rounded, size: 18),
                        label: Text(
                          _submittingFace ? 'Memproses...' : 'Kamera Laptop',
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    : OutlinedButton.icon(
                        onPressed:
                            _submittingFace ? null : _captureWithLaptopCamera,
                        icon: _submittingFace
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.primary,
                                ),
                              )
                            : const Icon(Icons.camera_alt_rounded, size: 18),
                        label: Text(
                          _submittingFace ? 'Memproses...' : 'Kamera Laptop',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isEspMode
                ? (espOnline
                    ? 'ESP32-S3-CAM terhubung. Foto dari ESP otomatis divalidasi dan tampil di sini.'
                    : 'Kamera ESP32-S3-CAM belum terdeteksi. Pastikan ESP menyala di Wi-Fi yang sama, atau klik Kamera Laptop untuk absen langsung.')
                : 'Klik tombol Kamera Laptop untuk membuka webcam dan mengirim foto absensi wajah langsung ke model SVM.',
            style: TextStyle(
              fontSize: 11.5,
              color: (isEspMode && !espOnline)
                  ? AppColors.dangerFg
                  : AppColors.muted,
              fontWeight: (isEspMode && !espOnline)
                  ? FontWeight.w600
                  : FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttendanceHeroCard({
    required int total,
    required int present,
    required int absent,
    required int faceCount,
    required int cardCount,
    required double rate,
  }) {
    final pct = (rate * 100).round();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Kehadiran Hari Ini',
                style: TextStyle(
                  color: Color(0xFFD1FAE5),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$pct%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$present',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'dari $total siswa hadir',
                style: const TextStyle(
                  color: Color(0xFFD1FAE5),
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: rate.clamp(0.0, 1.0),
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.2),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _HeroStatPill(label: 'Belum hadir: $absent'),
              const SizedBox(width: 8),
              _HeroStatPill(label: 'Wajah: $faceCount'),
              const SizedBox(width: 8),
              _HeroStatPill(label: 'Kartu: $cardCount'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLastSentPhotoCard(LastFacePhotoMeta meta) {
    final settings = context.watch<SettingsProvider>();
    final photoUrl = AttendanceApiService(
      baseUrl: settings.baseUrl,
      apiKey: settings.apiKey,
    ).lastFacePhotoUrl(meta.captureId);
    final headers =
        settings.apiKey.isNotEmpty ? {'X-API-Key': settings.apiKey} : null;

    final isSuccess = meta.ok;
    final isDuplicate = meta.code == 'DUPLICATE_ATTENDANCE';
    final badgeFg = isSuccess
        ? AppColors.successFg
        : (isDuplicate ? AppColors.warnFg : AppColors.dangerFg);
    final badgeBg = isSuccess
        ? AppColors.successBg
        : (isDuplicate ? AppColors.warnBg : AppColors.dangerBg);
    final badgeLabel = isSuccess
        ? 'BERHASIL • HADIR'
        : (isDuplicate ? 'SUDAH HADIR' : 'GAGAL');

    final titleText = (meta.studentName != null && meta.studentName!.isNotEmpty)
        ? meta.studentName!
        : (meta.message.isNotEmpty ? meta.message : 'Foto Absensi Wajah');
    final deviceLabel =
        (meta.deviceId != null && meta.deviceId!.isNotEmpty)
            ? meta.deviceId!
            : 'Kamera';

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                const Icon(
                  Icons.camera_alt_outlined,
                  size: 18,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Foto Absensi Terakhir',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeLabel,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: badgeFg,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 280),
            color: const Color(0xFF0F172A),
            child: Image.network(
              photoUrl,
              key: ValueKey('last_face_photo_${meta.captureId}'),
              headers: headers,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const SizedBox(
                height: 160,
                child: Center(
                  child: Text(
                    'Gagal memuat foto terakhir',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            titleText,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$deviceLabel • Pukul ${meta.formattedTime}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (meta.confidence != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: meta.confidence! >= 0.70
                              ? AppColors.successBg
                              : AppColors.dangerBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Akurasi ML: ${(meta.confidence! * 100).toStringAsFixed(1)}%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: meta.confidence! >= 0.70
                                ? AppColors.successFg
                                : AppColors.dangerFg,
                          ),
                        ),
                      ),
                  ],
                ),
                if (meta.confidence != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: meta.confidence!.clamp(0.0, 1.0),
                      minHeight: 6,
                      backgroundColor: AppColors.surface,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        meta.confidence! >= 0.70
                            ? AppColors.successFg
                            : AppColors.dangerFg,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFriendlyNotification(AttendanceActionResult res) {
    final isSuccess = res.ok;
    final isDuplicate = res.code == 'DUPLICATE_ATTENDANCE';
    final fg = isSuccess
        ? AppColors.successFg
        : (isDuplicate ? AppColors.warnFg : AppColors.dangerFg);
    final bg = isSuccess
        ? AppColors.successBg
        : (isDuplicate ? AppColors.warnBg : AppColors.dangerBg);
    final icon = isSuccess
        ? Icons.check_circle_rounded
        : (isDuplicate ? Icons.info_rounded : Icons.error_rounded);
    final statusBadge = isSuccess
        ? 'BERHASIL • HADIR'
        : (isDuplicate ? 'SUDAH HADIR' : 'GAGAL');

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: fg, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: fg.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        statusBadge,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _friendlyActionTitle(res),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: fg,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _friendlyActionSubtitle(res),
                  style: TextStyle(fontSize: 12, color: fg),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => setState(() => _lastAction = null),
            icon: Icon(Icons.close_rounded, size: 18, color: fg),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.dangerBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_rounded,
              color: AppColors.dangerFg, size: 20),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Belum terhubung ke komputer server sekolah.',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.dangerFg,
              ),
            ),
          ),
          TextButton(
            onPressed: widget.onOpenSettings,
            child: const Text('Atur'),
          ),
        ],
      ),
    );
  }

  Widget _buildPresentTile(AttendanceLog log) {
    final isFace = log.method == 'FACE';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          leading: CircleAvatar(
            backgroundColor: AppColors.successBg,
            child: Text(
              log.name.isNotEmpty ? log.name[0].toUpperCase() : '?',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.successFg,
              ),
            ),
          ),
          title: Text(
            log.name,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          subtitle: Text(
            'Kelas ${log.className ?? '-'} • Masuk pukul ${log.formattedTime}',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.successBg,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: const Text(
                  'HADIR',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.successFg,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: isFace ? AppColors.faceBg : AppColors.rfidBg,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isFace ? Icons.face_rounded : Icons.badge_rounded,
                      size: 13,
                      color: isFace ? AppColors.faceFg : AppColors.rfidFg,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isFace ? 'Wajah' : 'Kartu',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isFace ? AppColors.faceFg : AppColors.rfidFg,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAbsentTile(Student s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          leading: CircleAvatar(
            backgroundColor: AppColors.warnBg,
            child: Text(
              s.name.isNotEmpty ? s.name[0].toUpperCase() : '?',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.warnFg,
              ),
            ),
          ),
          title: Text(
            s.name,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          subtitle: Text(
            'Kelas ${s.className} • NIS ${s.nis}',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.warnBg,
              borderRadius: BorderRadius.circular(99),
            ),
            child: const Text(
              'Belum Hadir',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.warnFg,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            Icon(icon, size: 36, color: AppColors.muted),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroStatPill extends StatelessWidget {
  final String label;

  const _HeroStatPill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ClassChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ClassChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: AppColors.primarySoft,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: selected ? AppColors.primary : AppColors.muted,
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: selected ? AppColors.primary : AppColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}
