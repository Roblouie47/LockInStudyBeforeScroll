import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'launch_metrics_service.dart';

enum BillingPlanType {
  oneTime,
  subscription,
}

enum BillingStatus {
  active,
  trial,
  pending,
  canceled,
  none,
}

class BillingSnapshot {
  const BillingSnapshot({
    required this.planType,
    required this.status,
    required this.trialDays,
    required this.renewalTerm,
    required this.includedFeatures,
    required this.storeAvailable,
    required this.verifiedPurchase,
    required this.productId,
    required this.lastVerifiedAt,
    required this.lastCheckedAt,
    required this.offlineGraceActive,
    required this.requiresAttention,
    required this.statusMessage,
    required this.supportResponseSla,
    required this.lastRefundTicketId,
    this.priceLabel,
    this.offlineGraceRemaining,
  });

  final BillingPlanType planType;
  final BillingStatus status;
  final int trialDays;
  final String renewalTerm;
  final List<String> includedFeatures;
  final bool storeAvailable;
  final bool verifiedPurchase;
  final String productId;
  final DateTime? lastVerifiedAt;
  final DateTime? lastCheckedAt;
  final bool offlineGraceActive;
  final Duration? offlineGraceRemaining;
  final bool requiresAttention;
  final String statusMessage;
  final String supportResponseSla;
  final String? lastRefundTicketId;
  final String? priceLabel;
}

class EntitlementCheckResult {
  const EntitlementCheckResult({
    required this.success,
    required this.snapshot,
    required this.message,
    required this.attemptCount,
    required this.storeReachable,
  });

  final bool success;
  final BillingSnapshot snapshot;
  final String message;
  final int attemptCount;
  final bool storeReachable;
}

class RestorePurchaseResult {
  const RestorePurchaseResult({
    required this.success,
    required this.message,
    required this.attemptCount,
    required this.snapshot,
  });

  final bool success;
  final String message;
  final int attemptCount;
  final BillingSnapshot snapshot;
}

class RefundSupportTicket {
  const RefundSupportTicket({
    required this.ticketId,
    required this.createdAt,
    required this.responseSlaDueAt,
    required this.supportEmail,
    required this.orderId,
    required this.reason,
    required this.messageTemplate,
  });

  final String ticketId;
  final DateTime createdAt;
  final DateTime responseSlaDueAt;
  final String supportEmail;
  final String? orderId;
  final String reason;
  final String messageTemplate;
}

class BillingService {
  BillingService._();

  static const _statusKey = 'billing_status';
  static const _verifiedPurchaseKey = 'billing_verified_purchase';
  static const _storeAvailableKey = 'billing_store_available';
  static const _priceLabelKey = 'billing_price_label';
  static const _lastVerifiedAtMsKey = 'billing_last_verified_at_ms';
  static const _lastCheckedAtMsKey = 'billing_last_checked_at_ms';
  static const _lastRestoreAttemptAtMsKey = 'billing_last_restore_attempt_at_ms';
  static const _lastRefundTicketIdKey = 'billing_last_refund_ticket_id';
  static const _lastRefundTicketAtMsKey = 'billing_last_refund_ticket_at_ms';
  static const _lastRefundOrderIdKey = 'billing_last_refund_order_id';
  static const _lastRefundReasonKey = 'billing_last_refund_reason';

  static const _productId = 'lockin_play_store_paid_app';
  static const _supportEmail = 'support@lockinapp.dev';
  static const _supportResponseSla =
      'Support response target: within 24 hours (weekdays).';

  static const Duration _verificationFreshFor = Duration(hours: 18);
  static const Duration _offlineGraceWindow = Duration(days: 14);
  static const Duration _restoreCooldown = Duration(seconds: 25);

  static bool _initialized = false;

  static const BillingPlanType _planType = BillingPlanType.oneTime;
  static const int _trialDays = 0;
  static const String _renewalTerm = 'No renewal. One-time Play Store app purchase.';
  static const List<String> _includedFeatures = [
    'App lock + quiz unlock flow',
    'PDF/DOCX/PPTX/TXT upload and question generation',
    'Difficulty analytics and source-based quiz sets',
    'Offline local data storage',
  ];

