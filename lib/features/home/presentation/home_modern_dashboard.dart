import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../core/i18n/app_strings.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';
import '../../../core/widgets/inline_banner_ad_slot.dart';
import '../../../core/services/issue_report_service.dart';
import '../../../core/services/launch_metrics_service.dart';
import '../../../core/services/native_channel_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/services/operational_event_service.dart';
import '../../../core/services/quiz_action_ad_service.dart';
import '../../../core/services/referral_coupon_service.dart';
import '../../referral/presentation/referral_leaderboard_screen.dart';
import '../../quiz/presentation/take_quiz_setup_screen.dart';
import '../../trust/presentation/data_trust_center_screen.dart';

enum _DashboardMascotAnimationMode { idleOff, activePingPong, turningOff }

class HomeDashboardScreen extends StatefulWidget {
  const HomeDashboardScreen({
    super.key,
    required this.activeTabIndexListenable,
    required this.showUploadHint,
    required this.onTapUploadCta,
    required this.onStartGuidedSetup,
  });

  final ValueListenable<int> activeTabIndexListenable;
  final bool showUploadHint;
  final VoidCallback onTapUploadCta;
  final Future<void> Function() onStartGuidedSetup;

  @override
  State<HomeDashboardScreen> createState() => _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends State<HomeDashboardScreen>
    with WidgetsBindingObserver {
  static const _cardRadius = AppLayoutTokens.cardRadius;
  static const _buttonHeight = AppLayoutTokens.buttonHeight;
  static const int _dashboardMascotFrameCount = 39;
  static final List<String> _dashboardMascotFrames = List<String>.generate(
    _dashboardMascotFrameCount,
    (index) => 'animation in dashboard/animation_${index + 1}.png',
    growable: false,
  );
  static const Duration _dashboardMascotFrameDuration = Duration(
    milliseconds: 90,
  );
  static const int _dashboardMascotIdleFrameIndex = 0;
  static const int _dashboardMascotMinActiveFrameIndex = 5;
  static const int _dashboardMascotMaxActiveFrameIndex =
      _dashboardMascotFrameCount - 1;

  Map<String, dynamic> _permissions = {};
  bool _startingMonitor = false;
  bool _startingTargetRunning = false;
  OnboardingProgress _onboardingProgress = const OnboardingProgress(
    uploaded: false,
    generated: false,
    unlocked: false,
  );
  Timer? _vitalsSampler;
  Timer? _monitoringHealthSampler;
  bool _samplingVitals = false;
  MonitoringHealthModel? _monitoringHealth;
  int _monitoringTransitionToken = 0;
  bool _isActiveTab = true;
  bool _isAppResumed = true;
  bool _supportSheetOpen = false;
  bool _issueReportSheetOpen = false;
  bool _issueReportLaunchInFlight = false;
  bool _skipNextResumeRefreshAfterIssueReport = false;
  bool _issueReportSuccessMessagePending = false;
  bool _issueReportResultDialogOpen = false;
  Timer? _dashboardMascotTimer;
  int _dashboardMascotFrameIndex = _dashboardMascotIdleFrameIndex;
  int _dashboardMascotFrameDirection = 1;
  _DashboardMascotAnimationMode _dashboardMascotAnimationMode =
      _DashboardMascotAnimationMode.idleOff;
  ReferralCouponSnapshot _referralSnapshot =
      ReferralCouponService.instance.currentSnapshot;
  ReferralLeaderboardSnapshot? _referralLeaderboard;
  bool _leaderboardLoading = false;
  bool _leaderboardViewedLogged = false;
  String? _leaderboardError;

  static const Map<String, String> _permissionTitles = {
    'usageStats': 'Usage Access',
    'overlay': 'Display Over Other Apps',
    'accessibility': 'Accessibility Service',
  };

  static const Map<String, String> _permissionReasons = {
    'usageStats': 'Needed to detect which app is currently in foreground.',
    'overlay':
        'Needed to show the lock quiz immediately over distracting apps.',
    'accessibility':
        'Optional fallback for device brands where usage events can be delayed. LockIn uses it only to detect the active app window for lock protection and does not read typed text.',
  };

  static const Map<String, String> _permissionIfDenied = {
    'usageStats': 'Without this, app detection can miss launches.',
    'overlay': 'Without this, lock screen cannot appear on top of target apps.',
    'accessibility':
        'Without this, lock still works using Usage Access and Overlay on most devices.',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ReferralCouponService.instance.snapshotListenable.addListener(
      _handleReferralSnapshotChanged,
    );
    _isActiveTab = widget.activeTabIndexListenable.value == 0;
    widget.activeTabIndexListenable.addListener(_handleActiveTabChanged);
    LaunchMetricsService.markAppOpened();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _precacheDashboardMascotFrames();
      _refreshDashboard(refreshDiagnostics: true);
      unawaited(_loadReferralLeaderboardPreview(force: true));
    });
  }

  @override
  void didUpdateWidget(covariant HomeDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTabIndexListenable == widget.activeTabIndexListenable) {
      return;
    }
    oldWidget.activeTabIndexListenable.removeListener(_handleActiveTabChanged);
    widget.activeTabIndexListenable.addListener(_handleActiveTabChanged);
    _handleActiveTabChanged();
  }

  @override
  void dispose() {
    ReferralCouponService.instance.snapshotListenable.removeListener(
      _handleReferralSnapshotChanged,
    );
    widget.activeTabIndexListenable.removeListener(_handleActiveTabChanged);
    _stopSamplers();
    _dashboardMascotTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppResumed = true;
      if (_skipNextResumeRefreshAfterIssueReport) {
        _skipNextResumeRefreshAfterIssueReport = false;
        _issueReportLaunchInFlight = false;
        _showIssueReportSuccessMessageIfPending();
        if (_isActiveTab) {
          _refreshDashboard(refreshDiagnostics: false);
        }
        return;
      }
      if (_isActiveTab) {
        _refreshDashboard(refreshDiagnostics: true);
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      if (_issueReportLaunchInFlight) {
        _skipNextResumeRefreshAfterIssueReport = true;
      }
      _isAppResumed = false;
      _stopSamplers();
    }
  }

  void _showIssueReportSuccessMessageIfPending() {
    if (!_issueReportSuccessMessagePending ||
        _issueReportResultDialogOpen ||
        !mounted) {
      return;
    }
    final dialogContext = context;
    if (!dialogContext.mounted) {
      return;
    }
    _issueReportSuccessMessagePending = false;
    _issueReportResultDialogOpen = true;
    showDialog<void>(
      context: dialogContext,
      builder: (context) {
        return AlertDialog(
          content: const Text(
            'Please wait for 24–48 hours for the developer to respond with your email. Thank you.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Continue'),
            ),
          ],
        );
      },
    ).whenComplete(() {
      _issueReportResultDialogOpen = false;
    });
  }

  void _handleActiveTabChanged() {
    final nextIsActiveTab = widget.activeTabIndexListenable.value == 0;
    if (_isActiveTab == nextIsActiveTab) {
      return;
    }
    _isActiveTab = nextIsActiveTab;
    if (_isActiveTab && _isAppResumed) {
      _refreshDashboard(refreshDiagnostics: true);
    } else {
      _stopSamplers();
    }
  }

  void _refreshDashboard({required bool refreshDiagnostics}) {
    unawaited(_loadPermissions());
    unawaited(_loadOnboarding());
    unawaited(_loadReferralLeaderboardPreview(force: refreshDiagnostics));
    if (!_isActiveTab || !_isAppResumed) {
      return;
    }
    _startVitalsSampler();
    _startMonitoringHealthSampler();
    unawaited(_loadMonitoringHealth());
    if (refreshDiagnostics) {
      unawaited(_sampleVitalsNow());
    }
  }

  void _handleReferralSnapshotChanged() {
    final next = ReferralCouponService.instance.currentSnapshot;
    final shouldReload =
        (_referralSnapshot.authenticated != next.authenticated) ||
        (_referralSnapshot.successfulReferrals != next.successfulReferrals) ||
        (_referralSnapshot.displayName != next.displayName);

    void applySnapshotUpdate() {
      if (!mounted) {
        return;
      }

      setState(() {
        _referralSnapshot = next;
        if (!next.authenticated) {
          _referralLeaderboard = null;
          _leaderboardError = null;
          _leaderboardViewedLogged = false;
        }
      });

      if (shouldReload && next.authenticated) {
        unawaited(_loadReferralLeaderboardPreview(force: true));
      }
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    final canSetStateNow =
        phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks;

    if (canSetStateNow) {
      applySnapshotUpdate();
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      applySnapshotUpdate();
    });
  }

  Future<void> _loadReferralLeaderboardPreview({required bool force}) async {
    final snapshot = ReferralCouponService.instance.currentSnapshot;
    if (!snapshot.authenticated) {
      if (!mounted) {
        return;
      }
      setState(() {
        _leaderboardLoading = false;
        _referralLeaderboard = null;
        _leaderboardError = null;
      });
      return;
    }

    if (_leaderboardLoading && !force) {
      return;
    }

    if (mounted) {
      setState(() {
        _leaderboardLoading = true;
        if (force) {
          _leaderboardError = null;
        }
      });
    }

    try {
      final leaderboard = await ReferralCouponService.instance
          .fetchReferralLeaderboard(
            period: ReferralLeaderboardPeriod.weekly,
            limit: 3,
          );
      if (!mounted) {
        return;
      }

      setState(() {
        _referralLeaderboard = leaderboard;
        _leaderboardLoading = false;
        _leaderboardError = null;
      });

      if (!_leaderboardViewedLogged) {
        _leaderboardViewedLogged = true;
        await OperationalEventService.logEvent(
          'leaderboard_viewed_home_card',
          fields: {
            'period': leaderboard.period.apiValue,
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _leaderboardLoading = false;
        _leaderboardError =
            'Leaderboard preview is unavailable right now. Pull to refresh.';
      });
    }
  }

  Future<void> _openReferralLeaderboard() async {
    await OperationalEventService.logEvent(
      'leaderboard_opened_full',
      fields: {
        'source': 'home_top_card',
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    if (!mounted) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ReferralLeaderboardScreen(),
      ),
    );
  }

  void _stopSamplers() {
    _vitalsSampler?.cancel();
    _vitalsSampler = null;
    _monitoringHealthSampler?.cancel();
    _monitoringHealthSampler = null;
  }

  void _startVitalsSampler() {
    if (_vitalsSampler?.isActive == true) {
      return;
    }
    _vitalsSampler = Timer.periodic(const Duration(minutes: 3), (_) {
      _sampleVitalsNow();
    });
  }

  void _startMonitoringHealthSampler() {
    if (_monitoringHealthSampler?.isActive == true) {
      return;
    }
    _monitoringHealthSampler = Timer.periodic(const Duration(seconds: 12), (_) {
      _loadMonitoringHealth();
    });
  }

  Future<void> _loadMonitoringHealth() async {
    if (!_isActiveTab || !_isAppResumed) {
      return;
    }
    try {
      final health = await NativeChannelService.getMonitoringHealth();
      if (!mounted || !_isActiveTab || !_isAppResumed) {
        return;
      }
      _setMonitoringHealthIfChanged(health);
    } catch (_) {
      // Keep dashboard stable even if health endpoint is transiently unavailable.
    }
  }

  void _setMonitoringHealthIfChanged(MonitoringHealthModel health) {
    final previous = _monitoringHealth;
    if (previous?.isRunning == health.isRunning &&
        previous?.protectionEnabled == health.protectionEnabled &&
        previous?.monitorFailure == health.monitorFailure &&
        previous?.lastHeartbeatAtMs == health.lastHeartbeatAtMs) {
      return;
    }
    final isProtected = health.isHealthy();
    setState(() => _monitoringHealth = health);
    _syncDashboardMascotAnimation(isProtected: isProtected);
  }

  void _precacheDashboardMascotFrames() {
    for (final asset in _dashboardMascotFrames) {
      precacheImage(AssetImage(asset), context);
    }
  }

  void _syncDashboardMascotAnimation({required bool isProtected}) {
    if (isProtected) {
      _activateDashboardMascotPingPong();
      return;
    }
    _startDashboardMascotShutdown();
  }

  void _activateDashboardMascotPingPong() {
    final nextDirection =
        _dashboardMascotFrameIndex <= _dashboardMascotMinActiveFrameIndex
        ? 1
        : _dashboardMascotFrameDirection;
    final needsStateUpdate =
        _dashboardMascotAnimationMode !=
            _DashboardMascotAnimationMode.activePingPong ||
        _dashboardMascotFrameDirection != nextDirection;
    if (needsStateUpdate) {
      setState(() {
        _dashboardMascotAnimationMode =
            _DashboardMascotAnimationMode.activePingPong;
        _dashboardMascotFrameDirection = nextDirection;
      });
    }
    _ensureDashboardMascotTicker();
  }

  void _startDashboardMascotShutdown() {
    if (_dashboardMascotFrameIndex <= _dashboardMascotIdleFrameIndex) {
      _stopDashboardMascotTicker(resetToIdle: true);
      return;
    }
    final needsStateUpdate =
        _dashboardMascotAnimationMode !=
            _DashboardMascotAnimationMode.turningOff ||
        _dashboardMascotFrameDirection != -1;
    if (needsStateUpdate) {
      setState(() {
        _dashboardMascotAnimationMode =
            _DashboardMascotAnimationMode.turningOff;
        _dashboardMascotFrameDirection = -1;
      });
    }
    _ensureDashboardMascotTicker();
  }

  void _ensureDashboardMascotTicker() {
    if (_dashboardMascotTimer?.isActive == true) {
      return;
    }
    _dashboardMascotTimer = Timer.periodic(
      _dashboardMascotFrameDuration,
      (_) => _advanceDashboardMascotFrame(),
    );
  }

  void _stopDashboardMascotTicker({bool resetToIdle = false}) {
    _dashboardMascotTimer?.cancel();
    _dashboardMascotTimer = null;
    if (!mounted) {
      return;
    }
    if (resetToIdle &&
        (_dashboardMascotAnimationMode !=
                _DashboardMascotAnimationMode.idleOff ||
            _dashboardMascotFrameIndex != _dashboardMascotIdleFrameIndex ||
            _dashboardMascotFrameDirection != 1)) {
      setState(() {
        _dashboardMascotAnimationMode = _DashboardMascotAnimationMode.idleOff;
        _dashboardMascotFrameIndex = _dashboardMascotIdleFrameIndex;
        _dashboardMascotFrameDirection = 1;
      });
    }
  }

  void _advanceDashboardMascotFrame() {
    if (!mounted) {
      _dashboardMascotTimer?.cancel();
      _dashboardMascotTimer = null;
      return;
    }

    switch (_dashboardMascotAnimationMode) {
      case _DashboardMascotAnimationMode.idleOff:
        _stopDashboardMascotTicker(resetToIdle: true);
        return;
      case _DashboardMascotAnimationMode.activePingPong:
        _advanceDashboardMascotActivePingPong();
        return;
      case _DashboardMascotAnimationMode.turningOff:
        _advanceDashboardMascotShutdown();
        return;
    }
  }

  void _advanceDashboardMascotActivePingPong() {
    var nextFrameIndex = _dashboardMascotFrameIndex;
    var nextDirection = _dashboardMascotFrameDirection;

    if (nextFrameIndex < _dashboardMascotMinActiveFrameIndex) {
      nextDirection = 1;
      nextFrameIndex += 1;
    } else {
      if (nextFrameIndex >= _dashboardMascotMaxActiveFrameIndex) {
        nextDirection = -1;
      } else if (nextFrameIndex <= _dashboardMascotMinActiveFrameIndex) {
        nextDirection = 1;
      }
      nextFrameIndex += nextDirection;
    }

    nextFrameIndex = nextFrameIndex.clamp(
      _dashboardMascotIdleFrameIndex,
      _dashboardMascotMaxActiveFrameIndex,
    );

    setState(() {
      _dashboardMascotFrameIndex = nextFrameIndex;
      _dashboardMascotFrameDirection = nextDirection;
    });
  }

  void _advanceDashboardMascotShutdown() {
    final nextFrameIndex = (_dashboardMascotFrameIndex - 1).clamp(
      _dashboardMascotIdleFrameIndex,
      _dashboardMascotMaxActiveFrameIndex,
    );

    final reachedIdle = nextFrameIndex == _dashboardMascotIdleFrameIndex;
    setState(() {
      _dashboardMascotFrameIndex = nextFrameIndex;
      _dashboardMascotFrameDirection = -1;
      if (reachedIdle) {
        _dashboardMascotAnimationMode = _DashboardMascotAnimationMode.idleOff;
        _dashboardMascotFrameDirection = 1;
      }
    });

    if (reachedIdle) {
      _dashboardMascotTimer?.cancel();
      _dashboardMascotTimer = null;
    }
  }

  Future<bool> _waitForMonitoringRunningState({
    required bool targetRunning,
    int maxAttempts = 8,
    Duration retryDelay = const Duration(milliseconds: 180),
    bool requireHealthy = false,
    bool applyIntermediateState = true,
    bool allowBackgroundDuringWait = false,
  }) async {
    var reachedTarget = false;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!_isActiveTab || !_isAppResumed) {
        if (!allowBackgroundDuringWait) {
          return false;
        }
      }
      if (!mounted) {
        return false;
      }
      try {
        final health = await NativeChannelService.getMonitoringHealth();
        if (!mounted) {
          return false;
        }
        if ((!_isActiveTab || !_isAppResumed) && !allowBackgroundDuringWait) {
          return false;
        }
        final healthyMatch = !requireHealthy || health.isHealthy();
        reachedTarget =
            targetRunning == health.isRunning &&
            (targetRunning ? healthyMatch : true);
        if (applyIntermediateState || reachedTarget) {
          _setMonitoringHealthIfChanged(health);
        }
        if (reachedTarget) {
          return true;
        }
      } catch (_) {
        // Retry transient failures while the service transitions.
      }
      if (attempt < maxAttempts - 1) {
        await Future<void>.delayed(retryDelay);
      }
    }
    return reachedTarget;
  }

  Future<void> _sampleVitalsNow() async {
    if (_samplingVitals || !_isActiveTab || !_isAppResumed) {
      return;
    }
    _samplingVitals = true;
    try {
      final diagnostics = await NativeChannelService.getMonitoringDiagnostics();
      await LaunchMetricsService.recordLongSessionVitals(
        usedHeapMb: diagnostics.usedHeapMb,
        processPssMb: diagnostics.processPssMb,
        batteryPercent: diagnostics.batteryPercent,
      );
    } catch (_) {
      // Keep UI stable if diagnostics are temporarily unavailable.
    } finally {
      _samplingVitals = false;
    }
  }

  Future<void> _loadOnboarding() async {
    final progress = await OnboardingService.getProgress();
    if (!mounted) {
      return;
    }
    final shouldUpdateState =
        _onboardingProgress.uploaded != progress.uploaded ||
        _onboardingProgress.generated != progress.generated ||
        _onboardingProgress.unlocked != progress.unlocked;
    if (shouldUpdateState) {
      setState(() => _onboardingProgress = progress);
    }
    await LaunchMetricsService.markActivationIfEligible(
      allPermissionsEnabled: _hasAllRequiredPermissions,
      onboardingProgress: progress,
    );
  }

  Future<void> _openSupportCenter() async {
    if (_supportSheetOpen) {
      return;
    }
    _supportSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Support',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text('Email: ${QuizActionAdService.supportEmail}'),
                    Text(QuizActionAdService.supportResponseSla),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _openIssueReportForm,
                      icon: const Icon(Icons.bug_report_rounded),
                      label: const Text('Report issue'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } finally {
      _supportSheetOpen = false;
    }
  }

  Future<void> _openIssueReportForm() async {
    if (_issueReportSheetOpen) {
      return;
    }
    _issueReportSheetOpen = true;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(_cardRadius),
          ),
        ),
        builder: (context) => _IssueReportSheet(
          onSubmit:
              ({
                required BuildContext sheetContext,
                required String title,
                required String description,
                String? screenshotPath,
                required bool includeDebugReport,
              }) => _submitIssueReportFromSheet(
                sheetContext: sheetContext,
                title: title,
                description: description,
                screenshotPath: screenshotPath,
                includeDebugReport: includeDebugReport,
              ),
        ),
      );
    } finally {
      _issueReportSheetOpen = false;
    }
  }

  Future<String?> _submitIssueReportFromSheet({
    required BuildContext sheetContext,
    required String title,
    required String description,
    String? screenshotPath,
    required bool includeDebugReport,
  }) async {
    _issueReportLaunchInFlight = true;
    _issueReportSuccessMessagePending = false;

    try {
      await IssueReportService.submitIssueReport(
        title: title,
        description: description,
        screenshotPath: screenshotPath,
        includeDebugReport: includeDebugReport,
      );
    } on IssueReportRateLimitException catch (error) {
      _issueReportLaunchInFlight = false;
      return error.message;
    } catch (_) {
      _issueReportLaunchInFlight = false;
      return 'Could not send the issue report. Please try again.';
    }

    if (!mounted) {
      return null;
    }
    if (sheetContext.mounted && Navigator.of(sheetContext).canPop()) {
      Navigator.of(sheetContext).pop();
    }
    if (!mounted) {
      return null;
    }

    _issueReportSuccessMessagePending = true;
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    if (lifecycleState == AppLifecycleState.resumed || lifecycleState == null) {
      _issueReportLaunchInFlight = false;
      _showIssueReportSuccessMessageIfPending();
    }

    return null;
  }

  Future<void> _loadPermissions() async {
    final result = await NativeChannelService.checkPermissions();
    if (!mounted) {
      return;
    }
    if (mapEquals(_permissions, result)) {
      return;
    }
    setState(() => _permissions = result);
  }

  bool get _hasAllRequiredPermissions =>
      _permissions['usageStats'] == true && _permissions['overlay'] == true;

  bool get _isProtectionRunning => _monitoringHealth?.isRunning == true;

  bool get _isProtectionActive => _monitoringHealth?.isHealthy() == true;

  String get _protectionStatusLabel {
    if (_startingMonitor) {
      return _startingTargetRunning
          ? 'Starting protection...'
          : 'Stopping protection...';
    }
    if (_isProtectionActive) {
      return 'Protected';
    }
    if ((_monitoringHealth?.isRunning ?? false) && _hasAllRequiredPermissions) {
      return 'Protection starting up';
    }
    if (!_hasAllRequiredPermissions) {
      return 'Permissions required';
    }
    if (_monitoringHealth?.monitorFailure != null) {
      return 'Protection could not start';
    }
    return _monitoringHealth?.protectionEnabled == true
        ? 'Protection paused'
        : 'Protection Off';
  }

  String get _protectionStatusSubtitle {
    if (_startingMonitor) {
      return _startingTargetRunning
          ? 'Turning on the protection service.'
          : 'Turning off the protection service.';
    }
    if (_isProtectionActive) {
      return 'Distracting apps stay behind your quiz gate.';
    }
    if ((_monitoringHealth?.isRunning ?? false) && _hasAllRequiredPermissions) {
      return 'Protection is starting.';
    }
    if (!_hasAllRequiredPermissions) {
      return 'Enable Usage Access and Overlay.';
    }
    if (_monitoringHealth?.monitorFailure != null) {
      return 'Android could not start protection. Check permissions and retry.';
    }
    if (_monitoringHealth?.protectionEnabled == true) {
      return 'Start protection again after a reboot or system stop.';
    }
    return 'Turn on protection when you are ready.';
  }

  String get _protectionButtonLabel {
    if (_startingMonitor) {
      return _startingTargetRunning ? 'Starting...' : 'Stopping...';
    }
    if (_isProtectionActive) {
      return 'Protection on';
    }
    if (_isProtectionRunning) {
      return 'Starting protection...';
    }
    return 'Start protection';
  }

  IconData get _protectionButtonIcon {
    if (_startingMonitor || (_isProtectionRunning && !_isProtectionActive)) {
      return Icons.sync_rounded;
    }
    if (_isProtectionActive) {
      return Icons.verified_user_rounded;
    }
    return Icons.play_circle_fill_rounded;
  }

  String get _currentDashboardMascotAsset {
    final safeIndex = _dashboardMascotFrameIndex < 0
        ? 0
        : (_dashboardMascotFrameIndex >= _dashboardMascotFrames.length
              ? _dashboardMascotFrames.length - 1
              : _dashboardMascotFrameIndex);
    return _dashboardMascotFrames[safeIndex];
  }

  List<String> get _missingPermissions => _permissionTitles.keys
      .where((key) => key == 'usageStats' || key == 'overlay')
      .where((key) => _permissions[key] != true)
      .toList(growable: false);

  Future<void> _openPermissionSettingsWithRationale(
    String permissionKey,
  ) async {
    final title = _permissionTitles[permissionKey] ?? permissionKey;
    final reason =
        _permissionReasons[permissionKey] ??
        'Required for LockIn core protection.';
    final consequence =
        _permissionIfDenied[permissionKey] ??
        'Core lock behavior will be limited.';

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(title),
          content: Text('$reason\n\nIf denied: $consequence'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Open settings'),
            ),
          ],
        );
      },
    );

    if (proceed != true || !mounted) {
      return;
    }

    switch (permissionKey) {
      case 'usageStats':
        await NativeChannelService.openUsageAccessSettings();
        break;
      case 'overlay':
        await NativeChannelService.openOverlaySettings();
        break;
      case 'accessibility':
        await NativeChannelService.openAccessibilitySettings();
        break;
      default:
        break;
    }

    if (mounted) {
      await _loadPermissions();
    }
  }

  Future<void> _startMonitoring() async {
    if (_startingMonitor) {
      return;
    }
    final transitionToken = ++_monitoringTransitionToken;
    setState(() {
      _startingMonitor = true;
      _startingTargetRunning = true;
    });
    try {
      await NativeChannelService.startMonitoring();
      if (!context.mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Starting protection...')));

      // Keep the first tap as the single source of truth while Android brings
      // the foreground service and heartbeat online.
      await _completeProtectionStartupHealthCheck(transitionToken);
    } on PlatformException catch (e) {
      if (!context.mounted) {
        return;
      }
      await _loadPermissions();
      await _loadMonitoringHealth();
      if (!mounted) return;
      final missing = _missingPermissions
          .map((p) => _permissionTitles[p] ?? p)
          .join(', ');
      final message = e.code == 'MISSING_PERMISSIONS' && missing.isNotEmpty
          ? 'Cannot start yet. Missing: $missing.'
          : 'Cannot start right now. Check permissions.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && transitionToken == _monitoringTransitionToken) {
        setState(() => _startingMonitor = false);
      }
    }
  }

  Future<void> _completeProtectionStartupHealthCheck(
    int transitionToken,
  ) async {
    var activated = await _waitForMonitoringRunningState(
      targetRunning: true,
      maxAttempts: 120,
      retryDelay: const Duration(milliseconds: 250),
      requireHealthy: true,
      applyIntermediateState: true,
      allowBackgroundDuringWait: true,
    );

    if (!mounted || transitionToken != _monitoringTransitionToken) {
      return;
    }

    if (!activated) {
      await _loadMonitoringHealth();
      if (!mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }

      // Some devices report running before the first heartbeat is visible.
      if (_isProtectionRunning && !_isProtectionActive) {
        activated = await _waitForMonitoringRunningState(
          targetRunning: true,
          maxAttempts: 40,
          retryDelay: const Duration(milliseconds: 250),
          requireHealthy: true,
          applyIntermediateState: true,
          allowBackgroundDuringWait: true,
        );
      }
    }

    if (!activated) {
      await _loadMonitoringHealth();
      if (!mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }

      // If startup command did not latch, retry internally so one tap still
      // drives a full activation attempt.
      if (!_isProtectionRunning) {
        try {
          await NativeChannelService.startMonitoring();
        } catch (_) {
          // Fall through to failure handling below.
        }

        if (!mounted || transitionToken != _monitoringTransitionToken) {
          return;
        }

        activated = await _waitForMonitoringRunningState(
          targetRunning: true,
          maxAttempts: 40,
          retryDelay: const Duration(milliseconds: 250),
          requireHealthy: true,
          applyIntermediateState: true,
          allowBackgroundDuringWait: true,
        );
      }
    }

    if (activated) {
      await _sampleVitalsNow();
      if (!mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Protection is now active.')),
      );
      return;
    }

    await _loadMonitoringHealth();
    if (!mounted || transitionToken != _monitoringTransitionToken) {
      return;
    }

    if (_isProtectionRunning) {
      try {
        await NativeChannelService.stopMonitoring();
      } catch (_) {
        // Keep failure feedback deterministic even if rollback stop fails.
      }
      if (!mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }
      await _waitForMonitoringRunningState(
        targetRunning: false,
        maxAttempts: 20,
        retryDelay: const Duration(milliseconds: 200),
        requireHealthy: false,
        applyIntermediateState: true,
        allowBackgroundDuringWait: true,
      );
      if (!mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }
      await _loadMonitoringHealth();
      if (!mounted || transitionToken != _monitoringTransitionToken) {
        return;
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Protection could not be activated. Please try again.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            await _loadPermissions();
            await _loadMonitoringHealth();
            await _loadReferralLeaderboardPreview(force: true);
          },
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: AppPageFrame(
                  padding: EdgeInsets.fromLTRB(
                    AppLayoutTokens.pageHorizontalPaddingForWidth(
                      MediaQuery.sizeOf(context).width,
                    ),
                    24,
                    AppLayoutTokens.pageHorizontalPaddingForWidth(
                      MediaQuery.sizeOf(context).width,
                    ),
                    28,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const InlineBannerAdSlot(
                        placement: BannerAdPlacement.homeTop,
                      ),
                      const SizedBox(height: 12),
                      if (ReferralCouponService.instance.isAvailable) ...[
                        _buildLeaderboardPreviewCard(theme),
                        const SizedBox(
                          height: AppLayoutTokens.compactSectionGap,
                        ),
                      ],
                      RepaintBoundary(child: _buildActionPanel(theme)),
                      const SizedBox(height: AppLayoutTokens.sectionGap),
                      if (!_hasAllRequiredPermissions) ...[
                        _buildPermissionsWarning(theme),
                        const SizedBox(
                          height: AppLayoutTokens.compactSectionGap,
                        ),
                      ],
                      if (!_onboardingProgress.isComplete) ...[
                        _buildOnboardingCard(theme),
                        const SizedBox(
                          height: AppLayoutTokens.compactSectionGap,
                        ),
                      ],
                      _buildQuickActionsSection(context),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ignore: unused_element
  Widget _buildHeader(ThemeData theme) {
    final progress = (_onboardingProgress.completedSteps / 3)
        .clamp(0.0, 1.0)
        .toDouble();
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.primaryPanelColorFor(context),
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.primary.withValues(alpha: 0.18),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'LockIn',
              style: theme.textTheme.displayMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Study before you scroll.',
              style: theme.textTheme.titleMedium?.copyWith(
                color: Colors.white.withValues(alpha: 0.9),
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress == 0 ? 0.08 : progress,
                minHeight: 10,
                backgroundColor: Colors.white.withValues(alpha: 0.18),
                valueColor: const AlwaysStoppedAnimation(
                  AppTheme.highlightColor,
                ),
              ),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 12.0;
                final compact = constraints.maxWidth < 360;
                final itemWidth = compact
                    ? constraints.maxWidth
                    : (constraints.maxWidth - (spacing * 2)) / 3;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    SizedBox(
                      width: itemWidth,
                      child: _HeroMetric(
                        label: 'Setup',
                        value: _onboardingProgress.isComplete
                            ? 'Ready'
                            : '${_onboardingProgress.completedSteps}/3',
                      ),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: _HeroMetric(
                        label: 'Protection',
                        value: _isProtectionRunning ? 'On' : 'Off',
                      ),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: _HeroMetric(
                        label: 'Access',
                        value: _hasAllRequiredPermissions ? 'Ready' : 'Needed',
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionPanel(ThemeData theme) {
    final bool canToggle = !_startingMonitor;
    final bool isRunning = _isProtectionRunning;
    final bool isProtected = _isProtectionActive;
    final bool isTransitioning =
        _startingMonitor || (isRunning && !isProtected);
    final Color stateAccent = isTransitioning
        ? AppTheme.infoColor
        : (isProtected ? AppTheme.successColor : AppTheme.highlightColor);
    final IconData stateIcon = isTransitioning
        ? Icons.sync_rounded
        : (isProtected ? Icons.verified_user_rounded : Icons.gpp_bad_rounded);
    final panelColor = AppTheme.primaryPanelColorFor(context);
    final tileColor = Color.alphaBlend(
      Colors.white.withValues(
        alpha: theme.brightness == Brightness.dark ? 0.1 : 0.12,
      ),
      panelColor,
    );
    final shadowColor = theme.colorScheme.primary.withValues(
      alpha: theme.brightness == Brightness.dark ? 0.22 : 0.14,
    );
    final List<_ProtectionMetricData> metrics = <_ProtectionMetricData>[
      _ProtectionMetricData(
        label: 'Protection',
        value: isProtected ? 'On' : (isRunning ? 'Starting' : 'Off'),
        icon: Icons.shield_rounded,
        accent: stateAccent,
      ),
      _ProtectionMetricData(
        label: 'Permissions',
        value: _hasAllRequiredPermissions
            ? 'Ready'
            : '${_missingPermissions.length} left',
        icon: Icons.tune_rounded,
        accent: AppTheme.highlightColor,
      ),
      _ProtectionMetricData(
        label: 'Setup',
        value: _onboardingProgress.isComplete
            ? 'Complete'
            : '${_onboardingProgress.completedSteps}/3',
        icon: Icons.flag_rounded,
        accent: AppTheme.highlightColor,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildProtectionBanner(
          theme: theme,
          panelColor: panelColor,
          shadowColor: shadowColor,
          canToggle: canToggle,
          isProtected: isProtected,
        ),
        const SizedBox(height: 14),
        _buildProtectionStatusCard(
          theme: theme,
          panelColor: panelColor,
          tileColor: tileColor,
          shadowColor: shadowColor,
          stateIcon: stateIcon,
          metrics: metrics,
        ),
      ],
    );
  }

  Widget _buildProtectionBanner({
    required ThemeData theme,
    required Color panelColor,
    required Color shadowColor,
    required bool canToggle,
    required bool isProtected,
  }) {
    return Container(
      key: const ValueKey<String>('home-protection-hero'),
      height: 128,
      decoration: BoxDecoration(
        color: panelColor,
        borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius + 2),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool compact = constraints.maxWidth < 340;
          final double mascotSize = compact ? 98 : 108;
          final double mascotShadowWidth = mascotSize * (compact ? 0.84 : 0.9);
          final double mascotShadowHeight =
              mascotSize * (compact ? 0.17 : 0.18);
          final double buttonWidth = compact
              ? (constraints.maxWidth - mascotSize - 38).clamp(148.0, 190.0)
              : (constraints.maxWidth - mascotSize - 42).clamp(166.0, 204.0);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: compact ? 14 : 16,
                top: compact ? 16 : 18,
                child: SizedBox(
                  width: buttonWidth.toDouble(),
                  height: _buttonHeight,
                  child: FilledButton(
                    onPressed: canToggle
                        ? () {
                            if (isProtected) {
                              _stopMonitoring();
                            } else {
                              _startMonitoring();
                            }
                          }
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      disabledBackgroundColor: Colors.white.withValues(
                        alpha: 0.84,
                      ),
                      foregroundColor: panelColor,
                      disabledForegroundColor: panelColor.withValues(
                        alpha: 0.58,
                      ),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_protectionButtonIcon, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            _protectionButtonLabel,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: panelColor,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: compact ? 16 : 22,
                right: mascotSize + (compact ? 18 : 22),
                bottom: compact ? 16 : 17,
                child: Text(
                  'Stay focused with fewer taps.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.82),
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                  ),
                ),
              ),
              Positioned(
                right: compact ? 8 : 10,
                bottom: compact ? 8 : 6,
                child: SizedBox(
                  width: mascotSize,
                  height: mascotSize,
                  child: IgnorePointer(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Center(
                            child: SizedBox(
                              width: mascotShadowWidth,
                              height: mascotShadowHeight,
                              child: DecoratedBox(
                                key: const ValueKey<String>(
                                  'home-protection-mascot-shadow',
                                ),
                                decoration: const BoxDecoration(),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        gradient: RadialGradient(
                                          center: Alignment.center,
                                          radius: 1.22,
                                          colors: [
                                            Colors.black.withValues(
                                              alpha:
                                                  theme.brightness ==
                                                      Brightness.dark
                                                  ? 0.24
                                                  : 0.2,
                                            ),
                                            Colors.black.withValues(
                                              alpha:
                                                  theme.brightness ==
                                                      Brightness.dark
                                                  ? 0.13
                                                  : 0.1,
                                            ),
                                            Colors.black.withValues(
                                              alpha:
                                                  theme.brightness ==
                                                      Brightness.dark
                                                  ? 0.05
                                                  : 0.035,
                                            ),
                                            Colors.black.withValues(alpha: 0),
                                          ],
                                          stops: const [0, 0.42, 0.76, 1],
                                        ),
                                      ),
                                    ),
                                    Align(
                                      alignment: Alignment.center,
                                      child: FractionallySizedBox(
                                        widthFactor: 0.6,
                                        heightFactor: 0.56,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            gradient: RadialGradient(
                                              center: Alignment.center,
                                              radius: 1.04,
                                              colors: [
                                                Colors.black.withValues(
                                                  alpha:
                                                      theme.brightness ==
                                                          Brightness.dark
                                                      ? 0.3
                                                      : 0.26,
                                                ),
                                                Colors.black.withValues(
                                                  alpha:
                                                      theme.brightness ==
                                                          Brightness.dark
                                                      ? 0.1
                                                      : 0.08,
                                                ),
                                                Colors.black.withValues(
                                                  alpha: 0,
                                                ),
                                              ],
                                              stops: const [0, 0.58, 1],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Image.asset(
                            _currentDashboardMascotAsset,
                            key: const ValueKey<String>(
                              'home-protection-mascot-frame',
                            ),
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomCenter,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.medium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildProtectionStatusCard({
    required ThemeData theme,
    required Color panelColor,
    required Color tileColor,
    required Color shadowColor,
    required IconData stateIcon,
    required List<_ProtectionMetricData> metrics,
  }) {
    return Container(
      key: const ValueKey<String>('home-protection-status-card'),
      decoration: BoxDecoration(
        color: panelColor,
        borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius + 2),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(top: 4),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(stateIcon, size: 14, color: panelColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _protectionStatusLabel,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        height: 1.05,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _protectionStatusSubtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.82),
                        fontWeight: FontWeight.w500,
                        height: 1.28,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            height: 6,
            decoration: BoxDecoration(
              color: AppTheme.highlightColor.withValues(alpha: 0.82),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(height: 16),
          if (!_isProtectionRunning && _hasAllRequiredPermissions) ...[
            const Text(
              'If protection keeps pausing, check LockIn’s app battery settings. '
              'The setting name varies by device.',
              style: TextStyle(color: Colors.white),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () async {
                try {
                  await NativeChannelService.openBatteryOptimizationSettings();
                } on PlatformException {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Open Android Settings and find LockIn under Apps.'),
                    ),
                  );
                }
              },
              child: const Text('Battery settings'),
            ),
          ],
          ...metrics.asMap().entries.map((entry) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: entry.key == metrics.length - 1 ? 0 : 12,
              ),
              child: _ProtectionStatusTile(
                metric: entry.value,
                backgroundColor: tileColor,
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildLeaderboardPreviewCard(ThemeData theme) {
    final leaderboard = _referralLeaderboard;
    final top =
        leaderboard?.top.take(3).toList(growable: false) ??
        const <ReferralLeaderboardEntry>[];
    final me = leaderboard?.me;
    final showLoading = _leaderboardLoading && leaderboard == null;
    final canOpen = _referralSnapshot.authenticated;

    return AppSectionCard(
      accentColor: AppTheme.successColor,
      child: Semantics(
        button: canOpen,
        label: 'Top Referrers leaderboard',
        child: InkWell(
          borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius),
          onTap: canOpen ? _openReferralLeaderboard : null,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppTheme.successColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: Semantics(
                        label: 'Top Referrers icon',
                        child: Icon(
                          Icons.emoji_events_rounded,
                          size: 22,
                          semanticLabel: 'Top Referrers icon',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Top Referrers',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Invite friends and climb the leaderboard.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'View',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.successColor,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: AppTheme.successColor,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (showLoading)
                  const LinearProgressIndicator(minHeight: 5)
                else if (!_referralSnapshot.authenticated)
                  Text(
                    'Sign in with Google from Share with Friends to appear on the leaderboard.',
                    style: theme.textTheme.bodyMedium,
                  )
                else if (top.isEmpty)
                  Text(
                    'No referrals yet. Share your code to get started.',
                    style: theme.textTheme.bodyMedium,
                  )
                else
                  ...top.map(
                    (entry) => _buildLeaderboardPreviewRow(theme, entry),
                  ),
                if (me != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(
                        alpha: 0.38,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Your rank: #${me.rank}',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          'Referrals: ${me.score}',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_leaderboardError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _leaderboardError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeaderboardPreviewRow(
    ThemeData theme,
    ReferralLeaderboardEntry entry,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(
              _rankGlyph(entry.rank),
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: entry.isCurrentUser
                    ? FontWeight.w800
                    : FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${entry.score}',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  String _rankGlyph(int rank) {
    switch (rank) {
      case 1:
        return '1st';
      case 2:
        return '2nd';
      case 3:
        return '3rd';
      default:
        return '#$rank';
    }
  }

  Widget _buildQuickActionsSection(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppStrings.of(context);
    final mutedAccent = theme.brightness == Brightness.dark
        ? AppTheme.tint(AppTheme.stoneColor, 0.22)
        : AppTheme.shade(AppTheme.stoneColor, 0.2);
    final actions = <_QuickActionItem>[
      _QuickActionItem(
        title: 'Create Quiz',
        subtitle: 'Turn notes or files into a quiz set.',
        icon: Icons.upload_file_rounded,
        accent: theme.colorScheme.primary,
        onTap: widget.onTapUploadCta,
      ),
      _QuickActionItem(
        title: 'Take a Quiz',
        subtitle: 'Start a saved quiz set.',
        icon: Icons.quiz_rounded,
        accent: theme.colorScheme.secondary,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const TakeQuizSetupScreen())),
      ),
      if (ReferralCouponService.instance.isAvailable)
        _QuickActionItem(
          title: 'Invite Friends',
          subtitle: 'Share your referral link. You +2, friend +2 coupons.',
          icon: Icons.group_add_rounded,
          accent: AppTheme.successColor,
          semanticsLabel: 'Invite Friends',
          iconSemanticLabel: 'Invite Friends',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DataTrustCenterScreen()),
          ),
        ),
      _QuickActionItem(
        title: 'Support',
        subtitle: 'Help, sync, and ad status.',
        icon: Icons.support_agent_rounded,
        accent: theme.colorScheme.tertiary,
        onTap: _openSupportCenter,
      ),
      _QuickActionItem(
        title: t.tr('trustAction'),
        subtitle: 'Permissions and data controls.',
        icon: Icons.shield_rounded,
        accent: mutedAccent,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const DataTrustCenterScreen()),
        ),
      ),
    ];

    return AppSectionCard(
      accentColor: theme.colorScheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Quick actions',
            title: 'Quick actions',
            description: 'Jump straight into the next task.',
            icon: Icons.dashboard_customize_rounded,
            accentColor: theme.colorScheme.primary,
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 12.0;
              final cardWidth = constraints.maxWidth < 460
                  ? constraints.maxWidth
                  : (constraints.maxWidth - spacing) / 2;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: actions
                    .map(
                      (item) => SizedBox(
                        width: cardWidth,
                        child: _QuickActionCard(item: item),
                      ),
                    )
                    .toList(growable: false),
              );
            },
          ),
        ],
      ),
    );
  }

  // ignore: unused_element
  Widget _buildActionCard(ThemeData theme) {
    final bool canToggle = !_startingMonitor;
    final bool isProtected = _isProtectionActive;
    final Color stateAccent = _startingMonitor
        ? AppTheme.infoColor
        : (isProtected ? AppTheme.successColor : AppTheme.highlightColor);
    final IconData stateIcon = _startingMonitor
        ? Icons.sync_rounded
        : (isProtected ? Icons.verified_user_rounded : Icons.gpp_bad_rounded);

    return Container(
      decoration: BoxDecoration(
        color: theme.primaryColor,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: theme.primaryColor.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: stateAccent.withValues(alpha: 0.2),
              shape: BoxShape.circle,
              border: Border.all(color: stateAccent.withValues(alpha: 0.65)),
            ),
            child: Icon(stateIcon, size: 34, color: stateAccent),
          ),
          const SizedBox(height: 16),
          Text(
            _protectionStatusLabel,
            style: theme.textTheme.headlineSmall?.copyWith(color: Colors.white),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            _protectionStatusSubtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white70),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: canToggle
                  ? () {
                      if (isProtected) {
                        _stopMonitoring();
                      } else {
                        _startMonitoring();
                      }
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _startingMonitor
                    ? theme.colorScheme.tertiary
                    : (isProtected
                          ? AppTheme.successColor
                          : AppTheme.highlightColor),
                foregroundColor: _startingMonitor
                    ? theme.primaryColor
                    : theme.colorScheme.onTertiary,
                minimumSize: const Size(88, AppLayoutTokens.buttonHeight),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    AppLayoutTokens.buttonRadius,
                  ),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    _startingMonitor
                        ? Icons.sync_rounded
                        : (isProtected
                              ? Icons.toggle_on_rounded
                              : Icons.toggle_off_rounded),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _startingMonitor
                        ? 'Updating...'
                        : (isProtected
                              ? 'Protected - Tap to turn off'
                              : 'Protection off - Tap to turn on'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _stopMonitoring() async {
    if (_startingMonitor) {
      return;
    }
    final transitionToken = ++_monitoringTransitionToken;
    setState(() {
      _startingMonitor = true;
      _startingTargetRunning = false;
    });
    try {
      await NativeChannelService.stopMonitoring();
      if (!context.mounted) {
        return;
      }
      await _waitForMonitoringRunningState(
        targetRunning: false,
        applyIntermediateState: true,
      );
      await _loadMonitoringHealth();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lock protection turned off.')),
      );
    } on PlatformException {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not turn off protection right now.'),
        ),
      );
    } finally {
      if (mounted && transitionToken == _monitoringTransitionToken) {
        setState(() => _startingMonitor = false);
      }
    }
  }

  Widget _buildPermissionsWarning(ThemeData theme) {
    return AppInfoBanner(
      icon: Icons.warning_amber_rounded,
      title: 'Permissions missing',
      message: 'Usage Access and Overlay are required.',
      accentColor: theme.colorScheme.error,
      child: Column(
        children: _missingPermissions
            .map(
              (key) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.74),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: theme.colorScheme.error.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.error.withValues(
                            alpha: 0.12,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.cancel_rounded,
                          size: 18,
                          color: theme.colorScheme.error,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _permissionTitles[key] ?? key,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _permissionReasons[key] ?? '',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      TextButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale(key),
                        child: const Text('Enable'),
                      ),
                    ],
                  ),
                ),
              ),
            )
            .toList(growable: false),
      ),
    );
  }

  Widget _buildOnboardingCard(ThemeData theme) {
    return AppSectionCard(
      accentColor: theme.colorScheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Setup',
            title: 'Finish setup',
            description: 'Complete one unlock path to enable protection.',
            icon: Icons.checklist_rounded,
            accentColor: theme.colorScheme.primary,
            trailing: AppMetricPill(
              label: 'Progress',
              value: '${_onboardingProgress.completedSteps}/3',
              accentColor: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 14),
          LinearProgressIndicator(
            value: _onboardingProgress.completedSteps / 3,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            color: theme.primaryColor,
            borderRadius: BorderRadius.circular(999),
            minHeight: 10,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: widget.onTapUploadCta,
            icon: const Icon(Icons.play_circle_fill_rounded),
            label: const Text('Continue setup'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(_buttonHeight),
            ),
          ),
        ],
      ),
    );
  }

  // ignore: unused_element
  Widget _buildQuickActions(BuildContext context) {
    final t = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildActionTile(
          context,
          'Upload new study material',
          Icons.upload_file_rounded,
          widget.onTapUploadCta,
        ),
        _buildActionTile(
          context,
          'Take a Quiz',
          Icons.quiz_rounded,
          () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const TakeQuizSetupScreen()),
          ),
        ),
        _buildActionTile(
          context,
          'Contact support',
          Icons.support_agent_rounded,
          _openSupportCenter,
        ),
        _buildActionTile(
          context,
          t.tr('trustAction'),
          Icons.shield_rounded,
          () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DataTrustCenterScreen()),
          ),
        ),
      ],
    );
  }

  Widget _buildActionTile(
    BuildContext context,
    String title,
    IconData icon,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: theme.colorScheme.onSecondaryContainer),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        trailing: Icon(
          Icons.arrow_forward_rounded,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        onTap: onTap,
      ),
    );
  }
}

