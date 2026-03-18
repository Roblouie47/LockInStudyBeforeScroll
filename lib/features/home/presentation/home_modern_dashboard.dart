import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/i18n/app_strings.dart';
import '../../../../core/models/models.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/services/billing_service.dart';
import '../../../../core/services/issue_report_service.dart';
import '../../../../core/services/launch_metrics_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/onboarding_service.dart';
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

  Map<String, dynamic> _permissions = {};
  bool _startingMonitor = false;
  OnboardingProgress _onboardingProgress = const OnboardingProgress(
    uploaded: false,
    generated: false,
    unlocked: false,
  );
  BillingSnapshot? _billingSnapshot;
  bool _restoringPurchase = false;
  Timer? _vitalsSampler;
  Timer? _monitoringHealthSampler;
  bool _samplingVitals = false;
  MonitoringHealthModel? _monitoringHealth;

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
    _loadMonitoringHealth();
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
      _loadMonitoringHealth();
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
                        onPressed: _openIssueReportForm,
                        icon: const Icon(Icons.bug_report_rounded),
                        label: const Text('Report issue'),
                      ),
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
                      'Issue report could not be sent. Please retry, or check your email app setup.';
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
                      'Issues reported here are automatically routed to ${IssueReportService.targetEmail}.',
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
                          label: Text(screenshotPath == null
                              ? 'Attach screenshot (optional)'
                              : 'Screenshot attached'),
                        ),
                        if (screenshotPath != null)
                          TextButton(
                            onPressed: submitting
                                ? null
                                : () => setSheetState(() => screenshotPath = null),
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
              border: Border.all(
                color: stateAccent.withValues(alpha: 0.65),
              ),
            ),
            child: Icon(
              stateIcon,
              size: 34,
              color: stateAccent,
            ),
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
                foregroundColor:
                    _startingMonitor ? theme.primaryColor : Colors.black87,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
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
                            ? 'Protected • Tap to turn OFF'
                            : 'Protection OFF • Tap to turn ON'),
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
            content: Text('Could not turn off protection right now.')),
      );
    } finally {
      if (mounted) {
        setState(() => _startingMonitor = false);
      }
    }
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
}
