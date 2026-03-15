import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/services/billing_service.dart';
import 'core/services/native_channel_service.dart';
import 'core/services/sync_queue_service.dart';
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
  static const _guidedSetupCompletedKey = 'guided_setup_completed';

  int _index = 0;
  bool _handledInitialLockRequest = false;
  bool _showUploadHint = false;
  bool _guidedSetupActive = false;
  bool _guidedSetupCompleted = false;

  List<Widget> get _screens => [
        HomeDashboardScreen(
          showUploadHint: _showUploadHint,
          onTapUploadCta: _openUploadTab,
          onStartGuidedSetup: _startGuidedSetup,
        ),
        StudyUploadScreen(
          guidedMode: _guidedSetupActive,
          onGuidedGenerateComplete: _onGuidedGenerateComplete,
        ),
        const NotesScreen(),
        const LockedAppsScreen(),
        const StatisticsScreen(),
      ];

  @override
  void initState() {
    super.initState();
    BillingService.initialize();
    SyncQueueService.instance.initialize();
    _loadUploadHintState();
    _loadGuidedSetupState();
  }

  Future<void> _loadUploadHintState() async {
    final prefs = await SharedPreferences.getInstance();
    final dismissed = prefs.getBool(_uploadHintDismissedKey) ?? false;
    if (!mounted) {
      return;
    }
    setState(() => _showUploadHint = !dismissed);
  }

  Future<void> _loadGuidedSetupState() async {
    final prefs = await SharedPreferences.getInstance();
    final completed = prefs.getBool(_guidedSetupCompletedKey) ?? false;
    if (!mounted) {
      return;
    }
    setState(() => _guidedSetupCompleted = completed);
    if (!completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showGuidedSetupPrompt();
        }
      });
    }
  }

  Future<void> _showGuidedSetupPrompt() async {
    if (_guidedSetupCompleted || _guidedSetupActive) {
      return;
    }
    final start = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('2-minute setup'),
          content: const Text(
            'Quick walkthrough: Upload -> Generate -> Simulated Unlock. This runs once to verify your setup end-to-end.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Start now'),
            ),
          ],
        );
      },
    );
    if (start == true) {
      await _startGuidedSetup();
    }
  }

  Future<void> _startGuidedSetup() async {
    setState(() {
      _guidedSetupActive = true;
      _index = 1;
    });
    await _dismissUploadHintIfNeeded();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Guided setup: Step 1/2 on Upload screen.')),
    );
  }

  Future<void> _onGuidedGenerateComplete() async {
    if (!_guidedSetupActive) {
      return;
    }
    setState(() => _index = 0);

    if (!mounted) {
      return;
    }

    final unlocked = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const QuizUnlockScreen(
          packageName: 'com.zhiliaoapp.musically',
          requiredCorrectAnswers: 3,
        ),
      ),
    );

    if (unlocked == true) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_guidedSetupCompletedKey, true);
      if (!mounted) {
        return;
      }
      setState(() {
        _guidedSetupActive = false;
        _guidedSetupCompleted = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('2-minute setup complete.')),
      );
      return;
    }

    if (mounted) {
      setState(() => _guidedSetupActive = false);
    }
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
