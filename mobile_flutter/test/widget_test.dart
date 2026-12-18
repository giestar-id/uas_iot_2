import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_school_attendance/core/app_theme.dart';
import 'package:smart_school_attendance/core/settings_provider.dart';
import 'package:smart_school_attendance/screens/home_shell.dart';
import 'package:smart_school_attendance/screens/settings_screen.dart';

void main() {
  test('SettingsProvider normalizes and persists server Base URL', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider();
    await settings.load();

    expect(settings.baseUrl, SettingsProvider.defaultBaseUrl);

    await settings.saveServerConfig(baseUrl: '192.168.1.50:8000/api/v1/');
    expect(settings.baseUrl, 'http://192.168.1.50:8000');

    final reloaded = SettingsProvider();
    await reloaded.load();
    expect(reloaded.baseUrl, 'http://192.168.1.50:8000');
  });

  testWidgets('HomeShell renders teacher-friendly 3 navigation tabs', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({'dashboard_auto_refresh': false});
    final settings = SettingsProvider();
    await settings.load();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const HomeShell(initialIndex: 0, autoLoad: false),
        ),
      ),
    );

    expect(find.text('Hari Ini'), findsOneWidget);
    expect(find.text('Siswa'), findsOneWidget);
    expect(find.text('Rekap'), findsOneWidget);
    expect(find.text('Presensi Sekolah'), findsOneWidget);
  });

  testWidgets('SettingsScreen renders teacher-friendly connection settings', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider();
    await settings.load();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const SettingsScreen(),
        ),
      ),
    );

    expect(find.text('Pengaturan Koneksi'), findsOneWidget);
    expect(find.text('Simpan & Cek Koneksi'), findsOneWidget);
  });
}
