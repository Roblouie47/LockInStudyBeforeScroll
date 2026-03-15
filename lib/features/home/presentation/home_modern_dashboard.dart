import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/i18n/app_strings.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/services/billing_service.dart';
import '../../../../core/services/engagement_retention_service.dart';
import '../../../../core/services/launch_metrics_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/onboarding_service.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/services/sync_queue_service.dart';
import '../../quiz/presentation/quiz_unlock_screen.dart';
import '../../trust/presentation/data_trust_center_screen.dart';

class HomeDashboardScreen extends StatefulWidget {
  const HomeDashboardScreen({
    super.key,
    required this.showUploadHint,
    required this.onTapUploadCta,
    required this.onStartGuidedSetup,
  });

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

  final _db = DatabaseHelper.instance;
  Map<String, dynamic> _permissions = {};
  bool _startingMonitor = false;
  OnboardingProgress _onboardingProgress = const OnboardingProgress(
    uploaded: false,
    generated: false,
    unlocked: false,
  );
  BillingSnapshot? _billingSnapshot;
  SyncStatusModel? _syncStatus;
  bool _restoringPurchase = false;
  Timer? _vitalsSampler;
  Timer? _monitoringHealthSampler;
  bool _samplingVitals = false;
  MonitoringHealthModel? _monitoringHealth;
  StudyStatModel? _today;
  List<StudyStatModel> _weekly = const [];
  List<WeakTopicPerformance> _weakTopics = const [];
  List<QuizTypePerformance> _typePerformance = const [];
  List<AchievementBadge> _achievements = const [];
  String _weeklyReport = 'Weekly report is preparing...';
  String _smartNudge = 'Start with a short quiz to build momentum.';
  int _freezeTokens = 2;
  bool _remindersEnabled = true;
  int _reminderHour = 20;
  final Map<String, bool> _oemChecklist = {
    'Samsung: Unrestricted battery mode enabled': false,
    'Xiaomi/Redmi: Autostart + no battery restrictions': false,
    'Oppo: Background activity + startup manager allowlisted': false,
    'General: LockIn excluded from battery optimization': false,
  };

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
    LaunchMetricsService.markAppOpened();
    _loadPermissions();
    _loadOnboarding();
    _loadBilling();
    _loadSyncStatus();
    _loadMonitoringHealth();
    _loadRetentionLoop();
    _startVitalsSampler();
    _startMonitoringHealthSampler();
    _sampleVitalsNow();
  }

  @override
  void dispose() {
    _vitalsSampler?.cancel();
    _monitoringHealthSampler?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadPermissions();
      _loadOnboarding();
      _loadBilling();
      _loadSyncStatus();
      _loadMonitoringHealth();
      _loadRetentionLoop();
      _startVitalsSampler();
      _startMonitoringHealthSampler();
      _sampleVitalsNow();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _vitalsSampler?.cancel();
      _vitalsSampler = null;
      _monitoringHealthSampler?.cancel();
      _monitoringHealthSampler = null;
    }
  }

  void _startVitalsSampler() {
    _vitalsSampler?.cancel();
    _vitalsSampler = Timer.periodic(const Duration(minutes: 3), (_) {
      _sampleVitalsNow();
    });
  }

  void _startMonitoringHealthSampler() {
    _monitoringHealthSampler?.cancel();
    _monitoringHealthSampler = Timer.periodic(const Duration(seconds: 5), (_) {
      _loadMonitoringHealth();
    });
  }

  Future<void> _loadMonitoringHealth() async {
    try {
      final health = await NativeChannelService.getMonitoringHealth();
      if (!mounted) {
        return;
      }
      setState(() => _monitoringHealth = health);
    } catch (_) {
      // Keep dashboard stable even if health endpoint is transiently unavailable.
    }
  }

  Future<void> _sampleVitalsNow() async {
    if (_samplingVitals) {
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

  Future<void> _loadSyncStatus() async {
    final status = await SyncQueueService.instance.getStatus();
    if (!mounted) {
      return;
    }
    setState(() => _syncStatus = status);
  }

  Future<void> _loadRetentionLoop() async {
    await EngagementRetentionService.initializeDefaults();

    final today = await _db.getTodayStats();
    final weekly = await _db.getStudyStatsRange(days: 7);
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    final typePerformance =
        await QuizPersonalizationService.getPerTypePerformance();

    await EngagementRetentionService.syncLifetimeProgress(today);

    final freezeTokens = await EngagementRetentionService.getFreezeTokens();
    final remindersEnabled =
        await EngagementRetentionService.remindersEnabled();
    final reminderHour = await EngagementRetentionService.reminderHour();
    final achievements = await EngagementRetentionService.computeAchievements(
      today: today,
      weekly: weekly,
    );
    final report =
        await EngagementRetentionService.buildWeeklyPerformanceReport(
      weekly: weekly,
      typePerformance: typePerformance,
      weakTopics: weakTopics,
    );
    final nudge = EngagementRetentionService.smartNudge(
      today: today,
      freezeTokens: freezeTokens,
      weakTopics: weakTopics,
      remindersEnabled: remindersEnabled,
      reminderHour: reminderHour,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _today = today;
      _weekly = weekly;
      _weakTopics = weakTopics;
      _typePerformance = typePerformance;
      _freezeTokens = freezeTokens;
      _remindersEnabled = remindersEnabled;
      _reminderHour = reminderHour;
      _achievements = achievements;
      _weeklyReport = report;
      _smartNudge = nudge;
    });
  }

  Future<void> _consumeFreezeToken() async {
    final used = await EngagementRetentionService.useStreakFreeze();
    if (!mounted) {
      return;
    }
    if (!used) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No streak freeze tokens left.')),
      );
      return;
    }
    await _loadRetentionLoop();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('Streak protected for one miss-day risk window.')),
    );
  }

  Future<void> _toggleReminders(bool enabled) async {
    await EngagementRetentionService.setRemindersEnabled(enabled);
    await _loadRetentionLoop();
  }

  Future<void> _adjustReminderHour(int delta) async {
    await EngagementRetentionService.setReminderHour(_reminderHour + delta);
    await _loadRetentionLoop();
  }

  Future<void> _loadOnboarding() async {
    final progress = await OnboardingService.getProgress();
    if (!mounted) {
      return;
    }
    setState(() => _onboardingProgress = progress);
    await LaunchMetricsService.markActivationIfEligible(
      allPermissionsEnabled: _hasAllRequiredPermissions,
      onboardingProgress: progress,
    );
  }

  Future<void> _loadBilling() async {
    final snapshot = await BillingService.getSnapshot();
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
    await LaunchMetricsService.markBillingStatus(snapshot.status);
  }

  Future<void> _restorePurchase() async {
    if (_restoringPurchase) {
      return;
    }
    setState(() => _restoringPurchase = true);
    try {
      final result = await BillingService.restorePurchase();
      if (!mounted) {
        return;
      }
      setState(() => _billingSnapshot = result.snapshot);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: result.success
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _restoringPurchase = false);
      }
    }
  }

  Future<void> _openSupportCenter() async {
    final snapshot = _billingSnapshot;
    final refundReasonController = TextEditingController();
    final orderIdController = TextEditingController();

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
                  Text('Support & Refunds',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text('Email: ${BillingService.supportEmail()}'),
                  Text(snapshot?.supportResponseSla ??
                      BillingService.supportResponseSla()),
                  const SizedBox(height: 12),
                  Text(
                    'If billing looks incorrect: run Restore purchase while online, then contact support with order ID.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: orderIdController,
                    decoration: const InputDecoration(
                      labelText: 'Play order ID (optional but recommended)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: refundReasonController,
                    minLines: 2,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Refund or billing issue reason',
                      hintText:
                          'Example: charged twice / app not usable on my device',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _restoringPurchase ? null : _restorePurchase,
                        icon: const Icon(Icons.restore_rounded),
                        label: Text(_restoringPurchase
                            ? 'Restoring...'
                            : 'Restore purchase'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final reason =
                              refundReasonController.text.trim().isEmpty
                                  ? 'General billing issue'
                                  : refundReasonController.text.trim();
                          final ticket =
                              await BillingService.createRefundSupportTicket(
                            orderId: orderIdController.text.trim(),
                            reason: reason,
                          );
                          if (!mounted) {
                            return;
                          }
                          await Clipboard.setData(
                              ClipboardData(text: ticket.messageTemplate));
                          await _loadBilling();
                          if (!mounted) {
                            return;
                          }
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Refund ticket ${ticket.ticketId} created. Details copied to clipboard.',
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.support_agent),
                        label: const Text('Create refund support ticket'),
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
    refundReasonController.dispose();
    orderIdController.dispose();
  }

  Future<void> _loadPermissions() async {
    final result = await NativeChannelService.checkPermissions();
    if (!mounted) {
      return;
    }
    setState(() => _permissions = result);
  }

  bool get _hasAllRequiredPermissions =>
      _permissions['usageStats'] == true && _permissions['overlay'] == true;

  bool get _isProtectionActive => _monitoringHealth?.isHealthy() == true;

  String get _protectionStatusLabel {
    if (_startingMonitor) {
      return 'Starting protection...';
    }
    if (_isProtectionActive) {
      return 'Protection active';
    }
    if ((_monitoringHealth?.isRunning ?? false) && _hasAllRequiredPermissions) {
      return 'Protection starting up';
    }
    if (!_hasAllRequiredPermissions) {
      return 'Permissions required';
    }
    return 'Protection inactive';
  }

  String get _protectionStatusSubtitle {
    if (_isProtectionActive) {
      return 'Distracting apps are being monitored and locked.';
    }
    if ((_monitoringHealth?.isRunning ?? false) && _hasAllRequiredPermissions) {
      return 'Service is running and waiting for the next heartbeat.';
    }
    if (!_hasAllRequiredPermissions) {
      return 'Enable Usage Access and Overlay to activate lock protection.';
    }
    return 'Start monitoring to lock distracting apps.';
  }

  List<String> get _missingPermissions => _permissionTitles.keys
      .where((key) => key == 'usageStats' || key == 'overlay')
      .where((key) => _permissions[key] != true)
      .toList(growable: false);

  Future<void> _openPermissionSettingsWithRationale(
      String permissionKey) async {
    final title = _permissionTitles[permissionKey] ?? permissionKey;
    final reason = _permissionReasons[permissionKey] ??
        'Required for LockIn core protection.';
    final consequence = _permissionIfDenied[permissionKey] ??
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
        const SnackBar(
            content: Text('App detection started. Lock protection is active.')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _loadMonitoringHealth();
      await _sampleVitalsNow();
    } on PlatformException catch (e) {
      if (!context.mounted) {
        return;
      }
      await _loadPermissions();
      final missing =
          _missingPermissions.map((p) => _permissionTitles[p] ?? p).join(', ');
      final message = e.code == 'MISSING_PERMISSIONS' && missing.isNotEmpty
          ? 'Cannot start yet. Missing: $missing.'
          : 'Cannot start monitoring right now. Check required permissions.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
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
            await _loadBilling();
            await _loadSyncStatus();
            await _loadMonitoringHealth();
          },
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(theme),
                const SizedBox(height: 24),
                _buildActionCard(theme),
                const SizedBox(height: 24),
                if (!_hasAllRequiredPermissions) ...[
                  _buildPermissionsWarning(theme),
                  const SizedBox(height: 16),
                ],
                if (!_onboardingProgress.isComplete) ...[
                  _buildOnboardingCard(theme),
                  const SizedBox(height: 16),
                ],
                _buildSystemHealthSection(theme),
                const SizedBox(height: 16),
                _buildRetentionLoopsSection(theme),
                const SizedBox(height: 24),
                Text('Quick Actions', style: theme.textTheme.titleMedium),
                const SizedBox(height: 10),
                _buildQuickActions(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'LockIn',
          style: theme.textTheme.displayMedium,
        ),
        const SizedBox(height: 8),
        Text(
          'Study before you scroll.',
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.normal,
          ),
        ),
      ],
    );
  }

  Widget _buildActionCard(ThemeData theme) {
    final bool canStart =
        _hasAllRequiredPermissions && !_startingMonitor && !_isProtectionActive;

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
          Icon(
            _startingMonitor
                ? Icons.hourglass_top_rounded
                : (_isProtectionActive
                    ? Icons.verified_user_rounded
                    : Icons.shield_rounded),
            size: 48,
            color: Colors.white,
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
              onPressed: canStart ? _startMonitoring : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.tertiary,
                foregroundColor: theme.primaryColor,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Text(
                _startingMonitor
                    ? 'Starting...'
                    : (_isProtectionActive
                        ? 'Protection active'
                        : 'Start lock protection'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionsWarning(ThemeData theme) {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      color: theme.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    color: theme.colorScheme.onErrorContainer),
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
              'LockIn needs Usage Access and Overlay for lock behavior. Accessibility is optional.',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
            const SizedBox(height: 12),
            ..._missingPermissions.map((key) => Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Icon(Icons.cancel_rounded,
                          size: 16, color: Colors.red),
                      const SizedBox(width: 8),
                      Text(_permissionTitles[key] ?? key,
                          overflow: TextOverflow.ellipsis),
                      TextButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale(key),
                        child: const Text('Enable'),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size(60, 30),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      )
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }

  Widget _buildOnboardingCard(ThemeData theme) {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Setup Progress', style: theme.textTheme.titleMedium),
                Text(
                  '${_onboardingProgress.completedSteps}/3',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(color: theme.primaryColor),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: _onboardingProgress.completedSteps / 3,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              color: theme.primaryColor,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: widget.onStartGuidedSetup,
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

  Widget _buildSystemHealthSection(ThemeData theme) {
    return ExpansionTile(
      title: Text('System Health', style: theme.textTheme.titleMedium),
      leading: const Icon(Icons.health_and_safety_rounded),
      childrenPadding: const EdgeInsets.all(16),
      children: [
        _buildHealthItem(
          theme,
          'Billing',
          _billingSnapshot != null
              ? _billingStatusText(_billingSnapshot!.status)
              : 'Loading...',
          (_billingSnapshot?.status == BillingStatus.active) &&
              (_billingSnapshot?.verifiedPurchase == true),
        ),
        if (_billingSnapshot != null) ...[
          const SizedBox(height: 6),
          Text(_billingSnapshot!.statusMessage,
              style: theme.textTheme.bodySmall),
          if (_billingSnapshot!.lastRefundTicketId != null) ...[
            const SizedBox(height: 4),
            Text(
              'Latest refund ticket: ${_billingSnapshot!.lastRefundTicketId}',
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _restoringPurchase ? null : _restorePurchase,
                child: Text(
                    _restoringPurchase ? 'Restoring...' : 'Restore purchase'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, _buttonHeight),
                ),
              ),
              OutlinedButton(
                onPressed: _loadBilling,
                child: const Text('Refresh billing'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, _buttonHeight),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        _buildHealthItem(
          theme,
          'Sync Status',
          _syncStatus == null
              ? 'Loading...'
              : _syncStatus!.isOnline
                  ? (_syncStatus!.pendingCount == 0 ? 'Synced' : 'Pending')
                  : 'Offline (queueing)',
          _syncStatus != null &&
              (_syncStatus!.pendingCount == 0 || !_syncStatus!.isOnline),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () {
            showDialog(
                context: context,
                builder: (_) => AlertDialog(
                      title: const Text('Diagnostics'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ..._oemChecklist.entries.map((e) => CheckboxListTile(
                                title: Text(e.key),
                                value: e.value,
                                onChanged: (v) => setState(
                                    () => _oemChecklist[e.key] = v ?? false),
                              )),
                        ],
                      ),
                    ));
          },
          child: const Text('Advanced Diagnostics'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, _buttonHeight),
          ),
        ),
      ],
    );
  }

  Widget _buildHealthItem(
      ThemeData theme, String label, String value, bool isGood) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        final status = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 220 : 180),
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isGood ? Colors.green : Colors.orange,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isGood ? Icons.check_circle_rounded : Icons.warning_rounded,
              size: 16,
              color: isGood ? Colors.green : Colors.orange,
            ),
          ],
        );

        if (!compact) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(label, style: theme.textTheme.bodyMedium),
              ),
              const SizedBox(width: 8),
              status,
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            status,
          ],
        );
      },
    );
  }

  Widget _buildRetentionLoopsSection(ThemeData theme) {
    final streak = _weekly.fold<int>(
        0, (maxValue, item) => item.streak > maxValue ? item.streak : maxValue);
    final todayQuestions = _today?.questionsAnswered ?? 0;
    final atRisk = streak > 0 && todayQuestions == 0;
    final unlockedCount = _achievements.where((a) => a.unlocked).length;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Retention Loops', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(_smartNudge, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Streak freeze tokens: $_freezeTokens',
                  style: theme.textTheme.bodyMedium,
                ),
                FilledButton.tonal(
                  onPressed: atRisk ? _consumeFreezeToken : null,
                  child: const Text('Use streak protection'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, _buttonHeight),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Reminders: ${_remindersEnabled ? 'On' : 'Off'} at ${_reminderHour.toString().padLeft(2, '0')}:00',
                  style: theme.textTheme.bodySmall,
                ),
                Switch(
                  value: _remindersEnabled,
                  onChanged: _toggleReminders,
                ),
                IconButton(
                  tooltip: 'Earlier',
                  onPressed:
                      _remindersEnabled ? () => _adjustReminderHour(-1) : null,
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
                IconButton(
                  tooltip: 'Later',
                  onPressed:
                      _remindersEnabled ? () => _adjustReminderHour(1) : null,
                  icon: const Icon(Icons.add_circle_outline_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(_weeklyReport, style: theme.textTheme.bodySmall),
            const SizedBox(height: 10),
            Text(
              'Achievements unlocked: $unlockedCount/${_achievements.length}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _achievements.map((item) {
                return Chip(
                  label: Text(item.title),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: item.unlocked
                      ? Colors.green.withValues(alpha: 0.15)
                      : theme.colorScheme.surfaceContainerHighest,
                );
              }).toList(),
            ),
            if (_weakTopics.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Current weak topics: ${_weakTopics.map((e) => e.topic).join(', ')}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_typePerformance.any((item) => item.attempts > 0)) ...[
              const SizedBox(height: 8),
              Text(
                'Per-type snapshot: ${_typePerformance.where((item) => item.attempts > 0).map((item) => '${item.type.label} ${(item.accuracy * 100).toStringAsFixed(0)}%').join(' | ')}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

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
          'Test unlock quiz',
          Icons.quiz_rounded,
          () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const QuizUnlockScreen(
                packageName: 'com.zhiliaoapp.musically',
                requiredCorrectAnswers: 3,
              ),
            ),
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
      BuildContext context, String title, IconData icon, VoidCallback onTap) {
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
          style:
              theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        trailing: Icon(Icons.arrow_forward_rounded,
            size: 18, color: theme.colorScheme.onSurfaceVariant),
        onTap: onTap,
      ),
    );
  }

  String _billingStatusText(BillingStatus status) {
    switch (status) {
      case BillingStatus.active:
        if (_billingSnapshot?.offlineGraceActive == true) {
          return 'Active (offline grace)';
        }
        return 'Active';
      case BillingStatus.trial:
        return 'Trial';
      case BillingStatus.pending:
        return 'Verification pending';
      case BillingStatus.canceled:
        return 'Canceled';
      case BillingStatus.none:
        return 'Not verified';
    }
  }
}
