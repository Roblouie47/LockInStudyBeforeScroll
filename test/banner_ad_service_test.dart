import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/banner_ad_service.dart';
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
    BannerAdService.debugResetForTesting();
    BannerAdService.debugSetAndroidPlatformOverride(true);
    BannerAdService.debugSetSkipSdkInitialization(true);
    MonetizationRuntimeConfigService.instance.debugSetOverride(runtimeConfig);
  });

  tearDown(() {
    BannerAdService.debugResetForTesting();
    BillingService.debugResetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'local preference premium flag alone does not suppress banners',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_verified_purchase': true,
        'billing_store_available': true,
        'billing_status': 'active',
      });

      BillingService.debugSetOnlineOverride(() async => false);

      final canShow = await BannerAdService.canShowBannerAds();

      expect(canShow, isTrue);
    },
  );

  test('banner ads use the configured runtime ad unit id', () {
    expect(BannerAdService.bannerAdUnitId, 'prod-banner-id');
  });

  test(
    'trusted offline entitlement suppresses banners for real buyers',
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
          'jti': 'proof-jti-banner-1',
          'purchaseTokenHash': fakePurchaseTokenHash,
          'accountBindingHash': 'acct-binding-banner-1',
          'deviceBindingHash': 'device-binding-banner-1',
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
          'deviceBindingHash': 'device-binding-banner-1',
        };
      });

      final canShow = await BannerAdService.canShowBannerAds();

      expect(canShow, isFalse);
    },
  );

  test('suspicious offline proof does not suppress banners', () async {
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
        // Missing anti-replay JTI should invalidate this proof.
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

    final canShow = await BannerAdService.canShowBannerAds();

    expect(canShow, isTrue);
  });

  test(
    'store-owned entitlement suppresses banners without verified flag',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_status': 'active',
        'billing_store_owned_purchase': true,
      });

      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);

      final canShow = await BannerAdService.canShowBannerAds();

      expect(canShow, isFalse);
    },
  );
}
