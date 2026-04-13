import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import '../../../../core/models/models.dart';
import '../../../../core/services/billing_service.dart';
import '../../../../core/services/issue_report_service.dart';
import '../../../../core/services/launch_metrics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../quiz/presentation/quiz_unlock_screen.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/onboarding_service.dart';
import '../../../../core/services/sync_queue_service.dart';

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
  static const _supportEmail = 'support@lockinapp.dev';
  static const _responseTarget =
      'Support response target: within 24 hours (weekdays).';

  Map<String, dynamic> _permissions = {};
  Map<String, dynamic> _stabilityChecks = {};
  bool _startingMonitor = false;
  OnboardingProgress _onboardingProgress = const OnboardingProgress(
    uploaded: false,
    generated: false,
    unlocked: false,
  );
  BillingSnapshot? _billingSnapshot;
  SyncStatusModel? _syncStatus;
  MonitoringHealthModel? _monitoringHealth;
  bool _syncInProgress = false;
  bool _checkingMonitoringHealth = false;
  DateTime? _lastAutoRecoverAttemptAt;
  bool _permissionCoachRunning = false;
  bool _permissionCoachInitialized = false;
  bool _supportSheetOpen = false;
  bool _issueReportSheetOpen = false;
  bool _issueReportLaunchInFlight = false;
  bool _skipNextResumeRefreshAfterIssueReport = false;
  bool _issueReportSuccessMessagePending = false;
  bool _issueReportResultDialogOpen = false;
  static const List<String> _targetOems = [
    'samsung',
    'xiaomi',
    'redmi',
    'oppo',
    'realme',
    'vivo',
    'google',
    'oneplus',
    'motorola',
  ];

  static const Map<String, List<String>> _oemGuidance = {
    'Samsung': [
      'Set battery mode to Unrestricted for LockIn.',
      'Allow auto-launch in Device Care when available.',
    ],
    'Xiaomi/Redmi': [
      'Enable Autostart for LockIn.',
      'Set battery saver to No restrictions.',
    ],
    'Oppo/Realme': [
      'Allow background activity for LockIn.',
      'Add LockIn to startup manager allowlist.',
    ],
    'Vivo': [
      'Enable background permissions for LockIn.',
      'Disable aggressive battery optimization for LockIn.',
    ],
    'Pixel': [
      'Turn off battery optimization for LockIn.',
      'Confirm Usage Access and Overlay remain enabled.',
    ],
    'OnePlus': [
      'Set battery optimization to Don\'t optimize.',
      'Allow app auto-launch/background activity.',
    ],
    'Motorola': [
      'Disable adaptive battery limits for LockIn.',
      'Allow run in background without restrictions.',
    ],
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
        'Optional fallback for device brands where usage events can be delayed. LockIn uses it only to detect the active app window for lock protection and does not read typed text.',
  };

  static const Map<String, String> _permissionIfDenied = {
    'usageStats': 'Without this, app detection can miss launches.',
    'overlay': 'Without this, lock screen cannot appear on top of target apps.',
    'accessibility':
        'Without this, lock reliability drops on some devices and Android versions.',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BillingService.snapshotListenable.addListener(
      _handleBillingSnapshotChanged,
    );
    LaunchMetricsService.markAppOpened();
    _loadPermissions(runCoach: true);
    _loadOnboarding();
    _loadBilling();
    _loadStabilityChecks();
    _refreshMonitoringHealth(runAutoRecover: true);
    _loadSyncStatus();
  }

  @override
  void dispose() {
    BillingService.snapshotListenable.removeListener(
      _handleBillingSnapshotChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _handleBillingSnapshotChanged() {
    final snapshot = BillingService.currentSnapshot;
    if (!mounted || snapshot == null) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
    unawaited(LaunchMetricsService.markBillingStatus(snapshot.status));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_skipNextResumeRefreshAfterIssueReport) {
        _skipNextResumeRefreshAfterIssueReport = false;
        _issueReportLaunchInFlight = false;
        unawaited(_showIssueReportSuccessMessageIfPending());
        return;
      }
      _loadPermissions(runCoach: true);
      _loadOnboarding();
      _loadBilling();
      _loadStabilityChecks();
      _refreshMonitoringHealth(runAutoRecover: true);
      _loadSyncStatus();
      return;
    }

    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.detached) &&
        _issueReportLaunchInFlight) {
      _skipNextResumeRefreshAfterIssueReport = true;
    }
  }

  Future<void> _showIssueReportSuccessMessageIfPending() async {
    if (!_issueReportSuccessMessagePending ||
        _issueReportResultDialogOpen ||
        !mounted) {
      return;
    }
    _issueReportSuccessMessagePending = false;
    _issueReportResultDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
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
      );
    } finally {
      _issueReportResultDialogOpen = false;
    }
  }

  Future<void> _loadSyncStatus() async {
    final status = await SyncQueueService.instance.getStatus();
    if (!mounted) {
      return;
    }
    setState(() => _syncStatus = status);
  }

  Future<void> _retrySyncNow() async {
    setState(() => _syncInProgress = true);
    try {
      await SyncQueueService.instance.flushPending(force: true);
      await _loadSyncStatus();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sync retry completed.')));
    } finally {
      if (mounted) {
        setState(() => _syncInProgress = false);
      }
    }
  }

  Future<void> _loadStabilityChecks() async {
    final checks = await NativeChannelService.getStabilityChecks();
    if (!mounted) {
      return;
    }
    setState(() => _stabilityChecks = checks);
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

    final shouldShowSuccess = await OnboardingService.consumeSetupSuccessFlag();
    if (shouldShowSuccess && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Setup complete. LockIn is ready to protect your focus.',
          ),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _loadBilling() async {
    final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
    await LaunchMetricsService.markBillingStatus(snapshot.status);
  }

  String _billingStatusText(BillingStatus status) {
    switch (status) {
      case BillingStatus.active:
        return 'Active';
      case BillingStatus.trial:
        return 'Trial';
      case BillingStatus.pending:
        return 'Pending payment';
      case BillingStatus.canceled:
        return 'Canceled';
      case BillingStatus.none:
        return 'No purchase';
    }
  }

  String _billingStatusMessage(BillingStatus status) {
    switch (status) {
      case BillingStatus.active:
        return 'All features are unlocked with your one-time Play Store app purchase.';
      case BillingStatus.trial:
        return 'Trial mode is not used in this build.';
      case BillingStatus.pending:
        return 'Payment verification is in progress.';
      case BillingStatus.canceled:
        return 'No active app purchase detected.';
      case BillingStatus.none:
        return 'No Play Store purchase found for this install.';
    }
  }

  Future<void> _restorePurchase() async {
    try {
      final result = await BillingService.restorePurchase();
      await _loadBilling();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Restore failed. Please check Play Store and retry.'),
        ),
      );
    }
  }

  Future<void> _copySupportEmail() async {
    await Clipboard.setData(const ClipboardData(text: _supportEmail));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Support email copied.')));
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
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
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
                _issueReportLaunchInFlight = true;

                try {
                  await IssueReportService.submitIssueReport(
                    title: title,
                    description: description,
                    screenshotPath: screenshotPath,
                    includeDebugReport: includeDebugReport,
                  );
                } on IssueReportRateLimitException catch (error) {
                  _issueReportLaunchInFlight = false;
                  if (!context.mounted) {
                    return;
                  }
                  setSheetState(() {
                    submitting = false;
                    formError = error.message;
                  });
                  return;
                } catch (_) {
                  _issueReportLaunchInFlight = false;
                  if (!context.mounted) {
                    return;
                  }
                  setSheetState(() {
                    submitting = false;
                    formError =
                        'Issue report could not be sent. Please retry, or check your email app setup.';
                  });
                  return;
                }

                if (!mounted) {
                  return;
                }
                if (context.mounted && Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                }
                if (!mounted) {
                  return;
                }
                _issueReportSuccessMessagePending = true;
                final lifecycleState = WidgetsBinding.instance.lifecycleState;
                if (lifecycleState == AppLifecycleState.resumed ||
                    lifecycleState == null) {
                  _issueReportLaunchInFlight = false;
                  unawaited(_showIssueReportSuccessMessageIfPending());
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
              padding: const EdgeInsets.all(16),
              child: ListView(
                shrinkWrap: true,
                children: [
                  Text(
                    'Support Center',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('For help, billing, and refunds contact us:'),
                  const SizedBox(height: 6),
                  SelectableText(_supportEmail),
                  const SizedBox(height: 6),
                  const Text(_responseTarget),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _openIssueReportForm,
                    icon: const Icon(Icons.bug_report_rounded),
                    label: const Text('Report issue'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _copySupportEmail,
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Copy support email'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Refund policy',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Refunds follow Google Play policy. If purchase problems occur, contact support with your order ID and device model for faster help.',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Quick troubleshooting',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  const _TroubleshootItem(
                    title: 'Lock did not trigger',
                    steps: [
                      'Open Permission Status and enable Usage Access, Overlay, and Accessibility.',
                      'Tap Start App Detection again.',
                      'Check battery/background restrictions for LockIn on your device brand.',
                    ],
                  ),
                  const _TroubleshootItem(
                    title: 'Quiz generation failed',
                    steps: [
                      'Upload a file with enough readable text (not image-only pages).',
                      'Use plain notes with more detail if file extraction is weak.',
                      'Retry generation and check setup status messages in Upload.',
                    ],
                  ),
                  const _TroubleshootItem(
                    title: 'Billing status seems wrong',
                    steps: [
                      'Use Restore Purchases in Billing & plan card.',
                      'Refresh billing status after a minute for pending transactions.',
                      'Contact support with order ID if still unresolved.',
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonal(
                        onPressed: () => _logRefundReason(context),
                        child: const Text('Log refund reason'),
                      ),
                      FilledButton.tonal(
                        onPressed: () => _logComplaintTheme(context),
                        child: const Text('Log complaint theme'),
                      ),
                      FilledButton.tonal(
                        onPressed: () => _logRatingSample(context),
                        child: const Text('Log rating sample'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      _supportSheetOpen = false;
    }
  }

  Future<void> _logRefundReason(BuildContext context) async {
    const reasons = [
      'Did not work on my device',
      'Too many permissions required',
      'Billing confusion',
      'Other',
    ];
    final picked = await showDialog<String>(
      context: context,
      builder: (context) {
        return SimpleDialog(
          title: const Text('Refund reason'),
          children: reasons
              .map(
                (r) => SimpleDialogOption(
                  onPressed: () => Navigator.of(context).pop(r),
                  child: Text(r),
                ),
              )
              .toList(),
        );
      },
    );
    if (picked == null) {
      return;
    }
    await LaunchMetricsService.logRefundReason(picked);
  }

  Future<void> _logComplaintTheme(BuildContext context) async {
    const themes = [
      'Permission setup friction',
      'Lock detection reliability',
      'Question quality',
      'Battery impact',
      'Billing / refund',
    ];
    final picked = await showDialog<String>(
      context: context,
      builder: (context) {
        return SimpleDialog(
          title: const Text('Complaint theme'),
          children: themes
              .map(
                (r) => SimpleDialogOption(
                  onPressed: () => Navigator.of(context).pop(r),
                  child: Text(r),
                ),
              )
              .toList(),
        );
      },
    );
    if (picked == null) {
      return;
    }
    await LaunchMetricsService.logComplaintTheme(picked);
  }

  Future<void> _logRatingSample(BuildContext context) async {
    const options = [1.0, 2.0, 3.0, 4.0, 5.0];
    final picked = await showDialog<double>(
      context: context,
      builder: (context) {
        return SimpleDialog(
          title: const Text('Rating sample'),
          children: options
              .map(
                (r) => SimpleDialogOption(
                  onPressed: () => Navigator.of(context).pop(r),
                  child: Text('${r.toStringAsFixed(1)} stars'),
                ),
              )
              .toList(),
        );
      },
    );
    if (picked == null) {
      return;
    }
    await LaunchMetricsService.logRatingSample(picked);
  }

  Future<void> _loadPermissions({bool runCoach = false}) async {
    final result = await NativeChannelService.checkPermissions();
    if (!mounted) {
      return;
    }
    setState(() => _permissions = result);

    if (runCoach) {
      await _runPermissionCoachIfNeeded();
    }
  }

  Future<void> _refreshMonitoringHealth({bool runAutoRecover = false}) async {
    if (!mounted) {
      return;
    }

    setState(() => _checkingMonitoringHealth = true);
    final health = await NativeChannelService.getMonitoringHealth();
    if (!mounted) {
      return;
    }
    setState(() {
      _monitoringHealth = health;
      _checkingMonitoringHealth = false;
    });

    if (runAutoRecover) {
      await _autoRecoverMonitoringIfNeeded();
    }
  }

  Future<void> _autoRecoverMonitoringIfNeeded() async {
    if (!mounted) {
      return;
    }
    if (!_hasAllRequiredPermissions || _isProtectionActive) {
      return;
    }

    final now = DateTime.now();
    if (_lastAutoRecoverAttemptAt != null &&
        now.difference(_lastAutoRecoverAttemptAt!) <
            const Duration(seconds: 30)) {
      return;
    }

    _lastAutoRecoverAttemptAt = now;
    try {
      await NativeChannelService.startMonitoring();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await _loadStabilityChecks();
      final health = await NativeChannelService.getMonitoringHealth();
      if (!mounted) {
        return;
      }
      setState(() => _monitoringHealth = health);
      if (_isProtectionActive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Protection auto-recovered on resume.')),
        );
      }
    } catch (_) {
      // Silent fail: user can still use one-tap repair action.
    }
  }

  Future<void> _runPermissionCoachIfNeeded() async {
    if (!mounted || _permissionCoachRunning) {
      return;
    }

    final missing = _missingPermissions;
    if (missing.isEmpty) {
      _permissionCoachInitialized = true;
      return;
    }

    // Start once on app open and continue on resume while permissions are missing.
    if (!_permissionCoachInitialized) {
      _permissionCoachInitialized = true;
    }

    _permissionCoachRunning = true;
    try {
      while (mounted && _missingPermissions.isNotEmpty) {
        final currentMissing = _missingPermissions.first;
        final title = _permissionTitles[currentMissing] ?? currentMissing;
        final reason =
            _permissionReasons[currentMissing] ??
            'Required for LockIn core protection.';
        final consequence =
            _permissionIfDenied[currentMissing] ??
            'Core lock behavior will be limited.';

        final action = await showDialog<_PermissionCoachAction>(
          context: context,
          barrierDismissible: false,
          builder: (context) {
            return PopScope(
              canPop: false,
              child: AlertDialog(
                title: const Text('Enable required permission'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$title is required before LockIn can protect your focus.',
                    ),
                    const SizedBox(height: 10),
                    Text('Why: $reason'),
                    const SizedBox(height: 6),
                    Text('If skipped: $consequence'),
                    const SizedBox(height: 10),
                    Text(
                      'Missing now: ${_missingPermissions.length} permission(s)',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(_PermissionCoachAction.refresh),
                    child: const Text('I enabled it'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(_PermissionCoachAction.openSettings),
                    child: const Text('Open settings'),
                  ),
                ],
              ),
            );
          },
        );

        if (!mounted) {
          return;
        }

        if (action == _PermissionCoachAction.openSettings) {
          switch (currentMissing) {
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
        }

        final refreshed = await NativeChannelService.checkPermissions();
        if (!mounted) {
          return;
        }
        setState(() => _permissions = refreshed);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'All required permissions are active. LockIn is ready.',
            ),
          ),
        );
      }
    } finally {
      _permissionCoachRunning = false;
    }
  }

  bool get _hasAllRequiredPermissions =>
      _permissions['usageStats'] == true &&
      _permissions['overlay'] == true &&
      _permissions['accessibility'] == true;

  bool get _isProtectionActive => _monitoringHealth?.isHealthy() == true;

  String get _protectionStatusText {
    if (!_hasAllRequiredPermissions) {
      return 'Protection not active: required permissions are missing.';
    }
    if (_checkingMonitoringHealth) {
      return 'Checking monitoring health...';
    }
    if (_isProtectionActive) {
      return 'Protection active: app monitoring is healthy.';
    }
    return 'Protection not active: monitor is not healthy or not running.';
  }

  List<String> get _missingPermissions => _permissionTitles.keys
      .where((key) => _permissions[key] != true)
      .toList(growable: false);

  String get _deviceManufacturer =>
      ((_stabilityChecks['device_manufacturer'] as String?) ?? 'unknown')
          .toLowerCase();

  String get _deviceModel =>
      (_stabilityChecks['device_model'] as String?) ?? 'unknown';

  bool get _isTargetOemDevice =>
      _targetOems.any((brand) => _deviceManufacturer.contains(brand));

  List<_ReliabilitySignal> get _reliabilitySignals {
    return [
      _ReliabilitySignal(
        label: 'Usage access consistency',
        healthy: _permissions['usageStats'] == true,
        detail: 'Foreground app detection permission state',
      ),
      _ReliabilitySignal(
        label: 'Overlay behavior',
        healthy: _permissions['overlay'] == true,
        detail: 'Overlay permission required for immediate lock screen',
      ),
      _ReliabilitySignal(
        label: 'Accessibility fallback',
        healthy: _permissions['accessibility'] == true,
        detail: 'Backup detection path for OEM event delays',
      ),
      _ReliabilitySignal(
        label: 'Battery optimization exclusion',
        healthy: _stabilityChecks['battery_optimization_ignored'] == true,
        detail: 'Prevents background monitor throttling',
      ),
      _ReliabilitySignal(
        label: 'Reboot persistence',
        healthy: _stabilityChecks['boot_receiver_enabled'] == true,
        detail: 'Boot receiver should restart monitor after device reboot',
      ),
    ];
  }

  int get _healthySignalCount =>
      _reliabilitySignals.where((item) => item.healthy).length;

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
        const SnackBar(
          content: Text('App detection started. Lock protection is active.'),
        ),
      );
      await _refreshMonitoringHealth();
    } on PlatformException catch (e) {
      if (!context.mounted) {
        return;
      }

      await _loadPermissions(runCoach: true);
      final missing = _missingPermissions
          .map((p) => _permissionTitles[p] ?? p)
          .join(', ');
      final message = e.code == 'MISSING_PERMISSIONS' && missing.isNotEmpty
          ? 'Cannot start yet. Missing: $missing.'
          : 'Cannot start monitoring right now. Check required permissions.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) {
        setState(() => _startingMonitor = false);
      }
    }
  }

  Future<void> _repairProtectionNow() async {
    await _loadPermissions(runCoach: true);
    if (!_hasAllRequiredPermissions || !mounted) {
      return;
    }
    await _startMonitoring();
    await _loadStabilityChecks();
    await _refreshMonitoringHealth();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'LockIn: Study before scroll',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'New here? Start by uploading study material.',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Import a PDF, DOCX, PPTX, or TXT to generate quiz questions fast.',
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _onboardingProgress.completedSteps / 3,
                    minHeight: 8,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Quick setup (${_onboardingProgress.completedSteps}/3): Add study material -> Create quiz set -> Ready',
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _OnboardingStepChip(
                        label: 'Upload',
                        done: _onboardingProgress.uploaded,
                      ),
                      _OnboardingStepChip(
                        label: 'Generate',
                        done: _onboardingProgress.generated,
                      ),
                      _OnboardingStepChip(
                        label: 'Ready',
                        done: _onboardingProgress.ready,
                      ),
                    ],
                  ),
                  if (widget.showUploadHint) ...[
                    const SizedBox(height: 8),
                    const Chip(
                      avatar: Icon(Icons.lightbulb_outline_rounded, size: 18),
                      label: Text('Hint: Open Upload once to finish setup.'),
                    ),
                  ],
                  if (_onboardingProgress.isComplete) ...[
                    const SizedBox(height: 8),
                    const Chip(
                      avatar: Icon(Icons.verified_rounded, size: 18),
                      label: Text(
                        'Setup complete. Protection workflow verified.',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: widget.onTapUploadCta,
                    icon: const Icon(Icons.upload_file_outlined),
                    label: const Text('Upload Study Material'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: widget.onStartGuidedSetup,
                    icon: const Icon(Icons.play_circle_fill_rounded),
                    label: const Text('Start 2-minute guided setup'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_missingPermissions.isNotEmpty) ...[
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Protection is limited until required permissions are enabled.',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._missingPermissions.map(
                      (key) => Text(
                        '• ${_permissionTitles[key]}: ${_permissionIfDenied[key]}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Fallback mode: You can still upload notes and practice quizzes manually.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Card(
            color: _isProtectionActive
                ? Theme.of(context).colorScheme.primaryContainer
                : Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Protection Status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        _isProtectionActive
                            ? Icons.verified_user_rounded
                            : Icons.warning_amber_rounded,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_protectionStatusText)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _repairProtectionNow,
                        icon: const Icon(Icons.build_circle_outlined),
                        label: const Text('Repair protection'),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          await _loadStabilityChecks();
                          await _refreshMonitoringHealth();
                        },
                        child: const Text('Re-check health'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Permission Status'),
                  const SizedBox(height: 8),
                  Text(
                    'Usage Access: ${_permissions['usageStats'] == true ? 'Granted' : 'Missing'}',
                  ),
                  Text(
                    'Overlay: ${_permissions['overlay'] == true ? 'Granted' : 'Missing'}',
                  ),
                  Text(
                    'Accessibility: ${_permissions['accessibility'] == true ? 'Granted' : 'Missing'}',
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale('usageStats'),
                        child: const Text('Usage Access'),
                      ),
                      FilledButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale('overlay'),
                        child: const Text('Overlay Access'),
                      ),
                      FilledButton(
                        onPressed: () => _openPermissionSettingsWithRationale(
                          'accessibility',
                        ),
                        child: const Text('Accessibility'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_billingSnapshot != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Billing & plan',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Plan type: ${_billingSnapshot!.planType == BillingPlanType.oneTime ? 'One-time purchase' : 'Subscription'}',
                    ),
                    Text('Trial length: ${_billingSnapshot!.trialDays} days'),
                    Text('Renewal terms: ${_billingSnapshot!.renewalTerm}'),
                    const SizedBox(height: 8),
                    Chip(
                      label: Text(
                        'Status: ${_billingStatusText(_billingSnapshot!.status)}',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(_billingStatusMessage(_billingSnapshot!.status)),
                    const SizedBox(height: 8),
                    Text(
                      'Included before payment: ',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    ..._billingSnapshot!.includedFeatures.map(
                      (f) => Text('• $f'),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: _restorePurchase,
                          child: const Text('Restore Purchases'),
                        ),
                        OutlinedButton(
                          onPressed: _loadBilling,
                          child: const Text('Refresh billing status'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          if (_syncStatus != null)
            SyncStatusCard(
              status: _syncStatus!,
              syncInProgress: _syncInProgress,
              onRetrySync: _retrySyncNow,
            ),
          if (_syncStatus != null) const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'OEM Reliability Verification',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Device: ${_deviceManufacturer.toUpperCase()} $_deviceModel',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _isTargetOemDevice
                        ? 'Target OEM detected: run full reliability verification.'
                        : 'Non-target OEM detected: still complete all reliability checks.',
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _reliabilitySignals.isEmpty
                        ? 0
                        : _healthySignalCount / _reliabilitySignals.length,
                    minHeight: 8,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Passed $_healthySignalCount/${_reliabilitySignals.length} reliability checks',
                  ),
                  const SizedBox(height: 8),
                  ..._reliabilitySignals.map(
                    (signal) => _ReliabilityRow(signal: signal),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale('usageStats'),
                        child: const Text('Fix usage access'),
                      ),
                      OutlinedButton(
                        onPressed: () =>
                            _openPermissionSettingsWithRationale('overlay'),
                        child: const Text('Fix overlay'),
                      ),
                      OutlinedButton(
                        onPressed: () => _openPermissionSettingsWithRationale(
                          'accessibility',
                        ),
                        child: const Text('Fix accessibility'),
                      ),
                      OutlinedButton(
                        onPressed: NativeChannelService
                            .openBatteryOptimizationSettings,
                        child: const Text('Battery optimization settings'),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          await _loadPermissions();
                          await _loadStabilityChecks();
                        },
                        child: const Text('Re-run verification'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('OEM action guide (public launch matrix)'),
                  const SizedBox(height: 4),
                  ..._oemGuidance.entries.map(
                    (entry) => ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(entry.key),
                      children: entry.value
                          .map(
                            (step) => Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  left: 8,
                                  right: 8,
                                  bottom: 8,
                                ),
                                child: Text('• $step'),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Force-stop behavior: ${_stabilityChecks['force_stop_requires_manual_restart'] == true ? 'Manual restart required by Android policy' : 'Unknown'}',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Privacy & Data Handling',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Local-only data: notes, uploaded text, generated questions, locked app list, and study stats are stored on device.',
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Transmitted data: none for study content. Billing state may come from Google Play purchase events.',
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'We avoid unnecessary data collection and do not upload your study notes to our servers in this build.',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Support & Refunds',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(_responseTarget),
                  const SizedBox(height: 6),
                  const Text(
                    'Use Support Center for guided fixes, refund steps, and purchase troubleshooting.',
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _openSupportCenter,
                        icon: const Icon(Icons.support_agent_outlined),
                        label: const Text('Open Support Center'),
                      ),
                      OutlinedButton(
                        onPressed: _copySupportEmail,
                        child: const Text('Copy contact email'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Anti-bypass Safeguards',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Force-stop handling: Android can block all apps after force-stop. Open LockIn and tap Repair protection to restore monitoring immediately.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Reboot enforcement: Boot receiver is ${_stabilityChecks['boot_receiver_enabled'] == true ? 'configured' : 'not configured'}; if lock does not trigger after reboot, use one-tap repair below.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _repairProtectionNow,
                        icon: const Icon(Icons.shield_outlined),
                        label: const Text('Repair protection now'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _loadStabilityChecks,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Re-check reboot readiness'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _startingMonitor || !_hasAllRequiredPermissions
                ? null
                : _startMonitoring,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              _startingMonitor ? 'Starting...' : 'Start App Detection',
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await NativeChannelService.stopMonitoring();
              await _refreshMonitoringHealth();
              if (!context.mounted) {
                return;
              }
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('App monitoring stopped')),
              );
            },
            icon: const Icon(Icons.stop_rounded),
            label: const Text('Stop App Detection'),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const QuizUnlockScreen(
                    packageName: 'com.zhiliaoapp.musically',
                    requiredCorrectAnswers: 3,
                  ),
                ),
              );
            },
            child: const Text('Simulate TikTok Lock Flow'),
          ),
        ],
      ),
    );
  }
}

enum _PermissionCoachAction { openSettings, refresh }

class _OnboardingStepChip extends StatelessWidget {
  const _OnboardingStepChip({required this.label, required this.done});

  final String label;
  final bool done;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(
        done
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
        size: 16,
      ),
      label: Text(label),
    );
  }
}

