import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/billing_service.dart';
import 'package:lockin_study_before_scroll/core/services/monetization_runtime_config_service.dart';
import 'package:lockin_study_before_scroll/core/services/theme_mode_service.dart';
import 'package:lockin_study_before_scroll/core/theme/app_theme.dart';
import 'package:lockin_study_before_scroll/features/trust/presentation/data_trust_center_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');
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

  Future<void> expectNoOverflow(WidgetTester tester) async {
    await tester.pump();
    final exception = tester.takeException();
    if (exception == null) {
      return;
    }
    expect(
      exception.toString(),
      isNot(contains('overflowed')),
      reason: exception.toString(),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BillingService.debugResetForTesting();
    BillingService.debugSetAndroidPlatformOverride(true);
    BillingService.debugSetSkipStoreWarmup(true);
    MonetizationRuntimeConfigService.instance.debugSetOverride(runtimeConfig);
    ThemeModeService.instance.debugReset();
    await ThemeModeService.instance.load();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'checkPermissions') {
            return <String, bool>{
              'usageStats': false,
              'overlay': false,
              'accessibility': false,
            };
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    BillingService.debugResetForTesting();
    SharedPreferences.setMockInitialValues({});
    MonetizationRuntimeConfigService.instance.debugReset();
    ThemeModeService.instance.debugReset();
  });

  testWidgets('dark mode switch toggles the saved app theme', (tester) async {
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: ThemeModeService.instance,
        builder: (context, _) {
          return MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeModeService.instance.themeMode,
            home: const DataTrustCenterScreen(),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Dark mode'), findsOneWidget);
    expect(ThemeModeService.instance.isDarkMode, isFalse);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(SwitchListTile, 'Dark mode'),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();

    expect(ThemeModeService.instance.isDarkMode, isTrue);
    expect(
      Theme.of(tester.element(find.text('Dark mode'))).brightness,
      Brightness.dark,
    );
  });

  testWidgets('export and portability section is removed', (tester) async {
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: ThemeModeService.instance,
        builder: (context, _) {
          return MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeModeService.instance.themeMode,
            home: const DataTrustCenterScreen(),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Export & Portability'), findsNothing);
    expect(find.text('Export stats and notes (JSON)'), findsNothing);
    expect(find.text('Import notes backup (JSON)'), findsNothing);
    expect(find.text('Export quiz pack (JSON)'), findsNothing);
    expect(find.text('Import quiz pack (JSON)'), findsNothing);
    expect(find.text('Export optional PDF summary'), findsNothing);
    expect(find.text('Accessibility and Localization'), findsNothing);
    expect(find.textContaining('Text size preview'), findsNothing);
    expect(find.text('High contrast preview'), findsNothing);
    expect(
      find.text(
        'Accessibility preview text for labels, contrast, and readability.',
      ),
      findsNothing,
    );
    expect(
      find.text('Localization: key surfaces are provided in English.'),
      findsNothing,
    );
  });

  testWidgets('remove ads section shows secure purchase controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: ThemeModeService.instance,
        builder: (context, _) {
          return MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeModeService.instance.themeMode,
            home: const DataTrustCenterScreen(),
          );
        },
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Remove Ads (Google Play)'), findsOneWidget);
    final removeAdsTop = tester
        .getTopLeft(find.text('Remove Ads (Google Play)'))
        .dy;
    final appearanceTop = tester.getTopLeft(find.text('Appearance')).dy;
    final privacyTop = tester
        .getTopLeft(find.text('Privacy, Legal, and Support'))
        .dy;

    expect(removeAdsTop, lessThan(appearanceTop));
    expect(removeAdsTop, lessThan(privacyTop));

    expect(find.textContaining('One-time purchase at PHP 99'), findsOneWidget);
    expect(find.text('Restore Purchases'), findsOneWidget);
    expect(find.text('Buy Remove Ads (PHP 99.00)'), findsOneWidget);
  });

  testWidgets(
    'Data Trust Center stays overflow-free on compact portrait and landscape sizes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: ThemeModeService.instance,
          builder: (context, _) {
            return MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeModeService.instance.themeMode,
              home: const DataTrustCenterScreen(),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      await tester.scrollUntilVisible(find.text('Why this permission?'), 220);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );
}
