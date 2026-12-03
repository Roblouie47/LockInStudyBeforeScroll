import 'package:flutter/material.dart';

import '../../../core/config/app_feature_config.dart';
import '../../../core/i18n/app_strings.dart';
import '../../../core/services/ad_consent_service.dart';
import '../../../core/services/billing_service.dart';
import '../../../core/services/native_channel_service.dart';
import '../../../core/services/quiz_action_ad_service.dart';
import '../../../core/services/referral_coupon_service.dart';
import '../../../core/services/theme_mode_service.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';
import '../../../core/widgets/inline_banner_ad_slot.dart';

class DataTrustCenterScreen extends StatefulWidget {
  const DataTrustCenterScreen({super.key});

  @override
  State<DataTrustCenterScreen> createState() => _DataTrustCenterScreenState();
}

class _DataTrustCenterScreenState extends State<DataTrustCenterScreen> {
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

  Map<String, dynamic> _permissions = const {};
  BillingSnapshot? _billingSnapshot;
  bool _billingBusy = false;
  bool _referralBusy = false;
  ReferralCouponSnapshot _referralSnapshot =
      ReferralCouponService.instance.currentSnapshot;

  @override
  void initState() {
    super.initState();
    BillingService.snapshotListenable.addListener(
      _handleBillingSnapshotChanged,
    );
    ReferralCouponService.instance.snapshotListenable.addListener(
      _handleReferralSnapshotChanged,
    );
    _loadPermissions();
    _loadBilling(refresh: true);
    _loadReferralState();
  }

  @override
  void dispose() {
    BillingService.snapshotListenable.removeListener(
      _handleBillingSnapshotChanged,
    );
    ReferralCouponService.instance.snapshotListenable.removeListener(
      _handleReferralSnapshotChanged,
    );
    super.dispose();
  }

  void _handleBillingSnapshotChanged() {
    final snapshot = BillingService.currentSnapshot;
    if (!mounted || snapshot == null) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
  }

  void _handleReferralSnapshotChanged() {
    if (!mounted) {
      return;
    }
    setState(() {
      _referralSnapshot = ReferralCouponService.instance.currentSnapshot;
    });
  }

  Future<void> _loadReferralState() async {
    await ReferralCouponService.instance.initializeOnStartup();
    if (!mounted) {
      return;
    }
    setState(() {
      _referralSnapshot = ReferralCouponService.instance.currentSnapshot;
    });
  }

