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
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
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
    required this.storeOwnedPurchase,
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
  final bool storeOwnedPurchase;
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

  bool get entitlementActive =>
      status == BillingStatus.active && (verifiedPurchase || storeOwnedPurchase);

  bool get adFreeActive =>
      entitlementActive &&
      (storeOwnedPurchase || storeAvailable || offlineGraceActive);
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
  static const _storeOwnedPurchaseKey = 'billing_store_owned_purchase';
  static const _storeOwnedPurchaseSeenAtMsKey =
      'billing_store_owned_purchase_seen_at_ms';
  static const _storeAvailableKey = 'billing_store_available';
  static const _priceLabelKey = 'billing_price_label';
  static const _lastVerifiedAtMsKey = 'billing_last_verified_at_ms';
  static const _lastVerifiedAppVersionCodeKey =
      'billing_last_verified_app_version_code';
  static const _lastCheckedAtMsKey = 'billing_last_checked_at_ms';
  static const _lastRestoreAttemptAtMsKey =
      'billing_last_restore_attempt_at_ms';
  static const _lastAutoOwnershipSyncAtMsKey =
      'billing_last_auto_ownership_sync_at_ms';
  static const _lastAutoOwnershipSyncHadTokenKey =
      'billing_last_auto_ownership_sync_had_token';
  static const _lastEntitlementNoticeCodeKey =
      'billing_last_entitlement_notice_code';
  static const _lastPurchaseTokenKey = 'billing_last_purchase_token';
  static const _purchaseFlowAccountIdKey = 'billing_purchase_flow_account_id';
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
  static const _securityPostureFingerprintKey =
      'billing_security_posture_fingerprint';
  static const _securityPostureRiskLevelKey =
      'billing_security_posture_risk_level';
  static const _transportPinSetFingerprintKey =
      'billing_transport_pin_set_fingerprint';

  static const _secureProofPayloadKey = 'billing_secure_proof_payload';
  static const _secureProofSignatureKey = 'billing_secure_proof_signature';
  static const _secureLastPurchaseTokenKey =
      'billing_secure_last_purchase_token';
  static const _secureLastPurchaseTokenSavedAtMsKey =
      'billing_secure_last_purchase_token_saved_at_ms';
  static const _securePurchaseFlowAccountIdKey =
      'billing_secure_purchase_flow_account_id';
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
  static const _androidPackageName = 'com.lockin.study';
  static const _defaultPriceLabel = 'PHP 99.00';

  static const _supportEmail = 'roblouie670@gmail.com';
  static const _supportResponseSla =
      'Support response target: within 24 hours (weekdays).';
  static const _currentAccountPurchaseMissingNoticeCode =
      'current_account_purchase_missing';
  static const _currentAccountPurchaseMissingMessage =
      'No Remove Ads purchase was found for the current Google Play account. Switch accounts or buy Remove Ads on this account.';
  static const _restoreUnavailableNotOwnedMessage =
      'Restore unavailable: No Remove Ads purchase was found for the current Google Play account.';
  static const _secureTransportFailureMessage =
      'Secure connection validation failed. Please switch to a trusted network and try again.';
  static const _secureTransportCertificateMismatchMessage =
      'Secure billing certificate validation failed. Please update the app and retry.';
  static const _secureTransportTimeoutMessage =
      'Secure billing connection timed out. Please check your connection and try again.';
  static const _secureVerificationUnavailableMessage =
      'Secure billing verification is temporarily unavailable. Please try again shortly.';
  static const _secureTransportUnavailableMessage =
      'Secure billing verification is unavailable. Please update the app and retry.';
  static const _sessionEndpointPath =
      '/v1/billing/google-play/verification-session';
  static const _verifyEndpointPath =
      '/v1/billing/google-play/verify-remove-ads';
  static const _knownBillingTransportPins = <String>{
    '4SPfd1XS/X3qu7tIIGcl3cVFvJtJNjSl6Q++15+WdA4=',
    'YXwcAILoPjaEKQZMBl9SmoLcuWzshLBOlpRtWTJRJn0=',
    '1wKTbfmVf4IyXDn1mV75VOo0XkrP8ncxIXHtkEH1LtE=',
  };
  static const _legacyEntitlementFlagKeys = <String>{
    'adsRemoved',
    'ads_removed',
    'premium',
    'isPremium',
    'is_premium',
    'premium_unlocked',
    'premium_enabled',
    'remove_ads',
    'remove_ads_active',
    'ad_free',
    'ad_free_active',
  };

  static const Duration _verificationFreshFor = Duration(hours: 6);
  static const Duration _offlineGraceWindow = Duration(days: 7);
  static const Duration _storeAvailabilityFreshFor = Duration(minutes: 20);
  static const Duration _autoOwnershipSyncCooldown = Duration(minutes: 2);
  static const Duration _autoOwnershipSyncMissingTokenRetryCooldown = Duration(
    seconds: 20,
  );
  static const Duration _ownershipSyncPollInterval = Duration(
    milliseconds: 250,
  );
  static const int _ownershipSyncPollAttempts = 20;
  static const Duration _proofClockSkewAllowance = Duration(minutes: 2);
  static const Duration _maxProofTtl = Duration(hours: 6);
  static const Duration _verificationAttemptWindow = Duration(minutes: 3);
  static const Duration _verificationBackoff = Duration(minutes: 2);
  static const Duration _transientVerificationRetryBaseDelay = Duration(
    milliseconds: 400,
  );
  static const Duration _maxTransientVerificationRetryDelay = Duration(
    seconds: 3,
  );
  static const Duration _maxServerRateLimitBackoff = Duration(minutes: 30);
  static const Duration _verificationSessionIdempotencyBucket = Duration(
    minutes: 2,
  );
  static const Duration _maxSessionTtl = Duration(minutes: 5);
  static const Duration _sessionClockSkewAllowance = Duration(seconds: 45);
  static const Duration _maxStoredPurchaseTokenAge = Duration(days: 30);
  static const int _maxVerificationAttemptsPerWindow = 8;
  static const int _maxRevocationEntries = 128;
  static const int _maxTransientVerificationRetries = 3;

  static bool _initialized = false;
  static Future<void>? _initializationFuture;
  static bool _processingPurchaseUpdate = false;
  static bool _syncingProofState = false;
  static Future<_OwnedPurchaseSyncResult>? _ownershipSyncInProgress;
  static Future<void>? _restoreQueryInProgress;
  static final Map<String, Future<_BackendVerificationResult>>
  _backendVerificationInFlightByToken =
      <String, Future<_BackendVerificationResult>>{};
  static final List<PurchaseDetails> _deferredPurchaseUpdates =
      <PurchaseDetails>[];
  static bool? _debugAndroidPlatformOverride;
  static Future<bool> Function()? _debugOnlineOverride;
  static Future<bool> Function()? _debugStoreAvailabilityOverride;
  static Future<void> Function()? _debugRestorePurchasesOverride;
  static Future<QueryPurchaseDetailsResponse> Function()?
  _debugQueryPastPurchasesOverride;
  static Future<bool> Function()? _debugStartPurchaseOverride;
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
  static final Random _secureRandom = Random.secure();
  static final Map<String, String> _secureMemoryFallback = <String, String>{};
  static final ValueNotifier<BillingSnapshot?> _snapshotNotifier =
      ValueNotifier<BillingSnapshot?>(null);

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
  static Set<String> get _backendTlsPins => <String>{
    ..._knownBillingTransportPins,
    ...PinnedHttpClient.parseSha256Pins(_backendTlsPinsRaw),
  };
  static int get _playIntegrityCloudProjectNumber =>
      _runtimeConfig.playIntegrityCloudProjectNumber;
  static String get _expectedReleaseSigningCertSha256 =>
      _runtimeConfig.expectedReleaseSigningCertSha256.trim().toLowerCase();
  static bool get _testingOverridesEnabled => !kReleaseMode;
  static bool get _isAndroidPlatform => _testingOverridesEnabled
      ? (_debugAndroidPlatformOverride ?? Platform.isAndroid)
      : Platform.isAndroid;
  static ValueListenable<BillingSnapshot?> get snapshotListenable =>
      _snapshotNotifier;
  static BillingSnapshot? get currentSnapshot => _snapshotNotifier.value;
  static bool get adFreeEntitlementActive =>
      _snapshotNotifier.value?.adFreeActive ?? false;
  static InAppPurchaseAndroidPlatformAddition? get _androidBillingAddition {
    if (!_isAndroidPlatform) {
      return null;
    }
    try {
      return _inAppPurchase
          .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
    } catch (_) {
      return null;
    }
  }

  static Future<BillingSnapshot> getSnapshot({
    bool refreshIfStale = true,
  }) async {
    await initialize();
    await _synchronizeEntitlementFromSecureProof();

    if (refreshIfStale) {
      await _refreshEntitlementIfNeeded();
    }

    final prefs = await SharedPreferences.getInstance();
    return _publishSnapshot(prefs: prefs);
  }

  static Future<void> initialize() async {
    if (_initialized) {
      return;
    }

    final initialization = _initializationFuture;
    if (initialization != null) {
      await initialization;
      return;
    }

    final future = _runInitialization();
    _initializationFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initializationFuture, future)) {
        _initializationFuture = null;
      }
    }
  }

  static Future<void> _runInitialization() async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    await _clearLegacyEntitlementFlags(prefs);
    await _reconcileTransportPinConfiguration(prefs: prefs);

    if (!_isAndroidPlatform) {
      await prefs.setBool(_storeAvailableKey, false);
      await _publishSnapshot(prefs: prefs);
      _initialized = true;
      return;
    }

    if (_testingOverridesEnabled && _debugSkipStoreWarmup) {
      await _publishSnapshot(prefs: prefs);
      _initialized = true;
      return;
    }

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
    } finally {}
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
  static void debugSetQueryPastPurchasesOverride(
    Future<QueryPurchaseDetailsResponse> Function()? value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugQueryPastPurchasesOverride = value;
  }

  @visibleForTesting
  static void debugSetStartPurchaseOverride(Future<bool> Function()? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugStartPurchaseOverride = value;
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
    _initializationFuture = null;
    _processingPurchaseUpdate = false;
    _syncingProofState = false;
    _ownershipSyncInProgress = null;
    _restoreQueryInProgress = null;
    _backendVerificationInFlightByToken.clear();
    _purchaseCompleter = null;
    _restoreCompleter = null;
    _deferredPurchaseUpdates.clear();
    _cachedProductDetails = null;
    _debugAndroidPlatformOverride = null;
    _debugOnlineOverride = null;
    _debugStoreAvailabilityOverride = null;
    _debugRestorePurchasesOverride = null;
    _debugQueryPastPurchasesOverride = null;
    _debugStartPurchaseOverride = null;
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
    _snapshotNotifier.value = null;
    MonetizationRuntimeConfigService.instance.debugReset();
  }

  @visibleForTesting
  static Future<PurchasePremiumResult> debugBeginPurchaseTrackingForTesting() {
    if (!_testingOverridesEnabled) {
      throw StateError('debugBeginPurchaseTrackingForTesting is test-only.');
    }
    if (_purchaseCompleter != null) {
      throw StateError('A purchase flow is already being tracked.');
    }

    final completer = Completer<PurchasePremiumResult>();
    _purchaseCompleter = completer;
    return completer.future.whenComplete(() {
      if (identical(_purchaseCompleter, completer)) {
        _purchaseCompleter = null;
      }
    });
  }

  @visibleForTesting
  static Future<void> debugHandlePurchaseUpdatesForTesting(
    List<PurchaseDetails> purchaseDetailsList,
  ) async {
    if (!_testingOverridesEnabled) {
      throw StateError('debugHandlePurchaseUpdatesForTesting is test-only.');
    }
    await _handlePurchaseUpdates(purchaseDetailsList);
  }

  @visibleForTesting
  static void debugSetSkipStoreWarmup(bool value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugSkipStoreWarmup = value;
  }

  @visibleForTesting
  static Map<String, Object?> debugClassifySecurityPostureForTesting(
    Map<String, dynamic> raw, {
    required bool releaseMode,
    String expectedSigningDigest = '',
  }) {
    final posture = _BillingSecurityPosture.fromNativeMap(
      raw,
      expectedSigningDigest: expectedSigningDigest.trim().toLowerCase(),
      releaseMode: releaseMode,
    );
    return <String, Object?>{
      'hardBlocked': posture.hardBlocked,
      'elevatedRisk': posture.elevatedRisk,
      'requiresLiveValidation': posture.requiresLiveValidation,
      'userMessage': posture.userMessage,
      'deviceBindingHash': posture.deviceBindingHash,
      'backendPayload': posture.backendPayload,
    };
  }

  @visibleForTesting
  static bool debugCanRetainVerifiedEntitlementDuringLiveValidationForTesting(
    Map<String, dynamic> raw, {
    required bool releaseMode,
    String expectedSigningDigest = '',
  }) {
    final posture = _BillingSecurityPosture.fromNativeMap(
      raw,
      expectedSigningDigest: expectedSigningDigest.trim().toLowerCase(),
      releaseMode: releaseMode,
    );
    return _canRetainVerifiedEntitlementDuringLiveValidation(posture);
  }

  @visibleForTesting
  static Future<void> debugSeedLocalVerificationBackoffForTesting({
    required int attemptsInWindow,
    required Duration backoff,
  }) async {
    if (!_testingOverridesEnabled) {
      throw StateError(
        'debugSeedLocalVerificationBackoffForTesting is test-only.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await prefs.setInt(_verificationWindowStartedAtMsKey, nowMs);
    await prefs.setInt(_verificationAttemptCountKey, attemptsInWindow);
    await prefs.setInt(
      _verificationBackoffUntilMsKey,
      nowMs + backoff.inMilliseconds,
    );
  }

  @visibleForTesting
  static Future<Map<String, int>>
  debugReadVerificationThrottleStateForTesting() async {
    if (!_testingOverridesEnabled) {
      throw StateError(
        'debugReadVerificationThrottleStateForTesting is test-only.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    return <String, int>{
      'windowStartedAtMs': prefs.getInt(_verificationWindowStartedAtMsKey) ?? 0,
      'attemptCount': prefs.getInt(_verificationAttemptCountKey) ?? 0,
      'backoffUntilMs': prefs.getInt(_verificationBackoffUntilMsKey) ?? 0,
      'serverBackoffUntilMs':
          prefs.getInt(_verificationServerBackoffUntilMsKey) ?? 0,
      'lastRestoreAttemptAtMs': prefs.getInt(_lastRestoreAttemptAtMsKey) ?? 0,
    };
  }

  @visibleForTesting
  static String debugMapPinnedTransportMessageForTesting(
    String code, {
    required bool duringSessionStart,
  }) {
    return _messageForPinnedTransportFailure(
      code: code,
      duringSessionStart: duringSessionStart,
    );
  }

  static Future<void> _logFlowTrace(
    String stage, {
    String? reason,
    String? outcome,
    Map<String, Object?> fields = const <String, Object?>{},
  }) {
    return OperationalEventService.logEvent(
      'billing_flow_trace',
      fields: <String, Object?>{
        'stage': stage,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason,
        if (outcome != null && outcome.trim().isNotEmpty) 'outcome': outcome,
        ...fields,
      },
    );
  }

  static Future<EntitlementCheckResult> verifyEntitlement({
    required String reason,
    bool forceStoreCheck = false,
    bool attemptOwnershipSyncIfMissingToken = true,
    bool forceOwnershipSyncIfMissingToken = false,
  }) async {
    unawaited(
      _logFlowTrace(
        'verify_entitlement_start',
        reason: reason,
        fields: {
          'force_store_check': forceStoreCheck,
          'attempt_sync_if_missing_token': attemptOwnershipSyncIfMissingToken,
          'force_sync_if_missing_token': forceOwnershipSyncIfMissingToken,
        },
      ),
    );
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    await _reconcileTransportPinConfiguration(prefs: prefs);
    await _synchronizeEntitlementFromSecureProof(prefs: prefs);

    final securityReady = _isSecurityConfigurationValid();
    if (!securityReady) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_precheck',
          reason: reason,
          outcome: 'security_configuration_invalid',
        ),
      );
      await _setStatus(BillingStatus.none);
      await _setVerified(false);
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = await _publishSnapshot(prefs: prefs);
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
      unawaited(
        _logFlowTrace(
          'verify_entitlement_precheck',
          reason: reason,
          outcome: 'non_android_platform',
        ),
      );
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = await _publishSnapshot(prefs: prefs);
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message: 'Google Play purchases are available only on Android.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    final securityPosture = await _loadSecurityPosture(
      prefs: prefs,
      forceRefresh: forceStoreCheck,
    );
    unawaited(
      _logFlowTrace(
        'verify_entitlement_security_posture',
        reason: reason,
        fields: {
          'risk_level': securityPosture.riskLevel,
          'hard_blocked': securityPosture.hardBlocked,
          'requires_live_validation': securityPosture.requiresLiveValidation,
          'risk_codes_count': securityPosture.riskCodes.length,
        },
      ),
    );
    final canRetainVerifiedEntitlementDuringLiveValidation =
        _canRetainVerifiedEntitlementDuringLiveValidation(securityPosture);
    final now = DateTime.now();
    final previousCheckMs = prefs.getInt(_lastCheckedAtMsKey) ?? 0;
    await prefs.setInt(_lastCheckedAtMsKey, now.millisecondsSinceEpoch);

    if (securityPosture.hardBlocked) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_security_gate',
          reason: reason,
          outcome: 'hard_blocked',
        ),
      );
      _OwnedPurchaseSyncResult? ownershipSync;
      final hadStoreOwnership = _readStoreOwnedPurchase(prefs);
      if (!hadStoreOwnership && attemptOwnershipSyncIfMissingToken) {
        ownershipSync = await _syncOwnedPurchaseTokenFromStore(
          prefs: prefs,
          reason: '${reason}_security_blocked_ownership_reconcile',
          force: forceStoreCheck || forceOwnershipSyncIfMissingToken,
        );
      }

      await _setVerified(false, prefs: prefs);
      await _setStatus(BillingStatus.pending, prefs: prefs);
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = await _publishSnapshot(prefs: prefs);
      if (snapshot.adFreeActive) {
        await _clearStaleVerificationFailureStateAfterOwnedFallback(prefs);
        await OperationalEventService.logEvent(
          'billing_security_gate_owned_recovery',
          fields: {
            'reason': reason,
            'risk_level': securityPosture.riskLevel,
            'ownership_synced':
                ownershipSync?.hasOwnedPurchase ?? hadStoreOwnership,
          },
        );
      }

        final gateMessage = snapshot.adFreeActive
          ? snapshot.statusMessage
          : securityPosture.userMessage;
      return EntitlementCheckResult(
        success: snapshot.adFreeActive,
        snapshot: snapshot,
        message: gateMessage,
        attemptCount: 1,
        storeReachable: ownershipSync?.storeQuerySucceeded ?? false,
      );
    }

    if (!forceStoreCheck &&
        _checkedRecently(lastCheckMs: previousCheckMs, now: now)) {
      final snapshot = await _publishSnapshot(prefs: prefs);
      unawaited(
        _logFlowTrace(
          'verify_entitlement_cache_gate',
          reason: reason,
          outcome: 'checked_recently',
          fields: {
            'ad_free_active': snapshot.adFreeActive,
            'store_available': snapshot.storeAvailable,
            'verified_purchase': snapshot.verifiedPurchase,
          },
        ),
      );
      return EntitlementCheckResult(
        success: snapshot.adFreeActive,
        snapshot: snapshot,
        message: snapshot.adFreeActive
            ? 'Entitlement was checked recently and is still fresh.'
            : _messageForCachedEntitlementNotice(
                cachedNoticeCode: prefs.getString(
                  _lastEntitlementNoticeCodeKey,
                ),
                snapshot: snapshot,
              ),
        attemptCount: 1,
        storeReachable: snapshot.storeAvailable,
      );
    }

    final online = await _isOnline();
    if (!online) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_connectivity',
          reason: reason,
          outcome: 'offline',
        ),
      );
      await prefs.setBool(_storeAvailableKey, false);
      final snapshot = await _publishSnapshot(prefs: prefs);
      if (securityPosture.requiresLiveValidation &&
          !(canRetainVerifiedEntitlementDuringLiveValidation &&
              snapshot.verifiedPurchase)) {
        await _setVerified(false);
        await _setStatus(BillingStatus.pending);
        final refreshedSnapshot = await _publishSnapshot(prefs: prefs);
        return EntitlementCheckResult(
          success: false,
          snapshot: refreshedSnapshot,
          message: securityPosture.userMessage,
          attemptCount: 1,
          storeReachable: false,
        );
      }
      return EntitlementCheckResult(
        success: snapshot.adFreeActive,
        snapshot: snapshot,
        message: snapshot.verifiedPurchase
            ? 'Offline mode is using your last verified Remove Ads entitlement.'
            : 'No internet connection. Connect to verify your Remove Ads purchase.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    final storeAvailable = await _isStoreAvailable();
    unawaited(
      _logFlowTrace(
        'verify_entitlement_store_check',
        reason: reason,
        outcome: storeAvailable ? 'available' : 'unavailable',
      ),
    );
    await prefs.setBool(_storeAvailableKey, storeAvailable);
    if (!storeAvailable) {
      final snapshot = await _publishSnapshot(prefs: prefs);
      if (securityPosture.requiresLiveValidation &&
          !(canRetainVerifiedEntitlementDuringLiveValidation &&
              snapshot.verifiedPurchase)) {
        await _setVerified(false);
        await _setStatus(BillingStatus.pending);
        final refreshedSnapshot = await _publishSnapshot(prefs: prefs);
        return EntitlementCheckResult(
          success: false,
          snapshot: refreshedSnapshot,
          message: securityPosture.userMessage,
          attemptCount: 1,
          storeReachable: false,
        );
      }
      return EntitlementCheckResult(
        success: snapshot.adFreeActive,
        snapshot: snapshot,
        message:
            'Google Play Billing is unavailable right now. Please try again shortly.',
        attemptCount: 1,
        storeReachable: false,
      );
    }

    await _refreshProductDetails(force: true);
    unawaited(
      _logFlowTrace(
        'verify_entitlement_product_query',
        reason: reason,
        outcome: _cachedProductDetails == null ? 'missing_product' : 'resolved',
      ),
    );

    var purchaseToken = await _readLastPurchaseToken(prefs);
    unawaited(
      _logFlowTrace(
        'verify_entitlement_purchase_token_read',
        reason: reason,
        outcome: purchaseToken.isEmpty ? 'missing' : 'present',
      ),
    );
    _OwnedPurchaseSyncResult? ownershipSync;
    if (purchaseToken.isEmpty && attemptOwnershipSyncIfMissingToken) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_ownership_sync',
          reason: reason,
          outcome: 'start_missing_token_sync',
          fields: {'forced': forceOwnershipSyncIfMissingToken},
        ),
      );
      ownershipSync = await _syncOwnedPurchaseTokenFromStore(
        prefs: prefs,
        reason: reason,
        force: forceOwnershipSyncIfMissingToken,
      );
      unawaited(
        _logFlowTrace(
          'verify_entitlement_ownership_sync',
          reason: reason,
          outcome: ownershipSync.hasOwnedPurchase
              ? 'owned_purchase_found'
              : 'owned_purchase_missing',
          fields: {
            'store_query_attempted': ownershipSync.storeQueryAttempted,
            'store_query_succeeded': ownershipSync.storeQuerySucceeded,
            'token_changed': ownershipSync.tokenChanged,
            'ownership_cleared': ownershipSync.ownershipCleared,
          },
        ),
      );
      if (ownershipSync.hasOwnedPurchase) {
        purchaseToken = await _readLastPurchaseToken(prefs);
        unawaited(
          _logFlowTrace(
            'verify_entitlement_purchase_token_read',
            reason: reason,
            outcome: purchaseToken.isEmpty
                ? 'missing_after_sync'
                : 'present_after_sync',
          ),
        );
      }
    }

    if (purchaseToken.isEmpty) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_terminal',
          reason: reason,
          outcome: 'no_owned_purchase_token',
          fields: {
            'ownership_cleared': ownershipSync?.ownershipCleared ?? false,
            'store_lookup_failed':
                ownershipSync?.storeQueryAttempted == true &&
                ownershipSync?.storeQuerySucceeded == false,
          },
        ),
      );
      await _setVerified(false);
      await _setStatus(BillingStatus.none);
      final snapshot = await _publishSnapshot(prefs: prefs);
      final ownershipCleared = ownershipSync?.ownershipCleared ?? false;
      final storeLookupFailed =
          ownershipSync?.storeQueryAttempted == true &&
          ownershipSync?.storeQuerySucceeded == false;
      return EntitlementCheckResult(
        success: false,
        snapshot: snapshot,
        message: ownershipCleared
            ? _currentAccountPurchaseMissingMessage
            : storeLookupFailed &&
                  (ownershipSync?.message?.trim().isNotEmpty ?? false)
            ? ownershipSync!.message!
            : 'No Remove Ads purchase was found for this Google Play account yet. Buy Remove Ads or tap Restore Purchases.',
        attemptCount: 1,
        storeReachable: true,
      );
    }

    var verification = await _verifyTokenWithBackend(
      purchaseToken: purchaseToken,
      orderId: prefs.getString(_lastOrderIdKey),
      reason: reason,
      purchaseTimeMs: null,
      securityPosture: securityPosture,
    );
    unawaited(
      _logFlowTrace(
        'verify_entitlement_backend_verify',
        reason: reason,
        outcome: verification.success ? 'success_initial' : 'failed_initial',
        fields: {
          'failure_code': verification.failureCode,
          'definitive_failure': verification.definitiveFailure,
        },
      ),
    );

    if (!verification.success &&
        _failureCodeSuggestsOwnershipRefresh(verification.failureCode)) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_ownership_recovery',
          reason: reason,
          outcome: 'requested_from_failure_code',
          fields: {'failure_code': verification.failureCode},
        ),
      );
      final refreshedOwnership = await _syncOwnedPurchaseTokenFromStore(
        prefs: prefs,
        reason: '${reason}_ownership_recovery',
        force: true,
      );
      final refreshedToken = await _readLastPurchaseToken(prefs);
      if (refreshedOwnership.ownershipCleared && refreshedToken.isEmpty) {
        unawaited(
          _logFlowTrace(
            'verify_entitlement_terminal',
            reason: reason,
            outcome: 'ownership_cleared_after_recovery',
          ),
        );
        await _setVerified(false);
        await _setStatus(BillingStatus.none);
        final snapshot = await _publishSnapshot(prefs: prefs);
        return EntitlementCheckResult(
          success: false,
          snapshot: snapshot,
          message: _currentAccountPurchaseMissingMessage,
          attemptCount: 1,
          storeReachable: true,
        );
      }
      if (refreshedOwnership.tokenChanged && refreshedToken.isNotEmpty) {
        purchaseToken = refreshedToken;
        verification = await _verifyTokenWithBackend(
          purchaseToken: purchaseToken,
          orderId: prefs.getString(_lastOrderIdKey),
          reason: '${reason}_recovered',
          purchaseTimeMs: null,
          securityPosture: securityPosture,
        );
        unawaited(
          _logFlowTrace(
            'verify_entitlement_backend_verify',
            reason: reason,
            outcome: verification.success
                ? 'success_after_ownership_recovery'
                : 'failed_after_ownership_recovery',
            fields: {
              'failure_code': verification.failureCode,
              'definitive_failure': verification.definitiveFailure,
            },
          ),
        );
      }
    }

    verification = await _retryTransientVerificationWithBackoff(
      initialResult: verification,
      purchaseToken: purchaseToken,
      orderId: prefs.getString(_lastOrderIdKey),
      reason: reason,
      purchaseTimeMs: null,
      securityPosture: securityPosture,
    );
    unawaited(
      _logFlowTrace(
        'verify_entitlement_backend_verify',
        reason: reason,
        outcome: verification.success
            ? 'success_after_retry'
            : 'failed_after_retry',
        fields: {
          'failure_code': verification.failureCode,
          'definitive_failure': verification.definitiveFailure,
        },
      ),
    );

    if (!verification.success) {
      unawaited(
        _logFlowTrace(
          'verify_entitlement_terminal',
          reason: reason,
          outcome: verification.definitiveFailure
              ? 'verification_failed_definitive'
              : 'verification_failed_transient',
          fields: {'failure_code': verification.failureCode},
        ),
      );
      final currentlyVerified = prefs.getBool(_verifiedPurchaseKey) ?? false;
      final currentlyStoreOwned = _readStoreOwnedPurchase(prefs);
      final ownedFallbackAllowed = _shouldApplyOwnedPurchaseRecoveryFallback(
        verification: verification,
        storeOwnedPurchase: currentlyStoreOwned,
        securityPosture: securityPosture,
      );
      if (verification.definitiveFailure && !ownedFallbackAllowed) {
        await _invalidateLocalEntitlement(
          prefs,
          clearStoredProof: true,
          clearOwnershipEvidence: true,
          reason: 'backend_verification_failed',
        );
        await _setStatus(BillingStatus.none, prefs: prefs);
      } else {
        await _writeCanonicalEntitlementState(
          prefs: prefs,
          status: (currentlyVerified || currentlyStoreOwned)
              ? BillingStatus.active
              : BillingStatus.pending,
          verifiedPurchase: currentlyVerified,
          storeOwnedPurchase: currentlyStoreOwned,
        );
        if (ownedFallbackAllowed) {
          await _clearStaleVerificationFailureStateAfterOwnedFallback(prefs);
          await OperationalEventService.logEvent(
            'billing_verification_owned_fallback_applied',
            fields: {
              'reason': reason,
              'failure_code': verification.failureCode,
            },
          );
        }
        await OperationalEventService.logEvent(
          'billing_verification_deferred',
          fields: {'reason': verification.message},
        );
      }
      final snapshot = await _publishSnapshot(prefs: prefs);
      return EntitlementCheckResult(
        success: snapshot.adFreeActive,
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
      unawaited(
        _logFlowTrace(
          'verify_entitlement_terminal',
          reason: reason,
          outcome: 'missing_secure_proof_material',
        ),
      );
      await _setStatus(BillingStatus.pending);
      await _setVerified(false);
      final snapshot = await _publishSnapshot(prefs: prefs);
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
      unawaited(
        _logFlowTrace(
          'verify_entitlement_terminal',
          reason: reason,
          outcome: 'invalid_secure_proof_claims',
        ),
      );
      await _setStatus(BillingStatus.pending);
      await _setVerified(false);
      final snapshot = await _publishSnapshot(prefs: prefs);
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
    unawaited(
      _logFlowTrace(
        'verify_entitlement_terminal',
        reason: reason,
        outcome: 'verified_and_applied',
      ),
    );

    final snapshot = await _publishSnapshot(prefs: prefs);
    return EntitlementCheckResult(
      success: true,
      snapshot: snapshot,
      message: 'Remove Ads entitlement verified successfully.',
      attemptCount: 1,
      storeReachable: true,
    );
  }

  static Future<PurchasePremiumResult> purchaseRemoveAds() async {
    unawaited(
      _logFlowTrace('purchase_flow_start', reason: 'purchase_remove_ads'),
    );
    await initialize();

    final current = await getSnapshot(refreshIfStale: false);
    if (current.adFreeActive) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_precheck',
          reason: 'purchase_remove_ads',
          outcome: 'already_active',
        ),
      );
      return PurchasePremiumResult(
        success: true,
        message: 'Remove Ads is already active for your account.',
        snapshot: current,
      );
    }

    if (_purchaseCompleter != null) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_precheck',
          reason: 'purchase_remove_ads',
          outcome: 'purchase_already_in_progress',
        ),
      );
      return PurchasePremiumResult(
        success: false,
        message: 'A purchase is already in progress. Please wait.',
        snapshot: current,
      );
    }

    if (!_isSecurityConfigurationValid()) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_precheck',
          reason: 'purchase_remove_ads',
          outcome: 'security_configuration_invalid',
        ),
      );
      return PurchasePremiumResult(
        success: false,
        message:
            'Secure purchase verification is not configured for this build.',
        snapshot: current,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final securityPosture = await _loadSecurityPosture(
      prefs: prefs,
      forceRefresh: true,
    );
    if (securityPosture.hardBlocked) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_security_gate',
          reason: 'purchase_remove_ads',
          outcome: 'hard_blocked',
        ),
      );
      final recovered = await _recoverOwnedPurchase(
        reason: 'purchase_remove_ads_security_blocked',
        resetLocalVerificationAttemptState: true,
        forceOwnershipReconcile: true,
      );
      if (recovered.snapshot.adFreeActive) {
        return PurchasePremiumResult(
          success: true,
          message: 'Remove Ads is already active for your account.',
          snapshot: recovered.snapshot,
        );
      }
      return PurchasePremiumResult(
        success: false,
        message: recovered.message.trim().isNotEmpty
            ? recovered.message
            : securityPosture.userMessage,
        snapshot: recovered.snapshot,
      );
    }

    final storeAvailable = await _isStoreAvailable();
    if (!storeAvailable) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_store_check',
          reason: 'purchase_remove_ads',
          outcome: 'store_unavailable',
        ),
      );
      return PurchasePremiumResult(
        success: false,
        message:
            'Google Play Billing is unavailable. Check your Play Store connection and try again.',
        snapshot: current,
      );
    }

    await _resetLocalVerificationAttemptState();
    unawaited(
      _logFlowTrace(
        'purchase_flow_preflight',
        reason: 'purchase_remove_ads',
        outcome: 'ownership_sync_start',
      ),
    );
    await syncOwnedPurchasesOnAppOpen(
      reason: 'pre_purchase_owner_check',
      forceOwnershipQuery: true,
      forceEntitlementRefresh: true,
    );
    final postSyncSnapshot = await getSnapshot(refreshIfStale: false);
    if (postSyncSnapshot.adFreeActive) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_preflight',
          reason: 'purchase_remove_ads',
          outcome: 'ownership_already_verified_post_sync',
        ),
      );
      return PurchasePremiumResult(
        success: true,
        message: 'Remove Ads is already active for your account.',
        snapshot: postSyncSnapshot,
      );
    }

    final startPurchaseOverride = _testingOverridesEnabled
        ? _debugStartPurchaseOverride
        : null;
    ProductDetails? product;
    if (startPurchaseOverride == null) {
      await _refreshProductDetails(force: true);
      product = _cachedProductDetails;
      if (product == null) {
        unawaited(
          _logFlowTrace(
            'purchase_flow_product_query',
            reason: 'purchase_remove_ads',
            outcome: 'product_unavailable',
          ),
        );
        return PurchasePremiumResult(
          success: false,
          message:
              'Remove Ads product is unavailable right now. Please try again shortly.',
          snapshot: await getSnapshot(refreshIfStale: false),
        );
      }
    }

    _purchaseCompleter = Completer<PurchasePremiumResult>();
    await _setStatus(BillingStatus.pending);
    final applicationUserName = await _purchaseFlowApplicationUserName(prefs);

    late final bool started;
    try {
      started = startPurchaseOverride != null
          ? await startPurchaseOverride()
          : await _inAppPurchase.buyNonConsumable(
              purchaseParam: PurchaseParam(
                productDetails: product!,
                applicationUserName: applicationUserName,
              ),
            );
      unawaited(
        _logFlowTrace(
          'purchase_flow_launch',
          reason: 'purchase_remove_ads',
          outcome: started ? 'started' : 'not_started',
        ),
      );
    } catch (error) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_launch',
          reason: 'purchase_remove_ads',
          outcome: 'launch_exception',
          fields: {'already_owned_error': _isAlreadyOwnedLaunchFailure(error)},
        ),
      );
      _purchaseCompleter = null;
      final recovered = await _recoverOwnedPurchase(
        reason: _isAlreadyOwnedLaunchFailure(error)
            ? 'purchase_launch_already_owned'
            : 'purchase_launch_exception',
        resetLocalVerificationAttemptState: true,
        forceOwnershipReconcile: true,
      );
      if (recovered.snapshot.adFreeActive) {
        unawaited(
          _logFlowTrace(
            'purchase_flow_terminal',
            reason: 'purchase_remove_ads',
            outcome: 'recovered_existing_ownership_after_launch_exception',
          ),
        );
        return PurchasePremiumResult(
          success: true,
          message: 'Remove Ads is already active for your account.',
          snapshot: recovered.snapshot,
        );
      }

      await _setStatus(BillingStatus.none);
      final snapshot = await getSnapshot(refreshIfStale: false);
      return PurchasePremiumResult(
        success: false,
        message: recovered.message.contains('No Remove Ads purchase was found')
            ? 'Could not open Google Play purchase flow. Please try again.'
            : recovered.message,
        snapshot: snapshot,
      );
    }

    if (!started) {
      unawaited(
        _logFlowTrace(
          'purchase_flow_launch',
          reason: 'purchase_remove_ads',
          outcome: 'launch_not_started',
        ),
      );
      _purchaseCompleter = null;
      final recovered = await _recoverOwnedPurchase(
        reason: 'purchase_launch_not_started',
        resetLocalVerificationAttemptState: true,
        forceOwnershipReconcile: true,
      );
      if (recovered.snapshot.adFreeActive) {
        unawaited(
          _logFlowTrace(
            'purchase_flow_terminal',
            reason: 'purchase_remove_ads',
            outcome: 'recovered_existing_ownership_after_launch_not_started',
          ),
        );
        return PurchasePremiumResult(
          success: true,
          message: 'Remove Ads is already active for your account.',
          snapshot: recovered.snapshot,
        );
      }

      await _setStatus(BillingStatus.none);
      final snapshot = await getSnapshot(refreshIfStale: false);
      return PurchasePremiumResult(
        success: false,
        message: recovered.message.contains('No Remove Ads purchase was found')
            ? 'Could not open Google Play purchase flow. Please try again.'
            : recovered.message,
        snapshot: snapshot,
      );
    }

    try {
      return await _purchaseCompleter!.future.timeout(
        const Duration(minutes: 2),
        onTimeout: () async {
          _purchaseCompleter = null;
          final snapshot = await getSnapshot(refreshIfStale: true);
          unawaited(
            _logFlowTrace(
              'purchase_flow_terminal',
              reason: 'purchase_remove_ads',
              outcome: snapshot.adFreeActive
                  ? 'timed_out_but_entitlement_active'
                  : 'timed_out_without_activation',
            ),
          );
          return PurchasePremiumResult(
            success: snapshot.adFreeActive,
            message: snapshot.adFreeActive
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
    unawaited(_logFlowTrace('restore_flow_start', reason: 'manual_restore'));
    await initialize();

    if (_restoreCompleter != null) {
      final snapshot = await getSnapshot(refreshIfStale: false);
      unawaited(
        _logFlowTrace(
          'restore_flow_precheck',
          reason: 'manual_restore',
          outcome: 'restore_already_running',
          fields: {'ad_free_active': snapshot.adFreeActive},
        ),
      );
      return RestorePurchaseResult(
        success: snapshot.adFreeActive,
        message: 'Restore is already running. Please wait.',
        attemptCount: 0,
        snapshot: snapshot,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final securityPosture = await _loadSecurityPosture(
      prefs: prefs,
      forceRefresh: true,
    );
    if (securityPosture.hardBlocked) {
      unawaited(
        _logFlowTrace(
          'restore_flow_security_gate',
          reason: 'manual_restore',
          outcome: 'hard_blocked',
        ),
      );
      final recovered = await _recoverOwnedPurchase(
        reason: 'manual_restore_security_blocked',
        resetLocalVerificationAttemptState: true,
        forceOwnershipReconcile: true,
      );
      unawaited(
        _logFlowTrace(
          'restore_flow_terminal',
          reason: 'manual_restore',
          outcome: recovered.snapshot.adFreeActive
              ? 'security_blocked_recovered_active'
              : 'security_blocked_recovered_inactive',
        ),
      );
      return _restoreResultFromEntitlementCheck(recovered);
    }

    _restoreCompleter = Completer<RestorePurchaseResult>();

    try {
      unawaited(
        _logFlowTrace(
          'restore_flow_store_restore_query',
          reason: 'manual_restore',
          outcome: 'start',
        ),
      );
      await _triggerStoreRestoreQuery(reason: 'manual_restore');
    } catch (_) {
      if (_restoreCompleter!.isCompleted) {
        return await _restoreCompleter!.future;
      }
      unawaited(
        _logFlowTrace(
          'restore_flow_store_restore_query',
          reason: 'manual_restore',
          outcome: 'exception_recovering_owned_purchase',
        ),
      );
      final refreshed = await _recoverOwnedPurchase(
        reason: 'restore_exception',
        resetLocalVerificationAttemptState: true,
        forceOwnershipReconcile: true,
      );
      unawaited(
        _logFlowTrace(
          'restore_flow_terminal',
          reason: 'manual_restore',
          outcome: refreshed.snapshot.adFreeActive
              ? 'recovered_after_restore_exception'
              : 'not_recovered_after_restore_exception',
        ),
      );
      return _restoreResultFromEntitlementCheck(refreshed);
    }

    try {
      if (_restoreCompleter!.isCompleted) {
        return await _restoreCompleter!.future;
      }
      await _resetLocalVerificationAttemptState(
        clearRestoreCooldown: true,
        clearServerBackoff: true,
      );
      final refreshed = await _recoverOwnedPurchase(
        reason: 'manual_restore',
        resetLocalVerificationAttemptState: false,
        forceOwnershipReconcile: true,
      );
      if (!_restoreCompleter!.isCompleted) {
        _restoreCompleter!.complete(
          _restoreResultFromEntitlementCheck(refreshed),
        );
      }
      unawaited(
        _logFlowTrace(
          'restore_flow_terminal',
          reason: 'manual_restore',
          outcome: refreshed.snapshot.adFreeActive
              ? 'restore_completed_active'
              : 'restore_completed_inactive',
        ),
      );
      return await _restoreCompleter!.future;
    } finally {
      _restoreCompleter = null;
    }
  }

  static RestorePurchaseResult _restoreResultFromEntitlementCheck(
    EntitlementCheckResult entitlement,
  ) {
    final failureMessage = _restoreFailureMessage(entitlement);
    return RestorePurchaseResult(
      success: entitlement.snapshot.adFreeActive,
      message: entitlement.snapshot.adFreeActive
          ? 'Restore completed. Remove Ads is active.'
          : failureMessage,
      attemptCount: 1,
      snapshot: entitlement.snapshot,
    );
  }

  static String _restoreFailureMessage(EntitlementCheckResult entitlement) {
    final message = entitlement.message.trim();
    if (entitlement.snapshot.verifiedPurchase ||
        entitlement.snapshot.storeOwnedPurchase) {
      return message.isNotEmpty ? message : entitlement.snapshot.statusMessage;
    }

    final normalizedMessage = message.toLowerCase();
    final normalizedSnapshotMessage = entitlement.snapshot.statusMessage
        .trim()
        .toLowerCase();
    final looksLikeGenericNoOwnershipMessage =
        normalizedMessage.isEmpty ||
        normalizedMessage == normalizedSnapshotMessage ||
        normalizedMessage.contains('buy remove ads') ||
        normalizedMessage.contains('waiting for secure purchase verification') ||
        normalizedMessage.contains('no valid remove ads purchase was restored yet');
    if (looksLikeGenericNoOwnershipMessage) {
      return _restoreUnavailableNotOwnedMessage;
    }
    return message;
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
    if (!forceRefresh) {
      final snapshot = await getSnapshot(refreshIfStale: false);
      return snapshot.adFreeActive;
    }

    final refreshed = await verifyEntitlement(
      reason: 'access_check',
      forceStoreCheck: true,
    );
    return refreshed.snapshot.adFreeActive;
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
    unawaited(
      _logFlowTrace(
        'app_open_sync_start',
        reason: reason,
        fields: {
          'force_ownership_query': forceOwnershipQuery,
          'force_entitlement_refresh': forceEntitlementRefresh,
        },
      ),
    );
    await initialize();

    if (!_isAndroidPlatform || !_isSecurityConfigurationValid()) {
      unawaited(
        _logFlowTrace(
          'app_open_sync_skip',
          reason: reason,
          outcome: !_isAndroidPlatform
              ? 'non_android'
              : 'security_config_invalid',
        ),
      );
      return;
    }

    if (!await _isOnline()) {
      unawaited(
        _logFlowTrace('app_open_sync_skip', reason: reason, outcome: 'offline'),
      );
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final storeAvailable = await _isStoreAvailable();
    await prefs.setBool(_storeAvailableKey, storeAvailable);
    if (!storeAvailable) {
      unawaited(
        _logFlowTrace(
          'app_open_sync_skip',
          reason: reason,
          outcome: 'store_unavailable',
        ),
      );
      return;
    }

    final ownershipSync = await _syncOwnedPurchaseTokenFromStore(
      prefs: prefs,
      reason: reason,
      force: forceOwnershipQuery,
    );
    unawaited(
      _logFlowTrace(
        'app_open_sync_ownership',
        reason: reason,
        outcome: ownershipSync.hasOwnedPurchase
            ? 'owned_purchase_found'
            : 'owned_purchase_missing',
        fields: {
          'store_query_attempted': ownershipSync.storeQueryAttempted,
          'store_query_succeeded': ownershipSync.storeQuerySucceeded,
          'token_changed': ownershipSync.tokenChanged,
          'ownership_cleared': ownershipSync.ownershipCleared,
        },
      ),
    );

    final entitlement = await verifyEntitlement(
      reason: reason,
      forceStoreCheck: forceEntitlementRefresh,
      attemptOwnershipSyncIfMissingToken: false,
    );
    unawaited(
      _logFlowTrace(
        'app_open_sync_terminal',
        reason: reason,
        outcome: entitlement.snapshot.adFreeActive
            ? 'entitlement_active'
            : 'entitlement_inactive',
        fields: {
          'verified_purchase': entitlement.snapshot.verifiedPurchase,
          'store_available': entitlement.snapshot.storeAvailable,
        },
      ),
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

  static Future<_OwnedPurchaseSyncResult> _syncOwnedPurchaseTokenFromStore({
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

  static Future<_OwnedPurchaseSyncResult> _runOwnedPurchaseTokenFromStore({
    required SharedPreferences prefs,
    required String reason,
    required bool force,
  }) async {
    final existingToken = await _readLastPurchaseToken(prefs);
    unawaited(
      _logFlowTrace(
        'owned_purchase_sync_start',
        reason: reason,
        fields: {
          'force': force,
          'existing_token_present': existingToken.isNotEmpty,
        },
      ),
    );

    final now = DateTime.now();
    final lastSyncAtMs = prefs.getInt(_lastAutoOwnershipSyncAtMsKey) ?? 0;
    final lastSyncHadToken =
        prefs.getBool(_lastAutoOwnershipSyncHadTokenKey) ?? false;
    final effectiveCooldown = lastSyncHadToken
        ? _autoOwnershipSyncCooldown
        : _autoOwnershipSyncMissingTokenRetryCooldown;
    if (!force && lastSyncAtMs > 0) {
      final elapsed = now.difference(
        DateTime.fromMillisecondsSinceEpoch(lastSyncAtMs),
      );
      if (elapsed < effectiveCooldown) {
        unawaited(
          _logFlowTrace(
            'owned_purchase_sync_cooldown',
            reason: reason,
            outcome: 'skipped',
            fields: {
              'elapsed_ms': elapsed.inMilliseconds,
              'cooldown_ms': effectiveCooldown.inMilliseconds,
              'existing_token_present': existingToken.isNotEmpty,
            },
          ),
        );
        return _OwnedPurchaseSyncResult(
          hasOwnedPurchase: existingToken.isNotEmpty,
          storeQueryAttempted: false,
          storeQuerySucceeded: false,
          tokenChanged: false,
          ownershipCleared: false,
        );
      }
    }

    await prefs.setInt(
      _lastAutoOwnershipSyncAtMsKey,
      now.millisecondsSinceEpoch,
    );

    final storeLookup = await _queryOwnedPurchaseFromStore(
      reason: '${reason}_owned_query',
    );
    unawaited(
      _logFlowTrace(
        'owned_purchase_sync_store_query',
        reason: reason,
        outcome: storeLookup.querySucceeded
            ? (storeLookup.purchase != null
                  ? 'owned_purchase_found'
                  : 'owned_purchase_missing')
            : 'query_failed',
        fields: {'error_code': storeLookup.errorCode},
      ),
    );
    if (storeLookup.querySucceeded && storeLookup.purchase != null) {
      return _applyOwnedPurchaseContextFromStore(
        prefs: prefs,
        existingToken: existingToken,
        purchase: storeLookup.purchase!,
      );
    }

    if (force || !storeLookup.querySucceeded) {
      unawaited(
        _logFlowTrace(
          'owned_purchase_sync_restore_fallback',
          reason: reason,
          outcome: 'attempting',
        ),
      );
      final recovered = await _recoverOwnedPurchaseContextFromStore(
        prefs: prefs,
        existingToken: existingToken,
        reason: reason,
        initialLookup: storeLookup,
      );
      if (recovered != null) {
        unawaited(
          _logFlowTrace(
            'owned_purchase_sync_restore_fallback',
            reason: reason,
            outcome: recovered.hasOwnedPurchase
                ? 'owned_purchase_recovered'
                : 'ownership_cleared_or_missing',
            fields: {
              'store_query_attempted': recovered.storeQueryAttempted,
              'store_query_succeeded': recovered.storeQuerySucceeded,
              'token_changed': recovered.tokenChanged,
              'ownership_cleared': recovered.ownershipCleared,
            },
          ),
        );
        return recovered;
      }
    }

    if (storeLookup.querySucceeded) {
      unawaited(
        _logFlowTrace(
          'owned_purchase_sync_terminal',
          reason: reason,
          outcome: 'query_succeeded_no_owned_purchase',
          fields: {'existing_token_present': existingToken.isNotEmpty},
        ),
      );
      return _clearMissingOwnedPurchaseContext(
        prefs: prefs,
        existingToken: existingToken,
      );
    }

    if (_processingPurchaseUpdate ||
        _purchaseCompleter != null ||
        _restoreCompleter != null) {
      final availableWhileWaiting = await _awaitPurchaseTokenAvailability(
        prefs,
      );
      if (availableWhileWaiting) {
        unawaited(
          _logFlowTrace(
            'owned_purchase_sync_wait_for_purchase_updates',
            reason: reason,
            outcome: 'token_arrived_while_waiting',
          ),
        );
        await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, true);
        return const _OwnedPurchaseSyncResult(
          hasOwnedPurchase: true,
          storeQueryAttempted: true,
          storeQuerySucceeded: false,
          tokenChanged: false,
          ownershipCleared: false,
        );
      }
    }

    try {
      await _triggerStoreRestoreQuery(reason: reason);
    } catch (_) {
      unawaited(
        _logFlowTrace(
          'owned_purchase_sync_restore_query',
          reason: reason,
          outcome: 'restore_query_failed',
        ),
      );
      await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, false);
      return _OwnedPurchaseSyncResult(
        hasOwnedPurchase: existingToken.isNotEmpty,
        storeQueryAttempted: true,
        storeQuerySucceeded: false,
        tokenChanged: false,
        ownershipCleared: false,
        message: storeLookup.message,
      );
    }

    final synced = await _awaitPurchaseTokenAvailability(prefs);
    await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, synced);
    unawaited(
      _logFlowTrace(
        'owned_purchase_sync_restore_query',
        reason: reason,
        outcome: synced
            ? 'token_synced_after_restore_query'
            : 'token_missing_after_restore_query',
      ),
    );
    return _OwnedPurchaseSyncResult(
      hasOwnedPurchase: synced,
      storeQueryAttempted: true,
      storeQuerySucceeded: false,
      tokenChanged: synced && existingToken.isEmpty,
      ownershipCleared: false,
      message: storeLookup.message,
    );
  }

  static Future<_OwnedPurchaseSyncResult> _applyOwnedPurchaseContextFromStore({
    required SharedPreferences prefs,
    required String existingToken,
    required PurchaseDetails purchase,
  }) async {
    final nextToken = purchase.verificationData.serverVerificationData.trim();
    final tokenChanged = nextToken.isNotEmpty && nextToken != existingToken;
    unawaited(
      _logFlowTrace(
        'owned_purchase_context_apply',
        outcome: tokenChanged ? 'token_changed' : 'token_unchanged',
        fields: {
          'existing_token_present': existingToken.isNotEmpty,
          'next_token_present': nextToken.isNotEmpty,
        },
      ),
    );

    await _persistPurchaseEvidence(purchase);
    await _setStoreOwnedPurchase(
      true,
      prefs: prefs,
      reason: 'owned_purchase_query_confirmed',
    );
    await prefs.remove(_lastEntitlementNoticeCodeKey);
    if (tokenChanged) {
      await _invalidateLocalEntitlement(
        prefs,
        clearStoredProof: true,
        reason: 'store_owned_purchase_context_changed',
      );
      await _resetOwnershipRefreshState(prefs, hasOwnedPurchase: true);
    } else {
      await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, true);
    }

    return _OwnedPurchaseSyncResult(
      hasOwnedPurchase: true,
      storeQueryAttempted: true,
      storeQuerySucceeded: true,
      tokenChanged: tokenChanged,
      ownershipCleared: false,
    );
  }

  static Future<void> _reconcileOwnedPurchaseContextForPurchaseUpdate({
    required SharedPreferences prefs,
    required PurchaseStatus status,
  }) async {
    final existingToken = await _readLastPurchaseToken(prefs);
    final lookup = await _queryOwnedPurchaseFromStore(
      reason: 'purchase_update_${status.name}_owned_query',
    );
    unawaited(
      _logFlowTrace(
        'purchase_update_owned_query',
        outcome: lookup.querySucceeded
            ? (lookup.purchase != null
                  ? 'owned_purchase_found'
                  : 'owned_purchase_not_found')
            : 'query_failed',
        fields: {'status': status.name, 'error_code': lookup.errorCode},
      ),
    );

    if (lookup.querySucceeded && lookup.purchase != null) {
      await _applyOwnedPurchaseContextFromStore(
        prefs: prefs,
        existingToken: existingToken,
        purchase: lookup.purchase!,
      );
      return;
    }

    final reconciledToken = await _readLastPurchaseToken(prefs);
    await prefs.setBool(
      _lastAutoOwnershipSyncHadTokenKey,
      reconciledToken.isNotEmpty,
    );
  }

  static Future<_OwnedPurchaseSyncResult> _clearMissingOwnedPurchaseContext({
    required SharedPreferences prefs,
    required String existingToken,
  }) async {
    final hadOwnedContext =
        existingToken.isNotEmpty ||
        (prefs.getBool(_verifiedPurchaseKey) ?? false) ||
        _readStoreOwnedPurchase(prefs) ||
        (prefs.getString(_lastOrderIdKey)?.trim().isNotEmpty ?? false);
    if (hadOwnedContext) {
      unawaited(
        _logFlowTrace(
          'owned_purchase_context_clear',
          outcome: 'clearing_stale_owned_context',
        ),
      );
      await _clearStoredOwnedPurchaseContext(
        prefs,
        reason: 'store_owned_purchase_missing_for_current_account',
      );
    } else {
      unawaited(
        _logFlowTrace(
          'owned_purchase_context_clear',
          outcome: 'already_empty_context',
        ),
      );
      await _resetOwnershipRefreshState(prefs, hasOwnedPurchase: false);
    }

    return _OwnedPurchaseSyncResult(
      hasOwnedPurchase: false,
      storeQueryAttempted: true,
      storeQuerySucceeded: true,
      tokenChanged: false,
      ownershipCleared: hadOwnedContext,
    );
  }

  static Future<_OwnedPurchaseSyncResult?>
  _recoverOwnedPurchaseContextFromStore({
    required SharedPreferences prefs,
    required String existingToken,
    required String reason,
    required _OwnedPurchaseStoreQueryResult initialLookup,
  }) async {
    final restoreAlreadyRunning = _restoreCompleter != null;
    unawaited(
      _logFlowTrace(
        'owned_purchase_context_recovery',
        reason: reason,
        outcome: restoreAlreadyRunning
            ? 'restore_already_running'
            : 'restore_query_required',
      ),
    );
    if (!restoreAlreadyRunning) {
      try {
        await _triggerStoreRestoreQuery(reason: '${reason}_restore');
      } catch (_) {
        unawaited(
          _logFlowTrace(
            'owned_purchase_context_recovery',
            reason: reason,
            outcome: 'restore_query_exception',
          ),
        );
        if (!initialLookup.querySucceeded) {
          return null;
        }
        return _clearMissingOwnedPurchaseContext(
          prefs: prefs,
          existingToken: existingToken,
        );
      }
    }

    final postRestoreLookup = await _queryOwnedPurchaseFromStore(
      reason: '${reason}_post_restore_query',
    );
    unawaited(
      _logFlowTrace(
        'owned_purchase_context_recovery',
        reason: reason,
        outcome: postRestoreLookup.querySucceeded
            ? 'post_restore_query_succeeded'
            : 'post_restore_query_failed',
      ),
    );
    if (postRestoreLookup.querySucceeded) {
      if (postRestoreLookup.purchase != null) {
        return _applyOwnedPurchaseContextFromStore(
          prefs: prefs,
          existingToken: existingToken,
          purchase: postRestoreLookup.purchase!,
        );
      }

      final syncedFromRestore = await _awaitPurchaseTokenAvailability(prefs);
      if (syncedFromRestore) {
        await _setStoreOwnedPurchase(
          true,
          prefs: prefs,
          reason: 'restore_query_purchase_token_available',
        );
        await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, true);
        return _OwnedPurchaseSyncResult(
          hasOwnedPurchase: true,
          storeQueryAttempted: true,
          storeQuerySucceeded: true,
          tokenChanged: existingToken.isEmpty,
          ownershipCleared: false,
        );
      }

      return _clearMissingOwnedPurchaseContext(
        prefs: prefs,
        existingToken: existingToken,
      );
    }

    final syncedFromRestore = await _awaitPurchaseTokenAvailability(prefs);
    if (syncedFromRestore) {
      await _setStoreOwnedPurchase(
        true,
        prefs: prefs,
        reason: 'restore_query_purchase_token_available',
      );
      await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, true);
      return _OwnedPurchaseSyncResult(
        hasOwnedPurchase: true,
        storeQueryAttempted: true,
        storeQuerySucceeded: false,
        tokenChanged: existingToken.isEmpty,
        ownershipCleared: false,
        message: postRestoreLookup.message ?? initialLookup.message,
      );
    }

    if (initialLookup.querySucceeded) {
      return _clearMissingOwnedPurchaseContext(
        prefs: prefs,
        existingToken: existingToken,
      );
    }

    await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, false);
    return _OwnedPurchaseSyncResult(
      hasOwnedPurchase: existingToken.isNotEmpty,
      storeQueryAttempted: true,
      storeQuerySucceeded: false,
      tokenChanged: false,
      ownershipCleared: false,
      message: postRestoreLookup.message ?? initialLookup.message,
    );
  }

  static Future<void> _triggerStoreRestoreQuery({required String reason}) {
    final inProgress = _restoreQueryInProgress;
    if (inProgress != null) {
      return inProgress;
    }

    final restoreFuture = _runStoreRestoreQuery(reason: reason);
    _restoreQueryInProgress = restoreFuture;
    return restoreFuture.whenComplete(() {
      if (identical(_restoreQueryInProgress, restoreFuture)) {
        _restoreQueryInProgress = null;
      }
    });
  }

  static Future<void> _runStoreRestoreQuery({required String reason}) async {
    final override = _testingOverridesEnabled
        ? _debugRestorePurchasesOverride
        : null;
    if (override != null) {
      unawaited(
        _logFlowTrace(
          'store_restore_query',
          reason: reason,
          outcome: 'override_invoked',
        ),
      );
      await override();
      unawaited(
        _logFlowTrace(
          'store_restore_query',
          reason: reason,
          outcome: 'override_completed',
        ),
      );
      return;
    }

    await OperationalEventService.logEvent(
      'billing_restore_query_requested',
      fields: {'reason': reason},
    );
    unawaited(
      _logFlowTrace(
        'store_restore_query',
        reason: reason,
        outcome: 'requested_from_store',
      ),
    );
    await _inAppPurchase.restorePurchases();
    unawaited(
      _logFlowTrace(
        'store_restore_query',
        reason: reason,
        outcome: 'completed',
      ),
    );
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

  static bool _isRelevantPurchaseUpdate(PurchaseDetails purchase) {
    if (purchase.productID == _productId) {
      return true;
    }

    return purchase.status == PurchaseStatus.error &&
        purchase.productID.trim().isEmpty &&
        (_purchaseCompleter != null || _restoreCompleter != null);
  }

  static bool _isAlreadyOwnedPurchaseError(PurchaseDetails purchase) {
    final error = purchase.error;
    if (error == null) {
      return false;
    }

    return _matchesAlreadyOwnedErrorFragments(<Object?>[
      error.code,
      error.message,
      error.details,
      error.toString(),
    ]);
  }

  static bool _isAlreadyOwnedLaunchFailure(Object error) {
    Object? code;
    Object? message;
    Object? details;
    try {
      final dynamic dynamicError = error;
      code = dynamicError.code;
      message = dynamicError.message;
      details = dynamicError.details;
    } catch (_) {
      // Fall back to the stringified error below.
    }

    return _matchesAlreadyOwnedErrorFragments(<Object?>[
      error.toString(),
      code,
      message,
      details,
    ]);
  }

  static bool _matchesAlreadyOwnedErrorFragments(Iterable<Object?> fragments) {
    final normalized = fragments
        .map((value) => (value?.toString() ?? '').trim().toLowerCase())
        .where((value) => value.isNotEmpty)
        .join(' ');

    return normalized == '7' ||
        normalized.contains('code: 7') ||
        normalized.contains('code=7') ||
        normalized.contains('response code: 7') ||
        normalized.contains('responsecode:7') ||
        normalized.contains('billingresponsecode.item_already_owned') ||
        normalized.contains('billingresponse.itemalreadyowned') ||
        normalized.contains('itemalreadyowned') ||
        normalized.contains('item_already_owned') ||
        normalized.contains('already own') ||
        normalized.contains('already owned');
  }

  static Future<EntitlementCheckResult> _recoverOwnedPurchase({
    required String reason,
    bool resetLocalVerificationAttemptState = false,
    bool forceOwnershipReconcile = false,
    bool attemptOwnershipSyncIfMissingToken = true,
    bool forceOwnershipSyncIfMissingToken = true,
  }) async {
    if (resetLocalVerificationAttemptState) {
      await _resetLocalVerificationAttemptState(
        clearRestoreCooldown: true,
        clearServerBackoff: true,
      );
    }
    _OwnedPurchaseSyncResult? forcedOwnershipSyncResult;
    if (forceOwnershipReconcile) {
      final prefs = await SharedPreferences.getInstance();
      forcedOwnershipSyncResult = await _syncOwnedPurchaseTokenFromStore(
        prefs: prefs,
        reason: '${reason}_ownership_reconcile',
        force: true,
      );
    }

    final canRetryMissingTokenSyncAfterForcedReconcile =
      forcedOwnershipSyncResult == null ||
      forcedOwnershipSyncResult.hasOwnedPurchase ||
      !forcedOwnershipSyncResult.storeQuerySucceeded;
    final shouldAttemptSyncIfMissingToken = forceOwnershipReconcile
        ? attemptOwnershipSyncIfMissingToken &&
              canRetryMissingTokenSyncAfterForcedReconcile
        : attemptOwnershipSyncIfMissingToken;
    final shouldForceSyncIfMissingToken = forceOwnershipReconcile
        ? forceOwnershipSyncIfMissingToken &&
              canRetryMissingTokenSyncAfterForcedReconcile
        : forceOwnershipSyncIfMissingToken;

    return verifyEntitlement(
      reason: reason,
      forceStoreCheck: true,
      attemptOwnershipSyncIfMissingToken: shouldAttemptSyncIfMissingToken,
      forceOwnershipSyncIfMissingToken: shouldForceSyncIfMissingToken,
    );
  }

  static Future<void> _handlePurchaseUpdates(
    List<PurchaseDetails> purchaseDetailsList,
  ) async {
    unawaited(
      _logFlowTrace(
        'purchase_callback_batch',
        fields: {'update_count': purchaseDetailsList.length},
      ),
    );
    if (_processingPurchaseUpdate) {
      _deferredPurchaseUpdates.addAll(purchaseDetailsList);
      unawaited(
        _logFlowTrace(
          'purchase_callback_batch',
          outcome: 'deferred_while_processing',
          fields: {'deferred_count': _deferredPurchaseUpdates.length},
        ),
      );
      return;
    }
    _processingPurchaseUpdate = true;

    try {
      var handledAnyRelevant = false;
      for (final purchase in purchaseDetailsList) {
        if (!_isRelevantPurchaseUpdate(purchase)) {
          unawaited(
            _logFlowTrace(
              'purchase_callback_item',
              outcome: 'ignored_irrelevant',
              fields: {
                'status': purchase.status.name,
                'product_id': purchase.productID,
              },
            ),
          );
          continue;
        }
        handledAnyRelevant = true;
        unawaited(
          _logFlowTrace(
            'purchase_callback_item',
            outcome: 'processing',
            fields: {
              'status': purchase.status.name,
              'product_id': purchase.productID,
              'pending_complete_purchase': purchase.pendingCompletePurchase,
            },
          ),
        );

        await _persistPurchaseEvidence(purchase);

        final status = purchase.status;
        if (status == PurchaseStatus.pending) {
          unawaited(
            _logFlowTrace(
              'purchase_callback_item',
              outcome: 'pending_status',
              fields: {'status': status.name},
            ),
          );
          await _setStatus(BillingStatus.pending);
          await _publishSnapshot();
          if (purchase.pendingCompletePurchase) {
            await _inAppPurchase.completePurchase(purchase);
          }
          continue;
        }

        if (status == PurchaseStatus.error) {
          if (_isAlreadyOwnedPurchaseError(purchase)) {
            unawaited(
              _logFlowTrace(
                'purchase_callback_item',
                outcome: 'already_owned_error_recovery',
              ),
            );
            await _resetLocalVerificationAttemptState(
              clearRestoreCooldown: true,
            );
            final recovered = await _recoverOwnedPurchase(
              reason: 'purchase_already_owned',
              forceOwnershipReconcile: true,
            );
            unawaited(
              _logFlowTrace(
                'purchase_callback_item',
                outcome: recovered.snapshot.adFreeActive
                    ? 'already_owned_recovered_active'
                    : 'already_owned_recovered_inactive',
              ),
            );
            if (_purchaseCompleter != null &&
                !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: recovered.snapshot.adFreeActive,
                  message: recovered.snapshot.adFreeActive
                      ? 'Remove Ads is already active for your account.'
                      : recovered.message,
                  snapshot: recovered.snapshot,
                ),
              );
            }
            if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
              _restoreCompleter!.complete(
                RestorePurchaseResult(
                  success: recovered.snapshot.adFreeActive,
                  message: recovered.snapshot.adFreeActive
                      ? 'Restore completed. Remove Ads is active.'
                      : recovered.message,
                  attemptCount: 1,
                  snapshot: recovered.snapshot,
                ),
              );
            }
            if (purchase.pendingCompletePurchase) {
              await _inAppPurchase.completePurchase(purchase);
            }
            continue;
          }

          unawaited(
            _logFlowTrace(
              'purchase_callback_item',
              outcome: 'error_status_non_owned',
            ),
          );
          await _setStatus(BillingStatus.none);
          await _setVerified(false);
          await _publishSnapshot();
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
          unawaited(
            _logFlowTrace(
              'purchase_callback_item',
              outcome: status == PurchaseStatus.purchased
                  ? 'purchased_status_verifying'
                  : 'restored_status_verifying',
            ),
          );
          await _resetLocalVerificationAttemptState(clearRestoreCooldown: true);
          final prefs = await SharedPreferences.getInstance();
          final securityPosture = await _loadSecurityPosture(
            prefs: prefs,
            forceRefresh: true,
          );
          if (securityPosture.hardBlocked) {
            unawaited(
              _logFlowTrace(
                'purchase_callback_item',
                outcome: 'security_hard_blocked',
              ),
            );
            await _setVerified(false, prefs: prefs);
            await _setStatus(BillingStatus.pending, prefs: prefs);
            await prefs.setBool(_storeAvailableKey, false);
            final snapshot = await _publishSnapshot(prefs: prefs);
            final entitlementStillActive = snapshot.adFreeActive;
            if (entitlementStillActive) {
              await _clearStaleVerificationFailureStateAfterOwnedFallback(
                prefs,
              );
              await OperationalEventService.logEvent(
                'billing_security_gate_owned_recovery',
                fields: {
                  'reason': 'purchase_update_${status.name}',
                  'risk_level': securityPosture.riskLevel,
                },
              );
            }
            if (_purchaseCompleter != null &&
                !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: entitlementStillActive,
                  message: entitlementStillActive
                      ? 'Remove Ads is already active for your account.'
                      : securityPosture.userMessage,
                  snapshot: snapshot,
                ),
              );
            }
            if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
              _restoreCompleter!.complete(
                RestorePurchaseResult(
                  success: entitlementStillActive,
                  message: entitlementStillActive
                      ? 'Restore completed. Remove Ads is active.'
                      : securityPosture.userMessage,
                  attemptCount: 1,
                  snapshot: snapshot,
                ),
              );
            }
            if (purchase.pendingCompletePurchase) {
              await _inAppPurchase.completePurchase(purchase);
            }
            continue;
          }

          await _reconcileOwnedPurchaseContextForPurchaseUpdate(
            prefs: prefs,
            status: status,
          );

          final verification = await _verifyTokenWithBackend(
            purchaseToken: purchase.verificationData.serverVerificationData,
            orderId: purchase.purchaseID,
            reason: 'purchase_update_${status.name}',
            purchaseTimeMs: purchase.transactionDate,
            securityPosture: securityPosture,
          );
          final effectiveVerification =
              await _retryTransientVerificationWithBackoff(
                initialResult: verification,
                purchaseToken: purchase.verificationData.serverVerificationData,
                orderId: purchase.purchaseID,
                reason: 'purchase_update_${status.name}',
                purchaseTimeMs: purchase.transactionDate,
                securityPosture: securityPosture,
              );
          unawaited(
            _logFlowTrace(
              'purchase_callback_verification',
              outcome: effectiveVerification.success
                  ? 'verified_success'
                  : 'verified_failure',
              fields: {
                'failure_code': effectiveVerification.failureCode,
                'definitive_failure': effectiveVerification.definitiveFailure,
              },
            ),
          );

          if (effectiveVerification.success) {
            final proofPayloadB64 = effectiveVerification.proofPayloadB64;
            final proofSignatureB64 = effectiveVerification.proofSignatureB64;
            final proofClaims = effectiveVerification.proofClaims;
            if (proofPayloadB64 == null ||
                proofSignatureB64 == null ||
                proofClaims == null ||
                !proofClaims.trusted) {
              unawaited(
                _logFlowTrace(
                  'purchase_callback_verification',
                  outcome: 'proof_missing_or_untrusted',
                ),
              );
              await _setStatus(BillingStatus.pending);
              await _setVerified(false);
              await _publishSnapshot(prefs: prefs);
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
            unawaited(
              _logFlowTrace(
                'purchase_callback_verification',
                outcome: 'entitlement_activated',
              ),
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
            unawaited(
              _logFlowTrace(
                'purchase_callback_verification',
                outcome: effectiveVerification.definitiveFailure
                    ? 'definitive_failure'
                    : 'transient_failure',
                fields: {'failure_code': effectiveVerification.failureCode},
              ),
            );
            if (effectiveVerification.definitiveFailure) {
              final currentlyVerified =
                  prefs.getBool(_verifiedPurchaseKey) ?? false;
              final currentlyStoreOwned = _readStoreOwnedPurchase(prefs);
              final ownedFallbackAllowed =
                  _shouldApplyOwnedPurchaseRecoveryFallback(
                    verification: effectiveVerification,
                    storeOwnedPurchase: currentlyStoreOwned,
                    securityPosture: securityPosture,
                  );
              if (!ownedFallbackAllowed) {
                await _invalidateLocalEntitlement(
                  prefs,
                  clearStoredProof: true,
                  clearOwnershipEvidence: true,
                  reason: 'purchase_update_backend_verification_failed',
                );
                await _setStatus(BillingStatus.none, prefs: prefs);
                await OperationalEventService.logEvent(
                  'billing_verification_failed',
                  fields: {'reason': effectiveVerification.message},
                );
              } else {
                await _writeCanonicalEntitlementState(
                  prefs: prefs,
                  status: (currentlyVerified || currentlyStoreOwned)
                      ? BillingStatus.active
                      : BillingStatus.pending,
                  verifiedPurchase: currentlyVerified,
                  storeOwnedPurchase: currentlyStoreOwned,
                );
                await _clearStaleVerificationFailureStateAfterOwnedFallback(
                  prefs,
                );
                await OperationalEventService.logEvent(
                  'billing_verification_owned_fallback_applied',
                  fields: {
                    'reason': 'purchase_update_${status.name}',
                    'failure_code': effectiveVerification.failureCode,
                  },
                );
                await OperationalEventService.logEvent(
                  'billing_verification_deferred',
                  fields: {'reason': effectiveVerification.message},
                );
              }
            } else {
              final currentlyVerified =
                  prefs.getBool(_verifiedPurchaseKey) ?? false;
              final currentlyStoreOwned = _readStoreOwnedPurchase(prefs);
              await _writeCanonicalEntitlementState(
                prefs: prefs,
                status: (currentlyVerified || currentlyStoreOwned)
                    ? BillingStatus.active
                    : BillingStatus.pending,
                verifiedPurchase: currentlyVerified,
                storeOwnedPurchase: currentlyStoreOwned,
              );
              await OperationalEventService.logEvent(
                'billing_verification_deferred',
                fields: {'reason': effectiveVerification.message},
              );
            }
            final failureSnapshot = await _publishSnapshot(prefs: prefs);
            final entitlementStillActive = failureSnapshot.adFreeActive;

            if (_purchaseCompleter != null &&
                !_purchaseCompleter!.isCompleted) {
              _purchaseCompleter!.complete(
                PurchasePremiumResult(
                  success: entitlementStillActive,
                  message: entitlementStillActive
                      ? 'Remove Ads is already active for your account.'
                      : effectiveVerification.message,
                  snapshot: failureSnapshot,
                ),
              );
            }

            if (_restoreCompleter != null && !_restoreCompleter!.isCompleted) {
              _restoreCompleter!.complete(
                RestorePurchaseResult(
                  success: entitlementStillActive,
                  message: entitlementStillActive
                      ? 'Restore completed. Remove Ads is active.'
                      : effectiveVerification.message,
                  attemptCount: 1,
                  snapshot: failureSnapshot,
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
        unawaited(
          _logFlowTrace(
            'purchase_callback_batch',
            outcome: 'no_relevant_purchase_for_restore',
          ),
        );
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
      if (_deferredPurchaseUpdates.isNotEmpty) {
        final deferredUpdates = List<PurchaseDetails>.from(
          _deferredPurchaseUpdates,
        );
        _deferredPurchaseUpdates.clear();
        unawaited(_handlePurchaseUpdates(deferredUpdates));
      }
    }
  }

  static Future<void> _persistPurchaseEvidence(PurchaseDetails purchase) async {
    final prefs = await SharedPreferences.getInstance();
    final token = purchase.verificationData.serverVerificationData.trim();
    unawaited(
      _logFlowTrace(
        'purchase_evidence_persist',
        outcome: token.isEmpty ? 'missing_token' : 'token_present',
        fields: {
          'status': purchase.status.name,
          'has_order_id': (purchase.purchaseID ?? '').trim().isNotEmpty,
        },
      ),
    );
    if (token.isNotEmpty) {
      await _writeLastPurchaseToken(token, prefs: prefs);
      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        await _setStoreOwnedPurchase(
          true,
          prefs: prefs,
          reason: 'purchase_update_store_evidence',
        );
      }
    }
    final orderId = purchase.purchaseID?.trim();
    if (orderId != null && orderId.isNotEmpty) {
      await prefs.setString(_lastOrderIdKey, orderId);
    } else {
      await prefs.remove(_lastOrderIdKey);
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
    unawaited(
      _logFlowTrace(
        'purchase_token_write',
        outcome: 'persisting_secure_token',
        fields: {'token_length': normalized.length},
      ),
    );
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
        unawaited(
          _logFlowTrace(
            'purchase_token_read',
            outcome: 'secure_token_available',
            fields: {'token_length': secureValue.length},
          ),
        );
        return secureValue;
      }
    } catch (_) {
      await OperationalEventService.logEvent(
        'billing_secure_token_read_failed',
      );
    }

    final sessionValue = (_sessionPurchaseToken ?? '').trim();
    if (sessionValue.isNotEmpty) {
      unawaited(
        _logFlowTrace(
          'purchase_token_read',
          outcome: 'session_token_available',
          fields: {'token_length': sessionValue.length},
        ),
      );
      return sessionValue;
    }

    final legacyValue = (prefs.getString(_lastPurchaseTokenKey) ?? '').trim();
    if (legacyValue.isNotEmpty) {
      await _writeLastPurchaseToken(legacyValue, prefs: prefs);
      unawaited(
        _logFlowTrace(
          'purchase_token_read',
          outcome: 'legacy_token_migrated',
          fields: {'token_length': legacyValue.length},
        ),
      );
      return legacyValue;
    }
    unawaited(_logFlowTrace('purchase_token_read', outcome: 'token_missing'));
    return '';
  }

  static Future<void> _deleteLastPurchaseToken(SharedPreferences prefs) async {
    _sessionPurchaseToken = null;
    await _deleteSecureValue(_secureLastPurchaseTokenKey);
    await _deleteSecureValue(_secureLastPurchaseTokenSavedAtMsKey);
    await prefs.remove(_lastPurchaseTokenKey);
  }

  static Future<void> _resetOwnershipRefreshState(
    SharedPreferences prefs, {
    required bool hasOwnedPurchase,
  }) async {
    await prefs.setInt(_lastCheckedAtMsKey, 0);
    await prefs.setInt(_lastRestoreAttemptAtMsKey, 0);
    await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, hasOwnedPurchase);
    await prefs.setInt(_verificationWindowStartedAtMsKey, 0);
    await prefs.setInt(_verificationAttemptCountKey, 0);
    await prefs.setInt(_verificationBackoffUntilMsKey, 0);
    await prefs.setInt(_verificationServerBackoffUntilMsKey, 0);
  }

  static Future<void> _clearStoredOwnedPurchaseContext(
    SharedPreferences prefs, {
    required String reason,
  }) async {
    await _deleteLastPurchaseToken(prefs);
    await prefs.remove(_lastOrderIdKey);
    await _setStoreOwnedPurchase(false, prefs: prefs, reason: reason);
    await _invalidateLocalEntitlement(
      prefs,
      clearStoredProof: true,
      reason: reason,
    );
    if (reason == 'store_owned_purchase_missing_for_current_account') {
      await prefs.setString(
        _lastEntitlementNoticeCodeKey,
        _currentAccountPurchaseMissingNoticeCode,
      );
    } else {
      await prefs.remove(_lastEntitlementNoticeCodeKey);
    }
    await _resetOwnershipRefreshState(prefs, hasOwnedPurchase: false);
  }

  static PurchaseDetails? _findOwnedRemoveAdsPurchase(
    QueryPurchaseDetailsResponse response,
  ) {
    for (final purchase in response.pastPurchases) {
      if (purchase.productID.trim() != _productId) {
        continue;
      }
      if (purchase.status != PurchaseStatus.purchased &&
          purchase.status != PurchaseStatus.restored) {
        continue;
      }
      return purchase;
    }
    return null;
  }

  static Future<_OwnedPurchaseStoreQueryResult> _queryOwnedPurchaseFromStore({
    required String reason,
  }) async {
    unawaited(_logFlowTrace('owned_purchase_query_start', reason: reason));
    final override = _testingOverridesEnabled
        ? _debugQueryPastPurchasesOverride
        : null;

    try {
      final response = override != null
          ? await override()
          : await _androidBillingAddition?.queryPastPurchases();
      if (response == null) {
        unawaited(
          _logFlowTrace(
            'owned_purchase_query_terminal',
            reason: reason,
            outcome: 'response_unavailable',
          ),
        );
        return const _OwnedPurchaseStoreQueryResult(
          querySucceeded: false,
          message:
              'Google Play purchase lookup is unavailable right now. Please retry.',
        );
      }

      final error = response.error;
      if (error != null) {
        await OperationalEventService.logEvent(
          'billing_owned_purchase_query_failed',
          fields: {
            'reason': reason,
            'error_code': error.code,
            'error_message': error.message,
          },
        );
        unawaited(
          _logFlowTrace(
            'owned_purchase_query_terminal',
            reason: reason,
            outcome: 'query_error',
            fields: {'error_code': error.code.trim().toLowerCase()},
          ),
        );
        return _OwnedPurchaseStoreQueryResult(
          querySucceeded: false,
          message:
              'Google Play purchase lookup is unavailable right now. Please retry.',
          errorCode: error.code.trim().toLowerCase(),
        );
      }

      final ownedPurchase = _findOwnedRemoveAdsPurchase(response);
      unawaited(
        _logFlowTrace(
          'owned_purchase_query_terminal',
          reason: reason,
          outcome: ownedPurchase == null
              ? 'owned_purchase_not_found'
              : 'owned_purchase_found',
          fields: {'past_purchase_count': response.pastPurchases.length},
        ),
      );

      return _OwnedPurchaseStoreQueryResult(
        querySucceeded: true,
        purchase: ownedPurchase,
      );
    } catch (_) {
      await OperationalEventService.logEvent(
        'billing_owned_purchase_query_exception',
        fields: {'reason': reason},
      );
      unawaited(
        _logFlowTrace(
          'owned_purchase_query_terminal',
          reason: reason,
          outcome: 'query_exception',
        ),
      );
      return const _OwnedPurchaseStoreQueryResult(
        querySucceeded: false,
        message:
            'Google Play purchase lookup is unavailable right now. Please retry.',
      );
    }
  }

  static Future<void> _refreshProductDetails({required bool force}) async {
    if (!force && _cachedProductDetails != null) {
      return;
    }

    if (!_isAndroidPlatform) {
      return;
    }

    unawaited(
      _logFlowTrace('billing_product_query_start', fields: {'forced': force}),
    );

    try {
      final response = await _inAppPurchase.queryProductDetails({_productId});
      if (response.productDetails.isNotEmpty) {
        _cachedProductDetails = response.productDetails.first;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_priceLabelKey, _cachedProductDetails!.price);
        unawaited(
          _logFlowTrace(
            'billing_product_query_terminal',
            outcome: 'product_found',
          ),
        );
      } else {
        unawaited(
          _logFlowTrace(
            'billing_product_query_terminal',
            outcome: 'product_not_found',
          ),
        );
      }
    } catch (_) {
      await OperationalEventService.logEvent('billing_product_query_failed');
      unawaited(
        _logFlowTrace(
          'billing_product_query_terminal',
          outcome: 'query_exception',
        ),
      );
    }
  }

  static Future<_BackendVerificationResult> _verifyTokenWithBackend({
    required String purchaseToken,
    required String? orderId,
    required String reason,
    required String? purchaseTimeMs,
    required _BillingSecurityPosture securityPosture,
    bool consumeAttemptBudget = true,
  }) async {
    unawaited(
      _logFlowTrace(
        'backend_verify_start',
        reason: reason,
        fields: {
          'has_order_id': (orderId ?? '').trim().isNotEmpty,
          'consume_attempt_budget': consumeAttemptBudget,
        },
      ),
    );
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
        definitiveFailure: raw['definitiveFailure'] == true,
        failureCode: (raw['failureCode'] as String?)?.trim().toLowerCase(),
      );
    }

    final normalizedToken = purchaseToken.trim();
    if (normalizedToken.isEmpty) {
      unawaited(
        _logFlowTrace(
          'backend_verify_terminal',
          reason: reason,
          outcome: 'missing_purchase_token',
        ),
      );
      return const _BackendVerificationResult(
        success: false,
        message: 'Missing purchase token from Google Play.',
        definitiveFailure: true,
        failureCode: 'missing_purchase_token',
      );
    }

    final existingVerification =
        _backendVerificationInFlightByToken[normalizedToken];
    if (existingVerification != null) {
      unawaited(
        _logFlowTrace(
          'backend_verify_inflight_dedup',
          reason: reason,
          outcome: 'reuse_existing_inflight',
        ),
      );
      return existingVerification;
    }

    late final Future<_BackendVerificationResult> verificationFuture;
    verificationFuture = (() async {
      final verifyEndpoint = _resolveBackendVerifyUri();
      final sessionEndpoint = _resolveBackendSessionUri();
      if (verifyEndpoint == null || sessionEndpoint == null) {
        unawaited(
          _logFlowTrace(
            'backend_verify_terminal',
            reason: reason,
            outcome: 'backend_endpoints_unavailable',
          ),
        );
        return const _BackendVerificationResult(
          success: false,
          message: 'Secure billing verification service is unavailable.',
          definitiveFailure: false,
        );
      }

      final pinSet = _backendTlsPins;
      if (pinSet.isEmpty) {
        await OperationalEventService.logEvent(
          'billing_transport_pins_missing',
        );
        unawaited(
          _logFlowTrace(
            'backend_verify_terminal',
            reason: reason,
            outcome: 'transport_pin_set_missing',
          ),
        );
        return const _BackendVerificationResult(
          success: false,
          message: _secureTransportUnavailableMessage,
          definitiveFailure: false,
        );
      }

      if (consumeAttemptBudget) {
        final gate = await _consumeVerificationAttemptBudget();
        if (!gate.allowed) {
          unawaited(
            _logFlowTrace(
              'backend_verify_attempt_budget',
              reason: reason,
              outcome: 'blocked',
            ),
          );
          return _BackendVerificationResult(
            success: false,
            message: gate.message,
            definitiveFailure: false,
          );
        }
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
      } on PinnedTransportException catch (error) {
        await OperationalEventService.logEvent(
          'billing_transport_client_init_failed',
        );
        unawaited(
          _logFlowTrace(
            'backend_verify_terminal',
            reason: reason,
            outcome: 'transport_client_init_failed',
            fields: {'failure_code': error.code.trim().toLowerCase()},
          ),
        );
        return _BackendVerificationResult(
          success: false,
          message: _secureTransportUnavailableMessage,
          definitiveFailure: false,
          failureCode: error.code.trim().toLowerCase(),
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
          unawaited(
            _logFlowTrace(
              'backend_verify_session',
              reason: reason,
              outcome: 'session_creation_failed',
              fields: {'failure_code': sessionResult.failureCode},
            ),
          );
          return _BackendVerificationResult(
            success: false,
            message: sessionResult.message,
            definitiveFailure: false,
            failureCode: sessionResult.failureCode,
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

        _IntegrityPayload? integrityPayload;
        if (verificationSession.requiresIntegrity) {
          final integrityRequestHash = await _buildIntegrityRequestHash(
            purchaseToken: normalizedToken,
            orderId: orderId,
            reason: reason,
            purchaseTimeMs: purchaseTimeMs,
            verificationSession: verificationSession,
            expectedAccountBindingHash: expectedAccountBindingHash,
            expectedDeviceBindingHash: expectedDeviceBindingHash,
          );
          integrityPayload = await _requestPlayIntegrityPayload(
            requestHash: integrityRequestHash,
            integrityMode: verificationSession.integrityMode,
            nonce: verificationSession.integrityNonce,
          );
        }

        if (verificationSession.requiresIntegrity && integrityPayload == null) {
          unawaited(
            _logFlowTrace(
              'backend_verify_integrity',
              reason: reason,
              outcome: 'required_payload_missing',
              fields: {'integrity_mode': verificationSession.integrityMode},
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message:
                'Could not obtain Play Integrity validation. Please try again.',
            definitiveFailure: false,
          );
        }

        final body = <String, Object?>{
          'platform': 'android',
          'packageName': 'com.lockin.study',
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
              'mode': integrityPayload.mode,
              'token': integrityPayload.token,
              if (integrityPayload.nonce != null)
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
          unawaited(
            _logFlowTrace(
              'backend_verify_transport',
              reason: reason,
              outcome: 'verify_timeout',
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message:
                'Billing verification timed out. Please check your connection and retry.',
            definitiveFailure: false,
          );
        } on PinnedTransportException catch (error) {
          await OperationalEventService.logEvent(
            'billing_verify_transport_pinning_failed',
            fields: {'code': error.code},
          );
          unawaited(
            _logFlowTrace(
              'backend_verify_transport',
              reason: reason,
              outcome: 'verify_transport_pinning_failed',
              fields: {'failure_code': error.code.trim().toLowerCase()},
            ),
          );
          return _BackendVerificationResult(
            success: false,
            message: _messageForPinnedTransportFailure(
              code: error.code,
              duringSessionStart: false,
            ),
            definitiveFailure: false,
            failureCode: error.code.trim().toLowerCase(),
          );
        } catch (_) {
          unawaited(
            _logFlowTrace(
              'backend_verify_transport',
              reason: reason,
              outcome: 'verify_network_exception',
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message:
                'Could not reach billing verification service. Please try again.',
            definitiveFailure: false,
          );
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final backendError = _readBackendErrorResponse(response);
          unawaited(
            _logFlowTrace(
              'backend_verify_http_response',
              reason: reason,
              outcome: 'non_success_status',
              fields: {
                'status_code': response.statusCode,
                'failure_code': backendError.errorCode,
              },
            ),
          );
          if (response.statusCode == 401 || response.statusCode == 403) {
            return _BackendVerificationResult(
              success: false,
              message: _messageForBackendFailure(
                statusCode: response.statusCode,
                errorCode: backendError.errorCode,
                serverMessage: backendError.message,
                duringSessionStart: false,
              ),
              definitiveFailure: false,
              failureCode: backendError.errorCode,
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
              definitiveFailure: false,
            );
          }
          if (response.statusCode == 409) {
            return _BackendVerificationResult(
              success: false,
              message: _messageForBackendFailure(
                statusCode: response.statusCode,
                errorCode: backendError.errorCode,
                serverMessage: backendError.message,
                duringSessionStart: false,
              ),
              definitiveFailure: false,
              failureCode: backendError.errorCode,
            );
          }
          if (response.statusCode >= 500) {
            return _BackendVerificationResult(
              success: false,
              message: _messageForBackendFailure(
                statusCode: response.statusCode,
                errorCode: backendError.errorCode,
                serverMessage: backendError.message,
                duringSessionStart: false,
              ),
              definitiveFailure: false,
              failureCode: backendError.errorCode,
            );
          }
          return _BackendVerificationResult(
            success: false,
            message: _messageForBackendFailure(
              statusCode: response.statusCode,
              errorCode: backendError.errorCode,
              serverMessage: backendError.message,
              duringSessionStart: false,
            ),
            definitiveFailure: false,
            failureCode: backendError.errorCode,
          );
        }

        Map<String, dynamic> payload;
        try {
          payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
        } catch (_) {
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'invalid_json_response',
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message: 'Billing verification response was invalid.',
            definitiveFailure: false,
          );
        }

        await _storeRevocationHintsFromServerPayload(payload);

        final verified = payload['verified'] == true;
        final serverMessage =
            (payload['message'] as String?)?.trim() ??
            (payload['error'] as String?)?.trim() ??
            'Billing verification failed.';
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
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'entitlement_revoked',
            ),
          );
          return _BackendVerificationResult(
            success: false,
            message: serverMessage.isNotEmpty
                ? serverMessage
                : 'This Remove Ads entitlement was revoked. Use Restore Purchases to revalidate.',
            definitiveFailure: true,
            failureCode: 'entitlement_revoked',
          );
        }

        if (!verified || !active || responseProductId != _productId) {
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'inactive_or_unverified_purchase',
            ),
          );
          return _BackendVerificationResult(
            success: false,
            message: serverMessage.isNotEmpty
                ? serverMessage
                : 'Purchase could not be verified securely. Please use Restore Purchases.',
            definitiveFailure: true,
            failureCode: 'inactive_or_unverified_purchase',
          );
        }

        final proof = Map<String, dynamic>.from(
          (payload['proof'] as Map?) ?? <String, dynamic>{},
        );
        final proofPayloadB64 = (proof['payload'] as String?)?.trim() ?? '';
        final proofSignatureB64 = (proof['signature'] as String?)?.trim() ?? '';

        if (proofPayloadB64.isEmpty || proofSignatureB64.isEmpty) {
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'missing_secure_proof_material',
            ),
          );
          if (kReleaseMode) {
            return const _BackendVerificationResult(
              success: false,
              message: 'Secure entitlement proof is missing from the server.',
              definitiveFailure: true,
              failureCode: 'missing_secure_proof',
            );
          }
          return const _BackendVerificationResult(
            success: false,
            message:
                'Debug billing verification requires signed proof payload and signature.',
            definitiveFailure: true,
            failureCode: 'missing_secure_proof',
          );
        }

        final proofValid = await _verifySignedEntitlementProof(
          payloadB64: proofPayloadB64,
          signatureB64: proofSignatureB64,
        );

        if (!proofValid) {
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'invalid_secure_proof_signature',
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message: 'Entitlement proof signature check failed.',
            definitiveFailure: true,
            failureCode: 'invalid_secure_proof_signature',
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
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'invalid_secure_proof_payload',
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message: 'Entitlement proof payload check failed.',
            definitiveFailure: true,
            failureCode: 'invalid_secure_proof_payload',
          );
        }

        final replayReason = await _evaluateProofReplayAndRevocation(
          proofCheck: proofCheck,
          allowJtiRotation: true,
        );
        if (replayReason != null) {
          unawaited(
            _logFlowTrace(
              'backend_verify_terminal',
              reason: reason,
              outcome: 'proof_replay_or_revocation_rejected',
              fields: {'replay_reason': replayReason},
            ),
          );
          return const _BackendVerificationResult(
            success: false,
            message:
                'Entitlement proof was rejected by replay or revocation policy.',
            definitiveFailure: true,
            failureCode: 'proof_replay_or_revocation_rejected',
          );
        }

        await _recordVerificationSuccess();
        unawaited(
          _logFlowTrace(
            'backend_verify_terminal',
            reason: reason,
            outcome: 'verified_successfully',
          ),
        );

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
    })();

    _backendVerificationInFlightByToken[normalizedToken] = verificationFuture;
    try {
      return await verificationFuture;
    } finally {
      if (identical(
        _backendVerificationInFlightByToken[normalizedToken],
        verificationFuture,
      )) {
        _backendVerificationInFlightByToken.remove(normalizedToken);
      }
    }
  }

  static Future<_BackendVerificationResult>
  _retryTransientVerificationWithBackoff({
    required _BackendVerificationResult initialResult,
    required String purchaseToken,
    required String? orderId,
    required String reason,
    required String? purchaseTimeMs,
    required _BillingSecurityPosture securityPosture,
  }) async {
    var result = initialResult;
    if (!_isTransientVerificationFailure(result)) {
      unawaited(
        _logFlowTrace(
          'backend_verify_retry_gate',
          reason: reason,
          outcome: 'no_retry_required',
          fields: {'failure_code': result.failureCode},
        ),
      );
      return result;
    }

    unawaited(
      _logFlowTrace(
        'backend_verify_retry_gate',
        reason: reason,
        outcome: 'retry_required',
        fields: {'failure_code': result.failureCode},
      ),
    );

    for (
      var retryIndex = 0;
      retryIndex < _maxTransientVerificationRetries;
      retryIndex++
    ) {
      final delay = _transientVerificationRetryDelay(retryIndex);
      unawaited(
        _logFlowTrace(
          'backend_verify_retry_attempt',
          reason: reason,
          outcome: 'start',
          fields: {
            'retry_index': retryIndex + 1,
            'delay_ms': delay.inMilliseconds,
          },
        ),
      );
      await Future<void>.delayed(_transientVerificationRetryDelay(retryIndex));
      result = await _verifyTokenWithBackend(
        purchaseToken: purchaseToken,
        orderId: orderId,
        reason: '${reason}_retry_${retryIndex + 1}',
        purchaseTimeMs: purchaseTimeMs,
        securityPosture: securityPosture,
        consumeAttemptBudget: false,
      );
      unawaited(
        _logFlowTrace(
          'backend_verify_retry_attempt',
          reason: reason,
          outcome: result.success
              ? 'retry_succeeded'
              : (_isTransientVerificationFailure(result)
                    ? 'retry_still_transient_failure'
                    : 'retry_non_transient_failure'),
          fields: {
            'retry_index': retryIndex + 1,
            'failure_code': result.failureCode,
            'definitive_failure': result.definitiveFailure,
          },
        ),
      );
      if (!_isTransientVerificationFailure(result)) {
        break;
      }
    }

    return result;
  }

  static bool _isTransientVerificationFailure(
    _BackendVerificationResult result,
  ) {
    if (result.success || result.definitiveFailure) {
      return false;
    }

    switch ((result.failureCode ?? '').trim().toLowerCase()) {
      case 'account_binding_mismatch':
      case 'google_account_binding_mismatch':
      case 'billing_session_binding_mismatch':
      case 'billing_flow_binding_mismatch':
      case 'purchase_token_hash_mismatch':
      case 'inactive_or_unverified_purchase':
      case 'missing_purchase_token':
      case 'missing_secure_proof':
      case 'invalid_secure_proof_signature':
      case 'invalid_secure_proof_payload':
      case 'proof_replay_or_revocation_rejected':
      case 'entitlement_revoked':
      case 'rate_limited':
      case 'missing_pinned_hosts':
      case 'missing_tls_pins':
      case 'unpinned_host':
      case 'https_required':
      case 'tls_pin_mismatch':
      case 'proxy_not_supported':
      case 'missing_peer_certificate':
        return false;
      case 'google_play_verification_unavailable':
      case 'tls_connect_timeout':
        return true;
    }

    final normalizedMessage = result.message.trim().toLowerCase();
    if (normalizedMessage.isEmpty) {
      return false;
    }
    if (normalizedMessage.contains('too many verification attempts')) {
      return false;
    }
    if (normalizedMessage.contains('temporarily')) {
      return true;
    }
    if (normalizedMessage.contains('timed out')) {
      return true;
    }
    if (normalizedMessage.contains('unavailable')) {
      return true;
    }
    if (normalizedMessage.contains('could not reach')) {
      return true;
    }
    if (normalizedMessage.contains('please try again')) {
      return true;
    }
    if (normalizedMessage.contains('secure connection validation failed')) {
      return true;
    }
    if (normalizedMessage.contains('secure billing connection timed out')) {
      return true;
    }

    return false;
  }

  static bool _isExplicitOwnershipDenialFailureCode(String? code) {
    switch ((code ?? '').trim().toLowerCase()) {
      case 'account_binding_mismatch':
      case 'google_account_binding_mismatch':
      case 'purchase_token_hash_mismatch':
      case 'billing_session_binding_mismatch':
      case 'billing_flow_binding_mismatch':
      case 'entitlement_revoked':
      case 'proof_replay_or_revocation_rejected':
        return true;
      default:
        return false;
    }
  }

  static bool _messageSignalsExplicitOwnershipDenial(String message) {
    final normalized = message.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    return normalized.contains('different google play account') ||
        normalized.contains('belongs to a different google play account') ||
        normalized.contains('entitlement was revoked') ||
        normalized.contains('proof was rejected by replay or revocation');
  }

  static bool _shouldApplyOwnedPurchaseRecoveryFallback({
    required _BackendVerificationResult verification,
    required bool storeOwnedPurchase,
    required _BillingSecurityPosture securityPosture,
  }) {
    if (!storeOwnedPurchase || securityPosture.hardBlocked) {
      return false;
    }

    if (_isExplicitOwnershipDenialFailureCode(verification.failureCode)) {
      return false;
    }

    if (_messageSignalsExplicitOwnershipDenial(verification.message)) {
      return false;
    }

    // Keep valid Play-owned restores active when backend checks return false negatives.
    return true;
  }

  static Future<void> _clearStaleVerificationFailureStateAfterOwnedFallback(
    SharedPreferences prefs,
  ) async {
    await prefs.setInt(_lastRestoreAttemptAtMsKey, 0);
    await prefs.setInt(_verificationWindowStartedAtMsKey, 0);
    await prefs.setInt(_verificationAttemptCountKey, 0);
    await prefs.setInt(_verificationBackoffUntilMsKey, 0);
    await prefs.setInt(_verificationServerBackoffUntilMsKey, 0);
    await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, true);
    await prefs.remove(_lastEntitlementNoticeCodeKey);
  }

  static Duration _transientVerificationRetryDelay(int retryIndex) {
    final multiplier = 1 << retryIndex;
    final nextMs =
        _transientVerificationRetryBaseDelay.inMilliseconds * multiplier;
    final cappedMs = nextMs > _maxTransientVerificationRetryDelay.inMilliseconds
        ? _maxTransientVerificationRetryDelay.inMilliseconds
        : nextMs;
    return Duration(milliseconds: cappedMs);
  }

  static String _messageForPinnedTransportFailure({
    required String code,
    required bool duringSessionStart,
  }) {
    switch (code.trim().toLowerCase()) {
      case 'tls_pin_mismatch':
        return _secureTransportCertificateMismatchMessage;
      case 'proxy_not_supported':
        return _secureTransportFailureMessage;
      case 'tls_connect_timeout':
        return _secureTransportTimeoutMessage;
      case 'missing_pinned_hosts':
      case 'missing_tls_pins':
      case 'unpinned_host':
      case 'https_required':
        return _secureTransportUnavailableMessage;
      case 'missing_peer_certificate':
        return _secureVerificationUnavailableMessage;
      default:
        return duringSessionStart
            ? 'Could not start secure billing verification. Please check your connection and retry.'
            : _secureVerificationUnavailableMessage;
    }
  }

  static _BackendErrorResponse _readBackendErrorResponse(
    http.Response response,
  ) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return const _BackendErrorResponse();
      }
      final payload = Map<String, dynamic>.from(decoded);
      return _BackendErrorResponse(
        errorCode: (payload['error'] as String?)?.trim().toLowerCase(),
        message:
            (payload['message'] as String?)?.trim() ??
            (payload['error_description'] as String?)?.trim(),
      );
    } catch (_) {
      return const _BackendErrorResponse();
    }
  }

  static bool _failureCodeSuggestsOwnershipRefresh(String? code) {
    switch ((code ?? '').trim().toLowerCase()) {
      case 'account_binding_mismatch':
      case 'google_account_binding_mismatch':
      case 'billing_session_binding_mismatch':
      case 'billing_flow_binding_mismatch':
      case 'purchase_token_hash_mismatch':
        return true;
      default:
        return false;
    }
  }

  static String _messageForBackendFailure({
    required int statusCode,
    required String? errorCode,
    required String? serverMessage,
    required bool duringSessionStart,
  }) {
    final normalizedCode = (errorCode ?? '').trim().toLowerCase();
    final message = (serverMessage ?? '').trim();

    switch (normalizedCode) {
      case 'account_binding_mismatch':
      case 'google_account_binding_mismatch':
        return 'This Remove Ads purchase belongs to a different Google Play account. Switch to the owning account or tap Restore Purchases after changing accounts.';
      case 'device_binding_mismatch':
        return 'Secure billing validation did not match this device session. Reopen the app and tap Restore Purchases.';
      case 'missing_integrity_payload':
      case 'missing_integrity_nonce':
      case 'integrity_mode_mismatch':
      case 'integrity_decode_failed':
        return 'Play Integrity validation could not be completed for this purchase. Please retry on the official Google Play build.';
      case 'purchase_token_hash_mismatch':
      case 'billing_session_binding_mismatch':
      case 'billing_flow_binding_mismatch':
      case 'billing_flow_mismatch':
      case 'billing_flow_expired':
      case 'missing_billing_flow_header':
      case 'missing_billing_session':
      case 'invalid_billing_session':
      case 'billing_session_reused':
      case 'billing_flow_replayed':
      case 'integrity_nonce_reused':
      case 'integrity_token_reused':
      case 'order_id_reused_with_different_token':
      case 'stored_order_id_mismatch':
        return 'Secure billing session changed or expired. Please retry or tap Restore Purchases.';
      case 'google_play_verification_unavailable':
        return 'Google Play purchase verification is temporarily unavailable. Please try again shortly.';
      case 'missing_idempotency_key':
      case 'idempotency_rejected':
        return duringSessionStart
            ? 'Could not start secure billing verification. Please retry.'
            : 'Billing verification could not be completed safely. Please retry or tap Restore Purchases.';
      case 'rate_limited':
        return _secureVerificationUnavailableMessage;
    }

    if (statusCode == 401 || statusCode == 403) {
      return 'Secure billing session changed or expired. Please retry or tap Restore Purchases.';
    }
    if (statusCode == 409) {
      return 'Billing verification could not be completed safely. Please retry or tap Restore Purchases.';
    }
    if (statusCode >= 500) {
      return _secureVerificationUnavailableMessage;
    }

    if (message.isNotEmpty) {
      return message;
    }

    return duringSessionStart
        ? 'Could not start secure billing verification. Please try again.'
        : 'Billing verification failed. Please retry or tap Restore Purchases.';
  }

  static Future<_VerificationSessionResult> _createVerificationSession({
    required Uri endpoint,
    required String purchaseToken,
    required String reason,
    required _BillingSecurityPosture securityPosture,
    required http.Client client,
  }) async {
    unawaited(_logFlowTrace('backend_session_start', reason: reason));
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
    } on PinnedTransportException catch (error) {
      await OperationalEventService.logEvent(
        'billing_session_transport_pinning_failed',
        fields: {'code': error.code},
      );
      unawaited(
        _logFlowTrace(
          'backend_session_transport',
          reason: reason,
          outcome: 'session_transport_pinning_failed',
          fields: {'failure_code': error.code.trim().toLowerCase()},
        ),
      );
      return _VerificationSessionResult(
        success: false,
        message: _messageForPinnedTransportFailure(
          code: error.code,
          duringSessionStart: true,
        ),
        failureCode: error.code.trim().toLowerCase(),
      );
    } on TimeoutException {
      unawaited(
        _logFlowTrace(
          'backend_session_transport',
          reason: reason,
          outcome: 'session_timeout',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message:
            'Could not start secure billing verification. Please check your connection and retry.',
      );
    } catch (_) {
      unawaited(
        _logFlowTrace(
          'backend_session_transport',
          reason: reason,
          outcome: 'session_network_exception',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message:
            'Could not reach secure billing verification service. Please retry.',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final backendError = _readBackendErrorResponse(response);
      unawaited(
        _logFlowTrace(
          'backend_session_http_response',
          reason: reason,
          outcome: 'non_success_status',
          fields: {
            'status_code': response.statusCode,
            'failure_code': backendError.errorCode,
          },
        ),
      );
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
      if (response.statusCode >= 500) {
        return _VerificationSessionResult(
          success: false,
          message: _messageForBackendFailure(
            statusCode: response.statusCode,
            errorCode: backendError.errorCode,
            serverMessage: backendError.message,
            duringSessionStart: true,
          ),
          failureCode: backendError.errorCode,
        );
      }
      return _VerificationSessionResult(
        success: false,
        message: _messageForBackendFailure(
          statusCode: response.statusCode,
          errorCode: backendError.errorCode,
          serverMessage: backendError.message,
          duringSessionStart: true,
        ),
        failureCode: backendError.errorCode,
      );
    }

    Map<String, dynamic> payload;
    try {
      payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (_) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'invalid_json_response',
        ),
      );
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
    final integrityMode = readSessionString(const [
      'integrityMode',
      'integrity_mode',
      'attestationMode',
    ]).toLowerCase();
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
    final verificationPolicy = readSessionString(const [
      'verificationPolicy',
      'verification_policy',
      'policy',
    ]).toLowerCase();
    final integrityOptional =
        _readBoolClaim(
          primary: sessionPayload['integrityOptional'],
          fallback:
              sessionPayload['allowMissingIntegrity'] ??
              sessionPayload['allowIntegrityBypass'],
        ) ==
        true;
    final billingTestMode =
        _readBoolClaim(
          primary: sessionPayload['billingTestMode'],
          fallback:
              sessionPayload['licenseTestMode'] ??
              sessionPayload['isLicenseTest'],
        ) ==
        true;
    final requiresIntegrity =
        _readBoolClaim(
          primary: sessionPayload['requiresIntegrity'],
          fallback: sessionPayload['requireIntegrity'],
        ) ??
        !(integrityOptional ||
            billingTestMode ||
            verificationPolicy == 'license_test');
    final minIssuedAtMs = _readTimestampClaimMs(
      sessionPayload['minProofIssuedAtMs'] ??
          sessionPayload['minIssuedAtMs'] ??
          sessionPayload['min_iat_ms'],
    );

    final effectiveIntegrityMode = integrityMode.isNotEmpty
        ? integrityMode
        : 'standard';
    if (authToken.isEmpty || flowId.isEmpty) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'missing_auth_or_flow_id',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session payload is incomplete.',
      );
    }
    if (requiresIntegrity &&
        effectiveIntegrityMode == 'classic' &&
        integrityNonce.isEmpty) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'classic_integrity_nonce_missing',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session is missing an integrity nonce.',
      );
    }
    if (kReleaseMode &&
        requiresIntegrity &&
        effectiveIntegrityMode != 'standard') {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'release_integrity_mode_not_standard',
          fields: {'integrity_mode': effectiveIntegrityMode},
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message:
            'Secure billing session requires Play Integrity Standard mode.',
      );
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (expiresAtMs == null) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'missing_expiry_timestamp',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session is missing an expiry timestamp.',
      );
    }

    if (expiresAtMs + _sessionClockSkewAllowance.inMilliseconds <= nowMs) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'session_expired',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session expired. Please retry.',
      );
    }

    if (expiresAtMs - nowMs >
        _maxSessionTtl.inMilliseconds +
            _sessionClockSkewAllowance.inMilliseconds) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'session_ttl_invalid',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session TTL is invalid.',
      );
    }

    if (issuedAtMs != null &&
        issuedAtMs > nowMs + _sessionClockSkewAllowance.inMilliseconds) {
      unawaited(
        _logFlowTrace(
          'backend_session_terminal',
          reason: reason,
          outcome: 'session_timing_invalid',
        ),
      );
      return const _VerificationSessionResult(
        success: false,
        message: 'Secure billing session timing is invalid.',
      );
    }

    unawaited(
      _logFlowTrace(
        'backend_session_terminal',
        reason: reason,
        outcome: 'session_ready',
        fields: {
          'integrity_mode': effectiveIntegrityMode,
          'requires_integrity': requiresIntegrity,
        },
      ),
    );
    return _VerificationSessionResult(
      success: true,
      message: 'Session ready',
      session: _VerificationSession(
        authToken: authToken,
        flowId: flowId,
        integrityMode: effectiveIntegrityMode,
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
        message: _serverRateLimitMessage(Duration(milliseconds: remainingMs)),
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

  static Future<void> _resetLocalVerificationAttemptState({
    bool clearRestoreCooldown = false,
    bool clearServerBackoff = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_verificationWindowStartedAtMsKey, 0);
    await prefs.setInt(_verificationAttemptCountKey, 0);
    await prefs.setInt(_verificationBackoffUntilMsKey, 0);
    if (clearServerBackoff) {
      await prefs.setInt(_verificationServerBackoffUntilMsKey, 0);
    }
    if (clearRestoreCooldown) {
      await prefs.setInt(_lastRestoreAttemptAtMsKey, 0);
    }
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
    required String integrityMode,
    String? requestHash,
    String? nonce,
  }) async {
    if (!_isAndroidPlatform) {
      return null;
    }

    if (_playIntegrityCloudProjectNumber <= 0) {
      return null;
    }

    final normalizedMode = integrityMode.trim().toLowerCase();
    final normalizedNonce = nonce?.trim() ?? '';
    final normalizedRequestHash = requestHash?.trim() ?? '';
    if (normalizedMode.isEmpty) {
      return null;
    }
    if (normalizedMode == 'standard' && normalizedRequestHash.isEmpty) {
      return null;
    }
    if (normalizedMode == 'classic' && normalizedNonce.isEmpty) {
      return null;
    }

    try {
      final token = await NativeChannelService.requestPlayIntegrityToken(
        nonce: normalizedNonce.isNotEmpty ? normalizedNonce : null,
        requestHash: normalizedRequestHash.isNotEmpty
            ? normalizedRequestHash
            : null,
        cloudProjectNumber: _playIntegrityCloudProjectNumber,
      );
      if (token == null || token.trim().isEmpty) {
        return null;
      }
      return _IntegrityPayload(
        mode: normalizedMode,
        nonce: normalizedNonce.isNotEmpty ? normalizedNonce : null,
        token: token,
      );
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
    unawaited(
      _logFlowTrace(
        'entitlement_persist_start',
        outcome: 'apply_verified_entitlement',
      ),
    );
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
    final appVersionCode = _runtimeConfig.appVersionCode;
    if (appVersionCode > 0) {
      await prefs.setInt(_lastVerifiedAppVersionCodeKey, appVersionCode);
    }
    await prefs.setInt(_lastRestoreAttemptAtMsKey, 0);
    await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, true);
    await prefs.remove(_lastEntitlementNoticeCodeKey);
    await _publishSnapshot(prefs: prefs);
    unawaited(
      _logFlowTrace(
        'entitlement_persist_terminal',
        outcome: 'active_snapshot_published',
      ),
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
    final persistedStatus = _readPersistedStatus(prefs);

    final securityRiskLevel =
        (prefs.getString(_securityPostureRiskLevelKey) ?? '')
            .trim()
            .toLowerCase();
    final hardBlocked = securityRiskLevel == 'blocked';

    final verifiedPurchase =
        (prefs.getBool(_verifiedPurchaseKey) ?? false) && !hardBlocked;
    final storeOwnedPurchase = _readStoreOwnedPurchase(prefs);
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
      storeOwnedPurchase: storeOwnedPurchase,
      storeAvailable: storeAvailable,
      offlineGraceActive: offlineGraceActive,
      hardBlocked: hardBlocked,
    );

    final statusMessage = _statusMessage(
      status: effectiveStatus,
      verifiedPurchase: verifiedPurchase,
      storeOwnedPurchase: storeOwnedPurchase,
      storeAvailable: storeAvailable,
      offlineGraceActive: offlineGraceActive,
      offlineGraceRemaining: offlineGraceRemaining,
      securityConfigured: _isSecurityConfigurationValid(),
      priceLabel: priceLabel,
      hardBlocked: hardBlocked,
    );

    return BillingSnapshot(
      planType: _planType,
      status: effectiveStatus,
      trialDays: _trialDays,
      renewalTerm: _renewalTerm,
      includedFeatures: _includedFeatures,
      storeAvailable: storeAvailable,
      verifiedPurchase: verifiedPurchase,
      storeOwnedPurchase: storeOwnedPurchase,
      productId: _productId,
      priceLabel: priceLabel,
      lastVerifiedAt: lastVerifiedAt,
      lastCheckedAt: lastCheckedAt,
      offlineGraceActive: offlineGraceActive,
      offlineGraceRemaining: offlineGraceRemaining,
      requiresAttention:
          hardBlocked ||
          !verifiedPurchase ||
          (!storeAvailable && !offlineGraceActive),
      statusMessage: statusMessage,
      supportResponseSla: _supportResponseSla,
      lastRefundTicketId: prefs.getString(_lastRefundTicketIdKey),
    );
  }

  static Future<BillingSnapshot> _publishSnapshot({
    SharedPreferences? prefs,
  }) async {
    final localPrefs = prefs ?? await SharedPreferences.getInstance();
    final snapshot = _buildSnapshot(localPrefs);
    final previous = _snapshotNotifier.value;
    if (!_snapshotsEquivalent(previous, snapshot)) {
      unawaited(
        _logFlowTrace(
          'entitlement_snapshot_changed',
          fields: {
            'previous_status': previous?.status.name,
            'next_status': snapshot.status.name,
            'previous_ad_free_active': previous?.adFreeActive,
            'next_ad_free_active': snapshot.adFreeActive,
            'previous_verified_purchase': previous?.verifiedPurchase,
            'next_verified_purchase': snapshot.verifiedPurchase,
            'next_store_available': snapshot.storeAvailable,
            'next_offline_grace_active': snapshot.offlineGraceActive,
          },
        ),
      );
      _snapshotNotifier.value = snapshot;
    }
    return snapshot;
  }

  static bool _snapshotsEquivalent(
    BillingSnapshot? left,
    BillingSnapshot right,
  ) {
    if (left == null) {
      return false;
    }

    bool listEquals(List<String> a, List<String> b) {
      if (a.length != b.length) {
        return false;
      }
      for (var index = 0; index < a.length; index++) {
        if (a[index] != b[index]) {
          return false;
        }
      }
      return true;
    }

    return left.planType == right.planType &&
        left.status == right.status &&
        left.trialDays == right.trialDays &&
        left.renewalTerm == right.renewalTerm &&
        listEquals(left.includedFeatures, right.includedFeatures) &&
        left.storeAvailable == right.storeAvailable &&
        left.verifiedPurchase == right.verifiedPurchase &&
        left.storeOwnedPurchase == right.storeOwnedPurchase &&
        left.productId == right.productId &&
        left.priceLabel == right.priceLabel &&
        left.lastVerifiedAt?.millisecondsSinceEpoch ==
            right.lastVerifiedAt?.millisecondsSinceEpoch &&
        left.lastCheckedAt?.millisecondsSinceEpoch ==
            right.lastCheckedAt?.millisecondsSinceEpoch &&
        left.offlineGraceActive == right.offlineGraceActive &&
        left.offlineGraceRemaining?.inSeconds ==
            right.offlineGraceRemaining?.inSeconds &&
        left.requiresAttention == right.requiresAttention &&
        left.statusMessage == right.statusMessage &&
        left.supportResponseSla == right.supportResponseSla &&
        left.lastRefundTicketId == right.lastRefundTicketId;
  }

  static BillingStatus _effectiveStatus({
    required BillingStatus persisted,
    required bool verifiedPurchase,
    required bool storeOwnedPurchase,
    required bool storeAvailable,
    required bool offlineGraceActive,
    required bool hardBlocked,
  }) {
    if (storeOwnedPurchase) {
      return BillingStatus.active;
    }

    if (verifiedPurchase && (storeAvailable || offlineGraceActive)) {
      return BillingStatus.active;
    }

    if (hardBlocked) {
      return BillingStatus.pending;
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
    required bool storeOwnedPurchase,
    required bool storeAvailable,
    required bool offlineGraceActive,
    required Duration? offlineGraceRemaining,
    required bool securityConfigured,
    required String priceLabel,
    required bool hardBlocked,
  }) {
    if (!securityConfigured) {
      return 'Remove Ads purchase is not configured for this build.';
    }
    if (status == BillingStatus.active &&
        storeOwnedPurchase &&
        hardBlocked) {
      return 'Google Play ownership is confirmed. Remove Ads is active while secure validation is blocked on this device or build.';
    }
    if (hardBlocked) {
      return 'Secure entitlement checks are blocked on this device or build. Ads stay enabled until integrity checks pass.';
    }
    if (status == BillingStatus.active &&
        storeOwnedPurchase &&
        !verifiedPurchase) {
      return 'Google Play ownership is confirmed. Remove Ads is active while secure verification retries in the background.';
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
    if (status == BillingStatus.pending &&
        storeOwnedPurchase &&
        !verifiedPurchase) {
      return 'Google Play ownership was found, but Remove Ads stays locked until secure verification succeeds.';
    }
    if (status == BillingStatus.pending && verifiedPurchase) {
      return 'Purchase was verified earlier, but Google Play could not be confirmed right now. Reconnect and tap Restore Purchases.';
    }
    if (status == BillingStatus.pending) {
      return 'Waiting for secure purchase verification.';
    }
    if (status == BillingStatus.canceled) {
      return 'No active Remove Ads purchase found. Restore if you already bought it.';
    }
    return 'Buy Remove Ads for $priceLabel to disable quiz-generation ads permanently.';
  }

  static String _messageForCachedEntitlementNotice({
    required String? cachedNoticeCode,
    required BillingSnapshot snapshot,
  }) {
    switch ((cachedNoticeCode ?? '').trim()) {
      case _currentAccountPurchaseMissingNoticeCode:
        return _currentAccountPurchaseMissingMessage;
      default:
        return snapshot.statusMessage;
    }
  }

  static Future<void> _clearLegacyEntitlementFlags(
    SharedPreferences prefs,
  ) async {
    for (final key in _legacyEntitlementFlagKeys) {
      if (!prefs.containsKey(key)) {
        continue;
      }
      await prefs.remove(key);
    }
  }

  static BillingStatus _readPersistedStatus(SharedPreferences prefs) {
    final rawStatus = prefs.getString(_statusKey) ?? BillingStatus.none.name;
    return BillingStatus.values.firstWhere(
      (value) => value.name == rawStatus,
      orElse: () => BillingStatus.none,
    );
  }

  static Future<void> _writeCanonicalEntitlementState({
    required SharedPreferences prefs,
    BillingStatus? status,
    bool? verifiedPurchase,
    bool? storeOwnedPurchase,
  }) async {
    final currentStatus = _readPersistedStatus(prefs);
    final currentVerified = prefs.getBool(_verifiedPurchaseKey) ?? false;
    final currentStoreOwned = _readStoreOwnedPurchase(prefs);

    final nextVerified = verifiedPurchase ?? currentVerified;
    final nextStoreOwned = storeOwnedPurchase ?? currentStoreOwned;
    var nextStatus = status ?? currentStatus;

    // Canonical paid entitlement state: any verified or store-owned proof means active.
    if (nextVerified || nextStoreOwned) {
      nextStatus = BillingStatus.active;
    } else if (nextStatus == BillingStatus.active) {
      nextStatus = BillingStatus.none;
    }

    if (nextStatus != currentStatus) {
      await prefs.setString(_statusKey, nextStatus.name);
    }
    if (nextVerified != currentVerified) {
      await prefs.setBool(_verifiedPurchaseKey, nextVerified);
    }
    if (nextStoreOwned != currentStoreOwned) {
      await prefs.setBool(_storeOwnedPurchaseKey, nextStoreOwned);
    }

    if (nextStoreOwned) {
      await prefs.setInt(
        _storeOwnedPurchaseSeenAtMsKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    } else if (currentStoreOwned) {
      await prefs.remove(_storeOwnedPurchaseSeenAtMsKey);
    }

    if (nextVerified || nextStoreOwned || nextStatus == BillingStatus.active) {
      await prefs.remove(_lastEntitlementNoticeCodeKey);
    }
    await _clearLegacyEntitlementFlags(prefs);
  }

  static Future<void> _setStatus(
    BillingStatus status, {
    SharedPreferences? prefs,
  }) async {
    final localPrefs = prefs ?? await SharedPreferences.getInstance();
    await _writeCanonicalEntitlementState(
      prefs: localPrefs,
      status: status,
    );
  }

  static Future<void> _setVerified(
    bool verified, {
    SharedPreferences? prefs,
  }) async {
    final localPrefs = prefs ?? await SharedPreferences.getInstance();
    await _writeCanonicalEntitlementState(
      prefs: localPrefs,
      verifiedPurchase: verified,
    );
  }

  static Future<void> _setStoreOwnedPurchase(
    bool owned, {
    SharedPreferences? prefs,
    String? reason,
  }) async {
    final localPrefs = prefs ?? await SharedPreferences.getInstance();
    await _writeCanonicalEntitlementState(
      prefs: localPrefs,
      storeOwnedPurchase: owned,
    );

    unawaited(
      _logFlowTrace(
        'store_ownership_state',
        reason: reason,
        outcome: owned ? 'owned' : 'not_owned',
      ),
    );
  }

  static bool _readStoreOwnedPurchase(SharedPreferences prefs) {
    return prefs.getBool(_storeOwnedPurchaseKey) ?? false;
  }

  static Future<String> _purchaseFlowApplicationUserName(
    SharedPreferences prefs,
  ) async {
    final existingAccountBinding = await _readSensitiveString(
      prefs: prefs,
      secureKey: _secureActiveProofAccountBindingHashKey,
      legacyKey: _activeProofAccountBindingHashKey,
      normalizeLowercase: false,
    );
    if (existingAccountBinding != null && existingAccountBinding.isNotEmpty) {
      return existingAccountBinding;
    }

    final storedAccountId = await _readSensitiveString(
      prefs: prefs,
      secureKey: _securePurchaseFlowAccountIdKey,
      legacyKey: _purchaseFlowAccountIdKey,
      normalizeLowercase: false,
    );
    if (storedAccountId != null && storedAccountId.isNotEmpty) {
      return storedAccountId;
    }

    final generated = _generateOpaqueId(prefix: 'billing');
    await _writeSensitiveString(
      prefs: prefs,
      secureKey: _securePurchaseFlowAccountIdKey,
      legacyKey: _purchaseFlowAccountIdKey,
      value: generated,
      normalizeLowercase: false,
    );
    return generated;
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
        !_cachedSecurityPosture!.requiresLiveValidation &&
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

  static Future<_BillingSecurityPosture> _loadSecurityPosture({
    required SharedPreferences prefs,
    required bool forceRefresh,
  }) async {
    final posture = await _getSecurityPosture(forceRefresh: forceRefresh);
    await _reconcileSecurityPostureState(
      prefs: prefs,
      securityPosture: posture,
    );
    return posture;
  }

  static Future<void> _reconcileSecurityPostureState({
    required SharedPreferences prefs,
    required _BillingSecurityPosture securityPosture,
  }) async {
    final nextFingerprint = securityPosture.stateFingerprint.trim();
    final previousFingerprint =
        (prefs.getString(_securityPostureFingerprintKey) ?? '').trim();
    final previousRiskLevel =
        (prefs.getString(_securityPostureRiskLevelKey) ?? '')
            .trim()
            .toLowerCase();
    final nextRiskLevel = securityPosture.riskLevel.trim().toLowerCase();

    if (nextFingerprint.isNotEmpty &&
        previousFingerprint.isNotEmpty &&
        previousFingerprint != nextFingerprint &&
        previousRiskLevel.isNotEmpty &&
        previousRiskLevel != 'trusted' &&
        !securityPosture.hardBlocked) {
      await _clearTransientSecurityFailureState(prefs);
    }

    if (nextFingerprint.isNotEmpty && previousFingerprint != nextFingerprint) {
      await prefs.setString(_securityPostureFingerprintKey, nextFingerprint);
    }
    if (nextRiskLevel.isNotEmpty && previousRiskLevel != nextRiskLevel) {
      await prefs.setString(_securityPostureRiskLevelKey, nextRiskLevel);
    }
  }

  static Future<void> _reconcileTransportPinConfiguration({
    required SharedPreferences prefs,
  }) async {
    final normalizedPins = _backendTlsPins.toList()..sort();
    final nextFingerprint = normalizedPins.join('|');
    final previousFingerprint =
        (prefs.getString(_transportPinSetFingerprintKey) ?? '').trim();
    if (nextFingerprint.isEmpty) {
      return;
    }

    if (previousFingerprint.isNotEmpty &&
        previousFingerprint != nextFingerprint) {
      unawaited(
        _logFlowTrace(
          'transport_pin_reconcile',
          outcome: 'pin_fingerprint_changed_reset_transient_state',
          fields: {
            'previous_pin_count': previousFingerprint.split('|').length,
            'next_pin_count': normalizedPins.length,
          },
        ),
      );
      await _clearTransientSecurityFailureState(prefs);
    }

    if (previousFingerprint != nextFingerprint) {
      await prefs.setString(_transportPinSetFingerprintKey, nextFingerprint);
      unawaited(
        _logFlowTrace(
          'transport_pin_reconcile',
          outcome: 'pin_fingerprint_persisted',
          fields: {'next_pin_count': normalizedPins.length},
        ),
      );
    }
  }

  static Future<void> _clearTransientSecurityFailureState(
    SharedPreferences prefs,
  ) async {
    unawaited(
      _logFlowTrace(
        'transient_security_failure_state',
        outcome: 'clearing_transient_state',
      ),
    );
    await prefs.setBool(_storeAvailableKey, false);
    await prefs.setInt(_lastCheckedAtMsKey, 0);
    await prefs.setInt(_lastRestoreAttemptAtMsKey, 0);
    await prefs.setInt(_lastAutoOwnershipSyncAtMsKey, 0);
    await prefs.setBool(_lastAutoOwnershipSyncHadTokenKey, false);
    await prefs.setInt(_verificationWindowStartedAtMsKey, 0);
    await prefs.setInt(_verificationAttemptCountKey, 0);
    await prefs.setInt(_verificationBackoffUntilMsKey, 0);
    await prefs.setInt(_verificationServerBackoffUntilMsKey, 0);

    final verifiedPurchase = prefs.getBool(_verifiedPurchaseKey) ?? false;
    final storeOwnedPurchase = _readStoreOwnedPurchase(prefs);
    final status = _readPersistedStatus(prefs);
    if (!verifiedPurchase &&
        !storeOwnedPurchase &&
        status == BillingStatus.pending) {
      await _setStatus(BillingStatus.none, prefs: prefs);
    }
    if (!verifiedPurchase && !storeOwnedPurchase) {
      await prefs.remove(_lastEntitlementNoticeCodeKey);
    }
  }

  static bool _canRetainVerifiedEntitlementDuringLiveValidation(
    _BillingSecurityPosture securityPosture,
  ) {
    if (securityPosture.hardBlocked ||
        !securityPosture.requiresLiveValidation) {
      return false;
    }

    final riskCodes = securityPosture.riskCodes.toSet();
    return riskCodes.isNotEmpty &&
        riskCodes.every((code) => code == 'store_source_inferred');
  }

  static Future<void> _synchronizeEntitlementFromSecureProof({
    SharedPreferences? prefs,
  }) async {
    if (_syncingProofState) {
      return;
    }

    _syncingProofState = true;
    unawaited(_logFlowTrace('secure_proof_sync_start'));
    try {
      final localPrefs = prefs ?? await SharedPreferences.getInstance();
      try {
        final flaggedVerified =
            localPrefs.getBool(_verifiedPurchaseKey) ?? false;
        final securityPosture = await _loadSecurityPosture(
          prefs: localPrefs,
          forceRefresh: false,
        );

        if (securityPosture.requiresLiveValidation &&
            !_canRetainVerifiedEntitlementDuringLiveValidation(
              securityPosture,
            )) {
          unawaited(
            _logFlowTrace(
              'secure_proof_sync_gate',
              outcome: 'requires_live_validation_blocks_cached_proof',
            ),
          );
          if (flaggedVerified) {
            await _setVerified(false);
            await _setStatus(BillingStatus.pending);
          }
          return;
        }

        final currentAppVersionCode = _runtimeConfig.appVersionCode;
        final storedAppVersionCode =
            localPrefs.getInt(_lastVerifiedAppVersionCodeKey) ?? 0;
        if (currentAppVersionCode > 0 &&
            storedAppVersionCode != currentAppVersionCode) {
          unawaited(
            _logFlowTrace(
              'secure_proof_sync_gate',
              outcome: 'app_version_mismatch_invalidates_proof',
              fields: {
                'stored_version': storedAppVersionCode,
                'current_version': currentAppVersionCode,
              },
            ),
          );
          await _invalidateLocalEntitlement(
            localPrefs,
            clearStoredProof: true,
            reason: 'app_version_changed',
          );
          return;
        }

        final proof = await _readStoredProofMaterial();
        if (proof == null) {
          unawaited(
            _logFlowTrace(
              'secure_proof_sync_gate',
              outcome: 'missing_stored_proof',
            ),
          );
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
          unawaited(
            _logFlowTrace(
              'secure_proof_sync_gate',
              outcome: 'missing_purchase_token_for_proof',
            ),
          );
          await _invalidateLocalEntitlement(
            localPrefs,
            clearStoredProof: true,
            clearOwnershipEvidence: true,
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
          expectedPurchaseTokenHash: await _hashSha256Hex(
            expectedPurchaseToken,
          ),
          expectedAccountBindingHash: expectedAccountBindingHash,
          expectedDeviceBindingHash: expectedDeviceBindingHash,
        );
        final replayReason = await _evaluateProofReplayAndRevocation(
          proofCheck: claimCheck,
          allowJtiRotation: false,
        );

        if (!signatureValid || !claimCheck.trusted || replayReason != null) {
          unawaited(
            _logFlowTrace(
              'secure_proof_sync_gate',
              outcome: !signatureValid
                  ? 'invalid_proof_signature'
                  : (replayReason ?? 'invalid_proof_claims'),
            ),
          );
          await _invalidateLocalEntitlement(
            localPrefs,
            clearStoredProof: true,
            clearOwnershipEvidence: true,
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
          unawaited(
            _logFlowTrace(
              'secure_proof_sync_terminal',
              outcome: 'cached_proof_valid_entitlement_active',
            ),
          );
        }
      } finally {
        await _publishSnapshot(prefs: localPrefs);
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

  static String _generateOpaqueId({String prefix = 'id'}) {
    final bytes = List<int>.generate(18, (_) => _secureRandom.nextInt(256));
    final token = base64UrlEncode(bytes).replaceAll('=', '');
    return '$prefix-$token';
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
    if (retryAfter.inMilliseconds > _maxServerRateLimitBackoff.inMilliseconds) {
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

  static Future<String> _buildIntegrityRequestHash({
    required String purchaseToken,
    required String? orderId,
    required String reason,
    required String? purchaseTimeMs,
    required _VerificationSession verificationSession,
    required String? expectedAccountBindingHash,
    required String? expectedDeviceBindingHash,
  }) async {
    final purchaseTokenHash = await _hashSha256Hex(purchaseToken);
    final canonicalPayload = <String, Object?>{
      'version': 1,
      'action': 'google_play_remove_ads_verify',
      'packageName': _androidPackageName,
      'productId': _productId,
      'purchaseTokenHash': purchaseTokenHash,
      'orderId': (orderId ?? '').trim(),
      'purchaseTimeMs': (purchaseTimeMs ?? '').trim(),
      'verificationReason': reason.trim(),
      'flowId': verificationSession.flowId,
      'sessionIssuedAtMs': verificationSession.issuedAtMs,
      'sessionExpiresAtMs': verificationSession.expiresAtMs,
      'expectedAccountBindingHash': expectedAccountBindingHash ?? '',
      'expectedDeviceBindingHash': expectedDeviceBindingHash ?? '',
      'minProofIssuedAtMs': verificationSession.minIssuedAtMs,
    };
    return _hashSha256Hex(jsonEncode(canonicalPayload));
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
    bool clearOwnershipEvidence = false,
    required String reason,
  }) async {
    unawaited(
      _logFlowTrace(
        'entitlement_invalidate_start',
        reason: reason,
        fields: {
          'clear_stored_proof': clearStoredProof,
          'clear_ownership_evidence': clearOwnershipEvidence,
        },
      ),
    );
    await _writeCanonicalEntitlementState(
      prefs: prefs,
      status: BillingStatus.none,
      verifiedPurchase: false,
      storeOwnedPurchase: clearOwnershipEvidence ? false : null,
    );
    await prefs.setInt(_lastVerifiedAtMsKey, 0);
    await prefs.setInt(_lastVerifiedAppVersionCodeKey, 0);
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
    if (clearOwnershipEvidence) {
      await _deleteLastPurchaseToken(prefs);
      await prefs.remove(_lastOrderIdKey);
    }
    await OperationalEventService.logEvent(
      'billing_entitlement_invalidated',
      fields: {'reason': reason},
    );
    await _publishSnapshot(prefs: prefs);
    unawaited(_logFlowTrace('entitlement_invalidate_terminal', reason: reason));
  }
}

class _BackendVerificationResult {
  const _BackendVerificationResult({
    required this.success,
    required this.message,
    this.proofPayloadB64,
    this.proofSignatureB64,
    this.proofClaims,
    this.definitiveFailure = false,
    this.failureCode,
  });

  final bool success;
  final String message;
  final String? proofPayloadB64;
  final String? proofSignatureB64;
  final _ProofClaimCheck? proofClaims;
  final bool definitiveFailure;
  final String? failureCode;
}

class _VerificationSessionResult {
  const _VerificationSessionResult({
    required this.success,
    required this.message,
    this.session,
    this.failureCode,
  });

  final bool success;
  final String message;
  final _VerificationSession? session;
  final String? failureCode;
}

class _OwnedPurchaseStoreQueryResult {
  const _OwnedPurchaseStoreQueryResult({
    required this.querySucceeded,
    this.purchase,
    this.message,
    this.errorCode,
  });

  final bool querySucceeded;
  final PurchaseDetails? purchase;
  final String? message;
  final String? errorCode;
}

class _OwnedPurchaseSyncResult {
  const _OwnedPurchaseSyncResult({
    required this.hasOwnedPurchase,
    required this.storeQueryAttempted,
    required this.storeQuerySucceeded,
    required this.tokenChanged,
    required this.ownershipCleared,
    this.message,
  });

  final bool hasOwnedPurchase;
  final bool storeQueryAttempted;
  final bool storeQuerySucceeded;
  final bool tokenChanged;
  final bool ownershipCleared;
  final String? message;
}

class _BackendErrorResponse {
  const _BackendErrorResponse({this.errorCode, this.message});

  final String? errorCode;
  final String? message;
}

class _VerificationSession {
  const _VerificationSession({
    required this.authToken,
    required this.flowId,
    required this.integrityMode,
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
  final String integrityMode;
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
  const _IntegrityPayload({
    required this.mode,
    required this.token,
    this.nonce,
  });

  final String mode;
  final String? nonce;
  final String token;
}

class _BillingSecurityPosture {
  const _BillingSecurityPosture({
    required this.hardBlocked,
    required this.elevatedRisk,
    required this.requiresLiveValidation,
    required this.userMessage,
    required this.riskLevel,
    required this.riskCodes,
    required this.stateFingerprint,
    required this.backendPayload,
    required this.deviceBindingHash,
  });

  const _BillingSecurityPosture.trusted()
    : hardBlocked = false,
      elevatedRisk = false,
      requiresLiveValidation = false,
      userMessage = '',
      riskLevel = 'trusted',
      riskCodes = const <String>[],
      stateFingerprint = 'trusted|default',
      deviceBindingHash = '',
      backendPayload = const <String, Object?>{
        'riskLevel': 'trusted',
        'riskCodes': <String>[],
      };

  final bool hardBlocked;
  final bool elevatedRisk;
  final bool requiresLiveValidation;
  final String userMessage;
  final String riskLevel;
  final List<String> riskCodes;
  final String stateFingerprint;
  final Map<String, Object?> backendPayload;
  final String deviceBindingHash;

  factory _BillingSecurityPosture.fromNativeMap(
    Map<String, dynamic> raw, {
    required String expectedSigningDigest,
    required bool releaseMode,
  }) {
    const trustedInstallerPackages = <String>{
      'com.android.vending',
      'com.google.android.feedback',
    };

    bool readBool(String key) => raw[key] == true;
    String readString(String key) => ((raw[key] as String?) ?? '').trim();
    int readInt(String key) {
      final rawValue = raw[key];
      if (rawValue is int) {
        return rawValue;
      }
      if (rawValue is num) {
        return rawValue.toInt();
      }
      if (rawValue is String) {
        return int.tryParse(rawValue.trim()) ?? 0;
      }
      return 0;
    }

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
    ).map((value) => value.toLowerCase()).toList()..sort();
    final installerPackage = readString('installerPackage').toLowerCase();
    final installSourceTrustedPackage = readString(
      'installSourceTrustedPackage',
    ).toLowerCase();
    final installingPackage = readString('installingPackage').toLowerCase();
    final initiatingPackage = readString('initiatingPackage').toLowerCase();
    final originatingPackage = readString('originatingPackage').toLowerCase();
    final updateOwnerPackage = readString('updateOwnerPackage').toLowerCase();
    final packageSourceName = readString('packageSourceName').toLowerCase();
    final packageSourceIsStore =
        readBool('packageSourceIsStore') ||
        packageSourceName == 'store' ||
        readInt('packageSource') == 2;
    final installSourcePackages = <String>{
      if (installerPackage.isNotEmpty) installerPackage,
      if (installSourceTrustedPackage.isNotEmpty) installSourceTrustedPackage,
      if (installingPackage.isNotEmpty) installingPackage,
      if (initiatingPackage.isNotEmpty) initiatingPackage,
      if (originatingPackage.isNotEmpty) originatingPackage,
      if (updateOwnerPackage.isNotEmpty) updateOwnerPackage,
      ...readStrings(
        'installSourcePackages',
      ).map((value) => value.toLowerCase()),
    }.toList()..sort();
    final trustedPlaySourcePackage = installSourcePackages.firstWhere(
      trustedInstallerPackages.contains,
      orElse: () => '',
    );
    final storeInstallerTrusted =
        readBool('storeInstallerTrusted') ||
        trustedPlaySourcePackage.isNotEmpty ||
        (installSourceTrustedPackage.isNotEmpty &&
            trustedInstallerPackages.contains(installSourceTrustedPackage));
    final signingCertTrusted = expectedSigningDigest.isEmpty
        ? readBool('signingCertTrusted') || signingCerts.isNotEmpty
        : signingCerts.contains(expectedSigningDigest);
    final storeSourceTrustedViaPackageSource =
        releaseMode &&
        !storeInstallerTrusted &&
        packageSourceIsStore &&
        signingCertTrusted;
    final effectiveStoreInstallerTrusted =
        storeInstallerTrusted || storeSourceTrustedViaPackageSource;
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

    final signatureMismatchOnTrustedPlayInstall =
        releaseMode && effectiveStoreInstallerTrusted && !signingCertTrusted;
    final computedHardBlocked =
        releaseMode && (!effectiveStoreInstallerTrusted || appDebuggable);
    if (releaseMode && !effectiveStoreInstallerTrusted) {
      riskCodes.add('untrusted_installer');
    }
    if (storeSourceTrustedViaPackageSource) {
      riskCodes.add('store_source_inferred');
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
    final computedElevatedRisk =
        storeSourceTrustedViaPackageSource ||
        signatureMismatchOnTrustedPlayInstall ||
        riskScore >= 2;
    final elevatedRisk =
        !hardBlocked && (explicitElevatedRisk || computedElevatedRisk);
    final userMessage = explicitUserMessage.isNotEmpty
        ? explicitUserMessage
        : hardBlocked
        ? 'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.'
        : elevatedRisk
        ? 'This device environment requires a live security check before Remove Ads can be used. Connect to the internet and tap Restore Purchases.'
        : '';
    final requiresLiveValidation =
        hardBlocked || elevatedRisk || explicitRequiresLiveValidation;
    final riskLevel = hardBlocked
        ? 'blocked'
        : elevatedRisk
        ? 'elevated'
        : 'trusted';
    final stateFingerprint = <String>[
      releaseMode ? 'release' : 'debug',
      riskLevel,
      packageSourceIsStore ? 'store' : 'non_store',
      packageSourceName,
      storeSourceTrustedViaPackageSource
          ? 'store_source_inferred'
          : 'store_source_explicit',
      trustedPlaySourcePackage,
      installSourceTrustedPackage,
      installerPackage,
      signingCertTrusted ? 'signing_trusted' : 'signing_untrusted',
      appDebuggable ? 'debuggable' : 'not_debuggable',
      adbEnabled ? 'adb_enabled' : 'adb_disabled',
      developerOptionsEnabled ? 'dev_options_on' : 'dev_options_off',
      rootLikely ? 'root_like' : 'root_clean',
      hookFrameworkLikely ? 'hook_like' : 'hook_clean',
      emulatorLikely ? 'emulator_like' : 'device_like',
      testKeysLikely ? 'test_keys' : 'release_keys',
      ...installSourcePackages,
      ...signingCerts,
    ].where((value) => value.isNotEmpty).join('|');
    final deviceBindingHash = readString('deviceBindingHash').toLowerCase();

    return _BillingSecurityPosture(
      hardBlocked: hardBlocked,
      elevatedRisk: elevatedRisk,
      requiresLiveValidation: requiresLiveValidation,
      userMessage: userMessage,
      riskLevel: riskLevel,
      riskCodes: List<String>.unmodifiable(riskCodes),
      stateFingerprint: stateFingerprint,
      deviceBindingHash: deviceBindingHash,
      backendPayload: <String, Object?>{
        'riskLevel': riskLevel,
        'riskCodes': riskCodes,
        'installerPackage': installerPackage,
        'storeInstallerTrusted': effectiveStoreInstallerTrusted,
        'storeInstallerDerivedFromPackageSource':
            storeSourceTrustedViaPackageSource,
        'installSourcePackages': installSourcePackages,
        'installSourceTrustedPackage': installSourceTrustedPackage,
        'installingPackage': installingPackage,
        'initiatingPackage': initiatingPackage,
        'originatingPackage': originatingPackage,
        'updateOwnerPackage': updateOwnerPackage,
        'packageSourceIsStore': packageSourceIsStore,
        'packageSourceName': packageSourceName,
        'trustedPlaySourcePackage': trustedPlaySourcePackage,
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
        'deviceBindingHash': deviceBindingHash,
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
