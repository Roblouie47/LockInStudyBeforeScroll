import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    QuizActionAdService.debugResetForTesting();
    QuizActionAdService.debugSetAndroidPlatformOverride(true);
    MonetizationRuntimeConfigService.instance.debugSetOverride(
      const MonetizationRuntimeConfig(
        admobAndroidAppId: 'prod-app-id',
        rewardedAdUnitId: 'prod-rewarded-id',
        appOpenAdUnitId: 'prod-app-open-id',
        removeAdsProductId: 'remove_ads_99_php',
        billingBackendBaseUrl: 'https://billing.example.com',
        billingBackendSigningPublicKeyB64: 'public-key',
        playIntegrityCloudProjectNumber: 123456789,
        expectedReleaseSigningCertSha256: '',
      ),
    );
    QuizActionAdService.debugSetEntitlementAccessOverride(({
      required bool forceRefresh,
    }) async => false);
  });

  tearDown(() {
    QuizActionAdService.debugResetForTesting();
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

  testWidgets('ad gate blocks Generate Quiz offline without dialog fallback', (
    tester,
  ) async {
    QuizActionAdService.debugSetOnlineOverride(() async => false);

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
    QuizActionAdService.debugSetEntitlementAccessOverride(({
      required bool forceRefresh,
    }) async => true);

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

    final result = await QuizActionAdService.requireAccess(
      rootContext,
      action: QuizAdAction.generateQuiz,
    ).timeout(const Duration(seconds: 8));

    expect(result.granted, isTrue);
    expect(result.usedFallback, isFalse);
    expect(result.message, contains('Remove Ads is active'));
  });
}