class _ReliabilitySignal {
  const _ReliabilitySignal({
    required this.label,
    required this.healthy,
    required this.detail,
  });

  final String label;
  final bool healthy;
  final String detail;
}

class _ReliabilityRow extends StatelessWidget {
  const _ReliabilityRow({required this.signal});

  final _ReliabilitySignal signal;

  @override
  Widget build(BuildContext context) {
    final color = signal.healthy
        ? AppTheme.successColor
        : Theme.of(context).colorScheme.error;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        signal.healthy
            ? Icons.check_circle_rounded
            : Icons.error_outline_rounded,
        color: color,
      ),
      title: Text(signal.label),
      subtitle: Text(signal.detail),
      trailing: Text(
        signal.healthy ? 'PASS' : 'FAIL',
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _TroubleshootItem extends StatelessWidget {
  const _TroubleshootItem({required this.title, required this.steps});

  final String title;
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(title),
      children: steps
          .map(
            (step) => Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, right: 8, bottom: 8),
                child: Text('• $step'),
              ),
            ),
          )
          .toList(),
    );
  }
}

class SyncStatusCard extends StatelessWidget {
  const SyncStatusCard({
    super.key,
    required this.status,
    required this.syncInProgress,
    required this.onRetrySync,
  });

  final SyncStatusModel status;
  final bool syncInProgress;
  final Future<void> Function() onRetrySync;

  String _formatLastSynced(DateTime? value) {
    if (value == null) {
      return 'Never';
    }
    return '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sync Status', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Cloud sync: ${status.isSyncEnabled ? 'Enabled' : 'Optional (not configured)'}',
            ),
            Text('Connection: ${status.isOnline ? 'Online' : 'Offline'}'),
            Text('Pending changes: ${status.pendingCount}'),
            Text('Last synced: ${_formatLastSynced(status.lastSyncedAt)}'),
            if (status.lastError != null) ...[
              const SizedBox(height: 6),
              Text('Last error: ${status.lastError}'),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: syncInProgress ? null : onRetrySync,
                  child: Text(syncInProgress ? 'Syncing...' : 'Retry sync'),
                ),
                if (!status.isSyncEnabled)
                  const Chip(label: Text('Local-first mode active')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