  Future<void> _handleReferralPrimaryAction() async {
    if (_referralBusy) {
      return;
    }
    setState(() => _referralBusy = true);
    try {
      if (!_referralSnapshot.authenticated) {
        final signedIn = await ReferralCouponService.instance
            .signInInteractive();
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              signedIn
                  ? 'Signed in. You can now share your referral link.'
                  : 'Sign-in was cancelled or failed. Please try again.',
            ),
          ),
        );
        return;
      }

      final shared = await ReferralCouponService.instance.shareReferralLink();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shared
                ? 'Referral link shared.'
                : 'Unable to open share sheet right now.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _referralBusy = false);
      }
    }
  }

  Future<void> _deleteReferralAccount() async {
    if (_referralBusy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete referral account?'),
        content: const Text(
          'Your referral profile and coupons will be deleted. Your local '
          'notes, quizzes, and Google Play purchases will stay available.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _referralBusy) return;
    setState(() => _referralBusy = true);
    var deleted = false;
    try {
      deleted = await ReferralCouponService.instance.deleteAccount();
    } catch (_) {
      // Keep the support fallback available if local cleanup fails.
    } finally {
      if (mounted) {
        setState(() => _referralBusy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              deleted
                  ? 'Referral account deleted.'
                  : 'Could not delete your account. Try again or contact support.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _openPublicLink(Uri uri) async {
    try {
      if (await NativeChannelService.openHttpsUrl(uri)) return;
    } catch (_) {
      // Leave the address selectable when no browser can open it.
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: SelectableText(uri.toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadPermissions() async {
    final result = await NativeChannelService.checkPermissions();
    if (!mounted) {
      return;
    }
    setState(() => _permissions = result);
  }

  Future<void> _loadBilling({bool refresh = false}) async {
    try {
      if (refresh) {
        await BillingService.syncOwnedPurchasesOnAppOpen(
          reason: 'trust_center_open',
          forceOwnershipQuery: true,
          forceEntitlementRefresh: true,
        );
      }
      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
      if (!mounted) {
        return;
      }
      setState(() => _billingSnapshot = snapshot);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _billingSnapshot = BillingService.currentSnapshot);
    }
  }

  Future<void> _buyRemoveAds() async {
    if (_billingBusy) {
      return;
    }

    setState(() => _billingBusy = true);
    try {
      final result = await BillingService.purchaseRemoveAds();
      if (!mounted) {
        return;
      }
      setState(() => _billingSnapshot = result.snapshot);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not start the secure purchase flow. Please try again.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _billingBusy = false);
      }
    }
  }

  Future<void> _restoreRemoveAds() async {
    if (_billingBusy) {
      return;
    }

    setState(() => _billingBusy = true);
    try {
      final result = await BillingService.restorePurchase();
      if (!mounted) {
        return;
      }
      setState(() => _billingSnapshot = result.snapshot);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Restore failed. Please verify your Play account.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _billingBusy = false);
      }
    }
  }

  Future<void> _openPermissionSettings(String key) async {
    final title = _permissionTitles[key] ?? key;
    final reason =
        _permissionReasons[key] ?? 'Required for LockIn core protection.';
    final consequence =
        _permissionIfDenied[key] ?? 'Core lock behavior will be limited.';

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

    switch (key) {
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
        return;
    }
    await _loadPermissions();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final theme = Theme.of(context);
    final themeModeService = ThemeModeService.instance;
    final screenWidth = MediaQuery.sizeOf(context).width;

    return SafeArea(
      child: Scaffold(
        appBar: AppBar(title: Text(t.tr('trustCenter'))),
        body: ListView(
          padding: EdgeInsets.zero,
          children: [
            AppPageFrame(
              padding: EdgeInsets.fromLTRB(
                AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth),
                AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth) + 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const InlineBannerAdSlot(
                    placement: BannerAdPlacement.trustTop,
                  ),
                  _buildSectionCard(
                    context,
                    title: 'Remove Ads (Google Play)',
                    subtitle:
                        'One-time purchase at PHP 99 to skip quiz-action rewarded ads.',
                    child: _buildRemoveAdsSection(context),
                  ),
                  const SizedBox(height: 12),
                  if (ReferralCouponService.instance.isAvailable) ...[
                    _buildSectionCard(
                      context,
                      title: 'Share with Friends',
                      subtitle:
                          'Invite friends and both earn 2 coupons for eligible referrals.',
                      child: _buildReferralSection(context),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _buildSectionCard(
                    context,
                    title: 'Appearance',
                    subtitle: 'Choose the look you want across the app.',
                    child: SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      value: themeModeService.isDarkMode,
                      onChanged: (value) {
                        themeModeService.setDarkMode(value);
                      },
                      title: const Text('Dark mode'),
                      subtitle: const Text(
                        'Use a darker theme across the app.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildSectionCard(
                    context,
                    title: 'Privacy, Legal, and Support',
                    subtitle: 'Clear disclosures with no hidden policies.',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Privacy policy and data disclosure',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'LockIn keeps study notes and quizzes on your device. Optional '
                          'online features send account, purchase, support, or sync data '
                          'as described in the privacy policy.',
                        ),
                        if (AppFeatureConfig.parsePublicHttpsUrl(
                              AppFeatureConfig.privacyPolicyUrl,
                            )
                            case final Uri privacyUrl)
                          TextButton(
                            onPressed: () => _openPublicLink(privacyUrl),
                            child: const Text('Open privacy policy'),
                          ),
                        TextButton(
                          onPressed: () async {
                            final shown =
                                await AdConsentService.showPrivacyOptions();
                            if (shown || !context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Ad privacy options are currently unavailable.',
                                ),
                              ),
                            );
                          },
                          child: const Text('Ad privacy options'),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Terms and monetization',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Create Quiz and Generate Quiz may ask you to watch a '
                          'rewarded ad. Remove Ads skips rewarded ad prompts. '
                          'Eligible users can also apply referral coupons.',
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Ad behavior and blocking',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'LockIn may show banners, sponsored cards in quizzes '
                          'opened inside LockIn, and rewarded ads for quiz creation '
                          'or generation. Protected-app quizzes contain no ads.',
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Support channel',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text('Email: ${QuizActionAdService.supportEmail}'),
                        Text(QuizActionAdService.supportResponseSla),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildSectionCard(
                    context,
                    title: 'Why this permission?',
                    subtitle:
                        'What each permission does and what happens if it is off.',
                    child: Column(
                      children: [
                        _permissionRow(
                          title: 'Usage Access',
                          keyName: 'usageStats',
                          status: _permissions['usageStats'] == true,
                          why:
                              'Detects the foreground app so lock rules trigger at the right time.',
                          ifDenied: 'Lock triggers may miss launches.',
                        ),
                        _permissionRow(
                          title: 'Display over other apps',
                          keyName: 'overlay',
                          status: _permissions['overlay'] == true,
                          why:
                              'Shows the quiz gate on top of distracting apps.',
                          ifDenied:
                              'The lock screen cannot be shown immediately.',
                        ),
                        _permissionRow(
                          title: 'Accessibility Service',
                          keyName: 'accessibility',
                          status: _permissions['accessibility'] == true,
                          why:
                              'Backup detection for devices where usage events are delayed.',
                          ifDenied: 'Reliability drops on some devices.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRemoveAdsSection(BuildContext context) {
    final snapshot = _billingSnapshot;
    final theme = Theme.of(context);

    if (snapshot == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Checking secure billing status...'),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _billingBusy ? null : () => _loadBilling(refresh: true),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Refresh billing status'),
          ),
        ],
      );
    }

    final isActive = snapshot.adFreeActive;
    final priceLabel = snapshot.priceLabel ?? 'PHP 99.00';
    final statusLabel = isActive ? 'Active' : 'Not active';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Chip(label: Text('Status: $statusLabel')),
            Chip(label: Text('Price: $priceLabel')),
          ],
        ),
        const SizedBox(height: 10),
        Text(snapshot.statusMessage),
        if (snapshot.lastVerifiedAt != null) ...[
          const SizedBox(height: 8),
          Text(
            'Last verified: ${snapshot.lastVerifiedAt!.toLocal().toString().split('.').first}',
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 10),
        AppAdaptiveButtonGroup(
          children: [
            FilledButton.icon(
              onPressed: (_billingBusy || isActive) ? null : _buyRemoveAds,
              icon: const Icon(Icons.workspace_premium_rounded),
              label: Text(
                _billingBusy
                    ? 'Processing...'
                    : (isActive
                          ? 'Remove Ads active'
                          : 'Buy Remove Ads ($priceLabel)'),
              ),
            ),
            OutlinedButton.icon(
              onPressed: _billingBusy ? null : _restoreRemoveAds,
              icon: const Icon(Icons.restore_rounded),
              label: const Text('Restore Purchases'),
            ),
            TextButton.icon(
              onPressed: _billingBusy
                  ? null
                  : () => _loadBilling(refresh: true),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Refresh status'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text('Support: ${BillingService.supportEmail()}'),
        Text(BillingService.supportResponseSla()),
      ],
    );
  }

  Widget _buildReferralSection(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = _referralSnapshot;
    final couponBalance = snapshot.couponBalance;
    final plural = couponBalance == 1 ? '' : 's';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Chip(label: Text('Coupons: $couponBalance')),
            Chip(label: Text('Successful referrals: ${snapshot.successfulReferrals}')),
            Chip(label: Text('Invites: ${snapshot.invites}')),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Reward per successful eligible referral: You +2 coupons, your friend +2 coupons. You currently have $couponBalance coupon$plural. Coupons can be used before ad gates in Create Quiz Step 1 and Generate Quiz Step 4.',
          style: theme.textTheme.bodyMedium,
        ),
        if (snapshot.authenticated &&
            snapshot.referralCode != null &&
            snapshot.referralCode!.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Referral code: ${snapshot.referralCode}',
            style: theme.textTheme.titleSmall,
          ),
        ],
        if (snapshot.authenticated &&
            snapshot.referralLink != null &&
            snapshot.referralLink!.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          SelectableText(
            snapshot.referralLink!,
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (snapshot.pendingReferralCode != null &&
            snapshot.pendingReferralCode!.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Pending referral code: ${snapshot.pendingReferralCode}',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (snapshot.lastError != null && snapshot.lastError!.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              snapshot.lastError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: 12),
        AppAdaptiveButtonGroup(
          children: [
            FilledButton.icon(
              onPressed: _referralBusy ? null : _handleReferralPrimaryAction,
              icon: Icon(
                snapshot.authenticated
                    ? Icons.share_rounded
                    : Icons.login_rounded,
              ),
              label: Text(
                _referralBusy
                    ? 'Please wait...'
                    : (snapshot.authenticated
                          ? 'Share referral link'
                          : 'Sign in with Google'),
              ),
            ),
            TextButton.icon(
              onPressed: _referralBusy
                  ? null
                  : () => _loadReferralState(),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Refresh'),
            ),
            if (snapshot.authenticated)
              TextButton(
                onPressed: _referralBusy ? null : _deleteReferralAccount,
                child: const Text('Delete referral account'),
              ),
            if (AppFeatureConfig.parsePublicHttpsUrl(
                  AppFeatureConfig.accountDeletionUrl,
                )
                case final Uri deletionUrl)
              TextButton(
                onPressed: () => _openPublicLink(deletionUrl),
                child: const Text('Account deletion help'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(subtitle, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _permissionRow({
    required String title,
    required String keyName,
    required bool status,
    required String why,
    required String ifDenied,
  }) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.72),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            const SizedBox(height: 6),
            Text('Why: $why\nIf denied: $ifDenied'),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: () => _openPermissionSettings(keyName),
                icon: Icon(
                  status ? Icons.verified_rounded : Icons.build_rounded,
                ),
                label: Text(status ? 'Enabled' : 'Fix'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
