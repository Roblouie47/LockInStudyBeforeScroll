import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/i18n/app_strings.dart';
import '../../../../core/models/models.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/layout_tokens.dart';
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
  OnboardingProgress _onboardingProgress = const OnboardingProgress(
    uploaded: false,
    generated: false,
    unlocked: false,
  );
  QuizAdGateStatus? _adStatus;
  Timer? _vitalsSampler;
  Timer? _monitoringHealthSampler;
  bool _samplingVitals = false;
  MonitoringHealthModel? _monitoringHealth;
  bool _isActiveTab = true;
  bool _isAppResumed = true;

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
        'Optional fallback for device brands where usage events can be delayed.',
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
    _refreshDashboard(refreshDiagnostics: true);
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
    unawaited(_loadAdStatus());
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
      final previous = _monitoringHealth;
      if (previous?.isRunning == health.isRunning &&
          previous?.lastHeartbeatAtMs == health.lastHeartbeatAtMs) {
        return;
      }
      setState(() => _monitoringHealth = health);
    } catch (_) {
      // Keep dashboard stable even if health endpoint is transiently unavailable.
    }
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

  Future<void> _loadAdStatus() async {
    final snapshot = await QuizActionAdService.getStatus();
    if (!mounted) {
      return;
    }
    final previous = _adStatus;
    if (previous?.isOnline == snapshot.isOnline &&
        previous?.adReady == snapshot.adReady &&
        previous?.statusLabel == snapshot.statusLabel &&
        previous?.statusMessage == snapshot.statusMessage) {
      return;
    }
    setState(() => _adStatus = snapshot);
  }

  Future<void> _openSupportCenter() async {
    final snapshot = _adStatus;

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
                    'Support & Ad Access',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text('Email: ${QuizActionAdService.supportEmail}'),
                  Text(QuizActionAdService.supportResponseSla),
                  const SizedBox(height: 12),
                  Text(
                    'Create Quiz and Generate Quiz use rewarded ads when available. If an ad fails, LockIn shows a fallback.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  if (snapshot != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            snapshot.statusLabel,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Text(snapshot.statusMessage),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _openIssueReportForm,
                        icon: const Icon(Icons.bug_report_rounded),
                        label: const Text('Report issue'),
                      ),
                      FilledButton.icon(
                        onPressed: _loadAdStatus,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Refresh ad status'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openIssueReportForm() async {
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    String? screenshotPath;
    bool submitting = false;
    String? formError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(_cardRadius)),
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
                );
                if (!mounted) {
                  return;
                }
                if (context.mounted) {
                  Navigator.of(context).pop();
                }
                ScaffoldMessenger.of(this.context).showSnackBar(
                  const SnackBar(
                    content: Text('Your issue has been reported successfully.'),
                  ),
                );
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

    titleController.dispose();
    descriptionController.dispose();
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

  bool get _isProtectionActive => _monitoringHealth?.isHealthy() == true;

  String get _protectionStatusLabel {
    if (_startingMonitor) {
      return 'Updating protection...';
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
    if (_isProtectionActive) {
      return 'Distracting apps are being monitored and locked.';
    }
    if ((_monitoringHealth?.isRunning ?? false) && _hasAllRequiredPermissions) {
      return 'Service is running and waiting for the next heartbeat.';
    }
    if (!_hasAllRequiredPermissions) {
      return 'Enable Usage Access and Overlay to turn on protection.';
    }
    return 'Start monitoring to lock distracting apps.';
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
    setState(() => _startingMonitor = true);
    try {
      await NativeChannelService.startMonitoring();
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Protection is now active.')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _loadMonitoringHealth();
      await _sampleVitalsNow();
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
      if (mounted) {
        setState(() => _startingMonitor = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            await _loadPermissions();
            await _loadAdStatus();
            await _loadMonitoringHealth();
          },
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppLayoutTokens.pageWidePadding,
                  24,
                  AppLayoutTokens.pageWidePadding,
                  28,
                ),
                sliver: SliverList(
                  delegate: SliverChildListDelegate.fixed([
                    RepaintBoundary(child: _buildActionPanel(theme)),
                    const SizedBox(height: AppLayoutTokens.sectionGap),
                    if (!_hasAllRequiredPermissions) ...[
                      _buildPermissionsWarning(theme),
                      const SizedBox(height: AppLayoutTokens.compactSectionGap),
                    ],
                    if (!_onboardingProgress.isComplete) ...[
                      _buildOnboardingCard(theme),
                      const SizedBox(height: AppLayoutTokens.compactSectionGap),
                    ],
                    _buildQuickActionsSection(context),
                  ]),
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
    final protectionLabel = _isProtectionActive
        ? 'Protected'
        : (_hasAllRequiredPermissions ? 'Ready' : 'Setup needed');
    final statusTone = _isProtectionActive
        ? Colors.greenAccent
        : (_hasAllRequiredPermissions
              ? AppTheme.highlightColor
              : Colors.orangeAccent);

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF4B5A8A), Color(0xFF22223B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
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
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _DashboardStatusPill(
                  icon: _isProtectionActive
                      ? Icons.verified_rounded
                      : Icons.flash_on_rounded,
                  label: protectionLabel,
                  color: statusTone,
                ),
                _DashboardStatusPill(
                  icon: Icons.checklist_rounded,
                  label: _onboardingProgress.isComplete
                      ? 'Setup complete'
                      : 'Setup ${_onboardingProgress.completedSteps}/3',
                  color: Colors.white,
                ),
                if ((_adStatus?.statusLabel ?? '').trim().isNotEmpty)
                  _DashboardStatusPill(
                    icon: Icons.rocket_launch_rounded,
                    label: _adStatus!.statusLabel,
                    color: Colors.white,
                  ),
              ],
            ),
            const SizedBox(height: 18),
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
                        value: _isProtectionActive ? 'On' : 'Off',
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
    final bool isProtected = _isProtectionActive;
    final Color stateAccent = _startingMonitor
        ? Colors.lightBlueAccent
        : (isProtected ? Colors.greenAccent : Colors.amberAccent);
    final IconData stateIcon = _startingMonitor
        ? Icons.sync_rounded
        : (isProtected ? Icons.verified_user_rounded : Icons.gpp_bad_rounded);
    final completionLabel = _onboardingProgress.isComplete
        ? 'Setup complete'
        : 'Setup ${_onboardingProgress.completedSteps}/3';
    final permissionsLabel = _hasAllRequiredPermissions
        ? 'Permissions ready'
        : '${_missingPermissions.length} permissions left';
    final adStatusLabel = (_adStatus?.statusLabel ?? '').trim();

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.surface,
            theme.colorScheme.surfaceContainerLow,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.92),
        ),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.shadow.withValues(alpha: 0.1),
            blurRadius: 22,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      padding: const EdgeInsets.all(AppLayoutTokens.panelPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusDot(
                label: isProtected ? 'Live' : 'Standby',
                color: isProtected ? Colors.green : Colors.orange,
              ),
              _ActionPill(
                icon: Icons.flag_rounded,
                label: completionLabel,
                accent: theme.colorScheme.primary,
              ),
              _ActionPill(
                icon: Icons.tune_rounded,
                label: permissionsLabel,
                accent: theme.colorScheme.secondary,
              ),
              if (adStatusLabel.isNotEmpty)
                _ActionPill(
                  icon: Icons.rocket_launch_rounded,
                  label: adStatusLabel,
                  accent: AppTheme.highlightColor,
                ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      stateAccent.withValues(alpha: 0.24),
                      theme.colorScheme.surface.withValues(alpha: 0.9),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: stateAccent.withValues(alpha: 0.28),
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(stateIcon, size: 30, color: theme.primaryColor),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Focus protection',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _protectionStatusLabel,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _protectionStatusSubtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.72),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.workspace_premium_rounded,
                    color: theme.colorScheme.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Start protection when you want LockIn to guard distracting apps and route you back into study mode.',
                    style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 12.0;
              final compact = constraints.maxWidth < 360;
              final itemWidth = compact
                  ? constraints.maxWidth
                  : (constraints.maxWidth - spacing) / 2;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  SizedBox(
                    width: itemWidth,
                    child: _MiniSummaryTile(
                      icon: Icons.tune_rounded,
                      title: 'Permissions',
                      value: _hasAllRequiredPermissions
                          ? 'Ready'
                          : '${_missingPermissions.length} missing',
                    ),
                  ),
                  SizedBox(
                    width: itemWidth,
                    child: _MiniSummaryTile(
                      icon: Icons.flag_rounded,
                      title: 'Progress',
                      value: completionLabel,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: canToggle
                  ? () {
                      if (_isProtectionActive) {
                        _stopMonitoring();
                      } else {
                        _startMonitoring();
                      }
                    }
                  : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(_buttonHeight),
                backgroundColor: _startingMonitor
                    ? theme.colorScheme.tertiary
                    : (isProtected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.secondary),
                foregroundColor: _startingMonitor
                    ? theme.colorScheme.onTertiary
                    : Colors.white,
              ),
              icon: Icon(
                _startingMonitor
                    ? Icons.sync_rounded
                    : (isProtected
                          ? Icons.verified_user_rounded
                          : Icons.play_circle_rounded),
              ),
              label: Text(
                _startingMonitor
                    ? 'Updating...'
                    : (isProtected
                          ? 'Keep protection on'
                          : 'Turn on protection'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsSection(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppStrings.of(context);
    final actions = <_QuickActionItem>[
      _QuickActionItem(
        title: 'Upload new study material',
        subtitle: 'Turn notes, files, or reviewers into quiz sets.',
        icon: Icons.upload_file_rounded,
        accent: const Color(0xFF4F7BFF),
        onTap: widget.onTapUploadCta,
      ),
      _QuickActionItem(
        title: 'Take a Quiz',
        subtitle: 'Practice saved quiz sets in order or shuffled.',
        icon: Icons.quiz_rounded,
        accent: const Color(0xFF27AE60),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const TakeQuizSetupScreen())),
      ),
      _QuickActionItem(
        title: 'Contact support',
        subtitle: 'Check help, sync details, and ad status.',
        icon: Icons.support_agent_rounded,
        accent: const Color(0xFFFFA94D),
        onTap: _openSupportCenter,
      ),
      _QuickActionItem(
        title: t.tr('trustAction'),
        subtitle: 'Review permissions, privacy, and data handling.',
        icon: Icons.shield_rounded,
        accent: const Color(0xFF8E6CFF),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const DataTrustCenterScreen()),
        ),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick actions',
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 6),
        Text('Pick up your next study task', style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'Jump into your next study move without digging through menus.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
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
    );
  }

  // ignore: unused_element
  Widget _buildActionCard(ThemeData theme) {
    final bool canToggle = !_startingMonitor;
    final bool isProtected = _isProtectionActive;
    final Color stateAccent = _startingMonitor
        ? Colors.lightBlueAccent
        : (isProtected ? Colors.greenAccent : Colors.amberAccent);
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
                      if (_isProtectionActive) {
                        _stopMonitoring();
                      } else {
                        _startMonitoring();
                      }
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _startingMonitor
                    ? theme.colorScheme.tertiary
                    : (isProtected ? Colors.greenAccent : Colors.amberAccent),
                foregroundColor: _startingMonitor
                    ? theme.primaryColor
                    : Colors.black87,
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
                              ? 'Protected • Tap to turn off'
                              : 'Protection off • Tap to turn on'),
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
    setState(() => _startingMonitor = true);
    try {
      await NativeChannelService.stopMonitoring();
      if (!context.mounted) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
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
      if (mounted) {
        setState(() => _startingMonitor = false);
      }
    }
  }

  Widget _buildPermissionsWarning(ThemeData theme) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.errorContainer.withValues(alpha: 0.95),
            theme.colorScheme.errorContainer.withValues(alpha: 0.82),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius),
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: 0.18),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: theme.colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Permissions Missing',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'LockIn needs Usage Access and Overlay. Accessibility is optional.',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
            const SizedBox(height: 12),
            ..._missingPermissions.map(
              (key) => Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Icon(
                        Icons.cancel_rounded,
                        size: 16,
                        color: Colors.red,
                      ),
                      Text(
                        _permissionTitles[key] ?? key,
                        overflow: TextOverflow.ellipsis,
                      ),
                      TextButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale(key),
                        child: const Text('Enable'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          minimumSize: const Size(
                            72,
                            AppLayoutTokens.compactButtonHeight,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOnboardingCard(ThemeData theme) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.surface,
            theme.colorScheme.surfaceContainerLow,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppLayoutTokens.sectionRadius),
        border: Border.all(color: theme.colorScheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.shadow.withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Setup Progress', style: theme.textTheme.titleMedium),
                Text(
                  '${_onboardingProgress.completedSteps}/3',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.primaryColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Finish your first quiz path so the app is ready for real unlock sessions.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: _onboardingProgress.completedSteps / 3,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              color: theme.primaryColor,
              borderRadius: BorderRadius.circular(999),
              minHeight: 9,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: widget.onTapUploadCta,
              icon: const Icon(Icons.play_circle_fill_rounded),
              label: const Text('Continue setup'),
              style: FilledButton.styleFrom(
                backgroundColor: theme.primaryColor,
                minimumSize: const Size.fromHeight(_buttonHeight),
              ),
            ),
          ],
        ),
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
class _DashboardStatusPill extends StatelessWidget {
  const _DashboardStatusPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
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

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniSummaryTile extends StatelessWidget {
  const _MiniSummaryTile({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.surface,
            theme.colorScheme.surfaceContainerLow,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.72),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 19, color: theme.colorScheme.primary),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(title, style: theme.textTheme.bodySmall),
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: item.onTap,
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                item.accent.withValues(alpha: 0.12),
                theme.colorScheme.surface,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: theme.colorScheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: item.accent.withValues(alpha: 0.08),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: item.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    alignment: Alignment.center,
                    child: Icon(item.icon, color: item.accent, size: 24),
                  ),
                  const Spacer(),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: item.accent.withValues(alpha: 0.16),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: item.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                item.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                item.subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Open',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: item.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