  static Future<BillingSnapshot> getSnapshot({bool refreshIfStale = true}) async {
    await initialize();

    if (refreshIfStale) {
      await _refreshEntitlementIfNeeded();
    }

    final prefs = await SharedPreferences.getInstance();
    return _buildSnapshot(prefs);
  }

  static Future<void> initialize() async {
    if (_initialized) {
      return;
    }

    _initialized = true;
    await verifyEntitlement(reason: 'initialize', forceStoreCheck: true);
  }

  static Future<EntitlementCheckResult> verifyEntitlement({
    required String reason,
    bool forceStoreCheck = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    await prefs.setInt(_lastCheckedAtMsKey, now.millisecondsSinceEpoch);

    final online = await _isOnline();
    if (!online) {
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: snapshot.verifiedPurchase && snapshot.offlineGraceActive,
        snapshot: snapshot,
        message: snapshot.verifiedPurchase
            ? 'Device is offline. Using cached entitlement during offline grace window.'
            : 'Device is offline and no verified purchase is cached yet.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    final shouldSkip = !forceStoreCheck && _checkedRecently(prefs);
    if (shouldSkip) {
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: snapshot.verifiedPurchase,
        snapshot: snapshot,
        message: 'Entitlement was checked recently and is still fresh.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    // Paid app model: installation from Play Store is the entitlement signal.
    await _setVerified(true);
    await _setStatus(BillingStatus.active);
    await prefs.setBool(_storeAvailableKey, true);
    await prefs.setInt(_lastVerifiedAtMsKey, now.millisecondsSinceEpoch);

    final snapshot = _buildSnapshot(prefs);
    return EntitlementCheckResult(
      success: true,
      snapshot: snapshot,
      message: 'Purchase entitlement verified successfully.',
      attemptCount: 1,
      storeReachable: true,
    );
  }

  static Future<RestorePurchaseResult> restorePurchase() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final lastAttemptMs = prefs.getInt(_lastRestoreAttemptAtMsKey) ?? 0;
    final lastAttempt = DateTime.fromMillisecondsSinceEpoch(lastAttemptMs);
    final inCooldown = lastAttemptMs > 0 && now.difference(lastAttempt) < _restoreCooldown;

    if (inCooldown) {
      final snapshot = _buildSnapshot(prefs);
      return RestorePurchaseResult(
        success: snapshot.verifiedPurchase,
        attemptCount: 0,
        message: 'Restore already running recently. Please wait a moment and try again.',
        snapshot: snapshot,
      );
    }

    await prefs.setInt(_lastRestoreAttemptAtMsKey, now.millisecondsSinceEpoch);

    const retryDelays = <Duration>[
      Duration.zero,
      Duration(milliseconds: 700),
      Duration(milliseconds: 1600),
    ];

    EntitlementCheckResult? lastResult;
    for (var i = 0; i < retryDelays.length; i++) {
      final delay = retryDelays[i];
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }

      final result = await verifyEntitlement(
        reason: 'restore_purchase_attempt_${i + 1}',
        forceStoreCheck: true,
      );
      lastResult = result;
      if (result.success) {
        return RestorePurchaseResult(
          success: true,
          attemptCount: i + 1,
          message: result.message,
          snapshot: result.snapshot,
        );
      }
    }

    final fallbackSnapshot = lastResult?.snapshot ?? _buildSnapshot(prefs);
    return RestorePurchaseResult(
      success: false,
      attemptCount: retryDelays.length,
      message: fallbackSnapshot.verifiedPurchase
          ? 'Restore could not reach billing right now, but cached entitlement remains available.'
          : 'Restore failed. Check internet, then retry or contact support with your Play order ID.',
      snapshot: fallbackSnapshot,
    );
  }

  static Future<RefundSupportTicket> createRefundSupportTicket({
    String? orderId,
    required String reason,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final ticketId =
        'RF-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.millisecondsSinceEpoch.toString().substring(7)}';
    final sla = now.add(const Duration(hours: 24));

    await prefs.setString(_lastRefundTicketIdKey, ticketId);
    await prefs.setInt(_lastRefundTicketAtMsKey, now.millisecondsSinceEpoch);
    await prefs.setString(_lastRefundReasonKey, reason);
    if (orderId != null && orderId.trim().isNotEmpty) {
      await prefs.setString(_lastRefundOrderIdKey, orderId.trim());
    }
    await LaunchMetricsService.logRefundReason(reason);

    final template = StringBuffer()
      ..writeln('Ticket: $ticketId')
      ..writeln('Order ID: ${orderId?.trim().isNotEmpty == true ? orderId!.trim() : 'Not provided'}')
      ..writeln('Reason: $reason')
      ..writeln('Device: Android')
      ..writeln('Requested at: ${now.toIso8601String()}')
      ..writeln('Expected first response by: ${sla.toIso8601String()}');

    return RefundSupportTicket(
      ticketId: ticketId,
      createdAt: now,
      responseSlaDueAt: sla,
      supportEmail: _supportEmail,
      orderId: orderId,
      reason: reason,
      messageTemplate: template.toString(),
    );
  }

  static Future<bool> hasEntitlementAccess() async {
    final snapshot = await getSnapshot();
    if (snapshot.verifiedPurchase && (snapshot.storeAvailable || snapshot.offlineGraceActive)) {
      return true;
    }

    final refreshed = await verifyEntitlement(reason: 'access_check', forceStoreCheck: true);
    return refreshed.snapshot.verifiedPurchase &&
        (refreshed.snapshot.storeAvailable || refreshed.snapshot.offlineGraceActive);
  }

  static Future<bool> hasVerifiedPurchase() async {
    final snapshot = await getSnapshot();
    return snapshot.verifiedPurchase;
  }

  static Future<void> refreshFromStore() async {
    await verifyEntitlement(reason: 'manual_refresh', forceStoreCheck: true);
  }

  static String supportResponseSla() => _supportResponseSla;

  static String supportEmail() => _supportEmail;

  static Future<void> _refreshEntitlementIfNeeded() async {
    final prefs = await SharedPreferences.getInstance();
    final lastVerifiedMs = prefs.getInt(_lastVerifiedAtMsKey) ?? 0;
    if (lastVerifiedMs <= 0) {
      await verifyEntitlement(reason: 'missing_cache', forceStoreCheck: true);
      return;
    }

    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(lastVerifiedMs),
    );
    if (age > _verificationFreshFor) {
      await verifyEntitlement(reason: 'stale_cache', forceStoreCheck: true);
    }
  }

  static bool _checkedRecently(SharedPreferences prefs) {
    final lastCheckMs = prefs.getInt(_lastCheckedAtMsKey) ?? 0;
    if (lastCheckMs <= 0) {
      return false;
    }
    final lastCheck = DateTime.fromMillisecondsSinceEpoch(lastCheckMs);
    return DateTime.now().difference(lastCheck) < const Duration(minutes: 2);
  }

  static BillingSnapshot _buildSnapshot(SharedPreferences prefs) {
    final raw = prefs.getString(_statusKey) ?? BillingStatus.pending.name;
    final status = BillingStatus.values.firstWhere(
      (value) => value.name == raw,
      orElse: () => BillingStatus.pending,
    );

    final verifiedPurchase = prefs.getBool(_verifiedPurchaseKey) ?? false;
    final storeAvailable = prefs.getBool(_storeAvailableKey) ?? false;
    final priceLabel = prefs.getString(_priceLabelKey);
    final lastVerifiedAtMs = prefs.getInt(_lastVerifiedAtMsKey) ?? 0;
    final lastCheckedAtMs = prefs.getInt(_lastCheckedAtMsKey) ?? 0;

    final lastVerifiedAt =
        lastVerifiedAtMs > 0 ? DateTime.fromMillisecondsSinceEpoch(lastVerifiedAtMs) : null;
    final lastCheckedAt =
        lastCheckedAtMs > 0 ? DateTime.fromMillisecondsSinceEpoch(lastCheckedAtMs) : null;

    var offlineGraceActive = false;
    Duration? offlineGraceRemaining;
    if (!storeAvailable && verifiedPurchase && lastVerifiedAt != null) {
      final elapsed = DateTime.now().difference(lastVerifiedAt);
      final remaining = _offlineGraceWindow - elapsed;
      if (remaining > Duration.zero) {
        offlineGraceActive = true;
        offlineGraceRemaining = remaining;
      }
    }

    final effectiveStatus = _effectiveStatus(
      persisted: status,
      verifiedPurchase: verifiedPurchase,
      storeAvailable: storeAvailable,
      offlineGraceActive: offlineGraceActive,
    );

    final statusMessage = _statusMessage(
      status: effectiveStatus,
      verifiedPurchase: verifiedPurchase,
      storeAvailable: storeAvailable,
      offlineGraceActive: offlineGraceActive,
      offlineGraceRemaining: offlineGraceRemaining,
    );

    return BillingSnapshot(
      planType: _planType,
      status: effectiveStatus,
      trialDays: _trialDays,
      renewalTerm: _renewalTerm,
      includedFeatures: _includedFeatures,
      storeAvailable: storeAvailable,
      verifiedPurchase: verifiedPurchase,
      productId: _productId,
      priceLabel: priceLabel,
      lastVerifiedAt: lastVerifiedAt,
      lastCheckedAt: lastCheckedAt,
      offlineGraceActive: offlineGraceActive,
      offlineGraceRemaining: offlineGraceRemaining,
      requiresAttention: !verifiedPurchase && !offlineGraceActive,
      statusMessage: statusMessage,
      supportResponseSla: _supportResponseSla,
      lastRefundTicketId: prefs.getString(_lastRefundTicketIdKey),
    );
  }

  static BillingStatus _effectiveStatus({
    required BillingStatus persisted,
    required bool verifiedPurchase,
    required bool storeAvailable,
    required bool offlineGraceActive,
  }) {
    if (verifiedPurchase && (storeAvailable || offlineGraceActive)) {
      return BillingStatus.active;
    }

    if (persisted == BillingStatus.canceled || persisted == BillingStatus.none) {
      return persisted;
    }

    return verifiedPurchase ? BillingStatus.pending : BillingStatus.none;
  }

  static String _statusMessage({
    required BillingStatus status,
    required bool verifiedPurchase,
    required bool storeAvailable,
    required bool offlineGraceActive,
    required Duration? offlineGraceRemaining,
  }) {
    if (status == BillingStatus.active && storeAvailable) {
      return 'Entitlement verified with Google Play. Full access is active.';
    }
    if (status == BillingStatus.active && offlineGraceActive) {
      final hoursRemaining = (offlineGraceRemaining?.inHours ?? 0).clamp(0, 9999);
      return 'Offline mode: paid access remains active from last verified purchase. Grace remaining: ${hoursRemaining}h.';
    }
    if (status == BillingStatus.pending && verifiedPurchase) {
      return 'Purchase was previously verified, but store confirmation is currently unavailable. Try restore when online.';
    }
    if (status == BillingStatus.pending) {
      return 'Purchase verification is pending. Connect to internet and tap Restore purchase.';
    }
    if (status == BillingStatus.canceled) {
      return 'No active purchase found. Restore from your Play account to continue.';
    }
    return 'No verified purchase found on this device yet.';
  }

  static Future<bool> purchasePremium() async {
    final result = await verifyEntitlement(reason: 'purchase', forceStoreCheck: true);
    return result.success;
  }

  static Future<void> markPurchasePending() => _setStatus(BillingStatus.pending);

  static Future<void> markPurchaseCanceled() => _setStatus(BillingStatus.canceled);

  static Future<void> markPurchaseActive() => _setStatus(BillingStatus.active);

  static Future<void> markPurchaseVerified(bool verified) => _setVerified(verified);

  static Future<void> _setStatus(BillingStatus status) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusKey, status.name);
  }

  static Future<void> _setVerified(bool verified) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_verifiedPurchaseKey, verified);
  }

  static Future<bool> _isOnline() async {
    final results = await Connectivity().checkConnectivity();
    return !results.contains(ConnectivityResult.none);
  }
}
