import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/i18n/app_strings.dart';
import 'core/services/billing_service.dart';
import 'core/services/launch_metrics_service.dart';
import 'core/services/native_channel_service.dart';
import 'core/services/sync_queue_service.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/modern_toast.dart';
import 'features/home/presentation/home_modern_dashboard.dart';
import 'features/locked_apps/presentation/locked_apps_screen.dart';
import 'features/notes/presentation/notes_screen.dart';
import 'features/quiz/presentation/quiz_unlock_screen.dart';
import 'features/statistics/presentation/statistics_screen.dart';
import 'features/trust/presentation/data_trust_center_screen.dart';
import 'features/upload/presentation/study_upload_screen.dart';

class LockInApp extends StatelessWidget {
  const LockInApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en'),
      onGenerateTitle: (context) => AppStrings.of(context).tr('appTitle'),
      theme: AppTheme.lightTheme,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStrings.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const RootNavigationScreen(),
    );
  }
}

class RootNavigationScreen extends StatefulWidget {
  const RootNavigationScreen({super.key});

  @override
  State<RootNavigationScreen> createState() => _RootNavigationScreenState();
}

class _RootNavigationScreenState extends State<RootNavigationScreen>
    with WidgetsBindingObserver {
  static const _uploadHintDismissedKey = 'upload_hint_dismissed';
  static const _guidedSetupCompletedKey = 'guided_setup_completed';

  int _index = 0;
  bool _consumingLockRequest = false;
  bool _showUploadHint = false;
  bool _guidedSetupActive = false;
  bool _guidedSetupCompleted = false;
  final Stopwatch _startupStopwatch = Stopwatch();
  bool _startupLogged = false;
  Timer? _lockRequestPoller;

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
        const DataTrustCenterScreen(),
      ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startupStopwatch.start();
    BillingService.initialize();
    SyncQueueService.instance.initialize();
    _loadUploadHintState();
    _loadGuidedSetupState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recordStartupTimeIfNeeded();
      _consumePendingLockRequest();
    });
    _startLockRequestPolling();
  }

  @override
  void dispose() {
    _stopLockRequestPolling();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startLockRequestPolling();
      _consumePendingLockRequest();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopLockRequestPolling();
    }
  }

  void _startLockRequestPolling() {
    _lockRequestPoller?.cancel();
    _lockRequestPoller = Timer.periodic(
      const Duration(milliseconds: 800),
      (_) => _consumePendingLockRequest(),
    );
  }

  void _stopLockRequestPolling() {
    _lockRequestPoller?.cancel();
    _lockRequestPoller = null;
  }

  Future<void> _recordStartupTimeIfNeeded() async {
    if (_startupLogged) {
      return;
    }
    _startupLogged = true;
    if (_startupStopwatch.isRunning) {
      _startupStopwatch.stop();
    }
    await LaunchMetricsService.markStartupCompleted(
      startupMs: _startupStopwatch.elapsedMilliseconds,
    );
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
    ModernToast.show(
      context,
      message: 'Guided setup: Step 1/5 on Upload screen.',
      type: ToastType.info,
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
          packageName: 'manual.practice.session',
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
      ModernToast.show(
        context,
        message: '2-minute setup complete.',
        type: ToastType.success,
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

  Future<void> _consumePendingLockRequest() async {
    if (_consumingLockRequest) {
      return;
    }
    _consumingLockRequest = true;

    try {
      final payload = await NativeChannelService.consumePendingLockRequest();
      if (!mounted || payload == null || payload['showLockOverlay'] != true) {
        return;
      }

      final packageName = (payload['lockedPackage'] as String?) ?? '';
      final requiredCorrectAnswers =
          (payload['requiredCorrectAnswers'] as int?) ?? 3;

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
    } finally {
      _consumingLockRequest = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: _screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onDestinationSelected,
        destinations: [
          NavigationDestination(
              icon: const Icon(Icons.home_rounded), label: t.tr('navHome')),
          NavigationDestination(
              icon: const Icon(Icons.upload_file_rounded),
              label: t.tr('navUpload')),
          NavigationDestination(
              icon: const Icon(Icons.note_alt_rounded),
              label: t.tr('navNotes')),
          NavigationDestination(
              icon: const Icon(Icons.app_blocking_rounded),
              label: t.tr('navLockedApps')),
          NavigationDestination(
              icon: const Icon(Icons.query_stats_rounded),
              label: t.tr('navStats')),
          NavigationDestination(
              icon: const Icon(Icons.shield_rounded), label: t.tr('navTrust')),
        ],
      ),
    );
  }
}
