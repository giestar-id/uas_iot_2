import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/csv_saver.dart';
import '../core/settings_provider.dart';
import '../models/attendance.dart';
import '../services/attendance_api_service.dart';

class HistoryScreen extends StatefulWidget {
  final VoidCallback onOpenSettings;

  const HistoryScreen({super.key, required this.onOpenSettings});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  String _selectedMethod = 'ALL';
  List<AttendanceLog> _logs = [];
  bool _loading = true;
  bool _exporting = false;
  String? _error;

  String get _apiDate => DateFormat('yyyy-MM-dd').format(_selectedDate);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadLogs());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  AttendanceApiService _api() {
    final settings = context.read<SettingsProvider>();
    return AttendanceApiService(
      baseUrl: settings.baseUrl,
      apiKey: settings.apiKey,
    );
  }

  Future<void> _loadLogs() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final logs = await _api().getAttendanceLogs(
        date: _apiDate,
        method: _selectedMethod,
        search: _searchController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _logs = logs;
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

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
      await _loadLogs();
    }
  }

  Future<void> _exportCsv() async {
    setState(() => _exporting = true);
    try {
      final csv = await _api().exportAttendanceCsv(
        date: _apiDate,
        method: _selectedMethod,
      );
      final savedLocation = await saveCsvContent(
        'rekap_kehadiran_$_apiDate.csv',
        csv,
      );

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Rekap Kehadiran Siap'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                savedLocation,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    csv,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: csv));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Data rekap disalin')),
                );
              },
              child: const Text('Salin'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Selesai'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh rekap: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Rekap Kehadiran'),
        actions: [
          IconButton(
            tooltip: 'Pengaturan Koneksi',
            onPressed: widget.onOpenSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: ResponsiveBody(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _pickDate,
                          icon: const Icon(Icons.calendar_today_rounded,
                              size: 16),
                          label: Text(
                            formatIndonesianDate(_selectedDate),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _exporting ? null : _exportCsv,
                        icon: _exporting
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Unduh'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Cari nama atau NIS siswa...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                _loadLogs();
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                    ),
                    onSubmitted: (_) => _loadLogs(),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _FilterChip(
                        label: 'Semua',
                        selected: _selectedMethod == 'ALL',
                        onTap: () {
                          setState(() => _selectedMethod = 'ALL');
                          _loadLogs();
                        },
                      ),
                      const SizedBox(width: 8),
                      _FilterChip(
                        label: 'Wajah',
                        selected: _selectedMethod == 'FACE',
                        onTap: () {
                          setState(() => _selectedMethod = 'FACE');
                          _loadLogs();
                        },
                      ),
                      const SizedBox(width: 8),
                      _FilterChip(
                        label: 'Kartu',
                        selected: _selectedMethod == 'RFID',
                        onTap: () {
                          setState(() => _selectedMethod = 'RFID');
                          _loadLogs();
                        },
                      ),
                      const Spacer(),
                      Text(
                        '${_logs.length} siswa hadir',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadLogs,
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? ListView(
                            padding: const EdgeInsets.all(20),
                            children: const [
                              Text(
                                'Gagal memuat rekap kehadiran.',
                                style: TextStyle(color: AppColors.dangerFg),
                              ),
                            ],
                          )
                        : _logs.isEmpty
                            ? ListView(
                                padding: const EdgeInsets.all(40),
                                children: const [
                                  Icon(
                                    Icons.event_note_outlined,
                                    size: 38,
                                    color: AppColors.muted,
                                  ),
                                  SizedBox(height: 8),
                                  Text(
                                    'Belum ada catatan kehadiran pada tanggal ini.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: AppColors.muted),
                                  ),
                                ],
                              )
                            : ListView.separated(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 24),
                                itemCount: _logs.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (_, idx) {
                                  final item = _logs[idx];
                                  final isFace = item.method == 'FACE';
                                  return Card(
                                    child: ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 6,
                                      ),
                                      leading: CircleAvatar(
                                        backgroundColor: AppColors.successBg,
                                        child: Text(
                                          item.name.isNotEmpty
                                              ? item.name[0].toUpperCase()
                                              : '?',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.successFg,
                                          ),
                                        ),
                                      ),
                                      title: Text(
                                        item.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                      ),
                                      subtitle: Text(
                                        'Kelas ${item.className ?? '-'} • Masuk pukul ${item.formattedTime.substring(0, 5)}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.muted,
                                        ),
                                      ),
                                      trailing: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isFace
                                              ? AppColors.faceBg
                                              : AppColors.rfidBg,
                                          borderRadius:
                                              BorderRadius.circular(99),
                                        ),
                                        child: Text(
                                          isFace ? 'Wajah' : 'Kartu',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: isFace
                                                ? AppColors.faceFg
                                                : AppColors.rfidFg,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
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
