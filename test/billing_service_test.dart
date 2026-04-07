import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/billing_service.dart';
import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const fakePurchaseTokenHash =
      'f6f7df8f2ef953938d8f7a77f37f51c51fd8a8fdd7f3ecf3a74035ef78f7f8f5';

  const runtimeConfig = MonetizationRuntimeConfig(
    admobAndroidAppId: 'prod-app-id',
    bannerAdUnitId: 'prod-banner-id',
    rewardedAdUnitId: 'prod-rewarded-id',
    appOpenAdUnitId: 'prod-app-open-id',
    removeAdsProductId: 'remove_ads_99_php',
    billingBackendBaseUrl: 'https://billing.example.com',
    billingBackendSigningPublicKeyB64: 'public-key',
    playIntegrityCloudProjectNumber: 123456789,
    expectedReleaseSigningCertSha256: '',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BillingService.debugResetForTesting();
    BillingService.debugSetAndroidPlatformOverride(true);
    BillingService.debugSetSkipStoreWarmup(true);
    MonetizationRuntimeConfigService.instance.debugSetOverride(runtimeConfig);
  });

  tearDown(() {
    BillingService.debugResetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  test('local preference flag alone does not unlock remove ads', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'billing_verified_purchase': true,
      'billing_store_available': true,
      'billing_status': 'active',
    });

    BillingService.debugSetOnlineOverride(() async => false);

    final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
    final access = await BillingService.hasEntitlementAccess(
      forceRefresh: false,
    );

    expect(snapshot.verifiedPurchase, isFalse);
    expect(access, isFalse);
  });

  test(
    'elevated-risk environment does not trust cached proof offline',
    () async {
      BillingService.debugSetOnlineOverride(() async => false);
      BillingService.debugSetStoredProofOverride(() async {
        return <String, String>{
          'payloadB64': 'payload',
          'signatureB64': 'signature',
        };
      });
      BillingService.debugSetSignedProofVerificationOverride(
        ({required String payloadB64, required String signatureB64}) async =>
            true,
      );
      BillingService.debugSetProofClaimValidationOverride(({
        required String payloadB64,
        required DateTime now,
      }) {
        return <String, Object?>{
          'trusted': true,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
          'rootLikely': true,
        };
      });

      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );

      expect(snapshot.verifiedPurchase, isFalse);
      expect(access, isFalse);
    },
  );

  test(
    'trusted cached proof still supports offline grace for real buyers',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'purchase-token',
      });

      BillingService.debugSetOnlineOverride(() async => false);
      BillingService.debugSetStoredProofOverride(() async {
        return <String, String>{
          'payloadB64': 'payload',
          'signatureB64': 'signature',
        };
      });
      BillingService.debugSetSignedProofVerificationOverride(
        ({required String payloadB64, required String signatureB64}) async =>
            true,
      );
      BillingService.debugSetProofClaimValidationOverride(({
        required String payloadB64,
        required DateTime now,
      }) {
        return <String, Object?>{
          'trusted': true,
          'jti': 'proof-jti-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-1',
          'deviceBindingHash': 'device-binding-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
          'deviceBindingHash': 'device-binding-1',
        };
      });

      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );

      expect(snapshot.verifiedPurchase, isTrue);
      expect(snapshot.offlineGraceActive, isTrue);
      expect(access, isTrue);
    },
  );

  test(
    'stale store availability is not trusted forever for ad-free access',
    () async {
      final staleCheckedAt = DateTime.now().subtract(const Duration(hours: 2));
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_store_available': true,
        'billing_last_checked_at_ms': staleCheckedAt.millisecondsSinceEpoch,
        'billing_last_purchase_token': 'purchase-token',
      });

      BillingService.debugSetOnlineOverride(() async => false);
      BillingService.debugSetStoredProofOverride(() async {
        return <String, String>{
          'payloadB64': 'payload',
          'signatureB64': 'signature',
        };
      });
      BillingService.debugSetSignedProofVerificationOverride(
        ({required String payloadB64, required String signatureB64}) async =>
            true,
      );
      BillingService.debugSetProofClaimValidationOverride(({
        required String payloadB64,
        required DateTime now,
      }) {
        return <String, Object?>{
          'trusted': true,
          'jti': 'proof-jti-stale-store-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-stale-1',
          'deviceBindingHash': 'device-binding-stale-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
          'deviceBindingHash': 'device-binding-stale-1',
        };
      });

      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);

      expect(snapshot.storeAvailable, isFalse);
      expect(snapshot.offlineGraceActive, isTrue);
      expect(snapshot.adFreeActive, isTrue);
      expect(snapshot.statusMessage, contains('Offline mode'));
    },
  );

  test(
    'hard-blocked environment refuses entitlement before backend trust',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'purchase-token',
      });

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'hardBlocked': true,
          'userMessage':
              'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_blocked_environment',
        forceStoreCheck: true,
      );

      expect(result.success, isFalse);
      expect(result.message, contains('official Google Play version'));
      expect(result.snapshot.verifiedPurchase, isFalse);
    },
  );

  test(
    'backend verification failure revokes cached entitlement access',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_verified_purchase': true,
        'billing_store_available': true,
        'billing_status': 'active',
        'billing_last_purchase_token': 'purchase-token',
      });

      var backendVerifyCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetStoredProofOverride(() async {
        return <String, String>{
          'payloadB64': 'payload',
          'signatureB64': 'signature',
        };
      });
      BillingService.debugSetSignedProofVerificationOverride(
        ({required String payloadB64, required String signatureB64}) async =>
            true,
      );
      BillingService.debugSetProofClaimValidationOverride(({
        required String payloadB64,
        required DateTime now,
      }) {
        return <String, Object?>{
          'trusted': true,
          'jti': 'proof-jti-2',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-1',
          'deviceBindingHash': 'device-binding-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
          'deviceBindingHash': 'device-binding-1',
        };
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendVerifyCalls += 1;
        return <String, dynamic>{
          'success': false,
          'message': 'verification denied',
        };
      });

      final entitlement = await BillingService.verifyEntitlement(
        reason: 'test_backend_denied',
        forceStoreCheck: true,
      );
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: true,
      );

      expect(backendVerifyCalls, greaterThan(0));
      expect(entitlement.success, isFalse);
      expect(entitlement.snapshot.verifiedPurchase, isFalse);
      expect(access, isFalse);
    },
  );

  test('cached proof is rejected when anti-replay jti is missing', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'billing_verified_purchase': true,
      'billing_store_available': true,
      'billing_status': 'active',
      'billing_last_purchase_token': 'purchase-token',
    });

    BillingService.debugSetOnlineOverride(() async => false);
    BillingService.debugSetStoredProofOverride(() async {
      return <String, String>{
        'payloadB64': 'payload',
        'signatureB64': 'signature',
      };
    });
    BillingService.debugSetSignedProofVerificationOverride(
      ({required String payloadB64, required String signatureB64}) async =>
          true,
    );
    BillingService.debugSetProofClaimValidationOverride(({
      required String payloadB64,
      required DateTime now,
    }) {
      return <String, Object?>{
        'trusted': true,
        'purchaseTokenHash': fakePurchaseTokenHash,
        'issuedAtMs': now.millisecondsSinceEpoch,
        'expiresAtMs': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      };
    });
    BillingService.debugSetSecurityPostureOverride(({
      required bool forceRefresh,
    }) async {
      return <String, dynamic>{
        'storeInstallerTrusted': true,
        'signingCertTrusted': true,
      };
    });

    final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
    final access = await BillingService.hasEntitlementAccess(
      forceRefresh: false,
    );

    expect(snapshot.verifiedPurchase, isFalse);
    expect(access, isFalse);
  });

  test('cached proof is rejected when proof jti is revoked', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'billing_verified_purchase': true,
      'billing_store_available': true,
      'billing_status': 'active',
      'billing_last_purchase_token': 'purchase-token',
      'billing_revoked_proof_jtis': '["revoked-proof-jti"]',
    });

    BillingService.debugSetOnlineOverride(() async => false);
    BillingService.debugSetStoredProofOverride(() async {
      return <String, String>{
        'payloadB64': 'payload',
        'signatureB64': 'signature',
      };
    });
    BillingService.debugSetSignedProofVerificationOverride(
      ({required String payloadB64, required String signatureB64}) async =>
          true,
    );
    BillingService.debugSetProofClaimValidationOverride(({
      required String payloadB64,
      required DateTime now,
    }) {
      return <String, Object?>{
        'trusted': true,
        'jti': 'revoked-proof-jti',
        'purchaseTokenHash': fakePurchaseTokenHash,
        'issuedAtMs': now.millisecondsSinceEpoch,
        'expiresAtMs': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      };
    });
    BillingService.debugSetSecurityPostureOverride(({
      required bool forceRefresh,
    }) async {
      return <String, dynamic>{
        'storeInstallerTrusted': true,
        'signingCertTrusted': true,
      };
    });

    final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
    final access = await BillingService.hasEntitlementAccess(
      forceRefresh: false,
    );

    expect(snapshot.verifiedPurchase, isFalse);
    expect(access, isFalse);
  });

  test(
    'verifyEntitlement silently syncs owned purchase when token is missing',
    () async {
      var restoreCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
        };
      });
      BillingService.debugSetSignedProofVerificationOverride(
        ({required String payloadB64, required String signatureB64}) async =>
            true,
      );
      BillingService.debugSetProofClaimValidationOverride(({
        required String payloadB64,
        required DateTime now,
      }) {
        return <String, Object?>{
          'trusted': true,
          'jti': 'proof-jti-restore-sync-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-sync-1',
          'deviceBindingHash': 'device-binding-sync-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'billing_last_purchase_token',
          'restored-purchase-token',
        );
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        expect(purchaseToken, equals('restored-purchase-token'));
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-restore-sync-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-sync-1',
            'deviceBindingHash': 'device-binding-sync-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_missing_token_auto_sync',
        forceStoreCheck: true,
      );

      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(1));
      expect(result.success, isTrue);
      expect(result.snapshot.verifiedPurchase, isTrue);
    },
  );

  test('app-open sync restores owned purchase entitlement', () async {
    var restoreCalls = 0;

    BillingService.debugSetOnlineOverride(() async => true);
    BillingService.debugSetStoreAvailabilityOverride(() async => true);
    BillingService.debugSetSecurityPostureOverride(({
      required bool forceRefresh,
    }) async {
      return <String, dynamic>{
        'storeInstallerTrusted': true,
        'signingCertTrusted': true,
      };
    });
    BillingService.debugSetSignedProofVerificationOverride(
      ({required String payloadB64, required String signatureB64}) async =>
          true,
    );
    BillingService.debugSetProofClaimValidationOverride(({
      required String payloadB64,
      required DateTime now,
    }) {
      return <String, Object?>{
        'trusted': true,
        'jti': 'proof-jti-launch-sync-1',
        'purchaseTokenHash': fakePurchaseTokenHash,
        'accountBindingHash': 'acct-binding-launch-1',
        'deviceBindingHash': 'device-binding-launch-1',
        'issuedAtMs': now.millisecondsSinceEpoch,
        'expiresAtMs': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        'verifiedAtMs': now.millisecondsSinceEpoch,
      };
    });
    BillingService.debugSetRestorePurchasesOverride(() async {
      restoreCalls += 1;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('billing_last_purchase_token', 'launch-token');
    });
    BillingService.debugSetBackendVerificationOverride(({
      required String purchaseToken,
      required String? orderId,
      required String reason,
      required String? purchaseTimeMs,
      required Map<String, Object?> securityPosture,
    }) async {
      final now = DateTime.now();
      return <String, dynamic>{
        'success': true,
        'message': 'verified',
        'proofPayloadB64': 'payload',
        'proofSignatureB64': 'signature',
        'proofClaims': <String, Object?>{
          'trusted': true,
          'jti': 'proof-jti-launch-sync-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-launch-1',
          'deviceBindingHash': 'device-binding-launch-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        },
      };
    });

    await BillingService.syncOwnedPurchasesOnAppOpen(
      reason: 'test_app_open_sync',
    );
    final snapshot = await BillingService.getSnapshot(refreshIfStale: false);

    expect(restoreCalls, equals(1));
    expect(snapshot.verifiedPurchase, isTrue);
  });

  test(
    'foreground sync respects restore-query cooldown for non-owners',
    () async {
      var restoreCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
        };
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        // Simulate non-owner account: restore query returns nothing.
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        return <String, dynamic>{
          'success': false,
          'message': 'should_not_verify_without_token',
        };
      });

      await BillingService.syncOwnedPurchasesOnAppOpen(reason: 'test_fg_1');
      await BillingService.syncOwnedPurchasesOnAppOpen(reason: 'test_fg_2');

      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(0));
    },
  );

  test(
    'purchase flow restores owner first and avoids unnecessary repurchase prompt',
    () async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_verified_at_ms': now.millisecondsSinceEpoch,
        'billing_verified_purchase': false,
        'billing_status': 'none',
      });

      var restoreCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
        };
      });
      BillingService.debugSetSignedProofVerificationOverride(
        ({required String payloadB64, required String signatureB64}) async =>
            true,
      );
      BillingService.debugSetProofClaimValidationOverride(({
        required String payloadB64,
        required DateTime now,
      }) {
        return <String, Object?>{
          'trusted': true,
          'jti': 'proof-jti-prepurchase-owner-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-prepurchase-1',
          'deviceBindingHash': 'device-binding-prepurchase-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('billing_last_purchase_token', 'owner-token');
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        final checkNow = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-prepurchase-owner-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-prepurchase-1',
            'deviceBindingHash': 'device-binding-prepurchase-1',
            'issuedAtMs': checkNow.millisecondsSinceEpoch,
            'expiresAtMs': checkNow
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': checkNow.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.purchaseRemoveAds();

      expect(result.success, isTrue);
      expect(result.message, contains('already active'));
      expect(result.snapshot.verifiedPurchase, isTrue);
      expect(restoreCalls, equals(1));
      expect(backendCalls, greaterThan(0));
    },
  );
}
