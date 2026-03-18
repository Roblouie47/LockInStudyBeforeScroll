import '../db/database_helper.dart';
import 'launch_metrics_service.dart';
import 'operational_event_service.dart';
import 'onboarding_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LockFlowService {
  LockFlowService._();

  static const _lastEmergencyUnlockAtKey = 'last_emergency_unlock_at';
  static const _unlockIntervalMinutesKey = 'unlock_interval_minutes';
  static const _defaultUnlockIntervalMinutes = 10;
  static const _emergencyCooldownHours = 24;
  static final Set<String> _unlockInFlight = <String>{};
  static bool _emergencyUnlockInFlight = false;

  static Future<int> getUnlockIntervalMinutes() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getInt(_unlockIntervalMinutesKey) ?? _defaultUnlockIntervalMinutes;
    if (saved < 1) {
      return _defaultUnlockIntervalMinutes;
    }
    return saved;
  }

  static Future<void> setUnlockIntervalMinutes(int minutes) async {
    final normalized = minutes < 1 ? _defaultUnlockIntervalMinutes : minutes;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_unlockIntervalMinutesKey, normalized);
  }

  static Future<bool> completeUnlock({
    required String packageName,
    required int requiredCorrectAnswers,
    required int providedCorrectAnswers,
    int? temporaryUnlockMinutes,
  }) async {
    if (providedCorrectAnswers < requiredCorrectAnswers) {
      await OperationalEventService.logEvent(
        'unlock_failed',
        fields: {
          'reason': 'insufficient_correct_answers',
          'required_correct_answers': requiredCorrectAnswers,
          'provided_correct_answers': providedCorrectAnswers,
          'package_name_hash': packageName.hashCode.abs().toString(),
        },
      );
      return false;
    }

    if (_unlockInFlight.contains(packageName)) {
      await OperationalEventService.logEvent(
        'unlock_failed',
        fields: {
          'reason': 'unlock_in_flight',
          'package_name_hash': packageName.hashCode.abs().toString(),
        },
      );
      return false;
    }
    _unlockInFlight.add(packageName);

    try {
      final unlockMinutes = temporaryUnlockMinutes ?? await getUnlockIntervalMinutes();
      final normalizedMinutes = unlockMinutes < 1 ? _defaultUnlockIntervalMinutes : unlockMinutes;

      await DatabaseHelper.instance.setTemporaryUnlock(
        packageName,
        DateTime.now().add(Duration(minutes: normalizedMinutes)),
      );
      await setUnlockIntervalMinutes(normalizedMinutes);
      await OnboardingService.markUnlocked();
      await LaunchMetricsService.markFirstUnlockSuccess();
      await OperationalEventService.logEvent(
        'unlock_succeeded',
        fields: {
          'temporary_unlock_minutes': normalizedMinutes,
          'required_correct_answers': requiredCorrectAnswers,
          'provided_correct_answers': providedCorrectAnswers,
          'package_name_hash': packageName.hashCode.abs().toString(),
        },
      );
      return true;
    } catch (_) {
      await OperationalEventService.logEvent(
        'unlock_failed',
        fields: {
          'reason': 'unlock_exception',
          'package_name_hash': packageName.hashCode.abs().toString(),
        },
      );
      return false;
    } finally {
      _unlockInFlight.remove(packageName);
    }
  }

  static Future<Duration?> emergencyUnlockCooldownRemaining() async {
    final prefs = await SharedPreferences.getInstance();
    final lastMillis = prefs.getInt(_lastEmergencyUnlockAtKey);
    if (lastMillis == null) {
      return null;
    }
    final last = DateTime.fromMillisecondsSinceEpoch(lastMillis);
    final next = last.add(const Duration(hours: _emergencyCooldownHours));
    final remaining = next.difference(DateTime.now());
    if (remaining.isNegative) {
      return null;
    }
    return remaining;
  }

  static Future<bool> useEmergencyUnlock(String packageName) async {
    if (_emergencyUnlockInFlight) {
      await OperationalEventService.logEvent(
        'emergency_unlock_failed',
        fields: {
          'reason': 'unlock_in_flight',
          'package_name_hash': packageName.hashCode.abs().toString(),
        },
      );
      return false;
    }
    _emergencyUnlockInFlight = true;

    try {
    final cooldown = await emergencyUnlockCooldownRemaining();
    if (cooldown != null) {
      await OperationalEventService.logEvent(
        'emergency_unlock_failed',
        fields: {
          'reason': 'cooldown_active',
          'cooldown_minutes_remaining': cooldown.inMinutes,
          'package_name_hash': packageName.hashCode.abs().toString(),
        },
      );
      return false;
    }

    await DatabaseHelper.instance.setTemporaryUnlock(
      packageName,
      DateTime.now().add(const Duration(minutes: 5)),
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastEmergencyUnlockAtKey, DateTime.now().millisecondsSinceEpoch);
    await OperationalEventService.logEvent(
      'emergency_unlock_succeeded',
      fields: {
        'temporary_unlock_minutes': 5,
        'package_name_hash': packageName.hashCode.abs().toString(),
      },
    );
    return true;
    } finally {
      _emergencyUnlockInFlight = false;
    }
  }
}
