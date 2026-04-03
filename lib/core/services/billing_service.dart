import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'launch_metrics_service.dart';
import 'native_channel_service.dart';
import 'operational_event_service.dart';

enum BillingPlanType { oneTime, subscription }

enum BillingStatus { active, trial, pending, canceled, none }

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

  bool get adFreeActive => verifiedPurchase;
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

class PurchasePremiumResult {
  const PurchasePremiumResult({
    required this.success,
    required this.message,
    required this.snapshot,
  });

  final bool success;
  final String message;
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
  static const _lastPurchaseTokenKey = 'billing_last_purchase_token';
  static const _lastOrderIdKey = 'billing_last_order_id';
  static const _lastRefundTicketIdKey = 'billing_last_refund_ticket_id';
  static const _lastRefundTicketAtMsKey = 'billing_last_refund_ticket_at_ms';
  static const _lastRefundOrderIdKey = 'billing_last_refund_order_id';
  static const _lastRefundReasonKey = 'billing_last_refund_reason';

  static const _secureProofPayloadKey = 'billing_secure_proof_payload';
  static const _secureProofSignatureKey = 'billing_secure_proof_signature';
  static const _androidPackageName = 'com.lockin.app';

  static const _productId = String.fromEnvironment(
    'REMOVE_ADS_PRODUCT_ID',
    defaultValue: 'remove_ads_99_php',
  );
  static const _defaultPriceLabel = 'PHP 99.00';

  static const _backendBaseUrl = String.fromEnvironment(
    'BILLING_BACKEND_BASE_URL',
    defaultValue: '',
  );
  static const _backendApiKey = String.fromEnvironment(
    'BILLING_BACKEND_API_KEY',
    defaultValue: '',
  );
  static const _backendSigningPublicKeyB64 = String.fromEnvironment(
    'BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64',
    defaultValue: '',
  );
  static const int _playIntegrityCloudProjectNumber = int.fromEnvironment(
    'PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER',
    defaultValue: 0,
  );

  static const _supportEmail = 'support@lockinapp.dev';
  static const _supportResponseSla =
      'Support response target: within 24 hours (weekdays).';
  static const _verifyEndpointPath = '/v1/billing/google-play/verify-remove-ads';

  static const Duration _verificationFreshFor = Duration(hours: 6);
  static const Duration _offlineGraceWindow = Duration(days: 7);
  static const Duration _restoreCooldown = Duration(seconds: 25);
  static const Duration _proofClockSkewAllowance = Duration(minutes: 5);

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _processingPurchaseUpdate = false;
  static bool _syncingProofState = false;

  static StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  static final InAppPurchase _inAppPurchase = InAppPurchase.instance;
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static ProductDetails? _cachedProductDetails;
  static Completer<PurchasePremiumResult>? _purchaseCompleter;
  static Completer<RestorePurchaseResult>? _restoreCompleter;

  static const BillingPlanType _planType = BillingPlanType.oneTime;
  static const int _trialDays = 0;
  static const String _renewalTerm =
      'No renewal. One-time Remove Ads Google Play purchase.';
  static const List<String> _includedFeatures = [
    'No rewarded ads before Create Quiz',
    'No rewarded ads before Generate Quiz',
    'All current quiz and statistics features',
  ];

  static Future<BillingSnapshot> getSnapshot({bool refreshIfStale = true}) async {
    await initialize();
    await _synchronizeEntitlementFromSecureProof();

    if (refreshIfStale) {
      await _refreshEntitlementIfNeeded();
    }

    final prefs = await SharedPreferences.getInstance();
    return _buildSnapshot(prefs);
  }

