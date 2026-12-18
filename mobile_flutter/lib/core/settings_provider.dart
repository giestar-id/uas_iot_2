import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsProvider extends ChangeNotifier {
  static const String _keyBaseUrl = 'server_base_url';
  static const String _keyApiKey = 'server_api_key';
  static const String _keyAutoRefresh = 'dashboard_auto_refresh';

  static String get defaultBaseUrl =>
      kIsWeb ? 'http://127.0.0.1:8000' : 'http://192.168.137.1:8000';

  String _baseUrl = defaultBaseUrl;
  String _apiKey = '';
  bool _autoRefresh = true;
  bool _initialized = false;

  String get baseUrl => _baseUrl;
  String get apiKey => _apiKey;
  bool get autoRefresh => _autoRefresh;
  bool get initialized => _initialized;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _baseUrl = _normalizeUrl(prefs.getString(_keyBaseUrl) ?? defaultBaseUrl);
    _apiKey = prefs.getString(_keyApiKey) ?? '';
    _autoRefresh = prefs.getBool(_keyAutoRefresh) ?? true;
    _initialized = true;
    notifyListeners();
  }

  Future<void> saveServerConfig({
    required String baseUrl,
    String apiKey = '',
  }) async {
    final normalized = _normalizeUrl(baseUrl);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyBaseUrl, normalized);
    await prefs.setString(_keyApiKey, apiKey.trim());
    _baseUrl = normalized;
    _apiKey = apiKey.trim();
    notifyListeners();
  }

  Future<void> setAutoRefresh(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoRefresh, enabled);
    _autoRefresh = enabled;
    notifyListeners();
  }

  static String _normalizeUrl(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return defaultBaseUrl;
    if (!cleaned.startsWith('http://') && !cleaned.startsWith('https://')) {
      cleaned = 'http://$cleaned';
    }
    while (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    if (cleaned.endsWith('/api/v1')) {
      cleaned = cleaned.substring(0, cleaned.length - '/api/v1'.length);
    }
    return cleaned;
  }
}