// ignore: unused_element
class _HeroMetric extends StatelessWidget {
  const _HeroMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _ProtectionMetricData {
  const _ProtectionMetricData({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;
}

class _ProtectionStatusTile extends StatelessWidget {
  const _ProtectionStatusTile({
    required this.metric,
    required this.backgroundColor,
  });

  final _ProtectionMetricData metric;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(metric.icon, size: 14, color: metric.accent),
              const SizedBox(width: 8),
              Text(
                metric.label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            metric.value,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              height: 1.05,
            ),
          ),
        ],
      ),
    );
  }
}

typedef _IssueReportSubmit =
    Future<String?> Function({
      required BuildContext sheetContext,
      required String title,
      required String description,
      String? screenshotPath,
      required bool includeDebugReport,
    });

class _IssueReportSheet extends StatefulWidget {
  const _IssueReportSheet({required this.onSubmit});

  final _IssueReportSubmit onSubmit;

  @override
  State<_IssueReportSheet> createState() => _IssueReportSheetState();
}

class _IssueReportSheetState extends State<_IssueReportSheet> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();

  String? _screenshotPath;
  bool _includeDebugReport = false;
  bool _submitting = false;
  String? _formError;
  DateTime? _lastSubmitAttemptAt;

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickScreenshot() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      withData: false,
    );
    final path = picked?.files.single.path;
    if (!mounted || path == null || path.trim().isEmpty) {
      return;
    }
    setState(() => _screenshotPath = path);
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }

    final now = DateTime.now();
    if (_lastSubmitAttemptAt != null &&
        now.difference(_lastSubmitAttemptAt!) <
            const Duration(milliseconds: 800)) {
      return;
    }
    _lastSubmitAttemptAt = now;

    final title = _titleController.text.trim();
    final description = _descriptionController.text.trim();
    if (title.isEmpty || description.isEmpty) {
      setState(() {
        _formError = 'Title and description are required to report an issue.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _formError = null;
    });

    final errorMessage = await widget.onSubmit(
      sheetContext: context,
      title: title,
      description: description,
      screenshotPath: _screenshotPath,
      includeDebugReport: _includeDebugReport,
    );

    if (!mounted || errorMessage == null) {
      return;
    }

    setState(() {
      _submitting = false;
      _formError = errorMessage;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          14,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Text('Report Issue', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('Reports are sent to ${IssueReportService.targetEmail}.'),
            const SizedBox(height: 12),
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Issue title',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _descriptionController,
              minLines: 4,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Describe the issue',
                hintText:
                    'What happened? What did you expect? Steps to reproduce.',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _submitting ? null : _pickScreenshot,
                  icon: const Icon(Icons.attachment_rounded),
                  label: Text(
                    _screenshotPath == null
                        ? 'Attach screenshot (optional)'
                        : 'Screenshot attached',
                  ),
                ),
                if (_screenshotPath != null)
                  TextButton(
                    onPressed: _submitting
                        ? null
                        : () => setState(() => _screenshotPath = null),
                    child: const Text('Remove attachment'),
                  ),
              ],
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: const Text('Advanced options'),
              subtitle: const Text(
                'Enable only when support asks for diagnostics.',
              ),
              children: [
                CheckboxListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _includeDebugReport,
                  onChanged: _submitting
                      ? null
                      : (value) => setState(
                          () => _includeDebugReport = value ?? false,
                        ),
                  title: const Text('Include debug report'),
                  subtitle: const Text(
                    'Adds internal diagnostics only when you request it.',
                  ),
                ),
              ],
            ),
            if (_formError != null) ...[
              const SizedBox(height: 8),
              Text(
                _formError!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: const Icon(Icons.send_rounded),
              label: Text(_submitting ? 'Sending...' : 'Report issue'),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActionItem {
  const _QuickActionItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
    this.semanticsLabel,
    this.iconSemanticLabel,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;
  final String? semanticsLabel;
  final String? iconSemanticLabel;
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({required this.item});

  final _QuickActionItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = Color.alphaBlend(
      item.accent.withValues(alpha: 0.05),
      theme.colorScheme.surface,
    );
    return Semantics(
      button: true,
      label: item.semanticsLabel ?? item.title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: item.onTap,
          child: Ink(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.72),
              ),
              boxShadow: [
                BoxShadow(
                  color: item.accent.withValues(alpha: 0.04),
                  blurRadius: 14,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: item.accent.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      alignment: Alignment.center,
                      child: Semantics(
                        label:
                            item.iconSemanticLabel ??
                            item.semanticsLabel ??
                            item.title,
                        child: Icon(
                          item.icon,
                          color: item.accent,
                          size: 22,
                          semanticLabel:
                              item.iconSemanticLabel ??
                              item.semanticsLabel ??
                              item.title,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: item.accent,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  item.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  item.subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.35,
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