  static Future<void> initialize() async {
    if (_initialized || _initializing) {
      return;
    }

    if (!Platform.isAndroid) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_storeAvailableKey, false);
      _initialized = true;
      return;
    }

    _initializing = true;
    try {
      _purchaseSubscription ??= _inAppPurchase.purchaseStream.listen(
        (purchases) {
          unawaited(_handlePurchaseUpdates(purchases));
        },
        onError: (_) {
          unawaited(
            OperationalEventService.logEvent('billing_purchase_stream_error'),
          );
        },
      );

      await _refreshProductDetails(force: true);
      await verifyEntitlement(reason: 'initialize', forceStoreCheck: false);
      _initialized = true;
    } finally {
      _initializing = false;
    }
  }

  static Future<EntitlementCheckResult> verifyEntitlement({
    required String reason,
    bool forceStoreCheck = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await _synchronizeEntitlementFromSecureProof(prefs: prefs);

    final now = DateTime.now();
    await prefs.setInt(_lastCheckedAtMsKey, now.millisecondsSinceEpoch);

    final securityReady = _isSecurityConfigurationValid();
    if (!securityReady) {
      await _setStatus(BillingStatus.none);
      await _setVerified(false);
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message:
            'Remove Ads is not configured for this build yet. Contact support.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    if (!Platform.isAndroid) {
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message: 'Google Play purchases are available only on Android.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    if (!forceStoreCheck && _checkedRecently(prefs)) {
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: snapshot.verifiedPurchase,
        snapshot: snapshot,
        message: 'Entitlement was checked recently and is still fresh.',
        attemptCount: 1,
        storeReachable: snapshot.storeAvailable,
      );
    }

    final online = await _isOnline();
    if (!online) {
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: snapshot.verifiedPurchase && snapshot.offlineGraceActive,
        snapshot: snapshot,
        message: snapshot.verifiedPurchase
            ? 'Offline mode is using your last verified Remove Ads entitlement.'
            : 'No internet connection. Connect to verify your Remove Ads purchase.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    final storeAvailable = await _inAppPurchase.isAvailable();
    await prefs.setBool(_storeAvailableKey, storeAvailable);
    if (!storeAvailable) {
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: snapshot.verifiedPurchase && snapshot.offlineGraceActive,
        snapshot: snapshot,
        message:
            'Google Play Billing is unavailable right now. Please try again shortly.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    await _refreshProductDetails(force: true);

    final purchaseToken = prefs.getString(_lastPurchaseTokenKey)?.trim() ?? '';
    if (purchaseToken.isEmpty) {
      await _setVerified(false);
      await _setStatus(BillingStatus.none);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message:
            'No Remove Ads purchase was found yet. Buy Remove Ads or restore your purchase.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    final verification = await _verifyTokenWithBackend(
      purchaseToken: purchaseToken,
      orderId: prefs.getString(_lastOrderIdKey),
      reason: reason,
      purchaseTimeMs: null,
    );

    if (!verification.success) {
      await _setStatus(BillingStatus.pending);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: snapshot.verifiedPurchase && snapshot.offlineGraceActive,
        snapshot: snapshot,
        message: verification.message,
        attemptCount: 1,
        storeReachable: true,
      );
    }

    final proofPayloadB64 = verification.proofPayloadB64;
    final proofSignatureB64 = verification.proofSignatureB64;
    if (proofPayloadB64 == null || proofSignatureB64 == null) {
      await _setStatus(BillingStatus.pending);
      await _setVerified(false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message:
            'Secure entitlement proof is incomplete. Please retry or restore purchase.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    await _applyVerifiedEntitlement(
      proofPayloadB64: proofPayloadB64,
      proofSignatureB64: proofSignatureB64,
    );

    final snapshot = _buildSnapshot(prefs);
    return EntitlementCheckResult(
      success: true,
      snapshot: snapshot,
      message: 'Remove Ads entitlement verified successfully.',
      attemptCount: 1,
      storeReachable: true,
    );
  }

  static Future<PurchasePremiumResult> purchaseRemoveAds() async {
    await initialize();

    final current = await getSnapshot(refreshIfStale: true);
    if (current.verifiedPurchase) {
      return PurchasePremiumResult(
        success: true,
        message: 'Remove Ads is already active for your account.',
        snapshot: current,
      );
    }

    if (_purchaseCompleter != null) {
      return PurchasePremiumResult(
        success: false,
        message: 'A purchase is already in progress. Please wait.',
        snapshot: current,
      );
    }

    if (!_isSecurityConfigurationValid()) {
      return PurchasePremiumResult(
        success: false,
        message:
            'Secure purchase verification is not configured for this build.',
        snapshot: current,
      );
    }

    final storeAvailable = await _inAppPurchase.isAvailable();
    if (!storeAvailable) {
      return PurchasePremiumResult(
        success: false,
        message:
            'Google Play Billing is unavailable. Check your Play Store connection and try again.',
        snapshot: current,
      );
    }

    await _refreshProductDetails(force: true);
    final product = _cachedProductDetails;
    if (product == null) {
      return PurchasePremiumResult(
        success: false,
        message:
            'Remove Ads product is unavailable right now. Please try again shortly.',
        snapshot: await getSnapshot(refreshIfStale: false),
      );
    }

    _purchaseCompleter = Completer<PurchasePremiumResult>();
    await _setStatus(BillingStatus.pending);

    final started = await _inAppPurchase.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: product),
    );

    if (!started) {
      _purchaseCompleter = null;
      await _setStatus(BillingStatus.none);
      return PurchasePremiumResult(
        success: false,
        message: 'Could not open Google Play purchase flow. Please try again.',
        snapshot: await getSnapshot(refreshIfStale: false),
      );
    }

    try {
      return await _purchaseCompleter!.future.timeout(
        const Duration(minutes: 2),
        onTimeout: () async {
          _purchaseCompleter = null;
          final snapshot = await getSnapshot(refreshIfStale: true);
          return PurchasePremiumResult(
            success: snapshot.verifiedPurchase,
            message: snapshot.verifiedPurchase
                ? 'Remove Ads is active.'
                : 'Purchase verification timed out. Please tap Restore purchase.',
            snapshot: snapshot,
          );
        },
      );
    } finally {
      _purchaseCompleter = null;
    }
  }

  static Future<bool> purchasePremium() async {
    final result = await purchaseRemoveAds();
    return result.success;
  }

  static Future<RestorePurchaseResult> restorePurchase() async {
    await initialize();

    if (_restoreCompleter != null) {
      final snapshot = await getSnapshot(refreshIfStale: false);
      return RestorePurchaseResult(
        success: snapshot.verifiedPurchase,
        message: 'Restore is already running. Please wait.',
        attemptCount: 0,
        snapshot: snapshot,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final lastRestoreAtMs = prefs.getInt(_lastRestoreAttemptAtMsKey) ?? 0;
    if (lastRestoreAtMs > 0 &&
        now.difference(DateTime.fromMillisecondsSinceEpoch(lastRestoreAtMs)) <
            _restoreCooldown) {
      final snapshot = await getSnapshot(refreshIfStale: false);
      return RestorePurchaseResult(
        success: snapshot.verifiedPurchase,
        message: 'Please wait a moment before trying restore again.',
        attemptCount: 0,
        snapshot: snapshot,
      );
    }

    await prefs.setInt(_lastRestoreAttemptAtMsKey, now.millisecondsSinceEpoch);

    _restoreCompleter = Completer<RestorePurchaseResult>();

    try {
      await _inAppPurchase.restorePurchases();
    } catch (_) {
      _restoreCompleter = null;
      final refreshed = await verifyEntitlement(
        reason: 'restore_exception',
        forceStoreCheck: true,
      );
      return RestorePurchaseResult(
        success: refreshed.success,
        message: refreshed.message,
        attemptCount: 1,
        snapshot: refreshed.snapshot,
      );
    }

    try {
      return await _restoreCompleter!.future.timeout(
        const Duration(seconds: 35),
        onTimeout: () async {
          _restoreCompleter = null;
          final refreshed = await verifyEntitlement(
            reason: 'restore_timeout',
            forceStoreCheck: true,
          );
          return RestorePurchaseResult(
            success: refreshed.success,
            message: refreshed.success
                ? 'Restore completed and Remove Ads is active.'
                : 'No valid Remove Ads purchase was restored yet.',
            attemptCount: 1,
            snapshot: refreshed.snapshot,
          );
        },
      );
    } finally {
      _restoreCompleter = null;
    }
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

  static Future<bool> hasEntitlementAccess({bool forceRefresh = false}) async {
    await initialize();
    final refreshed = await verifyEntitlement(
      reason: 'access_check',
      forceStoreCheck: forceRefresh,
    );
    return refreshed.snapshot.verifiedPurchase &&
        (refreshed.snapshot.storeAvailable ||
            refreshed.snapshot.offlineGraceActive);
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
      await verifyEntitlement(reason: 'missing_cache', forceStoreCheck: false);
      return;
    }

    final age =
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(lastVerifiedMs));
    if (age > _verificationFreshFor) {
      await verifyEntitlement(reason: 'stale_cache', forceStoreCheck: false);
    }
  }

  static Future<void> _handlePurchaseUpdates(
    List<PurchaseDetails> purchaseDetailsList,
  ) async {
    if (_processingPurchaseUpdate) {
      return;
    }
    _processingPurchaseUpdate = true;

    try {
      var handledAnyRelevant = false;
      for (final purchase in purchaseDetailsList) {
        if (purchase.productID != _productId) {
          continue;
        }
        handledAnyRelevant = true;

        await _persistPurchaseEvidence(purchase);

        final status = purchase.status;
        if (status == PurchaseStatus.pending) {
          await _setStatus(BillingStatus.pending);
          if (purchase.pendingCompletePurchase) {
            await _inAppPurchase.completePurchase(purchase);
          }
          continue;
        }

        if (status == PurchaseStatus.error) {
          await _setStatus(BillingStatus.none);
          await _setVerified(false);
          if (_purchaseCompleter != null && !_purchaseCompleter!.isCompleted) {
            _purchaseCompleter!.complete(
              PurchasePremiumResult(
                success: false,
                message:
                    'Purchase did not complete. No charge was applied. Please try again.',
                snapshot: await getSnapshot(refreshIfStale: false),
              ),
            );
          }
          if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
            _restoreCompleter!.complete(
              RestorePurchaseResult(
                success: false,
                message:
                    'Restore failed. Please verify your Google Play account and retry.',
                attemptCount: 1,
                snapshot: await getSnapshot(refreshIfStale: false),
              ),
            );
          }
          if (purchase.pendingCompletePurchase) {
            await _inAppPurchase.completePurchase(purchase);
          }
          continue;
        }

        if (status == PurchaseStatus.purchased ||
            status == PurchaseStatus.restored) {
          final verification = await _verifyTokenWithBackend(
            purchaseToken: purchase.verificationData.serverVerificationData,
            orderId: purchase.purchaseID,
            reason: 'purchase_update_${status.name}',
            purchaseTimeMs: purchase.transactionDate,
          );

          if (verification.success) {
            final proofPayloadB64 = verification.proofPayloadB64;
            final proofSignatureB64 = verification.proofSignatureB64;
            if (proofPayloadB64 == null || proofSignatureB64 == null) {
              await _setStatus(BillingStatus.pending);
              await _setVerified(false);
              await OperationalEventService.logEvent(
                'billing_verification_failed',
                fields: {
                  'reason': 'missing_proof_material_after_success_response',
                },
              );
              if (_purchaseCompleter != null && !_purchaseCompleter!.isCompleted) {
                _purchaseCompleter!.complete(
                  PurchasePremiumResult(
                    success: false,
                    message:
                        'Secure proof was incomplete. Please retry or restore purchase.',
                    snapshot: await getSnapshot(refreshIfStale: false),
                  ),
                );
              }
              if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
                _restoreCompleter!.complete(
                  RestorePurchaseResult(
                    success: false,
                    message:
                        'Secure proof was incomplete. Please retry Restore purchase.',
                    attemptCount: 1,
                    snapshot: await getSnapshot(refreshIfStale: false),
                  ),
                );
              }
              if (purchase.pendingCompletePurchase) {
                await _inAppPurchase.completePurchase(purchase);
              }
              continue;
            }

            await _applyVerifiedEntitlement(
              proofPayloadB64: proofPayloadB64,
              proofSignatureB64: proofSignatureB64,
            );

            if (_purchaseCompleter != null && !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: true,
                  message: 'Remove Ads is now active. Thank you for your purchase.',
                  snapshot: await getSnapshot(refreshIfStale: false),
                ),
              );
            }

            if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
              _restoreCompleter!.complete(
                RestorePurchaseResult(
                  success: true,
                  message: 'Restore completed. Remove Ads is active.',
                  attemptCount: 1,
                  snapshot: await getSnapshot(refreshIfStale: false),
                ),
              );
            }
          } else {
            await _setStatus(BillingStatus.pending);
            await OperationalEventService.logEvent(
              'billing_verification_failed',
              fields: {'reason': verification.message},
            );

            if (_purchaseCompleter != null && !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: false,
                  message: verification.message,
                  snapshot: await getSnapshot(refreshIfStale: false),
                ),
              );
            }

            if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
              _restoreCompleter!.complete(
                RestorePurchaseResult(
                  success: false,
                  message: verification.message,
                  attemptCount: 1,
                  snapshot: await getSnapshot(refreshIfStale: false),
                ),
              );
            }
          }

          if (purchase.pendingCompletePurchase) {
            await _inAppPurchase.completePurchase(purchase);
          }
          continue;
        }

        if (purchase.pendingCompletePurchase) {
          await _inAppPurchase.completePurchase(purchase);
        }
      }

      if (_restoreCompleter != null &&
          !_restoreCompleter!.isCompleted &&
          !handledAnyRelevant) {
        final refreshed = await verifyEntitlement(
          reason: 'restore_no_relevant_purchase',
          forceStoreCheck: false,
        );
        _restoreCompleter!.complete(
          RestorePurchaseResult(
            success: refreshed.success,
            message: refreshed.success
                ? 'Restore completed. Remove Ads is active.'
                : 'No valid Remove Ads purchase was restored yet.',
            attemptCount: 1,
            snapshot: refreshed.snapshot,
          ),
        );
      }
    } finally {
      _processingPurchaseUpdate = false;
    }
  }

  static Future<void> _persistPurchaseEvidence(PurchaseDetails purchase) async {
    final prefs = await SharedPreferences.getInstance();
    final token = purchase.verificationData.serverVerificationData.trim();
    if (token.isNotEmpty) {
      await prefs.setString(_lastPurchaseTokenKey, token);
    }
    final orderId = purchase.purchaseID?.trim();
    if (orderId != null && orderId.isNotEmpty) {
      await prefs.setString(_lastOrderIdKey, orderId);
    }
  }

  static Future<void> _refreshProductDetails({required bool force}) async {
    if (!force && _cachedProductDetails != null) {
      return;
    }

    if (!Platform.isAndroid) {
      return;
    }

    try {
      final response = await _inAppPurchase.queryProductDetails({_productId});
      if (response.productDetails.isNotEmpty) {
        _cachedProductDetails = response.productDetails.first;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_priceLabelKey, _cachedProductDetails!.price);
      }
    } catch (_) {
      await OperationalEventService.logEvent('billing_product_query_failed');
    }
  }

  static Future<_BackendVerificationResult> _verifyTokenWithBackend({
    required String purchaseToken,
    required String? orderId,
    required String reason,
    required String? purchaseTimeMs,
  }) async {
    final normalizedToken = purchaseToken.trim();
    if (normalizedToken.isEmpty) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Missing purchase token from Google Play.',
      );
    }

    final endpoint = _resolveBackendVerifyUri();
    if (endpoint == null) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Secure billing verification service is unavailable.',
      );
    }

    final integrityPayload = await _requestPlayIntegrityPayload(
      reason: reason,
      purchaseToken: normalizedToken,
    );

    if (kReleaseMode && integrityPayload == null) {
      return const _BackendVerificationResult(
        success: false,
        message:
            'Could not obtain Play Integrity validation. Please try again.',
      );
    }

    final body = <String, Object?>{
      'platform': 'android',
      'packageName': 'com.lockin.app',
      'productId': _productId,
      'purchaseToken': normalizedToken,
      'orderId': (orderId ?? '').trim(),
      'purchaseTimeMs': purchaseTimeMs,
      'verificationReason': reason,
      if (integrityPayload != null)
        'integrity': {
          'token': integrityPayload.token,
          'nonce': integrityPayload.nonce,
          'cloudProjectNumber': _playIntegrityCloudProjectNumber,
        },
    };

    http.Response response;
    try {
      response = await http
          .post(
            endpoint,
            headers: {
              'content-type': 'application/json',
              if (_backendApiKey.trim().isNotEmpty)
                'x-billing-api-key': _backendApiKey.trim(),
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      return const _BackendVerificationResult(
        success: false,
        message:
            'Billing verification timed out. Please check your connection and retry.',
      );
    } catch (_) {
      return const _BackendVerificationResult(
        success: false,
        message:
            'Could not reach billing verification service. Please try again.',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      return const _BackendVerificationResult(
        success: false,
        message:
            'Billing verification failed. Please retry or restore purchase.',
      );
    }

    Map<String, dynamic> payload;
    try {
      payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (_) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Billing verification response was invalid.',
      );
    }

    final verified = payload['verified'] == true;
    final entitlement = Map<String, dynamic>.from(
      (payload['entitlement'] as Map?) ?? <String, dynamic>{},
    );
    final active = entitlement['active'] == true;
    final responseProductId = (entitlement['productId'] as String?)?.trim() ?? '';

    if (!verified || !active || responseProductId != _productId) {
      return const _BackendVerificationResult(
        success: false,
        message:
            'Purchase could not be verified securely. Please use Restore purchase.',
      );
    }

    final proof = Map<String, dynamic>.from(
      (payload['proof'] as Map?) ?? <String, dynamic>{},
    );
    final proofPayloadB64 = (proof['payload'] as String?)?.trim() ?? '';
    final proofSignatureB64 = (proof['signature'] as String?)?.trim() ?? '';

    if (proofPayloadB64.isEmpty || proofSignatureB64.isEmpty) {
      if (kReleaseMode) {
        return const _BackendVerificationResult(
          success: false,
          message: 'Secure entitlement proof is missing from the server.',
        );
      }
      return const _BackendVerificationResult(
        success: false,
        message:
            'Debug billing verification requires signed proof payload and signature.',
      );
    }

    final proofValid = await _verifySignedEntitlementProof(
      payloadB64: proofPayloadB64,
      signatureB64: proofSignatureB64,
    );

    if (!proofValid) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Entitlement proof signature check failed.',
      );
    }

    final proofCheck = _validateProofClaims(
      payloadB64: proofPayloadB64,
      now: DateTime.now(),
    );
    if (!proofCheck.trusted) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Entitlement proof payload check failed.',
      );
    }

    return _BackendVerificationResult(
      success: true,
      message: 'Verified',
      proofPayloadB64: proofPayloadB64,
      proofSignatureB64: proofSignatureB64,
    );
  }

  static Future<_IntegrityPayload?> _requestPlayIntegrityPayload({
    required String reason,
    required String purchaseToken,
  }) async {
    if (!Platform.isAndroid) {
      return null;
    }

    if (_playIntegrityCloudProjectNumber <= 0) {
      return null;
    }

    final nonce = _buildIntegrityNonce(reason: reason, purchaseToken: purchaseToken);

    try {
      final token = await NativeChannelService.requestPlayIntegrityToken(
        nonce: nonce,
        cloudProjectNumber: _playIntegrityCloudProjectNumber,
      );
      if (token == null || token.trim().isEmpty) {
        return null;
      }
      return _IntegrityPayload(nonce: nonce, token: token);
    } catch (_) {
      await OperationalEventService.logEvent('play_integrity_request_failed');
      return null;
    }
  }

  static String _buildIntegrityNonce({
    required String reason,
    required String purchaseToken,
  }) {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    final base = base64UrlEncode(bytes).replaceAll('=', '');
    final salt = '${DateTime.now().millisecondsSinceEpoch}:${purchaseToken.hashCode}';
    return base64UrlEncode(utf8.encode('$reason:$salt:$base')).replaceAll('=', '');
  }

  static Future<void> _applyVerifiedEntitlement({
    required String proofPayloadB64,
    required String proofSignatureB64,
  }) async {
    await _secureStorage.write(key: _secureProofPayloadKey, value: proofPayloadB64);
    await _secureStorage.write(
      key: _secureProofSignatureKey,
      value: proofSignatureB64,
    );

    final prefs = await SharedPreferences.getInstance();
    await _setVerified(true);
    await _setStatus(BillingStatus.active);
    await prefs.setBool(_storeAvailableKey, true);
    await prefs.setInt(_lastVerifiedAtMsKey, DateTime.now().millisecondsSinceEpoch);
  }

  static Future<bool> _verifySignedEntitlementProof({
    required String payloadB64,
    required String signatureB64,
  }) async {
    final publicKeyB64 = _backendSigningPublicKeyB64.trim();
    if (publicKeyB64.isEmpty) {
      return false;
    }

    final payloadBytes = _decodeBase64Url(payloadB64);
    final signatureBytes = _decodeBase64Url(signatureB64);
    final publicKeyBytes = _decodeBase64Url(publicKeyB64);

    if (payloadBytes == null ||
        signatureBytes == null ||
        publicKeyBytes == null) {
      return false;
    }

    try {
      final algorithm = Ed25519();
      final publicKey = SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      return await algorithm.verify(payloadBytes, signature: signature);
    } catch (_) {
      return false;
    }
  }

  static List<int>? _decodeBase64Url(String value) {
    try {
      final normalized = value.trim();
      if (normalized.isEmpty) {
        return null;
      }
      final padded = _padBase64Url(normalized);
      return base64Url.decode(padded);
    } catch (_) {
      return null;
    }
  }

  static String _padBase64Url(String value) {
    final remainder = value.length % 4;
    if (remainder == 0) {
      return value;
    }
    final padding = '=' * (4 - remainder);
    return '$value$padding';
  }

  static bool _isSecurityConfigurationValid() {
    if (!Platform.isAndroid) {
      return false;
    }

    final hasBackend = _resolveBackendVerifyUri() != null;
    final hasApiKey = _backendApiKey.trim().isNotEmpty;
    final hasPublicKey = _backendSigningPublicKeyB64.trim().isNotEmpty;
    final hasIntegrityProject = _playIntegrityCloudProjectNumber > 0;

    if (kReleaseMode) {
      return hasBackend && hasApiKey && hasPublicKey && hasIntegrityProject;
    }

    return hasBackend && hasPublicKey;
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
    final rawStatus = prefs.getString(_statusKey) ?? BillingStatus.none.name;
    final persistedStatus = BillingStatus.values.firstWhere(
      (value) => value.name == rawStatus,
      orElse: () => BillingStatus.none,
    );

    final verifiedPurchase = prefs.getBool(_verifiedPurchaseKey) ?? false;
    final storeAvailable = prefs.getBool(_storeAvailableKey) ?? false;
    final priceLabel =
        prefs.getString(_priceLabelKey) ?? _cachedProductDetails?.price ?? _defaultPriceLabel;

    final lastVerifiedAtMs = prefs.getInt(_lastVerifiedAtMsKey) ?? 0;
    final lastCheckedAtMs = prefs.getInt(_lastCheckedAtMsKey) ?? 0;

    final lastVerifiedAt = lastVerifiedAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(lastVerifiedAtMs)
        : null;
    final lastCheckedAt = lastCheckedAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(lastCheckedAtMs)
        : null;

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
      persisted: persistedStatus,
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
      securityConfigured: _isSecurityConfigurationValid(),
      priceLabel: priceLabel,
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
    required bool securityConfigured,
    required String priceLabel,
  }) {
    if (!securityConfigured) {
      return 'Remove Ads purchase is not configured for this build.';
    }
    if (status == BillingStatus.active && storeAvailable) {
      return 'Remove Ads is active. Quiz actions no longer require rewarded ads.';
    }
    if (status == BillingStatus.active && offlineGraceActive) {
      final remainingHours = (offlineGraceRemaining?.inHours ?? 0).clamp(0, 9999);
      return 'Offline mode: Remove Ads remains active from your last secure verification ($remainingHours h left).';
    }
    if (status == BillingStatus.pending && verifiedPurchase) {
      return 'Purchase exists but secure verification is pending. Keep internet on and tap Restore purchase.';
    }
    if (status == BillingStatus.pending) {
      return 'Waiting for secure purchase verification.';
    }
    if (status == BillingStatus.canceled) {
      return 'No active Remove Ads purchase found. Restore if you already bought it.';
    }
    return 'Buy Remove Ads for $priceLabel to disable quiz-generation ads permanently.';
  }

  static Future<void> _setStatus(BillingStatus status) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusKey, status.name);
  }

  static Future<void> _setVerified(bool verified) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_verifiedPurchaseKey, verified);
  }

  static Future<bool> _isOnline() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return !results.contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _synchronizeEntitlementFromSecureProof({
    SharedPreferences? prefs,
  }) async {
    if (_syncingProofState) {
      return;
    }

    _syncingProofState = true;
    try {
      final localPrefs = prefs ?? await SharedPreferences.getInstance();
      final flaggedVerified = localPrefs.getBool(_verifiedPurchaseKey) ?? false;

      final proof = await _readStoredProofMaterial();
      if (proof == null) {
        if (flaggedVerified) {
          await _invalidateLocalEntitlement(
            localPrefs,
            clearStoredProof: false,
            reason: 'missing_secure_proof',
          );
        }
        return;
      }

      final signatureValid = await _verifySignedEntitlementProof(
        payloadB64: proof.payloadB64,
        signatureB64: proof.signatureB64,
      );
      final claimCheck = _validateProofClaims(
        payloadB64: proof.payloadB64,
        now: DateTime.now(),
      );

      if (!signatureValid || !claimCheck.trusted) {
        await _invalidateLocalEntitlement(
          localPrefs,
          clearStoredProof: true,
          reason: signatureValid
              ? 'invalid_secure_proof_claims'
              : 'invalid_secure_proof_signature',
        );
        return;
      }

      final shouldMarkVerified = !flaggedVerified;
      final hasVerifiedTimestamp = (localPrefs.getInt(_lastVerifiedAtMsKey) ?? 0) >
          0;
      if (shouldMarkVerified || !hasVerifiedTimestamp) {
        final verifiedAtMs =
            claimCheck.verifiedAtMs ?? DateTime.now().millisecondsSinceEpoch;
        await _setVerified(true);
        await _setStatus(BillingStatus.active);
        await localPrefs.setInt(_lastVerifiedAtMsKey, verifiedAtMs);
      }
    } finally {
      _syncingProofState = false;
    }
  }

  static Future<_StoredProofMaterial?> _readStoredProofMaterial() async {
    try {
      final payload =
          (await _secureStorage.read(key: _secureProofPayloadKey))?.trim() ?? '';
      final signature =
          (await _secureStorage.read(key: _secureProofSignatureKey))?.trim() ?? '';
      if (payload.isEmpty || signature.isEmpty) {
        return null;
      }
      return _StoredProofMaterial(payloadB64: payload, signatureB64: signature);
    } catch (_) {
      return null;
    }
  }

  static _ProofClaimCheck _validateProofClaims({
    required String payloadB64,
    required DateTime now,
  }) {
    final payloadBytes = _decodeBase64Url(payloadB64);
    if (payloadBytes == null || payloadBytes.isEmpty) {
      return const _ProofClaimCheck(trusted: false);
    }

    Map<String, dynamic> payload;
    try {
      payload =
          Map<String, dynamic>.from(jsonDecode(utf8.decode(payloadBytes)) as Map);
    } catch (_) {
      return const _ProofClaimCheck(trusted: false);
    }

    final entitlement = Map<String, dynamic>.from(
      (payload['entitlement'] as Map?) ?? <String, dynamic>{},
    );

    final active = _readBoolClaim(
      primary: entitlement['active'],
      fallback: payload['active'],
    );
    final productId = _readStringClaim(
      primary: entitlement['productId'],
      fallback: payload['productId'] ?? payload['product_id'],
    );
    final packageName = _readStringClaim(
      primary: entitlement['packageName'] ?? entitlement['package_name'],
      fallback: payload['packageName'] ?? payload['package_name'],
    );

    final expiresAtMs = _readTimestampClaimMs(
      entitlement['expiresAtMs'] ??
          entitlement['expiryMs'] ??
          entitlement['expires_at_ms'] ??
          payload['expiresAtMs'] ??
          payload['expiryMs'] ??
          payload['expires_at_ms'] ??
          payload['exp'],
    );
    final verifiedAtMs = _readTimestampClaimMs(
      entitlement['verifiedAtMs'] ??
          entitlement['verified_at_ms'] ??
          payload['verifiedAtMs'] ??
          payload['verified_at_ms'] ??
          payload['iat'],
    );

    final nowMs = now.millisecondsSinceEpoch;
    final notExpired =
        expiresAtMs == null ||
        expiresAtMs + _proofClockSkewAllowance.inMilliseconds > nowMs;
    final productMatches = productId == _productId;
    final packageMatches =
        packageName == null || packageName == _androidPackageName;
    final activeMatches = active != false;

    return _ProofClaimCheck(
      trusted:
          activeMatches && productMatches && packageMatches && notExpired,
      verifiedAtMs: verifiedAtMs,
    );
  }

  static String? _readStringClaim({Object? primary, Object? fallback}) {
    final candidate = primary ?? fallback;
    if (candidate is! String) {
      return null;
    }
    final normalized = candidate.trim();
    if (normalized.isEmpty) {
      return null;
    }
    return normalized;
  }

  static Uri? _resolveBackendVerifyUri() {
    final baseUrl = _backendBaseUrl.trim();
    if (baseUrl.isEmpty) {
      return null;
    }

    final parsedBase = Uri.tryParse(baseUrl);
    if (parsedBase == null || parsedBase.host.isEmpty || !parsedBase.hasScheme) {
      return null;
    }

    if (kReleaseMode && parsedBase.scheme.toLowerCase() != 'https') {
      return null;
    }

    return parsedBase.resolve(_verifyEndpointPath);
  }

  static bool? _readBoolClaim({Object? primary, Object? fallback}) {
    final candidate = primary ?? fallback;
    if (candidate is bool) {
      return candidate;
    }
    if (candidate is num) {
      return candidate != 0;
    }
    if (candidate is String) {
      final normalized = candidate.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1') {
        return true;
      }
      if (normalized == 'false' || normalized == '0') {
        return false;
      }
    }
    return null;
  }

  static int? _readTimestampClaimMs(Object? raw) {
    if (raw == null) {
      return null;
    }
    if (raw is num) {
      final value = raw.toInt();
      if (value <= 0) {
        return null;
      }
      if (value < 1000000000000) {
        return value * 1000;
      }
      return value;
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        return null;
      }
      final parsedNum = int.tryParse(trimmed);
      if (parsedNum != null) {
        return _readTimestampClaimMs(parsedNum);
      }
      final parsedDate = DateTime.tryParse(trimmed);
      if (parsedDate == null) {
        return null;
      }
      return parsedDate.toUtc().millisecondsSinceEpoch;
    }
    return null;
  }

  static Future<void> _invalidateLocalEntitlement(
    SharedPreferences prefs, {
    required bool clearStoredProof,
    required String reason,
  }) async {
    await _setVerified(false);
    await _setStatus(BillingStatus.none);
    await prefs.setInt(_lastVerifiedAtMsKey, 0);
    if (clearStoredProof) {
      await _secureStorage.delete(key: _secureProofPayloadKey);
      await _secureStorage.delete(key: _secureProofSignatureKey);
    }
    await OperationalEventService.logEvent(
      'billing_entitlement_invalidated',
      fields: {'reason': reason},
    );
  }
}

class _BackendVerificationResult {
  const _BackendVerificationResult({
    required this.success,
    required this.message,
    this.proofPayloadB64,
    this.proofSignatureB64,
  });

  final bool success;
  final String message;
  final String? proofPayloadB64;
  final String? proofSignatureB64;
}

class _IntegrityPayload {
  const _IntegrityPayload({required this.nonce, required this.token});

  final String nonce;
  final String token;
}

class _StoredProofMaterial {
  const _StoredProofMaterial({
    required this.payloadB64,
    required this.signatureB64,
  });

  final String payloadB64;
  final String signatureB64;
}

class _ProofClaimCheck {
  const _ProofClaimCheck({required this.trusted, this.verifiedAtMs});

  final bool trusted;
  final int? verifiedAtMs;
}
