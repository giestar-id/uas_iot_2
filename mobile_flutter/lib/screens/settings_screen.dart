import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/settings_provider.dart';
import '../models/ml_status.dart';
import '../services/attendance_api_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController;
  late final TextEditingController _apiKeyController;
  bool _obscureApiKey = true;
  bool _testing = false;
  HealthStatus? _health;
  String? _error;

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsProvider>();
    _urlController = TextEditingController(text: settings.baseUrl);
    _apiKeyController = TextEditingController(text: settings.apiKey);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    final settings = context.read<SettingsProvider>();
    await settings.saveServerConfig(
      baseUrl: _urlController.text,
      apiKey: _apiKeyController.text,
    );
    _urlController.text = settings.baseUrl;

    setState(() {
      _testing = true;
      _error = null;
      _health = null;
    });

    final api = AttendanceApiService(
      baseUrl: settings.baseUrl,
      apiKey: settings.apiKey,
    );
    try {
      final result = await api.checkHealth();
      if (!mounted) return;
      setState(() {
        _health = result;
        _testing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _testing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan Koneksi')),
      body: ResponsiveBody(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Komputer Server Sekolah',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Hubungkan aplikasi ini ke komputer yang menjalankan sistem presensi di jaringan Wi-Fi yang sama.',
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _urlController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Alamat Server',
                        hintText: 'https://nama-app.fly.dev atau http://192.168.137.1:8000',
                        prefixIcon: Icon(Icons.wifi_rounded),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _apiKeyController,
                      obscureText: _obscureApiKey,
                      decoration: InputDecoration(
                        labelText: 'API Key Server (Opsional)',
                        hintText: 'Kosongkan jika API_KEY di server belum diaktifkan',
                        prefixIcon: const Icon(Icons.key_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscureApiKey ? 'Tampilkan' : 'Sembunyikan',
                          onPressed: () =>
                              setState(() => _obscureApiKey = !_obscureApiKey),
                          icon: Icon(
                            _obscureApiKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          label: const Text('Komputer Ini (127.0.0.1)'),
                          onPressed: () => setState(
                            () => _urlController.text = 'http://127.0.0.1:8000',
                          ),
                        ),
                        ActionChip(
                          label: const Text('Wi-Fi Aktif (10.201.77.31)'),
                          onPressed: () => setState(
                            () => _urlController.text =
                                'http://10.201.77.31:8000',
                          ),
                        ),
                        ActionChip(
                          label: const Text('Hotspot Laptop (192.168.137.1)'),
                          onPressed: () => setState(
                            () => _urlController.text =
                                'http://192.168.137.1:8000',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Perbarui kehadiran otomatis',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        'Menampilkan siswa baru yang absen setiap 5 detik',
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                      value: settings.autoRefresh,
                      onChanged: (v) => settings.setAutoRefresh(v),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _testing ? null : _saveAndTest,
                        icon: _testing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline_rounded),
                        label: Text(
                          _testing
                              ? 'Memeriksa Koneksi...'
                              : 'Simpan & Cek Koneksi',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_error != null)
              Card(
                color: AppColors.dangerBg,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          color: AppColors.dangerFg),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.dangerFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_health != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.check_circle_rounded,
                              color: AppColors.successFg),
                          SizedBox(width: 8),
                          Text(
                            'Terhubung ke Server Sekolah',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.successFg,
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 22),
                      _InfoRow(
                        label: 'Jumlah Siswa Aktif',
                        value: '${_health!.totalActiveStudents} siswa',
                      ),
                      _InfoRow(
                        label: 'Pengenalan Wajah',
                        value: _health!.mlReady ? 'Siap digunakan' : 'Belum aktif',
                      ),
                      _InfoRow(
                        label: 'Total Foto Wajah',
                        value: '${_health!.totalFaceSamples} foto',
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(label,
              style: const TextStyle(fontSize: 13, color: AppColors.muted)),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}
