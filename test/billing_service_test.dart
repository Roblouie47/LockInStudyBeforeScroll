import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/billing_service.dart';
import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';
import 'package:lockin_study_before_scroll/core/services/operational_event_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const fakePurchaseTokenHash =
      'f6f7df8f2ef953938d8f7a77f37f51c51fd8a8fdd7f3ecf3a74035ef78f7f8f5';
  const expectedReleaseSigningDigest =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const mismatchedReleaseSigningDigest =
      'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';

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

  Map<String, dynamic> trustedPlayTrackPosture({
    String playPackage = 'com.android.vending',
  }) {
    return <String, dynamic>{
      'packageSourceIsStore': true,
      'packageSourceName': 'store',
      'updateOwnerPackage': playPackage,
      'signingCertTrusted': true,
    };
  }

  QueryPurchaseDetailsResponse queryOwnedPurchasesResponse({
    List<GooglePlayPurchaseDetails> purchases =
        const <GooglePlayPurchaseDetails>[],
    IAPError? error,
  }) {
    return QueryPurchaseDetailsResponse(pastPurchases: purchases, error: error);
  }

  GooglePlayPurchaseDetails storePurchase({
    required String token,
    String? orderId,
    PurchaseStatus status = PurchaseStatus.purchased,
    String productId = 'remove_ads_99_php',
  }) {
    final wrapper = PurchaseWrapper(
      orderId: orderId ?? '',
      packageName: 'com.lockin.study',
      purchaseTime: DateTime.now().millisecondsSinceEpoch,
      purchaseToken: token,
      signature: 'signature',
      products: <String>[productId],
      isAutoRenewing: false,
      originalJson: '{"purchaseToken":"$token"}',
      isAcknowledged: status == PurchaseStatus.purchased,
      purchaseState: switch (status) {
        PurchaseStatus.purchased => PurchaseStateWrapper.purchased,
        PurchaseStatus.pending => PurchaseStateWrapper.pending,
        _ => PurchaseStateWrapper.unspecified_state,
      },
    );
    return GooglePlayPurchaseDetails.fromPurchase(wrapper).single;
  }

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
    'store-owned purchase is the canonical active entitlement source and clears legacy local premium flags',
    () async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_status': 'pending',
        'billing_store_owned_purchase': true,
        'billing_last_checked_at_ms': now.millisecondsSinceEpoch,
        'adsRemoved': true,
        'isPremium': true,
      });

      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );
      final prefs = await SharedPreferences.getInstance();

      expect(snapshot.storeOwnedPurchase, isTrue);
      expect(snapshot.status, equals(BillingStatus.active));
      expect(snapshot.adFreeActive, isTrue);
      expect(access, isTrue);
      expect(prefs.containsKey('adsRemoved'), isFalse);
      expect(prefs.containsKey('isPremium'), isFalse);
    },
  );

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
    'cached entitlement proof is invalidated after an app version change',
    () async {
      MonetizationRuntimeConfigService.instance.debugSetOverride(
        runtimeConfig.copyWith(appVersionCode: 99),
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'purchase-token',
        'billing_last_verified_app_version_code': 98,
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
          'jti': 'proof-jti-app-upgrade-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-app-upgrade-1',
          'deviceBindingHash': 'device-binding-app-upgrade-1',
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
          'deviceBindingHash': 'device-binding-app-upgrade-1',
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
    'hard-blocked verification still activates entitlement when Google Play ownership exists',
    () async {
      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'hardBlocked': true,
          'userMessage':
              'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
        };
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'owned-hardblocked-verify'),
          ],
        );
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_blocked_environment_owned_recovery',
        forceStoreCheck: true,
      );

      expect(result.success, isTrue);
      expect(result.snapshot.status, equals(BillingStatus.active));
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('Google Play ownership is confirmed'));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'manual restore recovers owned entitlement even when security posture is hard blocked',
    () async {
      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'hardBlocked': true,
          'userMessage':
              'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
        };
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'owned-hardblocked-restore'),
          ],
        );
      });

      final result = await BillingService.restorePurchase();

      expect(result.success, isTrue);
      expect(result.snapshot.status, equals(BillingStatus.active));
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('Restore completed'));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'purchase flow recovers already-owned entitlement when security posture is hard blocked',
    () async {
      var startPurchaseCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'hardBlocked': true,
          'userMessage':
              'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
        };
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'owned-hardblocked-purchase'),
          ],
        );
      });
      BillingService.debugSetStartPurchaseOverride(() async {
        startPurchaseCalls += 1;
        return false;
      });

      final result = await BillingService.purchaseRemoveAds();

      expect(result.success, isTrue);
      expect(result.snapshot.status, equals(BillingStatus.active));
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('already active'));
      expect(startPurchaseCalls, equals(0));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'purchase callback keeps owned entitlement active when security posture is hard blocked',
    () async {
      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'hardBlocked': true,
          'userMessage':
              'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
        };
      });

      await BillingService.debugHandlePurchaseUpdatesForTesting(
        <PurchaseDetails>[storePurchase(token: 'owned-hardblocked-update')],
      );

      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);
      expect(snapshot.status, equals(BillingStatus.active));
      expect(snapshot.storeOwnedPurchase, isTrue);
      expect(snapshot.adFreeActive, isTrue);
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'release-mode trusted Play install with signature mismatch requires live verification instead of hard block',
    () {
      final posture = BillingService.debugClassifySecurityPostureForTesting(
        <String, dynamic>{
          'installerPackage': 'com.android.vending',
          'storeInstallerTrusted': true,
          'signingCertSha256': <String>[mismatchedReleaseSigningDigest],
        },
        releaseMode: true,
        expectedSigningDigest: expectedReleaseSigningDigest,
      );

      expect(posture['hardBlocked'], isFalse);
      expect(posture['elevatedRisk'], isTrue);
      expect(posture['requiresLiveValidation'], isTrue);
      expect(
        (posture['userMessage'] as String),
        contains('requires a live security check'),
      );

      final backendPayload = posture['backendPayload'] as Map<String, Object?>;
      expect(backendPayload['riskLevel'], equals('elevated'));
      expect(backendPayload['riskCodes'], contains('signature_mismatch'));
    },
  );

  test('release-mode untrusted installer remains hard blocked', () {
    final posture = BillingService.debugClassifySecurityPostureForTesting(
      <String, dynamic>{
        'installerPackage': 'com.example.installer',
        'storeInstallerTrusted': false,
        'signingCertSha256': <String>[expectedReleaseSigningDigest],
      },
      releaseMode: true,
      expectedSigningDigest: expectedReleaseSigningDigest,
    );

    expect(posture['hardBlocked'], isTrue);
    expect(posture['elevatedRisk'], isFalse);
    expect(posture['requiresLiveValidation'], isTrue);

    final backendPayload = posture['backendPayload'] as Map<String, Object?>;
    expect(backendPayload['riskLevel'], equals('blocked'));
    expect(backendPayload['riskCodes'], contains('untrusted_installer'));
  });

  test('release-mode debuggable build remains hard blocked', () {
    final posture = BillingService.debugClassifySecurityPostureForTesting(
      <String, dynamic>{
        'installerPackage': 'com.android.vending',
        'storeInstallerTrusted': true,
        'signingCertSha256': <String>[expectedReleaseSigningDigest],
        'appDebuggable': true,
      },
      releaseMode: true,
      expectedSigningDigest: expectedReleaseSigningDigest,
    );

    expect(posture['hardBlocked'], isTrue);
    expect(posture['elevatedRisk'], isFalse);

    final backendPayload = posture['backendPayload'] as Map<String, Object?>;
    expect(backendPayload['riskCodes'], contains('debuggable_release'));
  });

  test(
    'release-mode Play install source chain is trusted even when installerPackage is absent',
    () {
      final posture = BillingService.debugClassifySecurityPostureForTesting(
        <String, dynamic>{
          'storeInstallerTrusted': false,
          'installSourcePackages': <String>['com.android.vending'],
          'signingCertSha256': <String>[mismatchedReleaseSigningDigest],
        },
        releaseMode: true,
        expectedSigningDigest: expectedReleaseSigningDigest,
      );

      expect(posture['hardBlocked'], isFalse);
      expect(posture['requiresLiveValidation'], isTrue);

      final backendPayload = posture['backendPayload'] as Map<String, Object?>;
      expect(backendPayload['storeInstallerTrusted'], isTrue);
      expect(
        backendPayload['installSourcePackages'],
        contains('com.android.vending'),
      );
    },
  );

  test(
    'release-mode Play update-owner package is trusted for internal-test installs',
    () {
      final posture = BillingService.debugClassifySecurityPostureForTesting(
        <String, dynamic>{
          'packageSourceIsStore': true,
          'packageSourceName': 'store',
          'updateOwnerPackage': 'com.android.vending',
          'signingCertSha256': <String>[expectedReleaseSigningDigest],
        },
        releaseMode: true,
        expectedSigningDigest: expectedReleaseSigningDigest,
      );

      expect(posture['hardBlocked'], isFalse);
      expect(posture['requiresLiveValidation'], isFalse);

      final backendPayload = posture['backendPayload'] as Map<String, Object?>;
      expect(backendPayload['storeInstallerTrusted'], isTrue);
      expect(
        backendPayload['trustedPlaySourcePackage'],
        equals('com.android.vending'),
      );
    },
  );

  test(
    'release-mode generic store source without a Play package requires live verification instead of hard block',
    () {
      final posture = BillingService.debugClassifySecurityPostureForTesting(
        <String, dynamic>{
          'packageSourceIsStore': true,
          'packageSourceName': 'store',
          'signingCertSha256': <String>[expectedReleaseSigningDigest],
        },
        releaseMode: true,
        expectedSigningDigest: expectedReleaseSigningDigest,
      );

      expect(posture['hardBlocked'], isFalse);
      expect(posture['elevatedRisk'], isTrue);
      expect(posture['requiresLiveValidation'], isTrue);

      final backendPayload = posture['backendPayload'] as Map<String, Object?>;
      expect(backendPayload['riskCodes'], contains('store_source_inferred'));
      expect(backendPayload['storeInstallerTrusted'], isTrue);
      expect(backendPayload['storeInstallerDerivedFromPackageSource'], isTrue);
    },
  );

  test(
    'only inferred official Play-source posture can retain verified proof while awaiting live validation',
    () {
      final inferredPlayAllowed =
          BillingService.debugCanRetainVerifiedEntitlementDuringLiveValidationForTesting(
            <String, dynamic>{
              'packageSourceIsStore': true,
              'packageSourceName': 'store',
              'signingCertSha256': <String>[expectedReleaseSigningDigest],
            },
            releaseMode: true,
            expectedSigningDigest: expectedReleaseSigningDigest,
          );
      final rootedDeviceAllowed =
          BillingService.debugCanRetainVerifiedEntitlementDuringLiveValidationForTesting(
            <String, dynamic>{
              'packageSourceIsStore': true,
              'packageSourceName': 'store',
              'signingCertSha256': <String>[expectedReleaseSigningDigest],
              'rootLikely': true,
            },
            releaseMode: true,
            expectedSigningDigest: expectedReleaseSigningDigest,
          );
      final signatureMismatchAllowed =
          BillingService.debugCanRetainVerifiedEntitlementDuringLiveValidationForTesting(
            <String, dynamic>{
              'installerPackage': 'com.android.vending',
              'storeInstallerTrusted': true,
              'signingCertSha256': <String>[mismatchedReleaseSigningDigest],
            },
            releaseMode: true,
            expectedSigningDigest: expectedReleaseSigningDigest,
          );

      expect(inferredPlayAllowed, isTrue);
      expect(rootedDeviceAllowed, isFalse);
      expect(signatureMismatchAllowed, isFalse);
    },
  );

  test(
    'blocked secure-entitlement posture is not reused after a trusted Play reinstall',
    () async {
      var blocked = true;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        if (blocked) {
          return <String, dynamic>{
            'hardBlocked': true,
            'userMessage':
                'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
          };
        }
        return trustedPlayTrackPosture();
      });

      final blockedResult = await BillingService.verifyEntitlement(
        reason: 'test_blocked_cache_first_pass',
        forceStoreCheck: false,
        attemptOwnershipSyncIfMissingToken: false,
      );

      blocked = false;

      final trustedResult = await BillingService.verifyEntitlement(
        reason: 'test_blocked_cache_second_pass',
        forceStoreCheck: false,
        attemptOwnershipSyncIfMissingToken: false,
      );

      expect(blockedResult.message, contains('official Google Play version'));
      expect(
        trustedResult.message,
        contains('No Remove Ads purchase was found'),
      );
      expect(trustedResult.snapshot.verifiedPurchase, isFalse);
    },
  );

  test(
    'blocked secure-entitlement posture is not reused after a store-source-only Play reinstall',
    () async {
      var blocked = true;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        if (blocked) {
          return <String, dynamic>{
            'hardBlocked': true,
            'userMessage':
                'This build could not pass secure entitlement checks. Install the official Google Play version and restore your purchase.',
          };
        }
        return <String, dynamic>{
          'packageSourceIsStore': true,
          'packageSourceName': 'store',
          'signingCertSha256': <String>[expectedReleaseSigningDigest],
        };
      });

      final blockedResult = await BillingService.verifyEntitlement(
        reason: 'test_store_fallback_cache_first_pass',
        forceStoreCheck: false,
        attemptOwnershipSyncIfMissingToken: false,
      );

      blocked = false;

      final fallbackTrustedResult = await BillingService.verifyEntitlement(
        reason: 'test_store_fallback_cache_second_pass',
        forceStoreCheck: false,
        attemptOwnershipSyncIfMissingToken: false,
      );

      expect(blockedResult.message, contains('official Google Play version'));
      expect(
        fallbackTrustedResult.message,
        contains('No Remove Ads purchase was found'),
      );
      expect(fallbackTrustedResult.snapshot.verifiedPurchase, isFalse);
    },
  );

  test('pinning mismatch uses certificate guidance, not trusted-network text', () {
    expect(
      BillingService.debugMapPinnedTransportMessageForTesting(
        'tls_pin_mismatch',
        duringSessionStart: true,
      ),
      equals(
        'Secure billing certificate validation failed. Please update the app and retry.',
      ),
    );
    expect(
      BillingService.debugMapPinnedTransportMessageForTesting(
        'proxy_not_supported',
        duringSessionStart: false,
      ),
      equals(
        'Secure connection validation failed. Please switch to a trusted network and try again.',
      ),
    );
  });

  test(
    'pinning configuration failures do not map to the trusted-network message',
    () {
      expect(
        BillingService.debugMapPinnedTransportMessageForTesting(
          'missing_tls_pins',
          duringSessionStart: true,
        ),
        equals(
          'Secure billing verification is unavailable. Please update the app and retry.',
        ),
      );
      expect(
        BillingService.debugMapPinnedTransportMessageForTesting(
          'unpinned_host',
          duringSessionStart: false,
        ),
        equals(
          'Secure billing verification is unavailable. Please update the app and retry.',
        ),
      );
      expect(
        BillingService.debugMapPinnedTransportMessageForTesting(
          'tls_connect_timeout',
          duringSessionStart: false,
        ),
        equals(
          'Secure billing connection timed out. Please check your connection and try again.',
        ),
      );
    },
  );

  test(
    'trusted Play reinstall clears stale verification backoff state',
    () async {
      final now = DateTime.now();
      final futureBackoffMs = now
          .add(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_status': 'pending',
        'billing_last_purchase_token': 'reinstalled-play-token',
        'billing_security_posture_fingerprint': 'blocked|old',
        'billing_security_posture_risk_level': 'blocked',
        'billing_verification_window_started_at_ms': now.millisecondsSinceEpoch,
        'billing_verification_attempt_count': 8,
        'billing_verification_backoff_until_ms': futureBackoffMs,
        'billing_verification_server_backoff_until_ms': futureBackoffMs,
      });

      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
            'jti': 'proof-jti-reinstall-reset-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-reinstall-reset-1',
            'deviceBindingHash': 'device-binding-reinstall-reset-1',
            'issuedAtMs': checkNow.millisecondsSinceEpoch,
            'expiresAtMs': checkNow
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': checkNow.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_reinstall_clears_backoff',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );
      final prefs = await SharedPreferences.getInstance();

      expect(result.success, isTrue);
      expect(backendCalls, equals(1));
      expect(prefs.getInt('billing_verification_backoff_until_ms'), equals(0));
      expect(
        prefs.getInt('billing_verification_server_backoff_until_ms'),
        equals(0),
      );
      expect(prefs.getString('billing_status'), equals('active'));
    },
  );

  test(
    'transient backend verification failure keeps cached entitlement access',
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
          'jti': 'proof-jti-transient-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-transient-1',
          'deviceBindingHash': 'device-binding-transient-1',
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
          'deviceBindingHash': 'device-binding-transient-1',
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
          'message': 'verification temporarily unavailable',
          'definitiveFailure': false,
        };
      });

      final entitlement = await BillingService.verifyEntitlement(
        reason: 'test_backend_transient',
        forceStoreCheck: true,
      );
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: true,
      );

      expect(backendVerifyCalls, greaterThan(0));
      expect(entitlement.success, isTrue);
      expect(entitlement.snapshot.verifiedPurchase, isTrue);
      expect(access, isTrue);
    },
  );

  test(
    'definitive backend verification failure revokes cached entitlement access',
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
          'definitiveFailure': true,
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
    'app-open sync keeps owned purchase active on recoverable tls pin mismatch',
    () async {
      var queryCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        queryCalls += 1;
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'owned-sync-token'),
          ],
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
        expect(purchaseToken, equals('owned-sync-token'));
        return <String, dynamic>{
          'success': false,
          'message':
              'Secure billing certificate validation failed. Please update the app and retry.',
          'definitiveFailure': false,
          'failureCode': 'tls_pin_mismatch',
        };
      });

      await BillingService.syncOwnedPurchasesOnAppOpen(
        reason: 'test_app_open_owned_tls_fallback',
        forceOwnershipQuery: true,
        forceEntitlementRefresh: true,
      );
      final snapshot = await BillingService.getSnapshot(refreshIfStale: false);

      expect(queryCalls, greaterThan(0));
      expect(backendCalls, equals(1));
      expect(snapshot.adFreeActive, isTrue);
      expect(snapshot.storeOwnedPurchase, isTrue);
      expect(snapshot.status, equals(BillingStatus.active));
      expect(
        snapshot.statusMessage,
        contains('Google Play ownership is confirmed'),
      );
    },
  );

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
    'foreground sync retries soon when token is still missing on a new device',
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
        // Simulate new-device flow where the first restore query returns no token.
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

      await BillingService.syncOwnedPurchasesOnAppOpen(
        reason: 'test_new_device_retry_1',
      );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'billing_last_auto_ownership_sync_at_ms',
        DateTime.now()
            .subtract(const Duration(seconds: 25))
            .millisecondsSinceEpoch,
      );

      await BillingService.syncOwnedPurchasesOnAppOpen(
        reason: 'test_new_device_retry_2',
      );

      expect(restoreCalls, equals(2));
      expect(backendCalls, equals(0));
    },
  );

  test(
    'manual restore accepts trusted Play internal-test installs for license testers',
    () async {
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('billing_last_purchase_token', 'restore-token');
        throw Exception('force_direct_restore_verification');
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        expect(purchaseToken, equals('restore-token'));
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-manual-restore-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-manual-restore-1',
            'deviceBindingHash': 'device-binding-manual-restore-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.restorePurchase();

      expect(result.success, isTrue);
      expect(result.snapshot.verifiedPurchase, isTrue);
      expect(result.message, contains('Restore completed'));
      expect(backendCalls, equals(1));
    },
  );

  test(
    'manual restore keeps owned purchase active on tls pin mismatch false negative',
    () async {
      var backendCalls = 0;
      var restoreCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('billing_last_purchase_token', 'restore-owned');
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        expect(purchaseToken, equals('restore-owned'));
        return <String, dynamic>{
          'success': false,
          'message':
              'Secure billing certificate validation failed. Please update the app and retry.',
          'definitiveFailure': false,
          'failureCode': 'tls_pin_mismatch',
        };
      });

      final result = await BillingService.restorePurchase();
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );

      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(1));
      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.verifiedPurchase, isFalse);
      expect(result.snapshot.status, equals(BillingStatus.active));
      expect(result.message, contains('Restore completed'));
      expect(access, isTrue);
    },
  );

  test(
    'manual restore keeps owned purchase active on definitive tls pin mismatch false negative',
    () async {
      var backendCalls = 0;
      var restoreCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'billing_last_purchase_token',
          'restore-owned-definitive-fallback',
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
        expect(purchaseToken, equals('restore-owned-definitive-fallback'));
        return <String, dynamic>{
          'success': false,
          'message':
              'Secure billing certificate validation failed. Please update the app and retry.',
          'definitiveFailure': true,
          'failureCode': 'tls_pin_mismatch',
        };
      });

      final result = await BillingService.restorePurchase();
      final access = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );

      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(1));
      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.verifiedPurchase, isFalse);
      expect(result.snapshot.status, equals(BillingStatus.active));
      expect(result.message, contains('Restore completed'));
      expect(access, isTrue);
    },
  );

  test('manual restore reports unavailable when no owned purchase exists', () async {
    var restoreCalls = 0;
    var queryCalls = 0;
    var backendCalls = 0;

    BillingService.debugSetOnlineOverride(() async => true);
    BillingService.debugSetStoreAvailabilityOverride(() async => true);
    BillingService.debugSetSecurityPostureOverride(({
      required bool forceRefresh,
    }) async {
      return trustedPlayTrackPosture();
    });
    BillingService.debugSetRestorePurchasesOverride(() async {
      restoreCalls += 1;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('billing_last_purchase_token');
    });
    BillingService.debugSetQueryPastPurchasesOverride(() async {
      queryCalls += 1;
      return queryOwnedPurchasesResponse(
        purchases: const <GooglePlayPurchaseDetails>[],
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
      return <String, dynamic>{
        'success': false,
        'message': 'unexpected backend call',
        'definitiveFailure': true,
        'failureCode': 'unexpected_backend_call',
      };
    });

    final result = await BillingService.restorePurchase();
    final access = await BillingService.hasEntitlementAccess(
      forceRefresh: false,
    );

    expect(restoreCalls, equals(1));
    expect(queryCalls, greaterThan(0));
    expect(backendCalls, equals(0));
    expect(result.success, isFalse);
    expect(result.snapshot.adFreeActive, isFalse);
    expect(result.snapshot.storeOwnedPurchase, isFalse);
    expect(result.message, contains('Restore unavailable'));
    expect(access, isFalse);
  });

  test(
    'manual restore does not bypass explicit ownership denial failures',
    () async {
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('billing_last_purchase_token', 'denied-owned');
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
          'message':
              'This Remove Ads purchase belongs to a different Google Play account.',
          'definitiveFailure': true,
          'failureCode': 'google_account_binding_mismatch',
        };
      });

      final result = await BillingService.restorePurchase();

      expect(backendCalls, equals(1));
      expect(result.success, isFalse);
      expect(result.snapshot.adFreeActive, isFalse);
      expect(result.snapshot.storeOwnedPurchase, isFalse);
      expect(result.message, contains('different Google Play account'));
    },
  );

  test(
    'manual restore avoids duplicate backend verification when callback already completed restore',
    () async {
      var backendCalls = 0;
      var restoreCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-restore-callback-single-pass-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-restore-callback-1',
          'deviceBindingHash': 'device-binding-restore-callback-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        await BillingService.debugHandlePurchaseUpdatesForTesting(
          <PurchaseDetails>[storePurchase(token: 'restore-callback-token')],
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
        expect(purchaseToken, equals('restore-callback-token'));
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-restore-callback-single-pass-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-restore-callback-1',
            'deviceBindingHash': 'device-binding-restore-callback-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.restorePurchase();

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(1));
    },
  );

  test(
    'successful purchase update retries transient verification and activates remove ads',
    () async {
      var backendCalls = 0;
      var queryCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-purchase-retry-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-purchase-retry-1',
          'deviceBindingHash': 'device-binding-purchase-retry-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        queryCalls += 1;
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'purchase-retry-token'),
          ],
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
        if (backendCalls == 1) {
          return <String, dynamic>{
            'success': false,
            'message':
                'Could not reach billing verification service. Please try again.',
            'definitiveFailure': false,
          };
        }
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-purchase-retry-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-purchase-retry-1',
            'deviceBindingHash': 'device-binding-purchase-retry-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final purchaseFuture =
          BillingService.debugBeginPurchaseTrackingForTesting();
      await BillingService.debugHandlePurchaseUpdatesForTesting(
        <PurchaseDetails>[
          storePurchase(
            token: 'purchase-retry-token',
            orderId: 'GPA.purchase-retry-order',
          ),
        ],
      );
      final result = await purchaseFuture;

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('now active'));
      expect(queryCalls, greaterThan(0));
      expect(backendCalls, equals(2));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'successful purchase update clears stale local verification backoff before activation',
    () async {
      await BillingService.debugSeedLocalVerificationBackoffForTesting(
        attemptsInWindow: 9,
        backoff: const Duration(minutes: 2),
      );

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-purchase-throttle-reset-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-purchase-throttle-reset-1',
          'deviceBindingHash': 'device-binding-purchase-throttle-reset-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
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
            'jti': 'proof-jti-purchase-throttle-reset-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-purchase-throttle-reset-1',
            'deviceBindingHash': 'device-binding-purchase-throttle-reset-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final purchaseFuture =
          BillingService.debugBeginPurchaseTrackingForTesting();
      await BillingService.debugHandlePurchaseUpdatesForTesting(
        <PurchaseDetails>[
          storePurchase(
            token: 'purchase-throttle-reset-token',
            orderId: 'GPA.purchase-throttle-reset',
          ),
        ],
      );
      final result = await purchaseFuture;
      final throttleState =
          await BillingService.debugReadVerificationThrottleStateForTesting();

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(throttleState['attemptCount'], equals(0));
      expect(throttleState['backoffUntilMs'], equals(0));
    },
  );

  test(
    'manual restore retries transient verification without surfacing attempt-limit errors',
    () async {
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-restore-retry-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-restore-retry-1',
          'deviceBindingHash': 'device-binding-restore-retry-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('billing_last_purchase_token', 'restore-retry');
        throw Exception('force_direct_restore_verification');
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        if (backendCalls == 1) {
          return <String, dynamic>{
            'success': false,
            'message':
                'Secure connection validation failed. Please switch to a trusted network and try again.',
            'definitiveFailure': false,
          };
        }
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-restore-retry-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-restore-retry-1',
            'deviceBindingHash': 'device-binding-restore-retry-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.restorePurchase();

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('Restore completed'));
      expect(
        result.message,
        isNot(contains('Too many verification attempts detected')),
      );
      expect(backendCalls, equals(2));
    },
  );

  test(
    'manual restore can be retried immediately without a false client cooldown',
    () async {
      var restoreCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse();
      });

      final firstResult = await BillingService.restorePurchase();
      final secondResult = await BillingService.restorePurchase();
      final throttleState =
          await BillingService.debugReadVerificationThrottleStateForTesting();

      expect(firstResult.success, isFalse);
      expect(secondResult.success, isFalse);
      expect(
        secondResult.message,
        isNot(contains('Please wait a moment before trying restore again')),
      );
      expect(restoreCalls, equals(2));
      expect(throttleState['lastRestoreAttemptAtMs'], equals(0));
    },
  );

  test(
    'live Play ownership sync clears stale entitlement after account switch',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_verified_purchase': true,
        'billing_store_available': true,
        'billing_status': 'active',
        'billing_last_purchase_token': 'stale-owned-token',
        'billing_last_order_id': 'GPA.stale-order',
      });

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse();
      });

      await BillingService.syncOwnedPurchasesOnAppOpen(
        reason: 'test_account_switch_live_sync',
        forceOwnershipQuery: true,
        forceEntitlementRefresh: true,
      );
      final result = await BillingService.verifyEntitlement(
        reason: 'test_account_switch_verify',
        forceStoreCheck: false,
      );
      final prefs = await SharedPreferences.getInstance();

      expect(result.success, isFalse);
      expect(result.snapshot.verifiedPurchase, isFalse);
      expect(result.message, contains('current Google Play account'));
      expect(result.message, isNot(contains('trusted network')));
      expect(prefs.getString('billing_last_purchase_token'), isNull);
      expect(prefs.getString('billing_last_order_id'), isNull);
      expect(BillingService.currentSnapshot?.adFreeActive, isFalse);
    },
  );

  test(
    'account-binding mismatch re-syncs owned purchase token and recovers entitlement',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'old-owned-token',
      });

      final backendTokens = <String>[];

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'new-owned-token', orderId: 'GPA.new-order'),
          ],
        );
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
          'jti': 'proof-jti-account-recovery-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-account-recovery-1',
          'deviceBindingHash': 'device-binding-account-recovery-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendTokens.add(purchaseToken);
        if (purchaseToken == 'old-owned-token') {
          return <String, dynamic>{
            'success': false,
            'message': 'stale account binding',
            'failureCode': 'account_binding_mismatch',
            'definitiveFailure': false,
          };
        }
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-account-recovery-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-account-recovery-1',
            'deviceBindingHash': 'device-binding-account-recovery-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_account_binding_recovery',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );

      expect(result.success, isTrue);
      expect(result.snapshot.verifiedPurchase, isTrue);
      expect(
        backendTokens,
        equals(<String>['old-owned-token', 'new-owned-token']),
      );
      expect(result.message, contains('verified successfully'));
    },
  );

  test(
    'account-binding mismatch shows account-specific guidance instead of trusted-network failure',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'stale-owned-token',
      });

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse();
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        return <String, dynamic>{
          'success': false,
          'message': 'ignored server message',
          'failureCode': 'google_account_binding_mismatch',
          'definitiveFailure': false,
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_google_account_binding_mismatch',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );

      expect(result.success, isFalse);
      expect(result.snapshot.verifiedPurchase, isFalse);
      expect(result.message, contains('current Google Play account'));
      expect(result.message, isNot(contains('trusted network')));
    },
  );

  test(
    'flow trace logs exact tls pin mismatch verification failure branch',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'tls-pin-failure-token',
      });

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        return <String, dynamic>{
          'success': false,
          'message':
              'Secure billing certificate validation failed. Please update the app and retry.',
          'definitiveFailure': false,
          'failureCode': 'tls_pin_mismatch',
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_trace_tls_pin_mismatch',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );

      final events = await OperationalEventService.getRecentEvents();

      expect(result.success, isFalse);
      expect(
        events.any(
          (event) =>
              event['event'] == 'billing_flow_trace' &&
              event['stage'] == 'verify_entitlement_backend_verify' &&
              event['outcome'] == 'failed_after_retry' &&
              event['failure_code'] == 'tls_pin_mismatch',
        ),
        isTrue,
      );
      expect(
        events.any(
          (event) =>
              event['event'] == 'billing_flow_trace' &&
              event['stage'] == 'verify_entitlement_terminal' &&
              event['outcome'] == 'verification_failed_transient' &&
              event['failure_code'] == 'tls_pin_mismatch',
        ),
        isTrue,
      );
    },
  );

  test(
    'flow trace logs account-binding mismatch recovery and entitlement activation',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'trace-old-owned-token',
      });

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(
              token: 'trace-new-owned-token',
              orderId: 'GPA.trace-new-order',
            ),
          ],
        );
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
          'jti': 'proof-jti-trace-account-recovery-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-trace-account-recovery-1',
          'deviceBindingHash': 'device-binding-trace-account-recovery-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        if (purchaseToken == 'trace-old-owned-token') {
          return <String, dynamic>{
            'success': false,
            'message': 'stale account binding',
            'failureCode': 'account_binding_mismatch',
            'definitiveFailure': false,
          };
        }

        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-trace-account-recovery-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-trace-account-recovery-1',
            'deviceBindingHash': 'device-binding-trace-account-recovery-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.verifyEntitlement(
        reason: 'test_trace_account_binding_recovery',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );

      final events = await OperationalEventService.getRecentEvents();

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(
        events.any(
          (event) =>
              event['event'] == 'billing_flow_trace' &&
              event['stage'] == 'verify_entitlement_ownership_recovery' &&
              event['outcome'] == 'requested_from_failure_code' &&
              event['failure_code'] == 'account_binding_mismatch',
        ),
        isTrue,
      );
      expect(
        events.any(
          (event) =>
              event['event'] == 'billing_flow_trace' &&
              event['stage'] == 'verify_entitlement_backend_verify' &&
              event['outcome'] == 'success_after_ownership_recovery',
        ),
        isTrue,
      );
      expect(
        events.any(
          (event) =>
              event['event'] == 'billing_flow_trace' &&
              event['stage'] == 'verify_entitlement_terminal' &&
              event['outcome'] == 'verified_and_applied',
        ),
        isTrue,
      );
    },
  );

  test(
    'cached ad entitlement access does not repeat live verification for trusted Play track recovery state',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'cached-live-token',
      });

      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'packageSourceIsStore': true,
          'packageSourceName': 'store',
          'signingCertSha256': <String>[expectedReleaseSigningDigest],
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
          'jti': 'proof-jti-live-cache-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-live-cache-1',
          'deviceBindingHash': 'device-binding-live-cache-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-live-cache-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-live-cache-1',
            'deviceBindingHash': 'device-binding-live-cache-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final verified = await BillingService.verifyEntitlement(
        reason: 'test_live_cache_prime',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );
      final firstAccess = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );
      final secondAccess = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );

      expect(verified.success, isTrue);
      expect(firstAccess, isTrue);
      expect(secondAccess, isTrue);
      expect(backendCalls, equals(1));
    },
  );

  test(
    'passive entitlement access does not reverify stale verified ownership',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_last_purchase_token': 'stale-owner-token',
      });

      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-stale-passive-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-stale-passive-1',
          'deviceBindingHash': 'device-binding-stale-passive-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetBackendVerificationOverride(({
        required String purchaseToken,
        required String? orderId,
        required String reason,
        required String? purchaseTimeMs,
        required Map<String, Object?> securityPosture,
      }) async {
        backendCalls += 1;
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-stale-passive-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-stale-passive-1',
            'deviceBindingHash': 'device-binding-stale-passive-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final verified = await BillingService.verifyEntitlement(
        reason: 'test_stale_passive_prime',
        forceStoreCheck: true,
        attemptOwnershipSyncIfMissingToken: false,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'billing_last_verified_at_ms',
        DateTime.now()
            .subtract(const Duration(hours: 7))
            .millisecondsSinceEpoch,
      );

      final firstAccess = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );
      final secondAccess = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );

      expect(verified.success, isTrue);
      expect(firstAccess, isTrue);
      expect(secondAccess, isTrue);
      expect(backendCalls, equals(1));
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
        return trustedPlayTrackPosture();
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

  test(
    'already-owned purchase update recovers entitlement instead of trapping the user',
    () async {
      var restoreCalls = 0;
      var queryCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('billing_last_purchase_token', 'owned-token');
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        queryCalls += 1;
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'owned-token'),
          ],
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
        expect(purchaseToken, equals('owned-token'));
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-already-owned-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-already-owned-1',
            'deviceBindingHash': 'device-binding-already-owned-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final purchaseFuture =
          BillingService.debugBeginPurchaseTrackingForTesting();
      final purchase = PurchaseDetails(
        purchaseID: null,
        productID: '',
        verificationData: PurchaseVerificationData(
          localVerificationData: '',
          serverVerificationData: '',
          source: 'google_play',
        ),
        transactionDate: null,
        status: PurchaseStatus.error,
      );
      purchase.error = IAPError(
        source: 'google_play',
        code: 'itemAlreadyOwned',
        message: 'BillingResponse.itemAlreadyOwned',
        details: 'You already own this item.',
      );

      await BillingService.debugHandlePurchaseUpdatesForTesting([purchase]);
      final result = await purchaseFuture;

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('already active'));
      expect(restoreCalls, equals(0));
      expect(queryCalls, greaterThan(0));
      expect(backendCalls, equals(1));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'already-owned purchase update keeps owned purchase active on tls pin mismatch false negative',
    () async {
      var restoreCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'billing_last_purchase_token',
          'owned-tls-fallback',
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
        expect(purchaseToken, equals('owned-tls-fallback'));
        return <String, dynamic>{
          'success': false,
          'message':
              'Secure billing certificate validation failed. Please update the app and retry.',
          'definitiveFailure': false,
          'failureCode': 'tls_pin_mismatch',
        };
      });

      final purchaseFuture =
          BillingService.debugBeginPurchaseTrackingForTesting();
      final purchase = PurchaseDetails(
        purchaseID: null,
        productID: '',
        verificationData: PurchaseVerificationData(
          localVerificationData: '',
          serverVerificationData: '',
          source: 'google_play',
        ),
        transactionDate: null,
        status: PurchaseStatus.error,
      );
      purchase.error = IAPError(
        source: 'google_play',
        code: 'itemAlreadyOwned',
        message: 'BillingResponse.itemAlreadyOwned',
        details: 'You already own this item.',
      );

      await BillingService.debugHandlePurchaseUpdatesForTesting([purchase]);
      final result = await purchaseFuture;

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.verifiedPurchase, isFalse);
      expect(result.message, contains('already active'));
      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(1));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'already-owned purchase update keeps owned purchase active on definitive tls pin mismatch false negative',
    () async {
      var restoreCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'billing_last_purchase_token',
          'owned-definitive-fallback',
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
        expect(purchaseToken, equals('owned-definitive-fallback'));
        return <String, dynamic>{
          'success': false,
          'message':
              'Secure billing certificate validation failed. Please update the app and retry.',
          'definitiveFailure': true,
          'failureCode': 'tls_pin_mismatch',
        };
      });

      final purchaseFuture =
          BillingService.debugBeginPurchaseTrackingForTesting();
      final purchase = PurchaseDetails(
        purchaseID: null,
        productID: '',
        verificationData: PurchaseVerificationData(
          localVerificationData: '',
          serverVerificationData: '',
          source: 'google_play',
        ),
        transactionDate: null,
        status: PurchaseStatus.error,
      );
      purchase.error = IAPError(
        source: 'google_play',
        code: 'itemAlreadyOwned',
        message: 'BillingResponse.itemAlreadyOwned',
        details: 'You already own this item.',
      );

      await BillingService.debugHandlePurchaseUpdatesForTesting([purchase]);
      final result = await purchaseFuture;

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.snapshot.storeOwnedPurchase, isTrue);
      expect(result.snapshot.verifiedPurchase, isFalse);
      expect(result.message, contains('already active'));
      expect(restoreCalls, equals(1));
      expect(backendCalls, equals(1));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'manual restore re-queries owned one-time purchase after restore flow',
    () async {
      var restoreCalls = 0;
      var queryCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-manual-requery-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-manual-requery-1',
          'deviceBindingHash': 'device-binding-manual-requery-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        queryCalls += 1;
        if (queryCalls == 1) {
          return queryOwnedPurchasesResponse();
        }
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(token: 'restored-query-token'),
          ],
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
        expect(purchaseToken, equals('restored-query-token'));
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-manual-requery-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-manual-requery-1',
            'deviceBindingHash': 'device-binding-manual-requery-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.restorePurchase();

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('Restore completed'));
      expect(restoreCalls, equals(1));
      expect(queryCalls, greaterThanOrEqualTo(2));
      expect(backendCalls, equals(1));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );

  test(
    'manual restore ignores pending one-time purchases until Google Play reports ownership',
    () async {
      var queryCalls = 0;
      var backendCalls = 0;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {});
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        queryCalls += 1;
        return queryOwnedPurchasesResponse(
          purchases: <GooglePlayPurchaseDetails>[
            storePurchase(
              token: 'pending-remove-ads-token',
              status: PurchaseStatus.pending,
            ),
          ],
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
        return <String, dynamic>{'success': false, 'message': 'unexpected'};
      });

      final result = await BillingService.restorePurchase();

      expect(result.success, isFalse);
      expect(result.snapshot.adFreeActive, isFalse);
      expect(result.message, contains('No Remove Ads purchase was found'));
      expect(queryCalls, equals(2));
      expect(backendCalls, equals(0));
      expect(BillingService.currentSnapshot?.adFreeActive ?? false, isFalse);
    },
  );

  test(
    'already-owned purchase launch exception recovers entitlement automatically',
    () async {
      var restoreCalls = 0;
      var queryCalls = 0;
      var backendCalls = 0;
      var ownershipVisible = false;

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return trustedPlayTrackPosture();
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
          'jti': 'proof-jti-launch-exception-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-launch-exception-1',
          'deviceBindingHash': 'device-binding-launch-exception-1',
          'issuedAtMs': now.millisecondsSinceEpoch,
          'expiresAtMs': now
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'verifiedAtMs': now.millisecondsSinceEpoch,
        };
      });
      BillingService.debugSetQueryPastPurchasesOverride(() async {
        queryCalls += 1;
        return ownershipVisible
            ? queryOwnedPurchasesResponse(
                purchases: <GooglePlayPurchaseDetails>[
                  storePurchase(token: 'owned-after-launch-exception'),
                ],
              )
            : queryOwnedPurchasesResponse();
      });
      BillingService.debugSetRestorePurchasesOverride(() async {
        restoreCalls += 1;
        if (restoreCalls >= 2) {
          ownershipVisible = true;
        }
      });
      BillingService.debugSetStartPurchaseOverride(() async {
        throw StateError(
          'BillingResponse.itemAlreadyOwned: You already own this item.',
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
        expect(purchaseToken, equals('owned-after-launch-exception'));
        final now = DateTime.now();
        return <String, dynamic>{
          'success': true,
          'message': 'verified',
          'proofPayloadB64': 'payload',
          'proofSignatureB64': 'signature',
          'proofClaims': <String, Object?>{
            'trusted': true,
            'jti': 'proof-jti-launch-exception-1',
            'purchaseTokenHash': fakePurchaseTokenHash,
            'accountBindingHash': 'acct-binding-launch-exception-1',
            'deviceBindingHash': 'device-binding-launch-exception-1',
            'issuedAtMs': now.millisecondsSinceEpoch,
            'expiresAtMs': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'verifiedAtMs': now.millisecondsSinceEpoch,
          },
        };
      });

      final result = await BillingService.purchaseRemoveAds();

      expect(result.success, isTrue);
      expect(result.snapshot.adFreeActive, isTrue);
      expect(result.message, contains('already active'));
      expect(restoreCalls, equals(2));
      expect(queryCalls, greaterThanOrEqualTo(4));
      expect(backendCalls, equals(1));
      expect(BillingService.currentSnapshot?.adFreeActive, isTrue);
    },
  );
}
