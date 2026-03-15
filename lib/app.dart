import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/services/native_channel_service.dart';
import 'features/home/presentation/home_dashboard_screen.dart';
import 'features/locked_apps/presentation/locked_apps_screen.dart';
import 'features/notes/presentation/notes_screen.dart';
import 'features/quiz/presentation/quiz_unlock_screen.dart';
import 'features/statistics/presentation/statistics_screen.dart';
import 'features/upload/presentation/study_upload_screen.dart';

class LockInApp extends StatelessWidget {
  const LockInApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LockIn: Study before scroll',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const RootNavigationScreen(),
    );
  }
}

class RootNavigationScreen extends StatefulWidget {
  const RootNavigationScreen({super.key});

  @override
  State<RootNavigationScreen> createState() => _RootNavigationScreenState();
}

class _RootNavigationScreenState extends State<RootNavigationScreen> {
  static const _uploadHintDismissedKey = 'upload_hint_dismissed';

  int _index = 0;
  bool _handledInitialLockRequest = false;
  bool _showUploadHint = false;

  List<Widget> get _screens => [
        HomeDashboardScreen(
          showUploadHint: _showUploadHint,
          onTapUploadCta: _openUploadTab,
        ),
        const StudyUploadScreen(),
        const NotesScreen(),
        const LockedAppsScreen(),
        const StatisticsScreen(),
      ];

  @override
  void initState() {
    super.initState();
    _loadUploadHintState();
  }

  Future<void> _loadUploadHintState() async {
    final prefs = await SharedPreferences.getInstance();
    final dismissed = prefs.getBool(_uploadHintDismissedKey) ?? false;
    if (!mounted) {
      return;
    }
    setState(() => _showUploadHint = !dismissed);
  }

  Future<void> _dismissUploadHintIfNeeded() async {
    if (!_showUploadHint) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_uploadHintDismissedKey, true);
    if (!mounted) {
      return;
    }
    setState(() => _showUploadHint = false);
  }

  Future<void> _openUploadTab() async {
    setState(() => _index = 1);
    await _dismissUploadHintIfNeeded();
  }

  Future<void> _onDestinationSelected(int value) async {
    setState(() => _index = value);
    if (value == 1) {
      await _dismissUploadHintIfNeeded();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _consumeLockRequestOnce();
  }

  Future<void> _consumeLockRequestOnce() async {
    if (_handledInitialLockRequest) {
      return;
    }
    _handledInitialLockRequest = true;

    final payload = await NativeChannelService.consumePendingLockRequest();
    if (!mounted || payload == null || payload['showLockOverlay'] != true) {
      return;
    }

    final packageName = (payload['lockedPackage'] as String?) ?? '';
    final requiredCorrectAnswers = (payload['requiredCorrectAnswers'] as int?) ?? 3;

    if (packageName.isEmpty) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => QuizUnlockScreen(
          packageName: packageName,
          requiredCorrectAnswers: requiredCorrectAnswers,
        ),
        fullscreenDialog: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: _screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onDestinationSelected,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.upload_file_outlined), label: 'Upload'),
          NavigationDestination(icon: Icon(Icons.note_alt_outlined), label: 'Notes'),
          NavigationDestination(icon: Icon(Icons.lock_outline), label: 'Locked Apps'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: 'Stats'),
        ],
      ),
    );
  }
}
