import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/config/app_feature_config.dart';
import 'core/db/database_helper.dart';
import 'core/i18n/app_strings.dart';
import 'core/services/annual_focus_streak_service.dart';
import 'core/services/app_launch_session_service.dart';
import 'core/services/app_open_ad_service.dart';
import 'core/services/achievement_service.dart';
import 'core/services/achievement_unlock_feedback_service.dart';
import 'core/services/banner_ad_service.dart';
import 'core/services/billing_service.dart';
import 'core/services/lock_overlay_session_router.dart';
import 'core/services/quiz_action_ad_service.dart';
import 'core/services/launch_metrics_service.dart';
import 'core/services/native_channel_service.dart';
import 'core/services/operational_event_service.dart';
import 'core/services/referral_coupon_service.dart';
import 'core/services/referral_deep_link_service.dart';
import 'core/services/sync_queue_service.dart';
import 'core/services/theme_mode_service.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/modern_toast.dart';
import 'features/home/presentation/home_modern_dashboard.dart';
import 'features/locked_apps/presentation/locked_apps_screen.dart';
import 'features/notes/presentation/notes_screen.dart';
import 'features/quiz/presentation/quiz_unlock_screen.dart';
import 'features/referral/presentation/display_name_setup_gate.dart';
import 'features/statistics/presentation/statistics_screen.dart';
import 'features/trust/presentation/data_trust_center_screen.dart';
import 'features/upload/presentation/study_upload_screen.dart';

