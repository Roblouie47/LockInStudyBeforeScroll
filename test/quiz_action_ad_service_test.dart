import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/billing_service.dart';
import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<BuildContext> pumpRootContext(WidgetTester tester) async {
    late BuildContext rootContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            rootContext = context;
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );
    await tester.pump();
    return rootContext;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BillingService.debugResetForTesting();
    BillingService.debugSetAndroidPlatformOverride(true);
    BillingService.debugSetSkipStoreWarmup(true);
    QuizActionAdService.debugResetForTesting();
    QuizActionAdService.debugSetAndroidPlatformOverride(true);
    QuizActionAdService.debugSetSkipSdkInitialization(true);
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
    QuizActionAdService.debugSetEntitlementAccessOverride(
      ({required bool forceRefresh}) async => false,
    );
  });

  tearDown(() {
    QuizActionAdService.debugResetForTesting();
    BillingService.debugResetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('status reports offline ad requirement for non-premium users', (
    tester,
  ) async {
    QuizActionAdService.debugSetOnlineOverride(() async => false);

    final status = await QuizActionAdService.getStatus();

    expect(status.isOnline, isFalse);
    expect(status.adReady, isFalse);
    expect(
      status.statusMessage,
      contains(
        'An internet connection is required to load the ad before generating a quiz.',
      ),
    );
  });

  test('create-quiz gate continues after the 20-second threshold', () {
    expect(
      QuizActionAdService.requiredWatchDurationForAction(
        QuizAdAction.createQuiz,
      ),
      const Duration(seconds: 20),
    );
    expect(
      QuizActionAdService.requiresRewardForAction(QuizAdAction.createQuiz),
      isFalse,
    );
    expect(
      QuizActionAdService.canContinueAfterDismissForTesting(
        action: QuizAdAction.createQuiz,
        watchedDuration: const Duration(seconds: 20),
        rewardEarned: false,
      ),
      isTrue,
    );
    expect(
      QuizActionAdService.canContinueAfterDismissForTesting(
        action: QuizAdAction.createQuiz,
        watchedDuration: const Duration(seconds: 19, milliseconds: 999),
        rewardEarned: true,
      ),
      isFalse,
    );
  });

  test('generate-quiz gate unlocks skip after 20 seconds', () {
    expect(
      QuizActionAdService.requiredWatchDurationForAction(
        QuizAdAction.generateQuiz,
      ),
      const Duration(seconds: 20),
    );
    expect(
      QuizActionAdService.requiresRewardForAction(QuizAdAction.generateQuiz),
      isFalse,
    );
    expect(
      QuizActionAdService.canContinueAfterDismissForTesting(
        action: QuizAdAction.generateQuiz,
        watchedDuration: const Duration(seconds: 20),
        rewardEarned: false,
      ),
      isTrue,
    );
  });

  testWidgets('ad gate blocks Generate Quiz offline without dialog fallback', (
    tester,
  ) async {
    QuizActionAdService.debugSetOnlineOverride(() async => false);
    final rootContext = await pumpRootContext(tester);

    final result = await QuizActionAdService.requireAccess(
      rootContext,
      action: QuizAdAction.generateQuiz,
    ).timeout(const Duration(seconds: 8));

    expect(result.granted, isFalse);
    expect(result.usedFallback, isFalse);
    expect(
      result.message,
      contains(
        'An internet connection is required to load the ad before generating a quiz.',
      ),
    );
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('premium users bypass ad gate even when offline', (tester) async {
    QuizActionAdService.debugSetOnlineOverride(() async => false);
    QuizActionAdService.debugSetEntitlementAccessOverride(
      ({required bool forceRefresh}) async => true,
    );
    final rootContext = await pumpRootContext(tester);

    final result = await QuizActionAdService.requireAccess(
      rootContext,
      action: QuizAdAction.generateQuiz,
    ).timeout(const Duration(seconds: 8));

    expect(result.granted, isTrue);
    expect(result.usedFallback, isFalse);
    expect(result.message, contains('Remove Ads is active'));
  });

  testWidgets(
    'store-owned entitlement bypasses rewarded ad gate even without verified flag',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'billing_status': 'active',
        'billing_store_owned_purchase': true,
      });
      BillingService.debugSetSecurityPostureOverride(({
        required bool forceRefresh,
      }) async {
        return <String, dynamic>{
          'storeInstallerTrusted': true,
          'signingCertTrusted': true,
        };
      });
      BillingService.debugSetStoredProofOverride(() async => null);
      QuizActionAdService.debugSetOnlineOverride(() async => false);
      QuizActionAdService.debugSetEntitlementAccessOverride(null);
      final rootContext = await pumpRootContext(tester);

      final result = await QuizActionAdService.requireAccess(
        rootContext,
        action: QuizAdAction.generateQuiz,
      ).timeout(const Duration(seconds: 8));

      expect(result.granted, isTrue);
      expect(result.usedFallback, isFalse);
      expect(result.message, contains('Remove Ads is active'));
    },
  );

  testWidgets(
    'premium quiz gate uses the cached verified entitlement source without extra live revalidation',
    (tester) async {
      bool? requestedForceRefresh;

      QuizActionAdService.debugSetEntitlementAccessOverride(({
        required bool forceRefresh,
      }) async {
        requestedForceRefresh = forceRefresh;
        return true;
      });
      final rootContext = await pumpRootContext(tester);
      final result = await QuizActionAdService.requireAccess(
        rootContext,
        action: QuizAdAction.generateQuiz,
      );

      expect(result.granted, isTrue);
      expect(result.usedFallback, isFalse);
      expect(result.message, contains('Remove Ads is active'));
      expect(requestedForceRefresh, isFalse);
    },
  );

  testWidgets(
    'completed rewarded attempt unlocks Create Quiz without false completion error',
    (tester) async {
      QuizActionAdService.debugSetOnlineOverride(() async => true);
      QuizActionAdService.debugSetRewardedAttemptOverride(({
        required QuizAdAction action,
        required int attemptIndex,
        required int requiredCompletions,
      }) async {
        return const QuizAdGateResult(
          granted: true,
          usedFallback: false,
          message: 'Rewarded ad completed.',
        );
      });

      final rootContext = await pumpRootContext(tester);

      final result = await QuizActionAdService.requireAccess(
        rootContext,
        action: QuizAdAction.createQuiz,
      );

      expect(result.granted, isTrue);
      expect(result.completedAds, 1);
      expect(result.requiredAds, 1);
      expect(
        result.message,
        contains('Create Quiz unlocked after ad completion'),
      );
      expect(result.message.toLowerCase(), isNot(contains('did not complete')));
    },
  );

  testWidgets('multi-ad requirement unlocks only after all ads complete', (
    tester,
  ) async {
    QuizActionAdService.debugSetOnlineOverride(() async => true);
    var attempts = 0;
    QuizActionAdService.debugSetRewardedAttemptOverride(({
      required QuizAdAction action,
      required int attemptIndex,
      required int requiredCompletions,
    }) async {
      attempts += 1;
      return const QuizAdGateResult(
        granted: true,
        usedFallback: false,
        message: 'Rewarded ad completed.',
      );
    });

    final rootContext = await pumpRootContext(tester);

    final result = await QuizActionAdService.requireAccess(
      rootContext,
      action: QuizAdAction.createQuiz,
      requiredCompletions: 2,
    );

    expect(result.granted, isTrue);
    expect(attempts, 2);
    expect(result.completedAds, 2);
    expect(result.requiredAds, 2);
    expect(result.message, contains('completing 2 rewarded ads'));
  });

  testWidgets('multi-ad flow preserves progress on second-ad failure', (
    tester,
  ) async {
    QuizActionAdService.debugSetOnlineOverride(() async => true);
    var attempts = 0;
    QuizActionAdService.debugSetRewardedAttemptOverride(({
      required QuizAdAction action,
      required int attemptIndex,
      required int requiredCompletions,
    }) async {
      attempts += 1;
      if (attemptIndex == 1) {
        return const QuizAdGateResult(
          granted: true,
          usedFallback: false,
          message: 'Rewarded ad completed.',
        );
      }
      return const QuizAdGateResult(
        granted: false,
        usedFallback: false,
        message:
            'The ad was closed before completion, so Create Quiz did not continue.',
      );
    });

    final rootContext = await pumpRootContext(tester);

    final result = await QuizActionAdService.requireAccess(
      rootContext,
      action: QuizAdAction.createQuiz,
      requiredCompletions: 2,
    );

    expect(result.granted, isFalse);
    expect(attempts, 2);
    expect(result.completedAds, 1);
    expect(result.requiredAds, 2);
    expect(result.message, contains('Completed 1 of 2 rewarded ads.'));
    expect(result.message, contains('closed before completion'));
  });
}
