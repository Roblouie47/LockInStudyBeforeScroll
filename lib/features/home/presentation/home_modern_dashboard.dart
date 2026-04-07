import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/i18n/app_strings.dart';
import '../../../../core/models/models.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/widgets/app_surfaces.dart';
import '../../../../core/widgets/inline_banner_ad_slot.dart';
import '../../../../core/services/issue_report_service.dart';
import '../../../../core/services/launch_metrics_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/onboarding_service.dart';
import '../../../../core/services/quiz_action_ad_service.dart';
import '../../quiz/presentation/take_quiz_setup_screen.dart';
import '../../trust/presentation/data_trust_center_screen.dart';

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
    _isActiveTab = widget.activeTabIndexListenable.value == 0;
    widget.activeTabIndexListenable.addListener(_handleActiveTabChanged);
    LaunchMetricsService.markAppOpened();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _refreshDashboard(refreshDiagnostics: true);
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
    widget.activeTabIndexListenable.removeListener(_handleActiveTabChanged);
    _stopSamplers();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppResumed = true;
      if (_isActiveTab) {
        _refreshDashboard(refreshDiagnostics: true);
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _isAppResumed = false;
      _stopSamplers();
    }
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
        previous?.lastHeartbeatAtMs == health.lastHeartbeatAtMs) {
      return;
    }
    setState(() => _monitoringHealth = health);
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
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    String? screenshotPath;
    bool includeDebugReport = false;
    bool submitting = false;
    String? formError;
    DateTime? lastSubmitAttemptAt;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(_cardRadius),
          ),
        ),
        builder: (context) {
          final theme = Theme.of(context);
          return StatefulBuilder(
            builder: (context, setSheetState) {
              Future<void> pickScreenshot() async {
                final picked = await FilePicker.platform.pickFiles(
                  type: FileType.custom,
                  allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
                  withData: false,
                );
                final path = picked?.files.single.path;
                if (path == null || path.trim().isEmpty) {
                  return;
                }
                setSheetState(() => screenshotPath = path);
              }

              Future<void> submit() async {
                if (submitting) {
                  return;
                }
                final now = DateTime.now();
                if (lastSubmitAttemptAt != null &&
                    now.difference(lastSubmitAttemptAt!) <
                        const Duration(milliseconds: 800)) {
                  return;
                }
                lastSubmitAttemptAt = now;

                final title = titleController.text.trim();
                final description = descriptionController.text.trim();
                if (title.isEmpty || description.isEmpty) {
                  setSheetState(() {
                    formError =
                        'Title and description are required to report an issue.';
                  });
                  return;
                }

                setSheetState(() {
                  submitting = true;
                  formError = null;
                });

                try {
                  await IssueReportService.submitIssueReport(
                    title: title,
                    description: description,
                    screenshotPath: screenshotPath,
                    includeDebugReport: includeDebugReport,
                  );
                  if (!mounted) {
                    return;
                  }
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Your issue has been reported successfully.',
                      ),
                    ),
                  );
                } on IssueReportRateLimitException catch (error) {
                  setSheetState(() {
                    submitting = false;
                    formError = error.message;
                  });
                } catch (_) {
                  setSheetState(() {
                    submitting = false;
                    formError =
                        'Could not send the issue report. Please try again.';
                  });
                }
              }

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
                      Text(
                        'Reports are sent to ${IssueReportService.targetEmail}.',
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: titleController,
                        decoration: const InputDecoration(
                          labelText: 'Issue title',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: descriptionController,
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
                            onPressed: submitting ? null : pickScreenshot,
                            icon: const Icon(Icons.attachment_rounded),
                            label: Text(
                              screenshotPath == null
                                  ? 'Attach screenshot (optional)'
                                  : 'Screenshot attached',
                            ),
                          ),
                          if (screenshotPath != null)
                            TextButton(
                              onPressed: submitting
                                  ? null
                                  : () => setSheetState(
                                      () => screenshotPath = null,
                                    ),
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
                            value: includeDebugReport,
                            onChanged: submitting
                                ? null
                                : (value) => setSheetState(
                                    () => includeDebugReport = value ?? false,
                                  ),
                            title: const Text('Include debug report'),
                            subtitle: const Text(
                              'Adds internal diagnostics only when you request it.',
                            ),
                          ),
                        ],
                      ),
                      if (formError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          formError!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: submitting ? null : submit,
                        icon: const Icon(Icons.send_rounded),
                        label: Text(submitting ? 'Sending...' : 'Report issue'),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      titleController.dispose();
      descriptionController.dispose();
      _issueReportSheetOpen = false;
    }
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
    return 'Protection Off';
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
    return 'Turn on protection when you are ready.';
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
    return AppHeroPanel(
      title: _protectionStatusLabel,
      subtitle: _protectionStatusSubtitle,
      icon: stateIcon,
      accentColor: theme.colorScheme.primary,
      progress: _onboardingProgress.completedSteps / 3,
      metrics: [
        AppHeroMetric(
          label: 'Protection',
          value: isProtected ? 'Enabled' : (isRunning ? 'Starting' : 'Off'),
          icon: Icons.verified_user_rounded,
          color: stateAccent,
        ),
        AppHeroMetric(
          label: 'Permissions',
          value: _hasAllRequiredPermissions
              ? 'Ready'
              : '${_missingPermissions.length} left',
          icon: Icons.tune_rounded,
        ),
        AppHeroMetric(
          label: 'Setup',
          value: _onboardingProgress.isComplete
              ? 'Complete'
              : '${_onboardingProgress.completedSteps}/3',
          icon: Icons.flag_rounded,
        ),
      ],
      primaryAction: FilledButton.icon(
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
          minimumSize: const Size(210, _buttonHeight),
          backgroundColor: Colors.white,
          foregroundColor: theme.colorScheme.primary,
        ),
        icon: Icon(
          (_startingMonitor || (isRunning && !isProtected))
              ? Icons.sync_rounded
              : (isProtected
                    ? Icons.verified_user_rounded
                    : Icons.play_circle_rounded),
        ),
        label: Text(
          _startingMonitor
              ? (_startingTargetRunning ? 'Starting...' : 'Stopping...')
              : (isProtected
                    ? 'Protection on'
                    : (isRunning
                          ? 'Starting protection...'
                          : 'Start protection')),
        ),
      ),
      secondaryAction: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Text(
          'Stay focused with fewer taps.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: Colors.white.withValues(alpha: 0.8),
            height: 1.35,
          ),
        ),
      ),
    );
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

class _QuickActionItem {
  const _QuickActionItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;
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
    return Material(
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
                    child: Icon(item.icon, color: item.accent, size: 22),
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
    );
  }
}
