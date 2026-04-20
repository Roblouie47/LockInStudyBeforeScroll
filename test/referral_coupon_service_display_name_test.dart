import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/referral_coupon_service.dart';
import 'package:lockin_study_before_scroll/features/referral/presentation/display_name_setup_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ReferralCouponService.instance.debugResetForTesting();
  });

  tearDown(() {
    ReferralCouponService.instance.debugResetForTesting();
  });

  test(
    'display name validation enforces rules and allows basic punctuation',
    () {
      final service = ReferralCouponService.instance;

      expect(service.validateDisplayNameInput('ab'), isNotNull);
      expect(service.validateDisplayNameInput(''), isNotNull);
      expect(service.validateDisplayNameInput('Name<>'), isNotNull);
      expect(service.validateDisplayNameInput('Valid Name-21!'), isNull);
      expect(service.validateDisplayNameInput('A_B C'), isNull);
    },
  );

  test(
    'snapshot gate requirement tracks authenticated users without display name',
    () {
      const signedOut = ReferralCouponSnapshot(
        initializing: false,
        authenticated: false,
        couponBalance: 0,
        invites: 0,
        successfulReferrals: 0,
      );
      expect(signedOut.requiresDisplayNameSetup, isFalse);

      const missingName = ReferralCouponSnapshot(
        initializing: false,
        authenticated: true,
        userId: 'u1',
        googleSub: 'sub1',
        couponBalance: 0,
        invites: 0,
        successfulReferrals: 0,
      );
      expect(missingName.requiresDisplayNameSetup, isTrue);

      const withName = ReferralCouponSnapshot(
        initializing: false,
        authenticated: true,
        userId: 'u1',
        googleSub: 'sub1',
        displayName: 'Alex',
        couponBalance: 0,
        invites: 0,
        successfulReferrals: 0,
      );
      expect(withName.requiresDisplayNameSetup, isFalse);
    },
  );

  testWidgets('display-name gate blocks progress until valid name is saved', (
    tester,
  ) async {
    var completed = false;
    String? savedName;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return Stack(
              children: [
                const Scaffold(body: Center(child: Text('Main Content'))),
                if (!completed)
                  DisplayNameSetupGate(
                    onSave: (value) async {
                      savedName = value.trim();
                      if (savedName == 'Valid Name') {
                        return const DisplayNameSetResult(
                          ok: true,
                          displayName: 'Valid Name',
                        );
                      }
                      return const DisplayNameSetResult(
                        ok: false,
                        error: 'invalid',
                      );
                    },
                    onCompleted: () {
                      setState(() => completed = true);
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );

    expect(find.text('Set your display name'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'x');
    await tester.tap(find.widgetWithText(FilledButton, 'Save and Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Set your display name'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Valid Name');
    await tester.tap(find.widgetWithText(FilledButton, 'Save and Continue'));
    await tester.pumpAndSettle();

    expect(savedName, 'Valid Name');
    expect(find.text('Set your display name'), findsNothing);
  });
}
