import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/core/services/lock_overlay_session_router.dart';

void main() {
  group('LockOverlaySessionRouter', () {
    Map<String, dynamic> payloadFor(
      String packageName, {
      String? lockRequestToken,
      int requiredCorrectAnswers = 3,
      int relockIntervalMinutes = 10,
      List<String> quizTypes = const <String>['true_false'],
      List<String> sourceFiles = const <String>[],
    }) {
      return <String, dynamic>{
        'showLockOverlay': true,
        'lockedPackage': packageName,
        'requiredCorrectAnswers': requiredCorrectAnswers,
        'relockIntervalMinutes': relockIntervalMinutes,
        'quizTypes': quizTypes,
        'sourceFiles': sourceFiles,
        if (lockRequestToken != null) 'lockRequestToken': lockRequestToken,
      };
    }

    test(
      'routes the active lock screen by foreground package instead of reusing a different app session',
      () {
        final router = LockOverlaySessionRouter();
        final tikTokTime = DateTime.utc(2026, 4, 8, 12, 0, 0);
        final messengerTime = DateTime.utc(2026, 4, 8, 12, 0, 5);
        final returnToTikTokTime = DateTime.utc(2026, 4, 8, 12, 0, 10);

        final tikTokDecision = router.activateFromPayload(
          payloadFor(
            'com.ss.android.ugc.trill',
            lockRequestToken: 'nonce-a',
            quizTypes: const <String>['true_false'],
          ),
          now: tikTokTime,
        );
        expect(tikTokDecision.action, LockOverlayRouteAction.push);
        expect(tikTokDecision.session?.packageName, 'com.ss.android.ugc.trill');
        expect(tikTokDecision.session?.requestToken, 'nonce-a');
        final tikTokSessionId = tikTokDecision.session!.sessionId;

        final refreshedTikTokDecision = router.activateFromPayload(
          payloadFor('com.ss.android.ugc.trill', lockRequestToken: 'nonce-b'),
          now: tikTokTime.add(const Duration(seconds: 1)),
        );
        expect(refreshedTikTokDecision.action, LockOverlayRouteAction.replace);
        expect(
          refreshedTikTokDecision.session?.sessionId,
          tikTokSessionId,
        );
        expect(
          router.displayedSession?.packageName,
          'com.ss.android.ugc.trill',
        );
        expect(router.displayedSession?.requestToken, 'nonce-b');

        final messengerDecision = router.activateFromPayload(
          payloadFor(
            'com.facebook.orca',
            lockRequestToken: 'nonce-c',
            quizTypes: const <String>['identification'],
            sourceFiles: const <String>['messenger-review'],
          ),
          now: messengerTime,
        );
        expect(messengerDecision.action, LockOverlayRouteAction.replace);
        expect(messengerDecision.session?.packageName, 'com.facebook.orca');
        expect(messengerDecision.session?.requestToken, 'nonce-c');
        expect(messengerDecision.session?.quizTypeIds, const <String>[
          'identification',
        ]);
        expect(router.displayedSession?.packageName, 'com.facebook.orca');

        expect(
          router.completeDisplayedRoute(
            routeGeneration: tikTokDecision.routeGeneration!,
          ),
          isFalse,
        );
        expect(router.displayedSession?.packageName, 'com.facebook.orca');

        expect(
          router.completeDisplayedRoute(
            routeGeneration: messengerDecision.routeGeneration!,
          ),
          isTrue,
        );
        expect(router.displayedSession, isNull);

        final returnToTikTokDecision = router.activateFromPayload(
          payloadFor(
            'com.ss.android.ugc.trill',
            lockRequestToken: 'nonce-d',
            quizTypes: const <String>['true_false'],
          ),
          now: returnToTikTokTime,
        );
        expect(returnToTikTokDecision.action, LockOverlayRouteAction.push);
        expect(
          returnToTikTokDecision.session?.packageName,
          'com.ss.android.ugc.trill',
        );
        expect(returnToTikTokDecision.session?.sessionId, tikTokSessionId);
        expect(returnToTikTokDecision.session?.requestToken, 'nonce-d');
      },
    );

    test('suppresses an exact duplicate request for the displayed package', () {
      final router = LockOverlaySessionRouter();
      final startedAt = DateTime.utc(2026, 4, 8, 12, 30, 0);

      final initialDecision = router.activateFromPayload(
        payloadFor('com.instagram.android', lockRequestToken: 'nonce-z'),
        now: startedAt,
      );
      expect(initialDecision.action, LockOverlayRouteAction.push);

      final duplicateDecision = router.activateFromPayload(
        payloadFor('com.instagram.android', lockRequestToken: 'nonce-z'),
        now: startedAt.add(const Duration(seconds: 1)),
      );

      expect(duplicateDecision.action, LockOverlayRouteAction.none);
      expect(duplicateDecision.reason, 'same_request_displayed');
      expect(router.displayedSession?.requestToken, 'nonce-z');
    });
  });
}
