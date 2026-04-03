import 'package:flutter/widgets.dart';

enum AppResumeSource {
  coldStart,
  quickAppSwitchReturn,
  backgroundReturn,
  resumedWithoutPause,
  pausedOrInactive,
  detached,
}

class AppLaunchSessionService {
  AppLaunchSessionService._();

  static const Duration quickSwitchThreshold = Duration(minutes: 1);

  static String? _sessionId;
  static bool _startupAdTriggerConsumed = false;
  static DateTime? _lastBackgroundedAt;
  static AppLifecycleState? _lastLifecycleState;

  static void _startNewSession(DateTime now) {
    _sessionId =
        '${now.microsecondsSinceEpoch}_${identityHashCode(AppLaunchSessionService)}';
    _startupAdTriggerConsumed = false;
  }

  static void _resetForNextLaunchSession() {
    _sessionId = null;
    _startupAdTriggerConsumed = false;
    _lastBackgroundedAt = null;
    _lastLifecycleState = null;
  }

  static bool get hasStartedSession => _sessionId != null;

  static String get sessionId {
    startSessionIfNeeded();
    return _sessionId!;
  }

  static void startSessionIfNeeded() {
    if (_sessionId != null) {
      return;
    }
    _startNewSession(DateTime.now());
  }

  static bool consumeStartupAdTrigger() {
    startSessionIfNeeded();
    if (_startupAdTriggerConsumed) {
      return false;
    }
    _startupAdTriggerConsumed = true;
    return true;
  }

  static AppResumeSource recordLifecycleState(
    AppLifecycleState state, {
    DateTime? now,
  }) {
    startSessionIfNeeded();
    final eventTime = now ?? DateTime.now();

    AppResumeSource source;
    switch (state) {
      case AppLifecycleState.resumed:
        if (_lastLifecycleState == null) {
          source = AppResumeSource.coldStart;
        } else if (_lastBackgroundedAt == null) {
          source = _lastLifecycleState == AppLifecycleState.resumed
              ? AppResumeSource.resumedWithoutPause
              : AppResumeSource.coldStart;
        } else {
          final elapsed = eventTime.difference(_lastBackgroundedAt!);
          source = elapsed <= quickSwitchThreshold
              ? AppResumeSource.quickAppSwitchReturn
              : AppResumeSource.backgroundReturn;
          _lastBackgroundedAt = null;
        }
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
        _lastBackgroundedAt = eventTime;
        source = AppResumeSource.pausedOrInactive;
        break;
      case AppLifecycleState.detached:
        // Detached indicates app teardown. Reset session markers so a reopened
        // app is treated as a fresh launch, even if the process survives.
        source = AppResumeSource.detached;
        _resetForNextLaunchSession();
        return source;
      case AppLifecycleState.hidden:
        _lastBackgroundedAt = eventTime;
        source = AppResumeSource.pausedOrInactive;
        break;
    }

    _lastLifecycleState = state;
    return source;
  }

  @visibleForTesting
  static void resetForTesting() {
    _sessionId = null;
    _startupAdTriggerConsumed = false;
    _lastBackgroundedAt = null;
    _lastLifecycleState = null;
  }
}
