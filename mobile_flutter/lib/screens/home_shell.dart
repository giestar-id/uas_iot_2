import 'package:flutter/material.dart';

import 'dashboard_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';
import 'students_screen.dart';

class HomeShell extends StatefulWidget {
  final int initialIndex;
  final bool autoLoad;

  const HomeShell({super.key, this.initialIndex = 0, this.autoLoad = true});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, 2);
  }

  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
  }

  Widget _buildActiveScreen() {
    switch (_index) {
      case 0:
        return DashboardScreen(
          onOpenSettings: _openSettings,
          autoLoad: widget.autoLoad,
        );
      case 1:
        return StudentsScreen(onOpenSettings: _openSettings);
      default:
        return HistoryScreen(onOpenSettings: _openSettings);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _buildActiveScreen(),
      bottomNavigationBar: NavigationBar(
        height: 66,
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today_rounded),
            label: 'Hari Ini',
          ),
          NavigationDestination(
            icon: Icon(Icons.school_outlined),
            selectedIcon: Icon(Icons.school_rounded),
            label: 'Siswa',
          ),
          NavigationDestination(
            icon: Icon(Icons.assignment_outlined),
            selectedIcon: Icon(Icons.assignment_rounded),
            label: 'Rekap',
          ),
        ],
      ),
    );
  }
}
