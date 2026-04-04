import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/app_launch_session_service.dart';
import 'package:lockin_study_before_scroll/core/services/app_open_ad_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLaunchSessionService.resetForTesting();
    AppOpenAdService.resetForTesting();
    AppOpenAdService.debugSetEntitlementAccessOverride(({
      required bool forceRefresh,
    }) async => false);
  });

  tearDown(() {
    SharedPreferences.setMockInitialValues({});
    AppLaunchSessionService.resetForTesting();
    AppOpenAdService.resetForTesting();
  });

  test('app-open ad is eligible on first real startup only once per session', () async {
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
    expect(second, isFalse, reason: 'Duplicate trigger in same session must be blocked.');
    expect(showCalls, 1);
    expect(explanationCalls, 1);
  });

  test('startup explanation text stays explicit and English', () {
    expect(
      AppOpenAdService.startupAdExplanation,
      'This process may contain ads.',
    );
  });

  test('app-open ad is eligible again after app is closed and reopened', () async {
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
    expect(secondResult, isTrue, reason: 'A true relaunch must allow a new app-open ad.');
    expect(showCalls, 2);
  });

  test('remove ads entitlement skips app-open ad display', () async {
    var showCalls = 0;
    AppOpenAdService.debugSetShowColdStartAdOverride(() async {
      showCalls += 1;
      return true;
    });
    AppOpenAdService.debugSetEntitlementAccessOverride(({
      required bool forceRefresh,
    }) async => true);

    final result = await AppOpenAdService.showOnColdStartIfEligible(
      explanationLeadIn: Duration.zero,
    );

    expect(result, isFalse);
    expect(showCalls, 0);
  });
}