class LockInApp extends StatelessWidget {
  const LockInApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ThemeModeService.instance,
      child: const RootNavigationScreen(),
      builder: (context, child) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('en'),
          onGenerateTitle: (context) => AppStrings.of(context).tr('appTitle'),
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeModeService.instance.themeMode,
          themeAnimationDuration: const Duration(milliseconds: 180),
          themeAnimationCurve: Curves.easeOutCubic,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStrings.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: child,
        );
      },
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
  static const _lockRequestPollInterval = Duration(milliseconds: 450);
  static const _startupNoticeMinVisible = Duration(milliseconds: 980);
  static const _startupNoticeFadeOutDelay = Duration(milliseconds: 220);
  static const _startupLockRequestSettleTimeout = Duration(seconds: 10);
  static const _startupLockRequestPollInterval = Duration(milliseconds: 150);
  static const _invalidReferralToastThrottle = Duration(seconds: 3);

  int _index = 0;
  bool _consumingLockRequest = false;
  bool _showUploadHint = false;
  bool _guidedSetupActive = false;
  bool _showStartupNoticeOverlay = true;
  bool _startupFlowRunning = false;
  bool _startupFlowCompleted = false;
  bool _showDisplayNameSetupGate = false;
  final Stopwatch _startupStopwatch = Stopwatch();
  bool _startupLogged = false;
  DateTime? _lastInvalidReferralToastAt;
  Timer? _lockRequestPoller;
  Future<Object?>? _activeLockOverlayRouteFuture;
  final ValueNotifier<int> _activeTabIndexNotifier = ValueNotifier<int>(0);
  final Set<int> _initializedScreenIndexes = <int>{0};
  final LockOverlaySessionRouter _lockOverlaySessionRouter =
      LockOverlaySessionRouter();
  final _db = DatabaseHelper.instance;
  Future<void>? _monetizationInitializationFuture;
  bool _hasQuizSets = false;
  late Widget _homeScreen;
  late Widget _uploadScreen;
  late Widget _statisticsScreen;
  final Widget _notesScreen = const NotesScreen();
  final Widget _lockedAppsScreen = const LockedAppsScreen();
  final Widget _trustScreen = const DataTrustCenterScreen();
  final ReferralDeepLinkService _referralDeepLinkService =
      ReferralDeepLinkService.instance;

  List<Widget> get _screens => [
    _homeScreen,
    _uploadScreen,
    _notesScreen,
    _lockedAppsScreen,
    _statisticsScreen,
    _trustScreen,
  ];

  static const List<_RootNavItem> _navItems = [
    _RootNavItem(
      label: 'Home',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
    ),
    _RootNavItem(
      label: 'Upload',
      icon: Icons.upload_file_outlined,
      selectedIcon: Icons.upload_file_rounded,
    ),
    _RootNavItem(
      label: 'Notes',
      icon: Icons.sticky_note_2_outlined,
      selectedIcon: Icons.sticky_note_2_rounded,
    ),
    _RootNavItem(
      label: 'Locked\nApps',
      icon: Icons.lock_outline_rounded,
      selectedIcon: Icons.lock_rounded,
    ),
    _RootNavItem(
      label: 'Stats',
      icon: Icons.query_stats_outlined,
      selectedIcon: Icons.query_stats_rounded,
    ),
    _RootNavItem(
      label: 'Trust',
      icon: Icons.shield_outlined,
      selectedIcon: Icons.shield_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _homeScreen = _buildHomeScreen();
    _uploadScreen = _buildUploadScreen();
    _statisticsScreen = StatisticsScreen(
      activeTabIndexListenable: _activeTabIndexNotifier,
      statisticsTabIndex: 4,
    );
    ReferralCouponService.instance.snapshotListenable.addListener(
      _handleDisplayNameSetupRequirementChanged,
    );
    _handleDisplayNameSetupRequirementChanged();
    _startupStopwatch.start();
    AppLaunchSessionService.startSessionIfNeeded();
    unawaited(AnnualFocusStreakService.syncOnAppOpen());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _monetizationInitializationFuture ??= _initializeMonetizationServices();
      SyncQueueService.instance.initialize();
      unawaited(ReferralCouponService.instance.initializeOnStartup());
      unawaited(_startReferralDeepLinkHandling());
      unawaited(_loadUploadHintState());
      unawaited(_loadGuidedSetupState());
      _recordStartupTimeIfNeeded();
      _consumePendingLockRequest();
      unawaited(_runStartupNoticeAndAdFlow());
    });
    _startLockRequestPolling();
  }

  Future<void> _runStartupNoticeAndAdFlow() async {
    if (_startupFlowRunning || _startupFlowCompleted) {
      return;
    }
    _startupFlowRunning = true;
    final startedAt = DateTime.now();

    try {
      await Future<void>.delayed(_startupNoticeMinVisible);

      if (!mounted) {
        return;
      }

      if (_guidedSetupActive) {
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_skipped_guided_setup_active',
          ),
        );
        return;
      }

      final lockRequestSettled = await _waitForStartupLockRequestSettle();
      if (!mounted || !lockRequestSettled) {
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_skipped_lock_request_pending',
            fields: {
              'timeout_seconds': _startupLockRequestSettleTimeout.inSeconds,
            },
          ),
        );
        return;
      }

      await (_monetizationInitializationFuture ??=
          _initializeMonetizationServices());

      final isRootRouteCurrent = ModalRoute.of(context)?.isCurrent ?? false;
      if (!isRootRouteCurrent || _index != 0) {
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_skipped_not_home_tab',
            fields: {
              'root_route_current': isRootRouteCurrent,
              'current_tab': _index,
            },
          ),
        );
        return;
      }

      await AppOpenAdService.showOnColdStartIfEligible();
    } finally {
      final elapsed = DateTime.now().difference(startedAt);
      final remaining = _startupNoticeMinVisible - elapsed;
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
      await Future<void>.delayed(_startupNoticeFadeOutDelay);

      if (mounted) {
        setState(() {
          _showStartupNoticeOverlay = false;
        });
      }

      _startupFlowRunning = false;
      _startupFlowCompleted = true;
    }
  }

  Future<bool> _waitForStartupLockRequestSettle() async {
    if (!_consumingLockRequest) {
      return true;
    }
    final deadline = DateTime.now().add(_startupLockRequestSettleTimeout);
    while (mounted &&
        _consumingLockRequest &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(_startupLockRequestPollInterval);
    }
    return !_consumingLockRequest;
  }

  @override
  void dispose() {
    _stopLockRequestPolling();
    unawaited(_referralDeepLinkService.stop());
    ReferralCouponService.instance.snapshotListenable.removeListener(
      _handleDisplayNameSetupRequirementChanged,
    );
    _activeTabIndexNotifier.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _handleDisplayNameSetupRequirementChanged() {
    if (!mounted) {
      return;
    }
    final requiresSetup =
        ReferralCouponService.instance.currentSnapshot.requiresDisplayNameSetup;
    if (_showDisplayNameSetupGate == requiresSetup) {
      return;
    }
    setState(() => _showDisplayNameSetupGate = requiresSetup);
  }

  void _handleDisplayNameSetupCompleted() {
    if (!mounted) {
      return;
    }
    setState(() => _showDisplayNameSetupGate = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppOpenAdService.onLifecycleStateChanged(state);
    if (state == AppLifecycleState.resumed) {
      unawaited(AnnualFocusStreakService.syncOnAppOpen());
      unawaited(ReferralCouponService.instance.initializeOnStartup());
      unawaited(
        ReferralCouponService.instance.redeemPendingReferralIfPossible(
          source: 'app_resumed',
        ),
      );
      unawaited(
        _syncBillingOwnership(
          reason: 'app_foreground',
          forceOwnershipQuery: false,
          forceEntitlementRefresh: false,
        ),
      );
      _startLockRequestPolling();
      _consumePendingLockRequest();
      _refreshGuidedSetupEligibility();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopLockRequestPolling();
    }
  }

  void _startLockRequestPolling() {
    if (_lockRequestPoller?.isActive == true) {
      return;
    }
    _lockRequestPoller = Timer.periodic(
      _lockRequestPollInterval,
      (_) => _consumePendingLockRequest(),
    );
  }

  void _stopLockRequestPolling() {
    _lockRequestPoller?.cancel();
    _lockRequestPoller = null;
  }

  Future<void> _initializeMonetizationServices() async {
    try {
      await _syncBillingOwnership(
        reason: 'app_launch',
        forceOwnershipQuery: true,
        forceEntitlementRefresh: true,
      );
      await QuizActionAdService.initialize();
      await BannerAdService.initialize();
      await AppOpenAdService.initializeForSession();
    } catch (_) {
      await OperationalEventService.logEvent(
        'monetization_services_init_failed',
      );
    }
  }

  Future<void> _startReferralDeepLinkHandling() async {
    final allowedHosts = AppFeatureConfig.referralDeepLinkAllowedHosts;
    await _referralDeepLinkService.start(
      allowedHosts: allowedHosts,
      onReferralCode: (referralCode, source) {
        return ReferralCouponService.instance.handleIncomingReferralCode(
          referralCode,
          source: source,
        );
      },
      onInvalidReferralLink: (uri, source, reason) async {
        final now = DateTime.now();
        final shouldShowToast =
            mounted &&
            (_lastInvalidReferralToastAt == null ||
                now.difference(_lastInvalidReferralToastAt!) >=
                    _invalidReferralToastThrottle);

        if (shouldShowToast) {
          _lastInvalidReferralToastAt = now;
          ModernToast.show(
            context,
            message:
                'Referral link is invalid or unsupported. Ask your friend to share a new link.',
            type: ToastType.warning,
          );
        }

        await OperationalEventService.logEvent(
          'referral_deep_link_invalid',
          fields: {
            'source': source,
            'reason': reason.analyticsValue,
            'scheme': uri.scheme.toLowerCase(),
            'host': uri.host.toLowerCase(),
            'path': uri.path,
          },
        );
      },
    );
  }

  Future<void> _syncBillingOwnership({
    required String reason,
    bool forceOwnershipQuery = false,
    bool forceEntitlementRefresh = false,
  }) async {
    try {
      await BillingService.syncOwnedPurchasesOnAppOpen(
        reason: reason,
        forceOwnershipQuery: forceOwnershipQuery,
        forceEntitlementRefresh: forceEntitlementRefresh,
      );
    } catch (_) {
      await OperationalEventService.logEvent(
        'billing_ownership_sync_failed',
        fields: {'reason': reason},
      );
    }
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
    setState(() {
      _showUploadHint = !dismissed;
      _homeScreen = _buildHomeScreen();
    });
  }

  Future<void> _loadGuidedSetupState() async {
    final prefs = await SharedPreferences.getInstance();
    final completed = prefs.getBool(_guidedSetupCompletedKey) ?? false;
    final hasQuizSets = await _computeHasQuizSetsWithFallback(
      fallbackIfError: _hasQuizSets || completed,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _hasQuizSets = hasQuizSets;
    });
    if (!hasQuizSets) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showGuidedSetupPrompt();
        }
      });
    }
  }

  bool _looksLikeValidQuizSet(String fileName, String extractedText) {
    final normalizedName = fileName.trim();
    if (normalizedName.isEmpty) {
      return false;
    }
    // Treat blank placeholders as invalid, but allow either extracted text
    // or persisted questions to qualify as a usable quiz set.
    return extractedText.trim().isNotEmpty;
  }

  Future<bool> _computeHasQuizSets() async {
    final studyFiles = await _db.getStudyFiles();
    if (studyFiles.isEmpty) {
      return false;
    }

    final blankSourceCandidates = <String>[];
    for (final file in studyFiles) {
      final fileName = file.fileName.trim();
      if (fileName.isEmpty) {
        continue;
      }

      final validByContent = _looksLikeValidQuizSet(
        file.fileName,
        file.extractedText,
      );
      if (validByContent) {
        return true;
      }
      blankSourceCandidates.add(fileName);
    }

    if (blankSourceCandidates.isEmpty) {
      return false;
    }

    final questions = await _db.getQuestionsBySourceFiles(
      blankSourceCandidates,
    );
    if (questions.isNotEmpty) {
      return true;
    }

    return false;
  }

  Future<bool> _computeHasQuizSetsWithFallback({
    required bool fallbackIfError,
  }) async {
    try {
      final firstPass = await _computeHasQuizSets();
      if (firstPass) {
        return true;
      }
      // Double-check once to avoid transient reads showing a false empty state.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return await _computeHasQuizSets();
    } catch (_) {
      return fallbackIfError;
    }
  }

  Future<void> _refreshGuidedSetupEligibility() async {
    final previous = _hasQuizSets;
    final hasQuizSets = await _computeHasQuizSetsWithFallback(
      fallbackIfError: previous,
    );
    if (!mounted) {
      return;
    }
    if (previous == hasQuizSets) {
      return;
    }
    setState(() => _hasQuizSets = hasQuizSets);
    if (!hasQuizSets) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showGuidedSetupPrompt();
        }
      });
    }
  }

  Future<void> _showGuidedSetupPrompt() async {
    if (_guidedSetupActive || _hasQuizSets) {
      return;
    }
    // Do not interrupt active flows on non-Home tabs (e.g., Upload step 4).
    if (_index != 0) {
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
      _initializedScreenIndexes.add(1);
      _uploadScreen = _buildUploadScreen();
    });
    _activeTabIndexNotifier.value = 1;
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

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_guidedSetupCompletedKey, true);
    await AchievementService.instance.markGuidedSetupCompleted();
    if (!mounted) {
      return;
    }

    setState(() {
      _guidedSetupActive = false;
      _uploadScreen = _buildUploadScreen();
      _index = 0;
      _initializedScreenIndexes.add(0);
    });
    _activeTabIndexNotifier.value = 0;

    await AchievementUnlockFeedbackService.checkAndNotify(
      context,
      trigger: 'guided_setup_completed',
    );

    ModernToast.show(
      context,
      message: '2-minute setup complete.',
      type: ToastType.success,
    );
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
    setState(() {
      _showUploadHint = false;
      _homeScreen = _buildHomeScreen();
    });
  }

  Future<void> _openUploadTab() async {
    _setCurrentTab(1);
    await _dismissUploadHintIfNeeded();
  }

  Future<void> _onDestinationSelected(int value) async {
    _setCurrentTab(value);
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
      if (!mounted) {
        return;
      }
      if (payload == null) {
        return;
      }

      final requestToken = (payload['lockRequestToken'] as String?)?.trim();
      final lockedPackage = (payload['lockedPackage'] as String?)?.trim();

      final decision = _lockOverlaySessionRouter.activateFromPayload(payload);
      final session = decision.session;
      if (!decision.shouldPresent || session == null) {
        final reason = decision.reason?.trim();
        if (reason != null &&
            reason.isNotEmpty &&
            reason != 'same_request_displayed') {
          unawaited(
            NativeChannelService.reportLockOverlayLaunchEvent(
              event: 'payload_skipped',
              packageName: lockedPackage,
              requestToken: requestToken,
              detail: reason,
            ),
          );
        }
        return;
      }

      unawaited(
        OperationalEventService.logEvent(
          'lock_overlay_shown',
          fields: {
            'package_name_hash': session.packageName.hashCode.abs().toString(),
            'required_correct_answers': session.requiredCorrectAnswers,
          },
        ),
      );
      unawaited(
        NativeChannelService.reportLockOverlayLaunchEvent(
          event: 'payload_consumed',
          packageName: lockedPackage ?? session.packageName,
          requestToken: requestToken ?? session.requestToken,
        ),
      );

      _presentLockOverlaySession(
        session: session,
        action: decision.action,
        routeGeneration: decision.routeGeneration!,
      );
    } finally {
      _consumingLockRequest = false;
    }
  }

  void _presentLockOverlaySession({
    required LockOverlaySession session,
    required LockOverlayRouteAction action,
    required int routeGeneration,
  }) {
    if (!mounted) {
      return;
    }

    final route = MaterialPageRoute<Object?>(
      builder: (_) => QuizUnlockScreen(
        key: ValueKey<String>('lock-overlay-${session.sessionId}'),
        packageName: session.packageName,
        lockRequestToken: session.requestToken,
        requiredCorrectAnswers: session.requiredCorrectAnswers,
        initialUnlockIntervalMinutes: session.relockIntervalMinutes,
        initialSourceFiles: session.sourceFiles,
        initialQuizTypeIds: session.quizTypeIds,
        enforceAssignedQuiz: true,
      ),
      fullscreenDialog: true,
    );
    final navigator = Navigator.of(context);
    late final Future<Object?> nextRouteFuture;
    try {
      nextRouteFuture =
          action == LockOverlayRouteAction.replace &&
              _activeLockOverlayRouteFuture != null
          ? navigator.pushReplacement<Object?, Object?>(route)
          : navigator.push<Object?>(route);
    } catch (error) {
      _lockOverlaySessionRouter.completeDisplayedRoute(
        routeGeneration: routeGeneration,
      );
      _activeLockOverlayRouteFuture = null;
      unawaited(
        NativeChannelService.reportLockOverlayLaunchEvent(
          event: 'route_launch_failed',
          packageName: session.packageName,
          requestToken: session.requestToken,
          detail: error.toString(),
        ),
      );
      unawaited(_consumePendingLockRequest());
      return;
    }
    _activeLockOverlayRouteFuture = nextRouteFuture;
    unawaited(
      nextRouteFuture.whenComplete(() {
        if (!mounted) {
          return;
        }
        final isCurrentRoute = _lockOverlaySessionRouter.completeDisplayedRoute(
          routeGeneration: routeGeneration,
        );
        if (!isCurrentRoute) {
          return;
        }
        _activeLockOverlayRouteFuture = null;
        unawaited(_consumePendingLockRequest());
      }),
    );
  }

  Widget _buildHomeScreen() {
    return HomeDashboardScreen(
      activeTabIndexListenable: _activeTabIndexNotifier,
      showUploadHint: _showUploadHint,
      onTapUploadCta: _openUploadTab,
      onStartGuidedSetup: _startGuidedSetup,
    );
  }

  Widget _buildUploadScreen() {
    return StudyUploadScreen(
      guidedMode: _guidedSetupActive,
      onGuidedGenerateComplete: _onGuidedGenerateComplete,
      onQuizCreated: () {
        if (mounted) {
          _setCurrentTab(0);
        }
      },
    );
  }

  void _setCurrentTab(int nextIndex) {
    if (_index == nextIndex && _initializedScreenIndexes.contains(nextIndex)) {
      return;
    }
    setState(() {
      _index = nextIndex;
      _initializedScreenIndexes.add(nextIndex);
    });
    _activeTabIndexNotifier.value = nextIndex;
  }

  List<Widget> _buildIndexedScreens() {
    final screens = _screens;
    return List<Widget>.generate(screens.length, (index) {
      if (_initializedScreenIndexes.contains(index)) {
        return screens[index];
      }
      return const SizedBox.shrink();
    }, growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final screenHeight = screenSize.height;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final compactNav = screenWidth < 380 || screenHeight < 760;
    final ultraCompactNav = screenHeight < 430;
    final navBackgroundColor = colorScheme.surfaceContainerLow;
    final navHeight = ultraCompactNav ? 88.0 : (compactNav ? 100.0 : 112.0);
    final showStartupOverlay = _showStartupNoticeOverlay;
    final showDisplayNameGate =
        _showDisplayNameSetupGate && !showStartupOverlay;
    return Scaffold(
      body: Stack(
        children: [
          IndexedStack(index: _index, children: _buildIndexedScreens()),
          IgnorePointer(
            ignoring: !showStartupOverlay,
            child: AnimatedOpacity(
              opacity: showStartupOverlay ? 1 : 0,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: const _StartupNoticeOverlay(),
            ),
          ),
          if (showDisplayNameGate)
            Positioned.fill(
              child: DisplayNameSetupGate(
                initialDisplayName:
                    ReferralCouponService.instance.currentSnapshot.displayName,
                onSave: ReferralCouponService.instance.setDisplayName,
                onCompleted: _handleDisplayNameSetupCompleted,
              ),
            ),
        ],
      ),
      bottomNavigationBar:
          keyboardVisible || showStartupOverlay || showDisplayNameGate
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(color: navBackgroundColor),
              child: SafeArea(
                top: false,
                child: Container(
                  height: navHeight,
                  color: navBackgroundColor,
                  padding: EdgeInsets.fromLTRB(
                    compactNav ? 8 : 10,
                    ultraCompactNav ? 2 : (compactNav ? 6 : 8),
                    compactNav ? 8 : 10,
                    ultraCompactNav ? 2 : (compactNav ? 4 : 6),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < _navItems.length; i++)
                        Expanded(
                          child: _BottomNavItem(
                            item: _navItems[i],
                            selected: _index == i,
                            onTap: () => _onDestinationSelected(i),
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

class _StartupNoticeOverlay extends StatelessWidget {
  const _StartupNoticeOverlay();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final veilColor = Color.alphaBlend(
      colorScheme.surface.withValues(alpha: 0.92),
      theme.scaffoldBackgroundColor,
    );

    return ColoredBox(
      color: veilColor,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 24),
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.72),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 22,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colorScheme.primaryContainer,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.slow_motion_video_rounded,
                      color: colorScheme.onPrimaryContainer,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Loading',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Loading... ${AppOpenAdService.startupAdExplanation}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      color: colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  const _BottomNavItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _RootNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final iconColor = colorScheme.onSurfaceVariant;
    final selectedColor = colorScheme.onPrimaryContainer;
    final unselectedColor = colorScheme.onSurfaceVariant;
    final selectedPillColor = colorScheme.primaryContainer.withValues(
      alpha: theme.brightness == Brightness.dark ? 0.92 : 0.96,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final compact = availableWidth < 82 || screenHeight < 760;
        final ultraCompact = availableWidth < 62 || screenHeight < 430;
        final horizontalPadding = compact ? 2.0 : 4.0;
        final maxPillWidth = math.max(
          0.0,
          availableWidth - (horizontalPadding * 2),
        );
        final iconPillWidth = math.min(
          ultraCompact ? 48.0 : (compact ? 56.0 : 76.0),
          maxPillWidth,
        );
        final iconPillHeight = ultraCompact ? 34.0 : (compact ? 40.0 : 46.0);
        final iconSize = ultraCompact ? 20.0 : (compact ? 22.0 : 24.0);
        final labelSize = ultraCompact ? 11.0 : (compact ? 12.0 : 13.5);
        final iconLabelGap = ultraCompact ? 4.0 : (compact ? 7.0 : 9.0);
        final labelSlotHeight = ultraCompact ? 32.0 : (compact ? 40.0 : 48.0);
        final topGap = ultraCompact ? 0.0 : (compact ? 2.0 : 4.0);

        return InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: 0,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                SizedBox(height: topGap),
                SizedBox(
                  height: iconPillHeight,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      width: iconPillWidth,
                      height: iconPillHeight,
                      decoration: BoxDecoration(
                        color: selected
                            ? selectedPillColor
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        selected ? item.selectedIcon : item.icon,
                        size: iconSize,
                        color: selected ? selectedColor : iconColor,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: iconLabelGap),
                SizedBox(
                  height: labelSlotHeight,
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      style: TextStyle(
                        height: 1.18,
                        fontSize: labelSize,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected ? selectedColor : unselectedColor,
                        letterSpacing: 0.0,
                      ),
                      child: Text(
                        item.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        softWrap: true,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RootNavItem {
  const _RootNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}
