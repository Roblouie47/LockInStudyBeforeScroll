import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'launch_metrics_service.dart';
import 'monetization_runtime_config_service.dart';
import 'native_channel_service.dart';
import 'operational_event_service.dart';
import 'pinned_http_client.dart';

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

  bool get adFreeActive =>
      verifiedPurchase && (storeAvailable || offlineGraceActive);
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
  static const _lastRestoreAttemptAtMsKey =
      'billing_last_restore_attempt_at_ms';
  static const _lastAutoOwnershipSyncAtMsKey =
      'billing_last_auto_ownership_sync_at_ms';
  static const _lastPurchaseTokenKey = 'billing_last_purchase_token';
  static const _lastOrderIdKey = 'billing_last_order_id';
  static const _activeProofJtiKey = 'billing_active_proof_jti';
  static const _activeProofIssuedAtMsKey = 'billing_active_proof_issued_at_ms';
  static const _activeProofExpiresAtMsKey =
      'billing_active_proof_expires_at_ms';
  static const _activeProofPurchaseTokenHashKey =
      'billing_active_proof_purchase_token_hash';
  static const _activeProofAccountBindingHashKey =
      'billing_active_proof_account_binding_hash';
  static const _activeProofDeviceBindingHashKey =
      'billing_active_proof_device_binding_hash';
  static const _revokedProofJtisKey = 'billing_revoked_proof_jtis';
  static const _revokedPurchaseTokenHashesKey =
      'billing_revoked_purchase_token_hashes';
  static const _revokedAccountBindingHashesKey =
      'billing_revoked_account_binding_hashes';
  static const _revokedDeviceBindingHashesKey =
      'billing_revoked_device_binding_hashes';
  static const _lastRefundTicketIdKey = 'billing_last_refund_ticket_id';
  static const _lastRefundTicketAtMsKey = 'billing_last_refund_ticket_at_ms';
  static const _lastRefundOrderIdKey = 'billing_last_refund_order_id';
  static const _lastRefundReasonKey = 'billing_last_refund_reason';
  static const _verificationWindowStartedAtMsKey =
      'billing_verification_window_started_at_ms';
  static const _verificationAttemptCountKey =
      'billing_verification_attempt_count';
  static const _verificationBackoffUntilMsKey =
      'billing_verification_backoff_until_ms';
    static const _verificationServerBackoffUntilMsKey =
      'billing_verification_server_backoff_until_ms';

  static const _secureProofPayloadKey = 'billing_secure_proof_payload';
  static const _secureProofSignatureKey = 'billing_secure_proof_signature';
  static const _secureLastPurchaseTokenKey =
      'billing_secure_last_purchase_token';
  static const _secureLastPurchaseTokenSavedAtMsKey =
      'billing_secure_last_purchase_token_saved_at_ms';
  static const _secureActiveProofJtiKey = 'billing_secure_active_proof_jti';
  static const _secureActiveProofIssuedAtMsKey =
      'billing_secure_active_proof_issued_at_ms';
  static const _secureActiveProofExpiresAtMsKey =
      'billing_secure_active_proof_expires_at_ms';
  static const _secureActiveProofPurchaseTokenHashKey =
      'billing_secure_active_proof_purchase_token_hash';
  static const _secureActiveProofAccountBindingHashKey =
      'billing_secure_active_proof_account_binding_hash';
  static const _secureActiveProofDeviceBindingHashKey =
      'billing_secure_active_proof_device_binding_hash';
  static const _secureRevokedProofJtisKey = 'billing_secure_revoked_proof_jtis';
  static const _secureRevokedPurchaseTokenHashesKey =
      'billing_secure_revoked_purchase_token_hashes';
  static const _secureRevokedAccountBindingHashesKey =
      'billing_secure_revoked_account_binding_hashes';
  static const _secureRevokedDeviceBindingHashesKey =
      'billing_secure_revoked_device_binding_hashes';
  static const _androidPackageName = 'com.lockin.app';
  static const _defaultPriceLabel = 'PHP 99.00';

  static const _supportEmail = 'roblouie670@gmail.com';
  static const _supportResponseSla =
      'Support response target: within 24 hours (weekdays).';
  static const _secureTransportFailureMessage =
      'Secure connection validation failed. Please switch to a trusted network and try again.';
  static const _secureTransportUnavailableMessage =
      'Secure billing verification is unavailable. Please update the app and retry.';
  static const _sessionEndpointPath =
      '/v1/billing/google-play/verification-session';
  static const _verifyEndpointPath =
      '/v1/billing/google-play/verify-remove-ads';

  static const Duration _verificationFreshFor = Duration(hours: 6);
  static const Duration _offlineGraceWindow = Duration(days: 7);
  static const Duration _storeAvailabilityFreshFor = Duration(minutes: 20);
  static const Duration _restoreCooldown = Duration(seconds: 25);
  static const Duration _autoOwnershipSyncCooldown = Duration(minutes: 2);
  static const Duration _ownershipSyncPollInterval = Duration(
    milliseconds: 250,
  );
  static const int _ownershipSyncPollAttempts = 20;
  static const Duration _proofClockSkewAllowance = Duration(minutes: 2);
  static const Duration _maxProofTtl = Duration(hours: 6);
  static const Duration _verificationAttemptWindow = Duration(minutes: 3);
  static const Duration _verificationBackoff = Duration(minutes: 2);
  static const Duration _maxServerRateLimitBackoff = Duration(minutes: 30);
  static const Duration _verificationSessionIdempotencyBucket = Duration(
    minutes: 2,
  );
  static const Duration _maxSessionTtl = Duration(minutes: 5);
  static const Duration _sessionClockSkewAllowance = Duration(seconds: 45);
  static const Duration _maxStoredPurchaseTokenAge = Duration(days: 30);
  static const int _maxVerificationAttemptsPerWindow = 8;
  static const int _maxRevocationEntries = 128;

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _processingPurchaseUpdate = false;
  static bool _syncingProofState = false;
  static Future<bool>? _ownershipSyncInProgress;
  static bool? _debugAndroidPlatformOverride;
  static Future<bool> Function()? _debugOnlineOverride;
  static Future<bool> Function()? _debugStoreAvailabilityOverride;
  static Future<void> Function()? _debugRestorePurchasesOverride;
  static Future<Map<String, dynamic>> Function({required bool forceRefresh})?
  _debugSecurityPostureOverride;
  static Future<Map<String, dynamic>> Function({
    required String purchaseToken,
    required String? orderId,
    required String reason,
    required String? purchaseTimeMs,
    required Map<String, Object?> securityPosture,
  })?
  _debugBackendVerificationOverride;
  static Future<Map<String, String>?> Function()? _debugStoredProofOverride;
  static Future<bool> Function({
    required String payloadB64,
    required String signatureB64,
  })?
  _debugSignedProofVerificationOverride;
  static Map<String, Object?> Function({
    required String payloadB64,
    required DateTime now,
  })?
  _debugProofClaimValidationOverride;
  static bool _debugSkipStoreWarmup = false;
  static _BillingSecurityPosture? _cachedSecurityPosture;
  static DateTime? _cachedSecurityPostureAt;

  static StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  static final InAppPurchase _inAppPurchase = InAppPurchase.instance;
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static final Map<String, String> _secureMemoryFallback = <String, String>{};

  static String? _sessionPurchaseToken;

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

  static MonetizationRuntimeConfig get _runtimeConfig =>
      MonetizationRuntimeConfigService.instance.config;
  static String get _productId => _runtimeConfig.removeAdsProductId.trim();
  static String get _backendBaseUrl =>
      _runtimeConfig.billingBackendBaseUrl.trim();
  static String get _backendSigningPublicKeyB64 =>
      _runtimeConfig.billingBackendSigningPublicKeyB64.trim();
  static String get _backendTlsPinsRaw =>
      _runtimeConfig.billingBackendTlsPins.trim();
  static Set<String> get _backendTlsPins =>
      PinnedHttpClient.parseSha256Pins(_backendTlsPinsRaw);
  static int get _playIntegrityCloudProjectNumber =>
      _runtimeConfig.playIntegrityCloudProjectNumber;
  static String get _expectedReleaseSigningCertSha256 =>
      _runtimeConfig.expectedReleaseSigningCertSha256.trim().toLowerCase();
  static bool get _testingOverridesEnabled => !kReleaseMode;
  static bool get _isAndroidPlatform => _testingOverridesEnabled
      ? (_debugAndroidPlatformOverride ?? Platform.isAndroid)
      : Platform.isAndroid;

  static Future<BillingSnapshot> getSnapshot({
    bool refreshIfStale = true,
  }) async {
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

    await MonetizationRuntimeConfigService.instance.ensureLoaded();

    if (!_isAndroidPlatform) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_storeAvailableKey, false);
      _initialized = true;
      return;
    }

    if (_testingOverridesEnabled && _debugSkipStoreWarmup) {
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

  @visibleForTesting
  static void debugSetAndroidPlatformOverride(bool? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugAndroidPlatformOverride = value;
  }

  @visibleForTesting
  static void debugSetOnlineOverride(Future<bool> Function()? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugOnlineOverride = value;
  }

  @visibleForTesting
  static void debugSetStoreAvailabilityOverride(
    Future<bool> Function()? value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugStoreAvailabilityOverride = value;
  }

  @visibleForTesting
  static void debugSetRestorePurchasesOverride(Future<void> Function()? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugRestorePurchasesOverride = value;
  }

  @visibleForTesting
  static void debugSetSecurityPostureOverride(
    Future<Map<String, dynamic>> Function({required bool forceRefresh})? value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugSecurityPostureOverride = value;
  }

  @visibleForTesting
  static void debugSetBackendVerificationOverride(
    Future<Map<String, dynamic>> Function({
      required String purchaseToken,
      required String? orderId,
      required String reason,
      required String? purchaseTimeMs,
      required Map<String, Object?> securityPosture,
    })?
    value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugBackendVerificationOverride = value;
  }

  @visibleForTesting
  static void debugSetStoredProofOverride(
    Future<Map<String, String>?> Function()? value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugStoredProofOverride = value;
  }

  @visibleForTesting
  static void debugSetSignedProofVerificationOverride(
    Future<bool> Function({
      required String payloadB64,
      required String signatureB64,
    })?
    value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugSignedProofVerificationOverride = value;
  }

  @visibleForTesting
  static void debugSetProofClaimValidationOverride(
    Map<String, Object?> Function({
      required String payloadB64,
      required DateTime now,
    })?
    value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugProofClaimValidationOverride = value;
  }

  @visibleForTesting
  static void debugResetForTesting() {
    if (!_testingOverridesEnabled) {
      return;
    }
    _initialized = false;
    _initializing = false;
    _processingPurchaseUpdate = false;
    _syncingProofState = false;
    _ownershipSyncInProgress = null;
    _purchaseCompleter = null;
    _restoreCompleter = null;
    _cachedProductDetails = null;
    _debugAndroidPlatformOverride = null;
    _debugOnlineOverride = null;
    _debugStoreAvailabilityOverride = null;
    _debugRestorePurchasesOverride = null;
    _debugSecurityPostureOverride = null;
    _debugBackendVerificationOverride = null;
    _debugStoredProofOverride = null;
    _debugSignedProofVerificationOverride = null;
    _debugProofClaimValidationOverride = null;
    _debugSkipStoreWarmup = false;
    _cachedSecurityPosture = null;
    _cachedSecurityPostureAt = null;
    _secureMemoryFallback.clear();
    _sessionPurchaseToken = null;
    MonetizationRuntimeConfigService.instance.debugReset();
  }

  @visibleForTesting
  static void debugSetSkipStoreWarmup(bool value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugSkipStoreWarmup = value;
  }

  static Future<EntitlementCheckResult> verifyEntitlement({
    required String reason,
    bool forceStoreCheck = false,
    bool attemptOwnershipSyncIfMissingToken = true,
    bool forceOwnershipSyncIfMissingToken = false,
  }) async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    await _synchronizeEntitlementFromSecureProof(prefs: prefs);

    final now = DateTime.now();
    final previousCheckMs = prefs.getInt(_lastCheckedAtMsKey) ?? 0;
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

    if (!_isAndroidPlatform) {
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

    final securityPosture = await _getSecurityPosture(
      forceRefresh: forceStoreCheck,
    );

    if (securityPosture.hardBlocked) {
      await _setVerified(false);
      await _setStatus(BillingStatus.pending);
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message: securityPosture.userMessage,
        attemptCount: 1,
        storeReachable: false,
      );
    }

    final requiresLiveValidation =
        forceStoreCheck || securityPosture.requiresLiveValidation;

    if (!requiresLiveValidation &&
        _checkedRecently(lastCheckMs: previousCheckMs, now: now)) {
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
      if (securityPosture.requiresLiveValidation) {
        await _setVerified(false);
        await _setStatus(BillingStatus.pending);
        final refreshedSnapshot = _buildSnapshot(prefs);
        return EntitlementCheckResult(
          success: false,
          snapshot: refreshedSnapshot,
          message: securityPosture.userMessage,
          attemptCount: 1,
          storeReachable: false,
        );
      }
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

    final storeAvailable = await _isStoreAvailable();
    await prefs.setBool(_storeAvailableKey, storeAvailable);
    if (!storeAvailable) {
      final snapshot = _buildSnapshot(prefs);
      if (securityPosture.requiresLiveValidation) {
        await _setVerified(false);
        await _setStatus(BillingStatus.pending);
        final refreshedSnapshot = _buildSnapshot(prefs);
        return EntitlementCheckResult(
          success: false,
          snapshot: refreshedSnapshot,
          message: securityPosture.userMessage,
          attemptCount: 1,
          storeReachable: false,
        );
      }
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

    var purchaseToken = await _readLastPurchaseToken(prefs);
    if (purchaseToken.isEmpty && attemptOwnershipSyncIfMissingToken) {
      final synced = await _syncOwnedPurchaseTokenFromStore(
        prefs: prefs,
        reason: reason,
        force: forceOwnershipSyncIfMissingToken,
      );
      if (synced) {
        purchaseToken = await _readLastPurchaseToken(prefs);
      }
    }

    if (purchaseToken.isEmpty) {
      await _setVerified(false);
      await _setStatus(BillingStatus.none);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message:
            'No Remove Ads purchase was found for this Google Play account yet. Buy Remove Ads or tap Restore Purchases.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    final verification = await _verifyTokenWithBackend(
      purchaseToken: purchaseToken,
      orderId: prefs.getString(_lastOrderIdKey),
      reason: reason,
      purchaseTimeMs: null,
      securityPosture: securityPosture,
    );

    if (!verification.success) {
      await _invalidateLocalEntitlement(
        prefs,
        clearStoredProof: true,
        reason: 'backend_verification_failed',
      );
      await prefs.setString(_statusKey, BillingStatus.pending.name);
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
    final proofClaims = verification.proofClaims;
    if (proofPayloadB64 == null || proofSignatureB64 == null) {
      await _setStatus(BillingStatus.pending);
      await _setVerified(false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message:
            'Secure entitlement proof is incomplete. Please retry or tap Restore Purchases.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    if (proofClaims == null || !proofClaims.trusted) {
      await _setStatus(BillingStatus.pending);
      await _setVerified(false);
      final snapshot = _buildSnapshot(prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message:
            'Secure entitlement claims were incomplete. Please retry or tap Restore Purchases.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    await _applyVerifiedEntitlement(
      proofPayloadB64: proofPayloadB64,
      proofSignatureB64: proofSignatureB64,
      proofClaims: proofClaims,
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

    final securityPosture = await _getSecurityPosture(forceRefresh: true);
    if (securityPosture.hardBlocked) {
      await _setVerified(false);
      await _setStatus(BillingStatus.pending);
      return PurchasePremiumResult(
        success: false,
        message: securityPosture.userMessage,
        snapshot: await getSnapshot(refreshIfStale: false),
      );
    }

    final storeAvailable = await _isStoreAvailable();
    if (!storeAvailable) {
      return PurchasePremiumResult(
        success: false,
        message:
            'Google Play Billing is unavailable. Check your Play Store connection and try again.',
        snapshot: current,
      );
    }

    await syncOwnedPurchasesOnAppOpen(
      reason: 'pre_purchase_owner_check',
      forceOwnershipQuery: true,
      forceEntitlementRefresh: true,
    );
    final postSyncSnapshot = await getSnapshot(refreshIfStale: false);
    if (postSyncSnapshot.verifiedPurchase) {
      return PurchasePremiumResult(
        success: true,
        message: 'Remove Ads is already active for your account.',
        snapshot: postSyncSnapshot,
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
                : 'Purchase verification timed out. Please tap Restore Purchases.',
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

    final securityPosture = await _getSecurityPosture(forceRefresh: true);
    if (securityPosture.hardBlocked) {
      await _setVerified(false);
      await _setStatus(BillingStatus.pending);
      final snapshot = await getSnapshot(refreshIfStale: false);
      return RestorePurchaseResult(
        success: false,
        message: securityPosture.userMessage,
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
      await _triggerStoreRestoreQuery(reason: 'manual_restore');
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
      ..writeln(
        'Order ID: ${orderId?.trim().isNotEmpty == true ? orderId!.trim() : 'Not provided'}',
      )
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
    await syncOwnedPurchasesOnAppOpen(
      reason: 'manual_refresh',
      forceOwnershipQuery: true,
      forceEntitlementRefresh: true,
    );
  }

  static Future<void> syncOwnedPurchasesOnAppOpen({
    required String reason,
    bool forceOwnershipQuery = false,
    bool forceEntitlementRefresh = false,
  }) async {
    await initialize();

    if (!_isAndroidPlatform || !_isSecurityConfigurationValid()) {
      return;
    }

    if (!await _isOnline()) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final storeAvailable = await _isStoreAvailable();
    await prefs.setBool(_storeAvailableKey, storeAvailable);
    if (!storeAvailable) {
      return;
    }

    await _syncOwnedPurchaseTokenFromStore(
      prefs: prefs,
      reason: reason,
      force: forceOwnershipQuery,
    );

    await verifyEntitlement(
      reason: reason,
      forceStoreCheck: forceEntitlementRefresh,
      attemptOwnershipSyncIfMissingToken: false,
    );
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

    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(lastVerifiedMs),
    );
    if (age > _verificationFreshFor) {
      await verifyEntitlement(reason: 'stale_cache', forceStoreCheck: false);
    }
  }

  static Future<bool> _syncOwnedPurchaseTokenFromStore({
    required SharedPreferences prefs,
    required String reason,
    required bool force,
  }) {
    final inProgress = _ownershipSyncInProgress;
    if (inProgress != null) {
      return inProgress;
    }

    final syncFuture = _runOwnedPurchaseTokenFromStore(
      prefs: prefs,
      reason: reason,
      force: force,
    );
    _ownershipSyncInProgress = syncFuture;
    return syncFuture.whenComplete(() {
      if (identical(_ownershipSyncInProgress, syncFuture)) {
        _ownershipSyncInProgress = null;
      }
    });
  }

  static Future<bool> _runOwnedPurchaseTokenFromStore({
    required SharedPreferences prefs,
    required String reason,
    required bool force,
  }) async {
    final existingToken = await _readLastPurchaseToken(prefs);
    if (existingToken.isNotEmpty) {
      return true;
    }

    final now = DateTime.now();
    final lastSyncAtMs = prefs.getInt(_lastAutoOwnershipSyncAtMsKey) ?? 0;
    if (!force && lastSyncAtMs > 0) {
      final elapsed = now.difference(
        DateTime.fromMillisecondsSinceEpoch(lastSyncAtMs),
      );
      if (elapsed < _autoOwnershipSyncCooldown) {
        return false;
      }
    }

    await prefs.setInt(
      _lastAutoOwnershipSyncAtMsKey,
      now.millisecondsSinceEpoch,
    );

    if (_processingPurchaseUpdate ||
        _purchaseCompleter != null ||
        _restoreCompleter != null) {
      final availableWhileWaiting = await _awaitPurchaseTokenAvailability(
        prefs,
      );
      if (availableWhileWaiting) {
        return true;
      }
    }

    try {
      await _triggerStoreRestoreQuery(reason: reason);
    } catch (_) {
      return false;
    }

    return _awaitPurchaseTokenAvailability(prefs);
  }

  static Future<void> _triggerStoreRestoreQuery({
    required String reason,
  }) async {
    final override = _testingOverridesEnabled
        ? _debugRestorePurchasesOverride
        : null;
    if (override != null) {
      await override();
      return;
    }

    await OperationalEventService.logEvent(
      'billing_restore_query_requested',
      fields: {'reason': reason},
    );
    await _inAppPurchase.restorePurchases();
  }

  static Future<bool> _awaitPurchaseTokenAvailability(
    SharedPreferences prefs,
  ) async {
    for (var attempt = 0; attempt < _ownershipSyncPollAttempts; attempt++) {
      final token = await _readLastPurchaseToken(prefs);
      if (token.isNotEmpty) {
        return true;
      }

      if (attempt == _ownershipSyncPollAttempts - 1) {
        break;
      }
      await Future<void>.delayed(_ownershipSyncPollInterval);
    }

    return false;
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
          final securityPosture = await _getSecurityPosture(forceRefresh: true);
          if (securityPosture.hardBlocked) {
            await _setStatus(BillingStatus.pending);
            await _setVerified(false);
            if (_purchaseCompleter != null &&
                !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: false,
                  message: securityPosture.userMessage,
                  snapshot: await getSnapshot(refreshIfStale: false),
                ),
              );
            }
            if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
              _restoreCompleter!.complete(
                RestorePurchaseResult(
                  success: false,
                  message: securityPosture.userMessage,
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

          final verification = await _verifyTokenWithBackend(
            purchaseToken: purchase.verificationData.serverVerificationData,
            orderId: purchase.purchaseID,
            reason: 'purchase_update_${status.name}',
            purchaseTimeMs: purchase.transactionDate,
            securityPosture: securityPosture,
          );

          if (verification.success) {
            final proofPayloadB64 = verification.proofPayloadB64;
            final proofSignatureB64 = verification.proofSignatureB64;
            final proofClaims = verification.proofClaims;
            if (proofPayloadB64 == null ||
                proofSignatureB64 == null ||
                proofClaims == null ||
                !proofClaims.trusted) {
              await _setStatus(BillingStatus.pending);
              await _setVerified(false);
              await OperationalEventService.logEvent(
                'billing_verification_failed',
                fields: {
                  'reason':
                      'missing_or_untrusted_proof_claims_after_success_response',
                },
              );
              if (_purchaseCompleter != null &&
                  !_purchaseCompleter!.isCompleted) {
                _purchaseCompleter!.complete(
                  PurchasePremiumResult(
                    success: false,
                    message:
                        'Secure proof was incomplete. Please retry or tap Restore Purchases.',
                    snapshot: await getSnapshot(refreshIfStale: false),
                  ),
                );
              }
              if (_restoreCompleter != null &&
                  !_restoreCompleter!.isCompleted) {
                _restoreCompleter!.complete(
                  RestorePurchaseResult(
                    success: false,
                    message:
                        'Secure proof was incomplete. Please retry Restore Purchases.',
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
              proofClaims: proofClaims,
            );

            if (_purchaseCompleter != null &&
                !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: true,
                  message:
                      'Remove Ads is now active. Thank you for your purchase.',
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
            final prefs = await SharedPreferences.getInstance();
            await _invalidateLocalEntitlement(
              prefs,
              clearStoredProof: true,
              reason: 'purchase_update_backend_verification_failed',
            );
            await prefs.setString(_statusKey, BillingStatus.pending.name);
            await OperationalEventService.logEvent(
              'billing_verification_failed',
              fields: {'reason': verification.message},
            );

            if (_purchaseCompleter != null &&
                !_purchaseCompleter!.isCompleted) {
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
      await _writeLastPurchaseToken(token, prefs: prefs);
    }
    final orderId = purchase.purchaseID?.trim();
    if (orderId != null && orderId.isNotEmpty) {
      await prefs.setString(_lastOrderIdKey, orderId);
    }
  }

  static Future<void> _writeLastPurchaseToken(
    String purchaseToken, {
    SharedPreferences? prefs,
  }) async {
    final normalized = purchaseToken.trim();
    if (normalized.isEmpty) {
      return;
    }

    final localPrefs = prefs ?? await SharedPreferences.getInstance();
    _sessionPurchaseToken = normalized;
    try {
      await _writeSecureValue(_secureLastPurchaseTokenKey, normalized);
      await _writeSecureValue(
        _secureLastPurchaseTokenSavedAtMsKey,
        DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (_) {
      await OperationalEventService.logEvent(
        'billing_secure_token_write_failed',
      );
    }

    await localPrefs.remove(_lastPurchaseTokenKey);
  }

  static Future<String> _readLastPurchaseToken(SharedPreferences prefs) async {
    try {
      final secureValue =
          (await _readSecureValue(_secureLastPurchaseTokenKey))?.trim() ?? '';
      if (secureValue.isNotEmpty) {
        final storedAtRaw = await _readSecureValue(
          _secureLastPurchaseTokenSavedAtMsKey,
        );
        final storedAtMs = int.tryParse((storedAtRaw ?? '').trim()) ?? 0;
        if (storedAtMs > 0) {
          final age = DateTime.now().difference(
            DateTime.fromMillisecondsSinceEpoch(storedAtMs),
          );
          if (age > _maxStoredPurchaseTokenAge) {
            await _deleteSecureValue(_secureLastPurchaseTokenKey);
            await _deleteSecureValue(_secureLastPurchaseTokenSavedAtMsKey);
            _sessionPurchaseToken = null;
            return '';
          }
        }
        _sessionPurchaseToken = secureValue;
        await prefs.remove(_lastPurchaseTokenKey);
        return secureValue;
      }
    } catch (_) {
      await OperationalEventService.logEvent(
        'billing_secure_token_read_failed',
      );
    }

    final sessionValue = (_sessionPurchaseToken ?? '').trim();
    if (sessionValue.isNotEmpty) {
      return sessionValue;
    }

    final legacyValue = (prefs.getString(_lastPurchaseTokenKey) ?? '').trim();
    if (legacyValue.isNotEmpty) {
      await _writeLastPurchaseToken(legacyValue, prefs: prefs);
      return legacyValue;
    }
    return '';
  }

  static Future<void> _refreshProductDetails({required bool force}) async {
    if (!force && _cachedProductDetails != null) {
      return;
    }

    if (!_isAndroidPlatform) {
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
    required _BillingSecurityPosture securityPosture,
  }) async {
    final override = _testingOverridesEnabled
        ? _debugBackendVerificationOverride
        : null;
    if (override != null) {
      final raw = await override(
        purchaseToken: purchaseToken,
        orderId: orderId,
        reason: reason,
        purchaseTimeMs: purchaseTimeMs,
        securityPosture: securityPosture.backendPayload,
      );
      final rawProofClaims = Map<String, dynamic>.from(
        (raw['proofClaims'] as Map?) ?? const <String, dynamic>{},
      );
      final overrideProofClaims = rawProofClaims.isEmpty
          ? null
          : _ProofClaimCheck(
              trusted: rawProofClaims['trusted'] == true,
              verifiedAtMs: _readTimestampClaimMs(
                rawProofClaims['verifiedAtMs'],
              ),
              issuedAtMs: _readTimestampClaimMs(rawProofClaims['issuedAtMs']),
              expiresAtMs: _readTimestampClaimMs(rawProofClaims['expiresAtMs']),
              jti: _normalizeBindingValue(rawProofClaims['jti']),
              purchaseTokenHash: _normalizeBindingValue(
                rawProofClaims['purchaseTokenHash'],
              ),
              accountBindingHash: _normalizeBindingValue(
                rawProofClaims['accountBindingHash'],
              ),
              deviceBindingHash: _normalizeBindingValue(
                rawProofClaims['deviceBindingHash'],
              ),
              revoked: rawProofClaims['revoked'] == true,
            );
      return _BackendVerificationResult(
        success: raw['success'] == true,
        message: (raw['message'] as String?)?.trim() ?? 'Verification failed.',
        proofPayloadB64: (raw['proofPayloadB64'] as String?)?.trim(),
        proofSignatureB64: (raw['proofSignatureB64'] as String?)?.trim(),
        proofClaims: overrideProofClaims,
      );
    }

    final normalizedToken = purchaseToken.trim();
    if (normalizedToken.isEmpty) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Missing purchase token from Google Play.',
      );
    }

    final verifyEndpoint = _resolveBackendVerifyUri();
    final sessionEndpoint = _resolveBackendSessionUri();
    if (verifyEndpoint == null || sessionEndpoint == null) {
      return const _BackendVerificationResult(
        success: false,
        message: 'Secure billing verification service is unavailable.',
      );
    }

    final pinSet = _backendTlsPins;
    if (pinSet.isEmpty) {
      await OperationalEventService.logEvent('billing_transport_pins_missing');
      return const _BackendVerificationResult(
        success: false,
        message: _secureTransportUnavailableMessage,
      );
    }

    final gate = await _consumeVerificationAttemptBudget();
    if (!gate.allowed) {
      return _BackendVerificationResult(success: false, message: gate.message);
    }

    final allowedHosts = <String>{
      verifyEndpoint.host.trim().toLowerCase(),
      sessionEndpoint.host.trim().toLowerCase(),
    };

    late final http.Client pinnedClient;
    try {
      pinnedClient = PinnedHttpClient(
        allowedHosts: allowedHosts,
        sha256Pins: pinSet,
        connectTimeout: const Duration(seconds: 12),
      );
    } on PinnedTransportException {
      await OperationalEventService.logEvent(
        'billing_transport_client_init_failed',
      );
      return const _BackendVerificationResult(
        success: false,
        message: _secureTransportUnavailableMessage,
      );
    }

    try {
      final sessionResult = await _createVerificationSession(
        endpoint: sessionEndpoint,
        purchaseToken: normalizedToken,
        reason: reason,
        securityPosture: securityPosture,
        client: pinnedClient,
      );
      final verificationSession = sessionResult.session;
      if (!sessionResult.success || verificationSession == null) {
        return _BackendVerificationResult(
          success: false,
          message: sessionResult.message,
        );
      }

      final prefs = await SharedPreferences.getInstance();
      final expectedPurchaseTokenHash = await _hashSha256Hex(normalizedToken);
      final expectedAccountBindingHash = _normalizeBindingValue(
        verificationSession.accountBindingHint.isNotEmpty
            ? verificationSession.accountBindingHint
            : await _readSensitiveString(
                prefs: prefs,
                secureKey: _secureActiveProofAccountBindingHashKey,
                legacyKey: _activeProofAccountBindingHashKey,
                normalizeLowercase: true,
              ),
      );
      final expectedDeviceBindingHash = _normalizeBindingValue(
        verificationSession.deviceBindingHint.isNotEmpty
            ? verificationSession.deviceBindingHint
            : (securityPosture.deviceBindingHash.isNotEmpty
                  ? securityPosture.deviceBindingHash
                  : await _readSensitiveString(
                      prefs: prefs,
                      secureKey: _secureActiveProofDeviceBindingHashKey,
                      legacyKey: _activeProofDeviceBindingHashKey,
                      normalizeLowercase: true,
                    )),
      );

      final integrityPayload = await _requestPlayIntegrityPayload(
        nonce: verificationSession.integrityNonce,
      );

      if (verificationSession.requiresIntegrity && integrityPayload == null) {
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
        'clientSecurity': securityPosture.backendPayload,
        'verificationSession': {
          'flowId': verificationSession.flowId,
          'issuedAtMs': verificationSession.issuedAtMs,
          'expiresAtMs': verificationSession.expiresAtMs,
        },
        'proofBinding': {
          'purchaseTokenHash': expectedPurchaseTokenHash,
          'purchaseTokenHashAlg': 'sha256',
          if (expectedAccountBindingHash != null)
            'expectedAccountBindingHash': expectedAccountBindingHash,
          if (expectedDeviceBindingHash != null)
            'expectedDeviceBindingHash': expectedDeviceBindingHash,
          if (verificationSession.minIssuedAtMs != null)
            'minIssuedAtMs': verificationSession.minIssuedAtMs,
        },
        if (integrityPayload != null)
          'integrity': {
            'token': integrityPayload.token,
            'nonce': integrityPayload.nonce,
            'cloudProjectNumber': _playIntegrityCloudProjectNumber,
          },
      };

      http.Response response;
      try {
        response = await pinnedClient
            .post(
              verifyEndpoint,
              headers: {
                'content-type': 'application/json',
                'authorization': 'Bearer ${verificationSession.authToken}',
                'x-billing-verification-flow-id': verificationSession.flowId,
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
      } on PinnedTransportException {
        await OperationalEventService.logEvent(
          'billing_verify_transport_pinning_failed',
        );
        return const _BackendVerificationResult(
          success: false,
          message: _secureTransportFailureMessage,
        );
      } catch (_) {
        return const _BackendVerificationResult(
          success: false,
          message:
              'Could not reach billing verification service. Please try again.',
        );
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          return const _BackendVerificationResult(
            success: false,
            message:
                'Secure billing session expired. Please retry purchase verification.',
          );
        }
        if (response.statusCode == 429) {
          final cooldown = await _persistServerRateLimitCooldown(
            headers: response.headers,
            eventName: 'billing_verify_server_rate_limited',
          );
          return _BackendVerificationResult(
            success: false,
            message: _serverRateLimitMessage(cooldown),
          );
        }
        return const _BackendVerificationResult(
          success: false,
          message:
              'Billing verification failed. Please retry or tap Restore Purchases.',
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

      await _storeRevocationHintsFromServerPayload(payload);

      final verified = payload['verified'] == true;
      final entitlement = Map<String, dynamic>.from(
        (payload['entitlement'] as Map?) ?? <String, dynamic>{},
      );
      final revocation = Map<String, dynamic>.from(
        (payload['revocation'] as Map?) ?? <String, dynamic>{},
      );
      final active = entitlement['active'] == true;
      final responseProductId =
          (entitlement['productId'] as String?)?.trim() ?? '';
      final entitlementRevoked =
          payload['revoked'] == true ||
          entitlement['revoked'] == true ||
          revocation['revoked'] == true;

      if (entitlementRevoked) {
        return const _BackendVerificationResult(
          success: false,
          message:
              'This Remove Ads entitlement was revoked. Use Restore Purchases to revalidate.',
        );
      }

      if (!verified || !active || responseProductId != _productId) {
        return const _BackendVerificationResult(
          success: false,
          message:
              'Purchase could not be verified securely. Please use Restore Purchases.',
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

      final proofCheck = await _validateProofClaims(
        payloadB64: proofPayloadB64,
        now: DateTime.now(),
        expectedFlowId: verificationSession.flowId,
        expectedPurchaseTokenHash: expectedPurchaseTokenHash,
        expectedAccountBindingHash: expectedAccountBindingHash,
        expectedDeviceBindingHash: expectedDeviceBindingHash,
        expectedMinIssuedAtMs: verificationSession.minIssuedAtMs,
      );
      if (!proofCheck.trusted) {
        return const _BackendVerificationResult(
          success: false,
          message: 'Entitlement proof payload check failed.',
        );
      }

      final replayReason = await _evaluateProofReplayAndRevocation(
        proofCheck: proofCheck,
        allowJtiRotation: true,
      );
      if (replayReason != null) {
        return const _BackendVerificationResult(
          success: false,
          message:
              'Entitlement proof was rejected by replay or revocation policy.',
        );
      }

      await _recordVerificationSuccess();

      return _BackendVerificationResult(
        success: true,
        message: 'Verified',
        proofPayloadB64: proofPayloadB64,
        proofSignatureB64: proofSignatureB64,
        proofClaims: proofCheck,
      );
    } finally {
      pinnedClient.close();
    }
  }

  static Future<_VerificationSessionResult> _createVerificationSession({
    required Uri endpoint,
    required String purchaseToken,
    required String reason,
    required _BillingSecurityPosture securityPosture,
    required http.Client client,
  }) async {
    final idempotencyKey = await _buildSessionIdempotencyKey(
      purchaseToken: purchaseToken,
      reason: reason,
      securityPosture: securityPosture,
    );
    final body = <String, Object?>{
      'platform': 'android',
      'packageName': _androidPackageName,
      'productId': _productId,
      'purchaseToken': purchaseToken,
      'verificationReason': reason,
      'idempotency_key': idempotencyKey,
      'clientSecurity': securityPosture.backendPayload,
      'requestedAtMs': DateTime.now().millisecondsSinceEpoch,
    };

    http.Response response;
    try {
      response = await client
          .post(
            endpoint,
            headers: {
              'content-type': 'application/json',
              'idempotency-key': idempotencyKey,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
    } on PinnedTransportException {
      await OperationalEventService.logEvent(
        'billing_session_transport_pinning_failed',
      );
      return const _VerificationSessionResult(
        success: false,
        message: _secureTransportFailureMessage,
      );
    } on TimeoutException {
      return const _VerificationSessionResult(
        success: false,
        message: 'Could not start secure billing verification. Please retry.',
      );
    } catch (_) {
      return const _VerificationSessionResult(
        success: false,
        message:
            'Could not reach secure billing verification service. Please retry.',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == 429) {
        final cooldown = await _persistServerRateLimitCooldown(
          headers: response.headers,
          eventName: 'billing_session_server_rate_limited',
        );
        return _VerificationSessionResult(
          success: false,
          message: _serverRateLimitMessage(cooldown),
        );
      }
      return const _VerificationSessionResult(
        success: false,
        message:
            'Could not start secure billing verification. Please try again.',
      );
    }

    Map<String, dynamic> payload;
    try {
      payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (_) {
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session response was invalid.',
      );
    }

    final sessionPayload = Map<String, dynamic>.from(
      (payload['session'] as Map?) ??
          (payload['verificationSession'] as Map?) ??
          payload,
    );

    String readSessionString(List<String> keys) {
      for (final key in keys) {
        final value = (sessionPayload[key] as String?)?.trim();
        if (value != null && value.isNotEmpty) {
          return value;
        }
      }
      return '';
    }

    final authToken = readSessionString(const [
      'authToken',
      'token',
      'sessionToken',
    ]);
    final flowId = readSessionString(const [
      'flowId',
      'verificationFlowId',
      'sessionId',
    ]);
    final integrityNonce = readSessionString(const [
      'integrityNonce',
      'nonce',
      'attestationNonce',
    ]);
    final accountBindingHint =
        _normalizeBindingValue(
          readSessionString(const [
            'accountBindingHash',
            'accountHash',
            'account_binding_hash',
          ]),
        ) ??
        '';
    final deviceBindingHint =
        _normalizeBindingValue(
          readSessionString(const [
            'deviceBindingHash',
            'deviceHash',
            'device_binding_hash',
          ]),
        ) ??
        '';

    final issuedAtMs = _readTimestampClaimMs(
      sessionPayload['issuedAtMs'] ?? sessionPayload['issued_at_ms'],
    );
    final expiresAtMs = _readTimestampClaimMs(
      sessionPayload['expiresAtMs'] ??
          sessionPayload['expires_at_ms'] ??
          sessionPayload['exp'],
    );
    final requiresIntegrity =
        _readBoolClaim(
          primary: sessionPayload['requiresIntegrity'],
          fallback: sessionPayload['requireIntegrity'],
        ) ??
        true;
    final minIssuedAtMs = _readTimestampClaimMs(
      sessionPayload['minProofIssuedAtMs'] ??
          sessionPayload['minIssuedAtMs'] ??
          sessionPayload['min_iat_ms'],
    );

    if (authToken.isEmpty || flowId.isEmpty || integrityNonce.isEmpty) {
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session payload is incomplete.',
      );
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (expiresAtMs == null) {
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session is missing an expiry timestamp.',
      );
    }

    if (expiresAtMs + _sessionClockSkewAllowance.inMilliseconds <= nowMs) {
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session expired. Please retry.',
      );
    }

    if (expiresAtMs - nowMs >
        _maxSessionTtl.inMilliseconds +
            _sessionClockSkewAllowance.inMilliseconds) {
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session TTL is invalid.',
      );
    }

    if (issuedAtMs != null &&
        issuedAtMs > nowMs + _sessionClockSkewAllowance.inMilliseconds) {
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session timing is invalid.',
      );
    }

    return _VerificationSessionResult(
      success: true,
      message: 'Session ready',
      session: _VerificationSession(
        authToken: authToken,
        flowId: flowId,
        integrityNonce: integrityNonce,
        issuedAtMs: issuedAtMs,
        expiresAtMs: expiresAtMs,
        requiresIntegrity: requiresIntegrity,
        accountBindingHint: accountBindingHint,
        deviceBindingHint: deviceBindingHint,
        minIssuedAtMs: minIssuedAtMs,
      ),
    );
  }

  static Future<_VerificationAttemptGate>
  _consumeVerificationAttemptBudget() async {
    final prefs = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final serverBackoffUntilMs =
        prefs.getInt(_verificationServerBackoffUntilMsKey) ?? 0;
    if (serverBackoffUntilMs > nowMs) {
      final remainingMs = serverBackoffUntilMs - nowMs;
      return _VerificationAttemptGate(
        allowed: false,
        message: _serverRateLimitMessage(
          Duration(milliseconds: remainingMs),
        ),
      );
    }

    final backoffUntilMs = prefs.getInt(_verificationBackoffUntilMsKey) ?? 0;
    if (backoffUntilMs > nowMs) {
      return const _VerificationAttemptGate(
        allowed: false,
        message:
            'Too many verification attempts detected. Please wait a moment and retry.',
      );
    }

    final windowStartMs = prefs.getInt(_verificationWindowStartedAtMsKey) ?? 0;
    var attemptsInWindow = prefs.getInt(_verificationAttemptCountKey) ?? 0;

    final windowExpired =
        windowStartMs <= 0 ||
        nowMs - windowStartMs > _verificationAttemptWindow.inMilliseconds;
    final effectiveWindowStartMs = windowExpired ? nowMs : windowStartMs;
    if (windowExpired) {
      attemptsInWindow = 0;
    }

    attemptsInWindow += 1;
    await prefs.setInt(
      _verificationWindowStartedAtMsKey,
      effectiveWindowStartMs,
    );
    await prefs.setInt(_verificationAttemptCountKey, attemptsInWindow);

    if (attemptsInWindow > _maxVerificationAttemptsPerWindow) {
      final backoffUntil = nowMs + _verificationBackoff.inMilliseconds;
      await prefs.setInt(_verificationBackoffUntilMsKey, backoffUntil);
      await OperationalEventService.logEvent(
        'billing_verification_rate_limited',
      );
      return const _VerificationAttemptGate(
        allowed: false,
        message:
            'Too many verification attempts detected. Please wait a moment and retry.',
      );
    }

    return const _VerificationAttemptGate(allowed: true, message: 'Allowed');
  }

  static Future<void> _recordVerificationSuccess() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _verificationWindowStartedAtMsKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    await prefs.setInt(_verificationAttemptCountKey, 0);
    await prefs.setInt(_verificationBackoffUntilMsKey, 0);
    await prefs.setInt(_verificationServerBackoffUntilMsKey, 0);
  }

  static Future<_IntegrityPayload?> _requestPlayIntegrityPayload({
    required String nonce,
  }) async {
    if (!_isAndroidPlatform) {
      return null;
    }

    if (_playIntegrityCloudProjectNumber <= 0) {
      return null;
    }

    final normalizedNonce = nonce.trim();
    if (normalizedNonce.isEmpty) {
      return null;
    }

    try {
      final token = await NativeChannelService.requestPlayIntegrityToken(
        nonce: normalizedNonce,
        cloudProjectNumber: _playIntegrityCloudProjectNumber,
      );
      if (token == null || token.trim().isEmpty) {
        return null;
      }
      return _IntegrityPayload(nonce: normalizedNonce, token: token);
    } catch (_) {
      await OperationalEventService.logEvent('play_integrity_request_failed');
      return null;
    }
  }

  static Future<void> _applyVerifiedEntitlement({
    required String proofPayloadB64,
    required String proofSignatureB64,
    required _ProofClaimCheck proofClaims,
  }) async {
    await _writeSecureValue(_secureProofPayloadKey, proofPayloadB64);
    await _writeSecureValue(_secureProofSignatureKey, proofSignatureB64);

    final prefs = await SharedPreferences.getInstance();
    await _persistProofBindingState(prefs: prefs, proofCheck: proofClaims);
    await _setVerified(true);
    await _setStatus(BillingStatus.active);
    await prefs.setBool(_storeAvailableKey, true);
    await prefs.setInt(
      _lastVerifiedAtMsKey,
      proofClaims.verifiedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  static Future<bool> _verifySignedEntitlementProof({
    required String payloadB64,
    required String signatureB64,
  }) async {
    final override = _testingOverridesEnabled
        ? _debugSignedProofVerificationOverride
        : null;
    if (override != null) {
      return override(payloadB64: payloadB64, signatureB64: signatureB64);
    }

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
      final publicKey = SimplePublicKey(
        publicKeyBytes,
        type: KeyPairType.ed25519,
      );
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
    if (!_isAndroidPlatform) {
      return false;
    }

    final hasSessionEndpoint = _resolveBackendSessionUri() != null;
    final hasVerifyEndpoint = _resolveBackendVerifyUri() != null;
    final hasPublicKey = _backendSigningPublicKeyB64.trim().isNotEmpty;
    final hasTlsPins = _backendTlsPins.isNotEmpty;
    final hasIntegrityProject = _playIntegrityCloudProjectNumber > 0;
    final hasProductId = _productId.isNotEmpty;
    final hasReleaseSigningExpectation =
        _expectedReleaseSigningCertSha256.isNotEmpty;

    if (kReleaseMode) {
      return hasSessionEndpoint &&
          hasVerifyEndpoint &&
          hasPublicKey &&
          hasTlsPins &&
          hasIntegrityProject &&
          hasProductId &&
          hasReleaseSigningExpectation;
    }

    return hasSessionEndpoint &&
        hasVerifyEndpoint &&
        hasPublicKey &&
        hasProductId;
  }

  static bool _checkedRecently({
    required int lastCheckMs,
    required DateTime now,
  }) {
    if (lastCheckMs <= 0) {
      return false;
    }
    final lastCheck = DateTime.fromMillisecondsSinceEpoch(lastCheckMs);
    return now.difference(lastCheck) < const Duration(minutes: 2);
  }

  static BillingSnapshot _buildSnapshot(SharedPreferences prefs) {
    final rawStatus = prefs.getString(_statusKey) ?? BillingStatus.none.name;
    final persistedStatus = BillingStatus.values.firstWhere(
      (value) => value.name == rawStatus,
      orElse: () => BillingStatus.none,
    );

    final verifiedPurchase = prefs.getBool(_verifiedPurchaseKey) ?? false;
    final storedStoreAvailable = prefs.getBool(_storeAvailableKey) ?? false;
    final priceLabel =
        prefs.getString(_priceLabelKey) ??
        _cachedProductDetails?.price ??
        _defaultPriceLabel;

    final lastVerifiedAtMs = prefs.getInt(_lastVerifiedAtMsKey) ?? 0;
    final lastCheckedAtMs = prefs.getInt(_lastCheckedAtMsKey) ?? 0;

    final lastVerifiedAt = lastVerifiedAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(lastVerifiedAtMs)
        : null;
    final lastCheckedAt = lastCheckedAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(lastCheckedAtMs)
        : null;

    final now = DateTime.now();
    final storeAvailabilityFresh =
      lastCheckedAt != null &&
      now.difference(lastCheckedAt) <= _storeAvailabilityFreshFor;
    final storeAvailable = storedStoreAvailable && storeAvailabilityFresh;

    var offlineGraceActive = false;
    Duration? offlineGraceRemaining;
    if (!storeAvailable && verifiedPurchase && lastVerifiedAt != null) {
      final elapsed = now.difference(lastVerifiedAt);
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

    if (persisted == BillingStatus.canceled ||
        persisted == BillingStatus.none) {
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
      final remainingHours = (offlineGraceRemaining?.inHours ?? 0).clamp(
        0,
        9999,
      );
      return 'Offline mode: Remove Ads remains active from your last secure verification ($remainingHours h left).';
    }
    if (status == BillingStatus.pending && verifiedPurchase) {
      return 'Purchase exists but secure verification is pending. Keep internet on and tap Restore Purchases.';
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
    final override = _testingOverridesEnabled ? _debugOnlineOverride : null;
    if (override != null) {
      return override();
    }
    try {
      final results = await Connectivity().checkConnectivity();
      return !results.contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _isStoreAvailable() async {
    final override = _testingOverridesEnabled
        ? _debugStoreAvailabilityOverride
        : null;
    if (override != null) {
      return override();
    }
    return _inAppPurchase.isAvailable();
  }

  static Future<_BillingSecurityPosture> _getSecurityPosture({
    required bool forceRefresh,
  }) async {
    final override = _testingOverridesEnabled
        ? _debugSecurityPostureOverride
        : null;
    if (override != null) {
      final raw = await override(forceRefresh: forceRefresh);
      return _BillingSecurityPosture.fromNativeMap(
        raw,
        expectedSigningDigest: _expectedReleaseSigningCertSha256,
        releaseMode: kReleaseMode,
      );
    }

    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedSecurityPosture != null &&
        _cachedSecurityPostureAt != null &&
        now.difference(_cachedSecurityPostureAt!) <
            const Duration(minutes: 2)) {
      return _cachedSecurityPosture!;
    }

    if (!_isAndroidPlatform) {
      const trusted = _BillingSecurityPosture.trusted();
      _cachedSecurityPosture = trusted;
      _cachedSecurityPostureAt = now;
      return trusted;
    }

    Map<String, dynamic> raw;
    try {
      raw = await NativeChannelService.getBillingSecurityPosture();
    } catch (_) {
      raw = const <String, dynamic>{};
    }

    final posture = _BillingSecurityPosture.fromNativeMap(
      raw,
      expectedSigningDigest: _expectedReleaseSigningCertSha256,
      releaseMode: kReleaseMode,
    );
    _cachedSecurityPosture = posture;
    _cachedSecurityPostureAt = now;
    return posture;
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
      final securityPosture = await _getSecurityPosture(forceRefresh: false);

      if (securityPosture.requiresLiveValidation) {
        if (flaggedVerified) {
          await _setVerified(false);
          await _setStatus(BillingStatus.pending);
        }
        return;
      }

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

      final expectedPurchaseToken = await _readLastPurchaseToken(localPrefs);
      if (expectedPurchaseToken.isEmpty) {
        await _invalidateLocalEntitlement(
          localPrefs,
          clearStoredProof: true,
          reason: 'missing_purchase_token_for_secure_proof',
        );
        return;
      }

      final expectedAccountBindingHash = _normalizeBindingValue(
        await _readSensitiveString(
          prefs: localPrefs,
          secureKey: _secureActiveProofAccountBindingHashKey,
          legacyKey: _activeProofAccountBindingHashKey,
          normalizeLowercase: true,
        ),
      );
      final expectedDeviceBindingHash = _normalizeBindingValue(
        securityPosture.deviceBindingHash.isNotEmpty
            ? securityPosture.deviceBindingHash
            : await _readSensitiveString(
                prefs: localPrefs,
                secureKey: _secureActiveProofDeviceBindingHashKey,
                legacyKey: _activeProofDeviceBindingHashKey,
                normalizeLowercase: true,
              ),
      );

      final signatureValid = await _verifySignedEntitlementProof(
        payloadB64: proof.payloadB64,
        signatureB64: proof.signatureB64,
      );
      final claimCheck = await _validateProofClaims(
        payloadB64: proof.payloadB64,
        now: DateTime.now(),
        expectedPurchaseTokenHash: await _hashSha256Hex(expectedPurchaseToken),
        expectedAccountBindingHash: expectedAccountBindingHash,
        expectedDeviceBindingHash: expectedDeviceBindingHash,
      );
      final replayReason = await _evaluateProofReplayAndRevocation(
        proofCheck: claimCheck,
        allowJtiRotation: false,
      );

      if (!signatureValid || !claimCheck.trusted || replayReason != null) {
        await _invalidateLocalEntitlement(
          localPrefs,
          clearStoredProof: true,
          reason: !signatureValid
              ? 'invalid_secure_proof_signature'
              : replayReason ?? 'invalid_secure_proof_claims',
        );
        return;
      }

      await _persistProofBindingState(
        prefs: localPrefs,
        proofCheck: claimCheck,
      );

      final shouldMarkVerified = !flaggedVerified;
      final hasVerifiedTimestamp =
          (localPrefs.getInt(_lastVerifiedAtMsKey) ?? 0) > 0;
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
    final override = _testingOverridesEnabled
        ? _debugStoredProofOverride
        : null;
    if (override != null) {
      final raw = await override();
      final payload = (raw?['payloadB64'] ?? '').trim();
      final signature = (raw?['signatureB64'] ?? '').trim();
      if (payload.isEmpty || signature.isEmpty) {
        return null;
      }
      return _StoredProofMaterial(payloadB64: payload, signatureB64: signature);
    }

    final payload =
        (await _readSecureValue(_secureProofPayloadKey))?.trim() ?? '';
    final signature =
        (await _readSecureValue(_secureProofSignatureKey))?.trim() ?? '';
    if (payload.isEmpty || signature.isEmpty) {
      return null;
    }
    return _StoredProofMaterial(payloadB64: payload, signatureB64: signature);
  }

  static Future<void> _writeSecureValue(String key, String value) async {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      await _deleteSecureValue(key);
      return;
    }
    try {
      await _secureStorage.write(key: key, value: normalized);
      _secureMemoryFallback.remove(key);
    } catch (_) {
      _secureMemoryFallback[key] = normalized;
    }
  }

  static Future<String?> _readSecureValue(String key) async {
    try {
      final secureValue = (await _secureStorage.read(key: key))?.trim();
      if (secureValue != null && secureValue.isNotEmpty) {
        _secureMemoryFallback.remove(key);
        return secureValue;
      }
    } catch (_) {
      // Use in-memory fallback when secure storage is unavailable.
    }

    final memoryValue = _secureMemoryFallback[key]?.trim();
    if (memoryValue == null || memoryValue.isEmpty) {
      return null;
    }
    return memoryValue;
  }

  static Future<void> _deleteSecureValue(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } catch (_) {
      // In-memory state is still cleared below.
    }
    _secureMemoryFallback.remove(key);
  }

  static Future<_ProofClaimCheck> _validateProofClaims({
    required String payloadB64,
    required DateTime now,
    String? expectedFlowId,
    String? expectedPurchaseTokenHash,
    String? expectedAccountBindingHash,
    String? expectedDeviceBindingHash,
    int? expectedMinIssuedAtMs,
  }) async {
    final override = _testingOverridesEnabled
        ? _debugProofClaimValidationOverride
        : null;
    if (override != null) {
      final raw = override(payloadB64: payloadB64, now: now);
      return _ProofClaimCheck(
        trusted: raw['trusted'] == true,
        verifiedAtMs: _readTimestampClaimMs(raw['verifiedAtMs']),
        issuedAtMs: _readTimestampClaimMs(raw['issuedAtMs']),
        expiresAtMs: _readTimestampClaimMs(raw['expiresAtMs']),
        jti: _normalizeBindingValue(raw['jti']),
        purchaseTokenHash: _normalizeBindingValue(raw['purchaseTokenHash']),
        accountBindingHash: _normalizeBindingValue(raw['accountBindingHash']),
        deviceBindingHash: _normalizeBindingValue(raw['deviceBindingHash']),
        revoked: raw['revoked'] == true,
      );
    }

    final payloadBytes = _decodeBase64Url(payloadB64);
    if (payloadBytes == null || payloadBytes.isEmpty) {
      return const _ProofClaimCheck(trusted: false);
    }

    Map<String, dynamic> payload;
    try {
      payload = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(payloadBytes)) as Map,
      );
    } catch (_) {
      return const _ProofClaimCheck(trusted: false);
    }

    final entitlement = Map<String, dynamic>.from(
      (payload['entitlement'] as Map?) ?? <String, dynamic>{},
    );

    final jti = _normalizeBindingValue(
      _readStringClaim(
        primary: entitlement['jti'],
        fallback: payload['jti'] ?? payload['proofId'],
      ),
    );
    final active = _readBoolClaim(
      primary: entitlement['active'],
      fallback: payload['active'],
    );
    final productId = _readStringClaim(
      primary: entitlement['productId'],
      fallback: payload['productId'] ?? payload['product_id'],
    );
    final flowId = _readStringClaim(
      primary:
          entitlement['verificationFlowId'] ??
          entitlement['flowId'] ??
          entitlement['sessionFlowId'] ??
          entitlement['verification_flow_id'],
      fallback:
          payload['verificationFlowId'] ??
          payload['flowId'] ??
          payload['sessionFlowId'] ??
          payload['verification_flow_id'],
    );
    final packageName = _readStringClaim(
      primary: entitlement['packageName'] ?? entitlement['package_name'],
      fallback: payload['packageName'] ?? payload['package_name'],
    );
    final purchaseTokenHash = _normalizeHashClaim(
      primary:
          entitlement['purchaseTokenHash'] ??
          entitlement['purchase_token_hash'],
      fallback: payload['purchaseTokenHash'] ?? payload['purchase_token_hash'],
    );
    final accountBindingHash = _normalizeHashClaim(
      primary:
          entitlement['accountBindingHash'] ??
          entitlement['account_hash'] ??
          entitlement['accountBinding'],
      fallback:
          payload['accountBindingHash'] ??
          payload['account_hash'] ??
          payload['accountBinding'],
    );
    final deviceBindingHash = _normalizeHashClaim(
      primary:
          entitlement['deviceBindingHash'] ??
          entitlement['device_hash'] ??
          entitlement['deviceBinding'],
      fallback:
          payload['deviceBindingHash'] ??
          payload['device_hash'] ??
          payload['deviceBinding'],
    );
    final revokedClaim = _readBoolClaim(
      primary: entitlement['revoked'],
      fallback: payload['revoked'],
    );

    final issuedAtMs = _readTimestampClaimMs(
      entitlement['issuedAtMs'] ??
          entitlement['issued_at_ms'] ??
          entitlement['iatMs'] ??
          payload['issuedAtMs'] ??
          payload['issued_at_ms'] ??
          payload['iatMs'] ??
          payload['iat'],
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
          issuedAtMs,
    );

    final normalizedExpectedPurchaseHash = _normalizeBindingValue(
      expectedPurchaseTokenHash,
    )?.toLowerCase();
    final normalizedExpectedAccountBinding = _normalizeBindingValue(
      expectedAccountBindingHash,
    )?.toLowerCase();
    final normalizedExpectedDeviceBinding = _normalizeBindingValue(
      expectedDeviceBindingHash,
    )?.toLowerCase();

    final nowMs = now.millisecondsSinceEpoch;
    final hasIat = issuedAtMs != null;
    final hasExp = expiresAtMs != null;
    final notExpired =
        hasExp && expiresAtMs + _proofClockSkewAllowance.inMilliseconds > nowMs;
    final iatNotInFuture =
        hasIat && issuedAtMs <= nowMs + _proofClockSkewAllowance.inMilliseconds;
    final iatBeforeExp =
        hasIat &&
        hasExp &&
        issuedAtMs <= expiresAtMs + _proofClockSkewAllowance.inMilliseconds;
    final ttlValid =
        hasIat &&
        hasExp &&
        expiresAtMs - issuedAtMs <=
            _maxProofTtl.inMilliseconds +
                _proofClockSkewAllowance.inMilliseconds;
    final minIssuedAtSatisfied =
        expectedMinIssuedAtMs == null ||
        (issuedAtMs != null &&
            issuedAtMs + _proofClockSkewAllowance.inMilliseconds >=
                expectedMinIssuedAtMs);

    final productMatches = productId == _productId;
    final packageMatches = kReleaseMode
        ? packageName == _androidPackageName
        : packageName == null || packageName == _androidPackageName;
    final activeMatches = kReleaseMode ? active == true : active != false;
    final flowMatches =
        expectedFlowId == null ||
        (flowId != null && flowId.trim() == expectedFlowId.trim());

    final hasRequiredJti = jti != null;
    final purchaseTokenHashMatches = normalizedExpectedPurchaseHash == null
        ? purchaseTokenHash != null
        : purchaseTokenHash == normalizedExpectedPurchaseHash;
    final accountBindingMatches = normalizedExpectedAccountBinding == null
        ? (kReleaseMode ? accountBindingHash != null : true)
        : accountBindingHash == normalizedExpectedAccountBinding;
    final deviceBindingMatches = normalizedExpectedDeviceBinding == null
        ? (kReleaseMode ? deviceBindingHash != null : true)
        : deviceBindingHash == normalizedExpectedDeviceBinding;
    final revoked = revokedClaim == true;

    return _ProofClaimCheck(
      trusted:
          activeMatches &&
          productMatches &&
          packageMatches &&
          flowMatches &&
          hasRequiredJti &&
          hasIat &&
          hasExp &&
          notExpired &&
          iatNotInFuture &&
          iatBeforeExp &&
          ttlValid &&
          minIssuedAtSatisfied &&
          purchaseTokenHashMatches &&
          accountBindingMatches &&
          deviceBindingMatches &&
          !revoked,
      verifiedAtMs: verifiedAtMs,
      issuedAtMs: issuedAtMs,
      expiresAtMs: expiresAtMs,
      jti: jti,
      purchaseTokenHash: purchaseTokenHash,
      accountBindingHash: accountBindingHash,
      deviceBindingHash: deviceBindingHash,
      revoked: revoked,
    );
  }

  static String? _normalizeBindingValue(Object? value) {
    if (value is! String) {
      return null;
    }
    final normalized = value.trim();
    if (normalized.isEmpty) {
      return null;
    }
    return normalized;
  }

  static String? _normalizeHashClaim({Object? primary, Object? fallback}) {
    final value = _readStringClaim(primary: primary, fallback: fallback);
    if (value == null) {
      return null;
    }
    final normalized = value.trim().toLowerCase();
    if (normalized.isEmpty) {
      return null;
    }
    return normalized;
  }

  static Future<String> _hashSha256Hex(String raw) async {
    final normalized = raw.trim();
    if (normalized.isEmpty) {
      return '';
    }
    final digest = await Sha256().hash(utf8.encode(normalized));
    return digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static Duration? _readRetryAfterDuration(Map<String, String> headers) {
    String? headerValue;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'retry-after') {
        headerValue = entry.value;
        break;
      }
    }
    if (headerValue == null) {
      return null;
    }

    final trimmed = headerValue.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final seconds = int.tryParse(trimmed);
    if (seconds != null && seconds > 0) {
      return Duration(seconds: seconds);
    }

    try {
      final retryAt = HttpDate.parse(trimmed);
      final now = DateTime.now().toUtc();
      if (retryAt.isAfter(now)) {
        return retryAt.difference(now);
      }
    } catch (_) {
      return null;
    }

    return null;
  }

  static Duration _sanitizeServerRateLimitBackoff(Duration? retryAfter) {
    final fallback = _verificationBackoff;
    if (retryAfter == null || retryAfter.inMilliseconds <= 0) {
      return fallback;
    }
    if (
        retryAfter.inMilliseconds >
        _maxServerRateLimitBackoff.inMilliseconds) {
      return _maxServerRateLimitBackoff;
    }
    return retryAfter;
  }

  static String _serverRateLimitMessage(Duration cooldown) {
    final seconds = cooldown.inSeconds <= 0 ? 1 : cooldown.inSeconds;
    return 'Verification is temporarily rate limited. Please wait $seconds seconds and try again.';
  }

  static Future<Duration> _persistServerRateLimitCooldown({
    required Map<String, String> headers,
    required String eventName,
  }) async {
    final cooldown = _sanitizeServerRateLimitBackoff(
      _readRetryAfterDuration(headers),
    );
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cooldownUntilMs = nowMs + cooldown.inMilliseconds;

    final prefs = await SharedPreferences.getInstance();
    final existingUntilMs =
        prefs.getInt(_verificationServerBackoffUntilMsKey) ?? 0;
    if (cooldownUntilMs > existingUntilMs) {
      await prefs.setInt(_verificationServerBackoffUntilMsKey, cooldownUntilMs);
    }

    await OperationalEventService.logEvent(
      eventName,
      fields: {'retry_after_ms': cooldown.inMilliseconds},
    );

    return cooldown;
  }

  static Future<String> _buildSessionIdempotencyKey({
    required String purchaseToken,
    required String reason,
    required _BillingSecurityPosture securityPosture,
  }) async {
    final purchaseTokenHash = await _hashSha256Hex(purchaseToken);
    final bucketSpanMs = _verificationSessionIdempotencyBucket.inMilliseconds;
    final bucket = DateTime.now().millisecondsSinceEpoch ~/ bucketSpanMs;
    final raw = [
      purchaseTokenHash,
      _androidPackageName,
      _productId,
      reason.trim(),
      securityPosture.deviceBindingHash.trim().toLowerCase(),
      '$bucket',
    ].join('|');
    final digest = await _hashSha256Hex(raw);
    final suffix = digest.isEmpty ? '$bucket' : digest.substring(0, 24);
    return 'billsess-$bucket-$suffix';
  }

  static List<String> _readStringListClaim(Object? raw) {
    if (raw is List) {
      return raw
          .map((value) => value?.toString().trim() ?? '')
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        return const <String>[];
      }
      return <String>[trimmed];
    }
    return const <String>[];
  }

  static Set<String> _readSetFromPrefs(
    SharedPreferences prefs,
    String key, {
    required bool normalizeLowercase,
  }) {
    final raw = (prefs.getString(key) ?? '').trim();
    if (raw.isEmpty) {
      return <String>{};
    }

    return _decodeSetFromSerialized(
      raw,
      normalizeLowercase: normalizeLowercase,
    );
  }

  static Set<String> _decodeSetFromSerialized(
    String raw, {
    required bool normalizeLowercase,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return <String>{};
    }

    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) {
        return <String>{};
      }
      return decoded
          .map((value) => value?.toString().trim() ?? '')
          .where((value) => value.isNotEmpty)
          .map((value) => normalizeLowercase ? value.toLowerCase() : value)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> _writeSensitiveString({
    required SharedPreferences prefs,
    required String secureKey,
    required String legacyKey,
    required String? value,
    required bool normalizeLowercase,
  }) async {
    final normalized = _normalizeBindingValue(value);
    if (normalized == null) {
      await _deleteSecureValue(secureKey);
      await prefs.remove(legacyKey);
      return;
    }

    final toStore = normalizeLowercase ? normalized.toLowerCase() : normalized;
    await _writeSecureValue(secureKey, toStore);
    await prefs.remove(legacyKey);
  }

  static Future<void> _writeSensitiveInt({
    required SharedPreferences prefs,
    required String secureKey,
    required String legacyKey,
    required int? value,
  }) async {
    if (value == null || value <= 0) {
      await _deleteSecureValue(secureKey);
      await prefs.remove(legacyKey);
      return;
    }

    await _writeSecureValue(secureKey, value.toString());
    await prefs.remove(legacyKey);
  }

  static Future<String?> _readSensitiveString({
    required SharedPreferences prefs,
    required String secureKey,
    required String legacyKey,
    required bool normalizeLowercase,
  }) async {
    final secureValue = _normalizeBindingValue(
      await _readSecureValue(secureKey),
    );
    if (secureValue != null) {
      await prefs.remove(legacyKey);
      return normalizeLowercase ? secureValue.toLowerCase() : secureValue;
    }

    final legacyValue = _normalizeBindingValue(prefs.getString(legacyKey));
    if (legacyValue == null) {
      return null;
    }

    final normalizedLegacy = normalizeLowercase
        ? legacyValue.toLowerCase()
        : legacyValue;
    await _writeSecureValue(secureKey, normalizedLegacy);
    await prefs.remove(legacyKey);
    return normalizedLegacy;
  }

  static Future<int?> _readSensitiveInt({
    required SharedPreferences prefs,
    required String secureKey,
    required String legacyKey,
  }) async {
    final secureRaw = _normalizeBindingValue(await _readSecureValue(secureKey));
    if (secureRaw != null) {
      final parsed = int.tryParse(secureRaw);
      if (parsed != null && parsed > 0) {
        await prefs.remove(legacyKey);
        return parsed;
      }
      await _deleteSecureValue(secureKey);
    }

    final legacyValue = prefs.getInt(legacyKey);
    if (legacyValue == null || legacyValue <= 0) {
      return null;
    }

    await _writeSecureValue(secureKey, legacyValue.toString());
    await prefs.remove(legacyKey);
    return legacyValue;
  }

  static Future<Set<String>> _readSensitiveSet({
    required SharedPreferences prefs,
    required String secureKey,
    required String legacyKey,
    required bool normalizeLowercase,
  }) async {
    final secureRaw = (await _readSecureValue(secureKey))?.trim() ?? '';
    if (secureRaw.isNotEmpty) {
      await prefs.remove(legacyKey);
      return _decodeSetFromSerialized(
        secureRaw,
        normalizeLowercase: normalizeLowercase,
      );
    }

    final legacyValues = _readSetFromPrefs(
      prefs,
      legacyKey,
      normalizeLowercase: normalizeLowercase,
    );
    if (legacyValues.isEmpty) {
      return <String>{};
    }

    await _writeSensitiveSet(
      prefs: prefs,
      secureKey: secureKey,
      legacyKey: legacyKey,
      values: legacyValues,
      normalizeLowercase: normalizeLowercase,
    );
    return legacyValues;
  }

  static Future<void> _writeSensitiveSet({
    required SharedPreferences prefs,
    required String secureKey,
    required String legacyKey,
    required Iterable<String> values,
    required bool normalizeLowercase,
  }) async {
    final normalizedValues = <String>[];
    for (final value in values) {
      final normalized = value.trim();
      if (normalized.isEmpty) {
        continue;
      }
      final finalValue = normalizeLowercase
          ? normalized.toLowerCase()
          : normalized;
      if (!normalizedValues.contains(finalValue)) {
        normalizedValues.add(finalValue);
      }
    }

    if (normalizedValues.isEmpty) {
      await _deleteSecureValue(secureKey);
      await prefs.remove(legacyKey);
      return;
    }

    final writeValues = normalizedValues.length <= _maxRevocationEntries
        ? normalizedValues
        : normalizedValues.sublist(
            normalizedValues.length - _maxRevocationEntries,
          );
    await _writeSecureValue(secureKey, jsonEncode(writeValues));
    await prefs.remove(legacyKey);
  }

  static Future<void> _mergeRevocationValues(
    SharedPreferences prefs, {
    required String secureKey,
    required String legacyKey,
    required Iterable<String> values,
    required bool normalizeLowercase,
  }) async {
    final existing = (await _readSensitiveSet(
      prefs: prefs,
      secureKey: secureKey,
      legacyKey: legacyKey,
      normalizeLowercase: normalizeLowercase,
    )).toList(growable: true);

    for (final value in values) {
      final normalized = value.trim();
      if (normalized.isEmpty) {
        continue;
      }
      final finalValue = normalizeLowercase
          ? normalized.toLowerCase()
          : normalized;
      if (!existing.contains(finalValue)) {
        existing.add(finalValue);
      }
    }

    final writeValues = existing.length <= _maxRevocationEntries
        ? existing
        : existing.sublist(existing.length - _maxRevocationEntries);
    await _writeSensitiveSet(
      prefs: prefs,
      secureKey: secureKey,
      legacyKey: legacyKey,
      values: writeValues,
      normalizeLowercase: normalizeLowercase,
    );
  }

  static Future<void> _storeRevocationHintsFromServerPayload(
    Map<String, dynamic> payload,
  ) async {
    final revocation = Map<String, dynamic>.from(
      (payload['revocation'] as Map?) ?? <String, dynamic>{},
    );

    final jtis = <String>{
      ..._readStringListClaim(payload['revokedJtis']),
      ..._readStringListClaim(payload['revokedProofJtis']),
      ..._readStringListClaim(revocation['jtis']),
      ..._readStringListClaim(revocation['revokedJtis']),
      ..._readStringListClaim(revocation['proofJtis']),
    };
    final purchaseTokenHashes = <String>{
      ..._readStringListClaim(payload['revokedPurchaseTokenHashes']),
      ..._readStringListClaim(revocation['purchaseTokenHashes']),
      ..._readStringListClaim(revocation['revokedPurchaseTokenHashes']),
    };
    final accountBindingHashes = <String>{
      ..._readStringListClaim(payload['revokedAccountBindingHashes']),
      ..._readStringListClaim(revocation['accountBindingHashes']),
      ..._readStringListClaim(revocation['revokedAccountBindingHashes']),
    };
    final deviceBindingHashes = <String>{
      ..._readStringListClaim(payload['revokedDeviceBindingHashes']),
      ..._readStringListClaim(revocation['deviceBindingHashes']),
      ..._readStringListClaim(revocation['revokedDeviceBindingHashes']),
    };

    final singleJti = _normalizeBindingValue(
      _readStringClaim(
        primary: revocation['jti'],
        fallback: payload['revokedJti'],
      ),
    );
    if (singleJti != null) {
      jtis.add(singleJti);
    }

    final singlePurchaseHash = _normalizeHashClaim(
      primary: revocation['purchaseTokenHash'],
      fallback: payload['revokedPurchaseTokenHash'],
    );
    if (singlePurchaseHash != null) {
      purchaseTokenHashes.add(singlePurchaseHash);
    }

    final singleAccountHash = _normalizeHashClaim(
      primary: revocation['accountBindingHash'],
      fallback: payload['revokedAccountBindingHash'],
    );
    if (singleAccountHash != null) {
      accountBindingHashes.add(singleAccountHash);
    }

    final singleDeviceHash = _normalizeHashClaim(
      primary: revocation['deviceBindingHash'],
      fallback: payload['revokedDeviceBindingHash'],
    );
    if (singleDeviceHash != null) {
      deviceBindingHashes.add(singleDeviceHash);
    }

    if (jtis.isEmpty &&
        purchaseTokenHashes.isEmpty &&
        accountBindingHashes.isEmpty &&
        deviceBindingHashes.isEmpty) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (jtis.isNotEmpty) {
      await _mergeRevocationValues(
        prefs,
        secureKey: _secureRevokedProofJtisKey,
        legacyKey: _revokedProofJtisKey,
        values: jtis,
        normalizeLowercase: false,
      );
    }
    if (purchaseTokenHashes.isNotEmpty) {
      await _mergeRevocationValues(
        prefs,
        secureKey: _secureRevokedPurchaseTokenHashesKey,
        legacyKey: _revokedPurchaseTokenHashesKey,
        values: purchaseTokenHashes,
        normalizeLowercase: true,
      );
    }
    if (accountBindingHashes.isNotEmpty) {
      await _mergeRevocationValues(
        prefs,
        secureKey: _secureRevokedAccountBindingHashesKey,
        legacyKey: _revokedAccountBindingHashesKey,
        values: accountBindingHashes,
        normalizeLowercase: true,
      );
    }
    if (deviceBindingHashes.isNotEmpty) {
      await _mergeRevocationValues(
        prefs,
        secureKey: _secureRevokedDeviceBindingHashesKey,
        legacyKey: _revokedDeviceBindingHashesKey,
        values: deviceBindingHashes,
        normalizeLowercase: true,
      );
    }
  }

  static Future<String?> _evaluateProofReplayAndRevocation({
    required _ProofClaimCheck proofCheck,
    required bool allowJtiRotation,
  }) async {
    final jti = _normalizeBindingValue(proofCheck.jti);
    if (jti == null) {
      return 'missing_proof_jti';
    }

    if (proofCheck.revoked == true) {
      return 'proof_marked_revoked';
    }

    final prefs = await SharedPreferences.getInstance();

    final revokedJtis = await _readSensitiveSet(
      prefs: prefs,
      secureKey: _secureRevokedProofJtisKey,
      legacyKey: _revokedProofJtisKey,
      normalizeLowercase: false,
    );
    if (revokedJtis.contains(jti)) {
      return 'revoked_proof_jti';
    }

    final purchaseTokenHash = _normalizeBindingValue(
      proofCheck.purchaseTokenHash,
    )?.toLowerCase();
    if (purchaseTokenHash == null) {
      return 'missing_purchase_token_hash';
    }
    final revokedPurchaseTokenHashes = await _readSensitiveSet(
      prefs: prefs,
      secureKey: _secureRevokedPurchaseTokenHashesKey,
      legacyKey: _revokedPurchaseTokenHashesKey,
      normalizeLowercase: true,
    );
    if (revokedPurchaseTokenHashes.contains(purchaseTokenHash)) {
      return 'revoked_purchase_token_hash';
    }

    final accountBindingHash = _normalizeBindingValue(
      proofCheck.accountBindingHash,
    )?.toLowerCase();
    if (kReleaseMode && accountBindingHash == null) {
      return 'missing_account_binding_hash';
    }
    if (accountBindingHash != null) {
      final revokedAccountBindingHashes = await _readSensitiveSet(
        prefs: prefs,
        secureKey: _secureRevokedAccountBindingHashesKey,
        legacyKey: _revokedAccountBindingHashesKey,
        normalizeLowercase: true,
      );
      if (revokedAccountBindingHashes.contains(accountBindingHash)) {
        return 'revoked_account_binding_hash';
      }
    }

    final deviceBindingHash = _normalizeBindingValue(
      proofCheck.deviceBindingHash,
    )?.toLowerCase();
    if (kReleaseMode && deviceBindingHash == null) {
      return 'missing_device_binding_hash';
    }
    if (deviceBindingHash != null) {
      final revokedDeviceBindingHashes = await _readSensitiveSet(
        prefs: prefs,
        secureKey: _secureRevokedDeviceBindingHashesKey,
        legacyKey: _revokedDeviceBindingHashesKey,
        normalizeLowercase: true,
      );
      if (revokedDeviceBindingHashes.contains(deviceBindingHash)) {
        return 'revoked_device_binding_hash';
      }
    }

    final activeJti = await _readSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofJtiKey,
      legacyKey: _activeProofJtiKey,
      normalizeLowercase: false,
    );
    if (!allowJtiRotation && activeJti != null && activeJti != jti) {
      return 'proof_jti_rotation_detected';
    }

    if (allowJtiRotation && activeJti != null && activeJti != jti) {
      final activeIssuedAtMs =
          await _readSensitiveInt(
            prefs: prefs,
            secureKey: _secureActiveProofIssuedAtMsKey,
            legacyKey: _activeProofIssuedAtMsKey,
          ) ??
          0;
      final currentIssuedAtMs = proofCheck.issuedAtMs ?? 0;
      if (activeIssuedAtMs > 0 &&
          currentIssuedAtMs + _proofClockSkewAllowance.inMilliseconds <
              activeIssuedAtMs) {
        return 'stale_proof_replay_detected';
      }
    }

    final activePurchaseTokenHash = await _readSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofPurchaseTokenHashKey,
      legacyKey: _activeProofPurchaseTokenHashKey,
      normalizeLowercase: true,
    );
    if (!allowJtiRotation &&
        activePurchaseTokenHash != null &&
        activePurchaseTokenHash != purchaseTokenHash) {
      return 'active_purchase_token_hash_mismatch';
    }

    final activeAccountBindingHash = await _readSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofAccountBindingHashKey,
      legacyKey: _activeProofAccountBindingHashKey,
      normalizeLowercase: true,
    );
    if (!allowJtiRotation &&
        activeAccountBindingHash != null &&
        accountBindingHash != null &&
        activeAccountBindingHash != accountBindingHash) {
      return 'active_account_binding_mismatch';
    }

    final activeDeviceBindingHash = await _readSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofDeviceBindingHashKey,
      legacyKey: _activeProofDeviceBindingHashKey,
      normalizeLowercase: true,
    );
    if (!allowJtiRotation &&
        activeDeviceBindingHash != null &&
        deviceBindingHash != null &&
        activeDeviceBindingHash != deviceBindingHash) {
      return 'active_device_binding_mismatch';
    }

    return null;
  }

  static Future<void> _persistProofBindingState({
    required SharedPreferences prefs,
    required _ProofClaimCheck proofCheck,
  }) async {
    final newJti = _normalizeBindingValue(proofCheck.jti);
    final newPurchaseTokenHash = _normalizeBindingValue(
      proofCheck.purchaseTokenHash,
    )?.toLowerCase();
    final newAccountBindingHash = _normalizeBindingValue(
      proofCheck.accountBindingHash,
    )?.toLowerCase();
    final newDeviceBindingHash = _normalizeBindingValue(
      proofCheck.deviceBindingHash,
    )?.toLowerCase();

    final previousJti = await _readSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofJtiKey,
      legacyKey: _activeProofJtiKey,
      normalizeLowercase: false,
    );
    if (previousJti != null && newJti != null && previousJti != newJti) {
      await _mergeRevocationValues(
        prefs,
        secureKey: _secureRevokedProofJtisKey,
        legacyKey: _revokedProofJtisKey,
        values: <String>[previousJti],
        normalizeLowercase: false,
      );
    }

    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofJtiKey,
      legacyKey: _activeProofJtiKey,
      value: newJti,
      normalizeLowercase: false,
    );
    await _writeSensitiveInt(
      prefs: prefs,
      secureKey: _secureActiveProofIssuedAtMsKey,
      legacyKey: _activeProofIssuedAtMsKey,
      value: proofCheck.issuedAtMs,
    );
    await _writeSensitiveInt(
      prefs: prefs,
      secureKey: _secureActiveProofExpiresAtMsKey,
      legacyKey: _activeProofExpiresAtMsKey,
      value: proofCheck.expiresAtMs,
    );
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofPurchaseTokenHashKey,
      legacyKey: _activeProofPurchaseTokenHashKey,
      value: newPurchaseTokenHash,
      normalizeLowercase: true,
    );
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofAccountBindingHashKey,
      legacyKey: _activeProofAccountBindingHashKey,
      value: newAccountBindingHash,
      normalizeLowercase: true,
    );
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofDeviceBindingHashKey,
      legacyKey: _activeProofDeviceBindingHashKey,
      value: newDeviceBindingHash,
      normalizeLowercase: true,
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

  static Uri? _resolveBackendSessionUri() {
    return _resolveBackendUri(_sessionEndpointPath);
  }

  static Uri? _resolveBackendVerifyUri() {
    return _resolveBackendUri(_verifyEndpointPath);
  }

  static Uri? _resolveBackendUri(String endpointPath) {
    final baseUrl = _backendBaseUrl.trim();
    if (baseUrl.isEmpty) {
      return null;
    }

    final parsedBase = Uri.tryParse(baseUrl);
    if (parsedBase == null ||
        parsedBase.host.isEmpty ||
        !parsedBase.hasScheme) {
      return null;
    }

    if (parsedBase.scheme.toLowerCase() != 'https') {
      return null;
    }

    return parsedBase.resolve(endpointPath);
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
    await prefs.setBool(_verifiedPurchaseKey, false);
    await prefs.setString(_statusKey, BillingStatus.none.name);
    await prefs.setInt(_lastVerifiedAtMsKey, 0);
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofJtiKey,
      legacyKey: _activeProofJtiKey,
      value: null,
      normalizeLowercase: false,
    );
    await _writeSensitiveInt(
      prefs: prefs,
      secureKey: _secureActiveProofIssuedAtMsKey,
      legacyKey: _activeProofIssuedAtMsKey,
      value: null,
    );
    await _writeSensitiveInt(
      prefs: prefs,
      secureKey: _secureActiveProofExpiresAtMsKey,
      legacyKey: _activeProofExpiresAtMsKey,
      value: null,
    );
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofPurchaseTokenHashKey,
      legacyKey: _activeProofPurchaseTokenHashKey,
      value: null,
      normalizeLowercase: true,
    );
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofAccountBindingHashKey,
      legacyKey: _activeProofAccountBindingHashKey,
      value: null,
      normalizeLowercase: true,
    );
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofDeviceBindingHashKey,
      legacyKey: _activeProofDeviceBindingHashKey,
      value: null,
      normalizeLowercase: true,
    );
    if (clearStoredProof) {
      await _deleteSecureValue(_secureProofPayloadKey);
      await _deleteSecureValue(_secureProofSignatureKey);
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
    this.proofClaims,
  });

  final bool success;
  final String message;
  final String? proofPayloadB64;
  final String? proofSignatureB64;
  final _ProofClaimCheck? proofClaims;
}

class _VerificationSessionResult {
  const _VerificationSessionResult({
    required this.success,
    required this.message,
    this.session,
  });

  final bool success;
  final String message;
  final _VerificationSession? session;
}

class _VerificationSession {
  const _VerificationSession({
    required this.authToken,
    required this.flowId,
    required this.integrityNonce,
    required this.issuedAtMs,
    required this.expiresAtMs,
    required this.requiresIntegrity,
    required this.accountBindingHint,
    required this.deviceBindingHint,
    required this.minIssuedAtMs,
  });

  final String authToken;
  final String flowId;
  final String integrityNonce;
  final int? issuedAtMs;
  final int expiresAtMs;
  final bool requiresIntegrity;
  final String accountBindingHint;
  final String deviceBindingHint;
  final int? minIssuedAtMs;
}

class _VerificationAttemptGate {
  const _VerificationAttemptGate({
    required this.allowed,
    required this.message,
  });

  final bool allowed;
  final String message;
}

class _IntegrityPayload {
  const _IntegrityPayload({required this.nonce, required this.token});

  final String nonce;
  final String token;
}

class _BillingSecurityPosture {
  const _BillingSecurityPosture({
    required this.hardBlocked,
    required this.elevatedRisk,
    required this.requiresLiveValidation,
    required this.userMessage,
    required this.backendPayload,
    required this.deviceBindingHash,
  });

  const _BillingSecurityPosture.trusted()
    : hardBlocked = false,
      elevatedRisk = false,
      requiresLiveValidation = false,
      userMessage = '',
      deviceBindingHash = '',
      backendPayload = const <String, Object?>{
        'riskLevel': 'trusted',
        'riskCodes': <String>[],
      };

  final bool hardBlocked;
  final bool elevatedRisk;
  final bool requiresLiveValidation;
  final String userMessage;
  final Map<String, Object?> backendPayload;
  final String deviceBindingHash;

  factory _BillingSecurityPosture.fromNativeMap(
    Map<String, dynamic> raw, {
    required String expectedSigningDigest,
    required bool releaseMode,
  }) {
    bool readBool(String key) => raw[key] == true;
    String readString(String key) => ((raw[key] as String?) ?? '').trim();
    List<String> readStrings(String key) {
      final rawValue = raw[key];
      if (rawValue is! List) {
        return const <String>[];
      }
      return rawValue
          .whereType<Object?>()
          .map((value) => value?.toString().trim() ?? '')
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
    }

    final signingCerts = readStrings(
      'signingCertSha256',
    ).map((value) => value.toLowerCase()).toList(growable: false);
    final installerPackage = readString('installerPackage');
    final storeInstallerTrusted = readBool('storeInstallerTrusted');
    final signingCertTrusted = expectedSigningDigest.isEmpty
        ? readBool('signingCertTrusted') || signingCerts.isNotEmpty
        : signingCerts.contains(expectedSigningDigest);
    final appDebuggable = readBool('appDebuggable');
    final adbEnabled = readBool('adbEnabled');
    final developerOptionsEnabled = readBool('developerOptionsEnabled');
    final emulatorLikely = readBool('emulatorLikely');
    final rootLikely = readBool('rootLikely');
    final hookFrameworkLikely = readBool('hookFrameworkLikely');
    final testKeysLikely = readBool('testKeysLikely');
    final explicitHardBlocked = readBool('hardBlocked');
    final explicitElevatedRisk = readBool('elevatedRisk');
    final explicitRequiresLiveValidation = readBool('requiresLiveValidation');
    final explicitUserMessage = readString('userMessage');

    final riskCodes = <String>[];

    final computedHardBlocked =
        releaseMode &&
        (!storeInstallerTrusted || !signingCertTrusted || appDebuggable);
    if (releaseMode && !storeInstallerTrusted) {
      riskCodes.add('untrusted_installer');
    }
    if (releaseMode && !signingCertTrusted) {
      riskCodes.add('signature_mismatch');
    }
    if (releaseMode && appDebuggable) {
      riskCodes.add('debuggable_release');
    }
    if (rootLikely) {
      riskCodes.add('root_like_environment');
    }
    if (hookFrameworkLikely) {
      riskCodes.add('hook_framework_detected');
    }
    if (emulatorLikely) {
      riskCodes.add('emulator_detected');
    }
    if (testKeysLikely) {
      riskCodes.add('test_keys_detected');
    }
    if (adbEnabled) {
      riskCodes.add('adb_enabled');
    }
    if (developerOptionsEnabled) {
      riskCodes.add('developer_options_enabled');
    }

    var riskScore = 0;
    if (rootLikely) {
      riskScore += 2;
    }
    if (hookFrameworkLikely) {
      riskScore += 3;
    }
    if (emulatorLikely) {
      riskScore += 2;
    }
    if (testKeysLikely) {
      riskScore += 2;
    }
    if (adbEnabled) {
      riskScore += 1;
    }
    if (developerOptionsEnabled) {
      riskScore += 1;
    }

    final hardBlocked = explicitHardBlocked || computedHardBlocked;
    final elevatedRisk =
        !hardBlocked && (explicitElevatedRisk || riskScore >= 2);
    final userMessage = explicitUserMessage.isNotEmpty
        ? explicitUserMessage
        : hardBlocked
        ? 'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.'
        : elevatedRisk
        ? 'This device environment requires a live security check before Remove Ads can be used. Connect to the internet and tap Restore Purchases.'
        : '';
    final requiresLiveValidation =
        hardBlocked || elevatedRisk || explicitRequiresLiveValidation;

    return _BillingSecurityPosture(
      hardBlocked: hardBlocked,
      elevatedRisk: elevatedRisk,
      requiresLiveValidation: requiresLiveValidation,
      userMessage: userMessage,
      deviceBindingHash: readString('deviceBindingHash').toLowerCase(),
      backendPayload: <String, Object?>{
        'riskLevel': hardBlocked
            ? 'blocked'
            : elevatedRisk
            ? 'elevated'
            : 'trusted',
        'riskCodes': riskCodes,
        'installerPackage': installerPackage,
        'storeInstallerTrusted': storeInstallerTrusted,
        'signingCertTrusted': signingCertTrusted,
        'signingCertSha256': signingCerts,
        'appDebuggable': appDebuggable,
        'adbEnabled': adbEnabled,
        'developerOptionsEnabled': developerOptionsEnabled,
        'emulatorLikely': emulatorLikely,
        'rootLikely': rootLikely,
        'hookFrameworkLikely': hookFrameworkLikely,
        'testKeysLikely': testKeysLikely,
        'deviceManufacturer': readString('deviceManufacturer'),
        'deviceModel': readString('deviceModel'),
        'deviceBindingHash': readString('deviceBindingHash').toLowerCase(),
        'sdkInt': raw['sdkInt'],
      },
    );
  }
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
  const _ProofClaimCheck({
    required this.trusted,
    this.verifiedAtMs,
    this.issuedAtMs,
    this.expiresAtMs,
    this.jti,
    this.purchaseTokenHash,
    this.accountBindingHash,
    this.deviceBindingHash,
    this.revoked,
  });

  final bool trusted;
  final int? verifiedAtMs;
  final int? issuedAtMs;
  final int? expiresAtMs;
  final String? jti;
  final String? purchaseTokenHash;
  final String? accountBindingHash;
  final String? deviceBindingHash;
  final bool? revoked;
}
