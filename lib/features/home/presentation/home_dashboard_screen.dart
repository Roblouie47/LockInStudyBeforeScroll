import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/models/models.dart';
import '../../../../core/services/billing_service.dart';
import '../../../../core/services/launch_metrics_service.dart';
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
  static const _responseTarget = 'Support response target: within 24 hours (weekdays).';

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
  bool _syncInProgress = false;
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
    'overlay': 'Needed to show the lock quiz immediately over distracting apps.',
    'accessibility': 'Needed as backup detection for device brands where usage events can be delayed.',
  };

  static const Map<String, String> _permissionIfDenied = {
    'usageStats': 'Without this, app detection can miss launches.',
    'overlay': 'Without this, lock screen cannot appear on top of target apps.',
    'accessibility': 'Without this, lock reliability drops on some devices and Android versions.',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LaunchMetricsService.markAppOpened();
    _loadPermissions();
    _loadOnboarding();
    _loadBilling();
    _loadStabilityChecks();
    _loadSyncStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadPermissions();
      _loadOnboarding();
      _loadBilling();
      _loadStabilityChecks();
      _loadSyncStatus();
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sync retry completed.')),
      );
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
          content: Text('Setup complete. LockIn is ready to protect your focus.'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _loadBilling() async {
    final snapshot = await BillingService.getSnapshot();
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
        return 'All paid features are available.';
      case BillingStatus.trial:
        return 'Trial is active. You will see exact paid benefits before purchasing.';
      case BillingStatus.pending:
        return 'Payment is pending. Access may be limited until confirmation.';
      case BillingStatus.canceled:
        return 'Subscription was canceled. Paid access remains until period end.';
      case BillingStatus.none:
        return 'No purchase found. Restore if you already paid.';
    }
  }

  Future<void> _restorePurchase() async {
    await BillingService.restorePurchase();
    await _loadBilling();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Restore completed. Billing status refreshed.')),
    );
  }

  Future<void> _copySupportEmail() async {
    await Clipboard.setData(const ClipboardData(text: _supportEmail));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Support email copied.')),
    );
  }

  Future<void> _openSupportCenter() async {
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
                Text('Support Center', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text('For help, billing, and refunds contact us:'),
                const SizedBox(height: 6),
                SelectableText(_supportEmail),
                const SizedBox(height: 6),
                const Text(_responseTarget),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _copySupportEmail,
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text('Copy support email'),
                ),
                const SizedBox(height: 12),
                Text('Refund policy', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                const Text(
                  'Refunds follow Google Play policy. If purchase problems occur, contact support with your order ID and device model for faster help.',
                ),
                const SizedBox(height: 12),
                Text('Quick troubleshooting', style: Theme.of(context).textTheme.titleMedium),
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
                    'Use Restore purchase in Billing & plan card.',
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
              .map((r) => SimpleDialogOption(
                    onPressed: () => Navigator.of(context).pop(r),
                    child: Text(r),
                  ))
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
              .map((r) => SimpleDialogOption(
                    onPressed: () => Navigator.of(context).pop(r),
                    child: Text(r),
                  ))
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
              .map((r) => SimpleDialogOption(
                    onPressed: () => Navigator.of(context).pop(r),
                    child: Text('${r.toStringAsFixed(1)} stars'),
                  ))
              .toList(),
        );
      },
    );
    if (picked == null) {
      return;
    }
    await LaunchMetricsService.logRatingSample(picked);
  }

  Future<void> _loadPermissions() async {
    final result = await NativeChannelService.checkPermissions();
    if (!mounted) {
      return;
    }
    setState(() => _permissions = result);
  }

  bool get _hasAllRequiredPermissions =>
      _permissions['usageStats'] == true &&
      _permissions['overlay'] == true &&
      _permissions['accessibility'] == true;

  List<String> get _missingPermissions => _permissionTitles.keys
      .where((key) => _permissions[key] != true)
      .toList(growable: false);

  Future<void> _openPermissionSettingsWithRationale(String permissionKey) async {
    final title = _permissionTitles[permissionKey] ?? permissionKey;
    final reason = _permissionReasons[permissionKey] ?? 'Required for LockIn core protection.';
    final consequence = _permissionIfDenied[permissionKey] ?? 'Core lock behavior will be limited.';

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
        const SnackBar(content: Text('App detection started. Lock protection is active.')),
      );
    } on PlatformException catch (e) {
      if (!context.mounted) {
        return;
      }

      await _loadPermissions();
      final missing = _missingPermissions.map((p) => _permissionTitles[p] ?? p).join(', ');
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
                  const Text('Import a PDF, DOCX, PPTX, or TXT to generate quiz questions fast.'),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _onboardingProgress.completedSteps / 3,
                    minHeight: 8,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Quick setup (${_onboardingProgress.completedSteps}/3): Upload file -> Generate quiz -> Unlock app',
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
                        label: 'Unlock',
                        done: _onboardingProgress.unlocked,
                      ),
                    ],
                  ),
                  if (widget.showUploadHint) ...[
                    const SizedBox(height: 8),
                    const Chip(
                      avatar: Icon(Icons.lightbulb_outline, size: 18),
                      label: Text('Hint: Open Upload once to finish setup.'),
                    ),
                  ],
                  if (_onboardingProgress.isComplete) ...[
                    const SizedBox(height: 8),
                    const Chip(
                      avatar: Icon(Icons.verified, size: 18),
                      label: Text('Setup complete. Protection workflow verified.'),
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
                    icon: const Icon(Icons.play_circle_outline),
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
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(color: Theme.of(context).colorScheme.onErrorContainer),
                    ),
                    const SizedBox(height: 8),
                    ..._missingPermissions.map(
                      (key) => Text(
                        '• ${_permissionTitles[key]}: ${_permissionIfDenied[key]}',
                        style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Fallback mode: You can still upload notes and practice quizzes manually.',
                      style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Permission Status'),
                  const SizedBox(height: 8),
                  Text('Usage Access: ${_permissions['usageStats'] == true ? 'Granted' : 'Missing'}'),
                  Text('Overlay: ${_permissions['overlay'] == true ? 'Granted' : 'Missing'}'),
                  Text('Accessibility: ${_permissions['accessibility'] == true ? 'Granted' : 'Missing'}'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: () => _openPermissionSettingsWithRationale('usageStats'),
                        child: const Text('Usage Access'),
                      ),
                      FilledButton(
                        onPressed: () => _openPermissionSettingsWithRationale('overlay'),
                        child: const Text('Overlay Access'),
                      ),
                      FilledButton(
                        onPressed: () => _openPermissionSettingsWithRationale('accessibility'),
                        child: const Text('Accessibility'),
                      ),
                    ],
                  )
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
                    Text('Billing & plan', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      'Plan type: ${_billingSnapshot!.planType == BillingPlanType.oneTime ? 'One-time purchase' : 'Subscription'}',
                    ),
                    Text('Trial length: ${_billingSnapshot!.trialDays} days'),
                    Text('Renewal terms: ${_billingSnapshot!.renewalTerm}'),
                    const SizedBox(height: 8),
                    Chip(label: Text('Status: ${_billingStatusText(_billingSnapshot!.status)}')),
                    const SizedBox(height: 6),
                    Text(_billingStatusMessage(_billingSnapshot!.status)),
                    const SizedBox(height: 8),
                    Text('Included before payment: ', style: Theme.of(context).textTheme.labelLarge),
                    ..._billingSnapshot!.includedFeatures.map((f) => Text('• $f')),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: _restorePurchase,
                          child: const Text('Restore purchase'),
                        ),
                        OutlinedButton(
                          onPressed: _loadBilling,
                          child: const Text('Refresh billing status'),
                        ),
                      ],
                    )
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
          if (_syncStatus != null)
            const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('OEM Reliability Checklist', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text('Complete these device-specific battery/background checks for reliable lock detection:'),
                  const SizedBox(height: 8),
                  ..._oemChecklist.keys.map(
                    (label) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(label),
                      value: _oemChecklist[label],
                      onChanged: (value) {
                        setState(() => _oemChecklist[label] = value ?? false);
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text('If locks miss events on OEM devices, verify these settings before opening a support ticket.'),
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
                  Text('Release Stability Checks', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    'Permission toggles: ${_stabilityChecks['permissions_healthy'] == true ? 'Healthy' : 'Needs review'}',
                  ),
                  Text(
                    'Reboot auto-start: ${_stabilityChecks['boot_receiver_enabled'] == true ? 'Configured' : 'Missing'}',
                  ),
                  Text(
                    'Force-stop behavior: ${_stabilityChecks['force_stop_requires_manual_restart'] == true ? 'Manual restart required by Android policy' : 'Unknown'}',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _loadStabilityChecks,
                    child: const Text('Re-run stability checks'),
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
                  Text('Privacy & Data Handling', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text('Local-only data: notes, uploaded text, generated questions, locked app list, and study stats are stored on device.'),
                  const SizedBox(height: 6),
                  const Text('Transmitted data: none for study content. Billing state may come from Google Play purchase events.'),
                  const SizedBox(height: 6),
                  const Text('We avoid unnecessary data collection and do not upload your study notes to our servers in this build.'),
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
                  Text('Support & Refunds', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(_responseTarget),
                  const SizedBox(height: 6),
                  const Text('Use Support Center for guided fixes, refund steps, and purchase troubleshooting.'),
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
          FilledButton.icon(
            onPressed: _startingMonitor || !_hasAllRequiredPermissions ? null : _startMonitoring,
            icon: const Icon(Icons.play_arrow),
            label: Text(_startingMonitor ? 'Starting...' : 'Start App Detection'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await NativeChannelService.stopMonitoring();
              if (!context.mounted) {
                return;
              }
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('App monitoring stopped')),
              );
            },
            icon: const Icon(Icons.stop),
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

class _OnboardingStepChip extends StatelessWidget {
  const _OnboardingStepChip({
    required this.label,
    required this.done,
  });

  final String label;
  final bool done;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(done ? Icons.check_circle : Icons.radio_button_unchecked, size: 16),
      label: Text(label),
    );
  }
}

class _TroubleshootItem extends StatelessWidget {
  const _TroubleshootItem({
    required this.title,
    required this.steps,
  });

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
            Text('Cloud sync: ${status.isSyncEnabled ? 'Enabled' : 'Optional (not configured)'}'),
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
