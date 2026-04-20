import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/referral_coupon_service.dart';
import 'package:lockin_study_before_scroll/features/referral/presentation/referral_leaderboard_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ReferralCouponService.instance.debugResetForTesting();
  });

  tearDown(() {
    ReferralCouponService.instance.debugResetForTesting();
  });

  testWidgets(
    'leaderboard screen renders list and sticky me summary when needed',
    (tester) async {
      ReferralCouponService.instance.debugSetSnapshot(
        const ReferralCouponSnapshot(
          initializing: false,
          authenticated: true,
          userId: 'me_user',
          googleSub: 'me_sub',
          displayName: 'You',
          couponBalance: 0,
          invites: 0,
          successfulReferrals: 0,
        ),
      );
      ReferralCouponService.instance.debugSetLeaderboardFetchOverride(({
        required period,
        required limit,
      }) async {
        return ReferralLeaderboardSnapshot(
          period: period,
          updatedAt: DateTime.utc(2026, 4, 20, 9, 0),
          top: const [
            ReferralLeaderboardEntry(
              rank: 1,
              userId: 'u1',
              displayName: 'Alex',
              avatarUrl: null,
              score: 8,
              isCurrentUser: false,
            ),
            ReferralLeaderboardEntry(
              rank: 2,
              userId: 'u2',
              displayName: 'Ben',
              avatarUrl: null,
              score: 6,
              isCurrentUser: false,
            ),
          ],
          me: const ReferralLeaderboardMe(
            rank: 17,
            userId: 'me_user',
            displayName: 'You',
            avatarUrl: null,
            score: 2,
            percentile: 92,
          ),
        );
      });

      await tester.pumpWidget(
        const MaterialApp(home: ReferralLeaderboardScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Top Referrers'), findsOneWidget);
      expect(find.text('Weekly'), findsOneWidget);
      expect(find.text('All Time'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('Ben'), findsOneWidget);
      expect(find.text('Your rank: #17'), findsOneWidget);
      expect(find.text('Referrals: 2 · Percentile: 92'), findsOneWidget);
    },
  );

  testWidgets(
    'leaderboard screen shows empty state when no referral scores exist',
    (tester) async {
      ReferralCouponService.instance.debugSetSnapshot(
        const ReferralCouponSnapshot(
          initializing: false,
          authenticated: true,
          userId: 'me_user',
          googleSub: 'me_sub',
          displayName: 'You',
          couponBalance: 0,
          invites: 0,
          successfulReferrals: 0,
        ),
      );
      ReferralCouponService.instance.debugSetLeaderboardFetchOverride(({
        required period,
        required limit,
      }) async {
        return ReferralLeaderboardSnapshot(
          period: period,
          updatedAt: DateTime.utc(2026, 4, 20, 9, 0),
          top: const <ReferralLeaderboardEntry>[],
          me: const ReferralLeaderboardMe(
            rank: 1,
            userId: 'me_user',
            displayName: 'You',
            avatarUrl: null,
            score: 0,
            percentile: 100,
          ),
        );
      });

      await tester.pumpWidget(
        const MaterialApp(home: ReferralLeaderboardScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('No referrals yet'), findsOneWidget);
      expect(
        find.text(
          'Share your referral link to start climbing the leaderboard.',
        ),
        findsOneWidget,
      );
    },
  );
}
