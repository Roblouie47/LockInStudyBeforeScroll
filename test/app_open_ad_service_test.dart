import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/app_launch_session_service.dart';
import 'package:lockin_study_before_scroll/core/services/app_open_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/billing_service.dart';
import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLaunchSessionService.resetForTesting();
    AppOpenAdService.resetForTesting();
    MonetizationRuntimeConfigService.instance.debugSetOverride(
      const MonetizationRuntimeConfig(
        admobAndroidAppId: 'prod-app-id',
        bannerAdUnitId: 'prod-banner-id',
        rewardedAdUnitId: 'prod-rewarded-id',
        appOpenAdUnitId: 'prod-app-open-id',
        removeAdsProductId: 'remove_ads_99_php',
        billingBackendBaseUrl: 'https://billing.example.com',
        billingBackendSigningPublicKeyB64: 'public-key',
        playIntegrityCloudProjectNumber: 123456789,
        expectedReleaseSigningCertSha256: '',
      ),
    );
    AppOpenAdService.debugSetEntitlementAccessOverride(
      ({required bool forceRefresh}) async => false,
    );
  });

  tearDown(() {
    SharedPreferences.setMockInitialValues({});
    AppLaunchSessionService.resetForTesting();
    AppOpenAdService.resetForTesting();
  });

  test(
    'app-open ad is eligible on first real startup only once per session',
    () async {
      var showCalls = 0;
      AppOpenAdService.debugSetShowColdStartAdOverride(() async {
        showCalls += 1;
        return true;
      });

      var explanationCalls = 0;
      final first = await AppOpenAdService.showOnColdStartIfEligible(
        onBeforeAdShown: () {
          explanationCalls += 1;
        },
        explanationLeadIn: Duration.zero,
      );
      final second = await AppOpenAdService.showOnColdStartIfEligible(
        onBeforeAdShown: () {
          explanationCalls += 1;
        },
        explanationLeadIn: Duration.zero,
      );

      expect(first, isTrue);
      expect(
        second,
        isFalse,
        reason: 'Duplicate trigger in same session must be blocked.',
      );
      expect(showCalls, 1);
      expect(explanationCalls, 1);
    },
  );

  test('startup explanation text stays explicit and English', () {
    expect(
      AppOpenAdService.startupAdExplanation,
      'This process may contain ads.',
    );
  });

  test(
    'app-open ad duration policy is 5-second preferred and 10-second max',
    () {
      expect(AppOpenAdService.appOpenAdDuration, const Duration(seconds: 5));
      expect(
        AppOpenAdService.appOpenAdMaxDuration,
        const Duration(seconds: 10),
      );
    },
  );

  test('app-open ad uses the configured runtime ad unit id', () {
    expect(AppOpenAdService.appOpenAdUnitId, 'prod-app-open-id');
  });

  test(
    'app-open ad is eligible again after app is closed and reopened',
    () async {
      var showCalls = 0;
      AppOpenAdService.debugSetShowColdStartAdOverride(() async {
        showCalls += 1;
        return true;
      });

      final firstResult = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );

      AppLaunchSessionService.recordLifecycleState(AppLifecycleState.detached);

      final secondResult = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );

      expect(firstResult, isTrue);
      expect(
        secondResult,
        isTrue,
        reason: 'A true relaunch must allow a new app-open ad.',
      );
      expect(showCalls, 2);
    },
  );

  test('remove ads entitlement skips app-open ad display', () async {
    var showCalls = 0;
    AppOpenAdService.debugSetShowColdStartAdOverride(() async {
      showCalls += 1;
      return true;
    });
    AppOpenAdService.debugSetEntitlementAccessOverride(
      ({required bool forceRefresh}) async => true,
    );

    final result = await AppOpenAdService.showOnColdStartIfEligible(
      explanationLeadIn: Duration.zero,
    );

    expect(result, isFalse);
    expect(showCalls, 0);
  });

  test(
    'store-owned entitlement skips app-open ad display without verified flag',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_status': 'active',
        'billing_store_owned_purchase': true,
      });
      var showCalls = 0;
      AppOpenAdService.debugSetShowColdStartAdOverride(() async {
        showCalls += 1;
        return true;
      });
      AppOpenAdService.debugSetEntitlementAccessOverride(null);
      BillingService.debugSetOnlineOverride(() async => true);
      BillingService.debugSetStoreAvailabilityOverride(() async => true);

      final result = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );

      expect(result, isFalse);
      expect(showCalls, 0);
    },
  );

  test(
    'startup trigger remains available when entitlement blocks first attempt',
    () async {
      var hasEntitlement = true;
      var showCalls = 0;

      AppOpenAdService.debugSetEntitlementAccessOverride(
        ({required bool forceRefresh}) async => hasEntitlement,
      );
      AppOpenAdService.debugSetShowColdStartAdOverride(() async {
        showCalls += 1;
        return true;
      });

      final firstAttempt = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );

      hasEntitlement = false;
      final secondAttempt = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );

      expect(firstAttempt, isFalse);
      expect(secondAttempt, isTrue);
      expect(showCalls, 1);
    },
  );
}
