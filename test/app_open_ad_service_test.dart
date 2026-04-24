import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/app_open_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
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
  });

  tearDown(() {
    SharedPreferences.setMockInitialValues({});
    AppOpenAdService.resetForTesting();
  });

  test('startup explanation text states launch ads are disabled', () {
    expect(AppOpenAdService.startupAdExplanation, contains('no launch ad'));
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

  test('cold start app-open flow always returns false when disabled', () async {
    var showCalls = 0;
    AppOpenAdService.debugSetShowColdStartAdOverride(() async {
      showCalls += 1;
      return true;
    });

    final first = await AppOpenAdService.showOnColdStartIfEligible(
      explanationLeadIn: Duration.zero,
    );
    final second = await AppOpenAdService.showOnColdStartIfEligible(
      explanationLeadIn: Duration.zero,
    );

    expect(first, isFalse);
    expect(second, isFalse);
    expect(showCalls, 0);
  });

  test(
    'lifecycle and initialization hooks are safe no-op when disabled',
    () async {
      await AppOpenAdService.initializeForSession();
      AppOpenAdService.onLifecycleStateChanged(AppLifecycleState.resumed);
      final result = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );
      expect(result, isFalse);
    },
  );

  test('app-open runtime ad unit id remains readable for diagnostics', () {
    expect(AppOpenAdService.appOpenAdUnitId, 'prod-app-open-id');
  });

  test('debug entitlement override does not re-enable app-open ads', () async {
    AppOpenAdService.debugSetEntitlementAccessOverride(
      ({required bool forceRefresh}) async => false,
    );
    final result = await AppOpenAdService.showOnColdStartIfEligible(
      explanationLeadIn: Duration.zero,
    );
    expect(result, isFalse);
  });

  test(
    'debug show override is ignored while app-open ads are disabled',
    () async {
      var showCalls = 0;
      AppOpenAdService.debugSetShowColdStartAdOverride(() async {
        showCalls += 1;
        return true;
      });
      final result = await AppOpenAdService.showOnColdStartIfEligible(
        explanationLeadIn: Duration.zero,
      );
      expect(result, isFalse);
      expect(showCalls, 0);
    },
  );
}
