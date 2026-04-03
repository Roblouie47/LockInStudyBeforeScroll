import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/app_launch_session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppLaunchSessionService.resetForTesting();
  });

  test('startup ad trigger is consumed only once per process session', () {
    expect(AppLaunchSessionService.hasStartedSession, isFalse);

    expect(AppLaunchSessionService.consumeStartupAdTrigger(), isTrue);
    expect(AppLaunchSessionService.hasStartedSession, isTrue);
    expect(AppLaunchSessionService.consumeStartupAdTrigger(), isFalse);

    AppLaunchSessionService.resetForTesting();
    expect(AppLaunchSessionService.consumeStartupAdTrigger(), isTrue);
  });

  test('session id stays stable during one process session', () {
    final first = AppLaunchSessionService.sessionId;
    final second = AppLaunchSessionService.sessionId;

    expect(first, isNotEmpty);
    expect(second, first);
  });

  test('quick app switch does not reset startup ad trigger', () {
    final t0 = DateTime(2026, 1, 1, 8, 0, 0);
    final tQuick = t0.add(const Duration(seconds: 20));

    expect(AppLaunchSessionService.consumeStartupAdTrigger(), isTrue);

    AppLaunchSessionService.recordLifecycleState(
      AppLifecycleState.paused,
      now: t0,
    );
    AppLaunchSessionService.recordLifecycleState(
      AppLifecycleState.resumed,
      now: tQuick,
    );

    expect(
      AppLaunchSessionService.consumeStartupAdTrigger(),
      isFalse,
      reason: 'Resuming the same process must not be treated as a new launch.',
    );
  });

  test(
    'classifies quick app switch return versus longer background return',
    () {
      final t0 = DateTime(2026, 1, 1, 8, 0, 0);
      final tQuick = t0.add(const Duration(seconds: 30));
      final tLong = t0.add(const Duration(minutes: 3));

      expect(
        AppLaunchSessionService.recordLifecycleState(
          AppLifecycleState.resumed,
          now: t0,
        ),
        AppResumeSource.coldStart,
      );

      expect(
        AppLaunchSessionService.recordLifecycleState(
          AppLifecycleState.paused,
          now: t0,
        ),
        AppResumeSource.pausedOrInactive,
      );

      expect(
        AppLaunchSessionService.recordLifecycleState(
          AppLifecycleState.resumed,
          now: tQuick,
        ),
        AppResumeSource.quickAppSwitchReturn,
      );

      expect(
        AppLaunchSessionService.recordLifecycleState(
          AppLifecycleState.inactive,
          now: t0,
        ),
        AppResumeSource.pausedOrInactive,
      );

      expect(
        AppLaunchSessionService.recordLifecycleState(
          AppLifecycleState.resumed,
          now: tLong,
        ),
        AppResumeSource.backgroundReturn,
      );
    },
  );
}
