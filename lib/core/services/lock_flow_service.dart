import '../db/database_helper.dart';
import 'launch_metrics_service.dart';
import 'onboarding_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LockFlowService {
  LockFlowService._();

  static const _lastEmergencyUnlockAtKey = 'last_emergency_unlock_at';
  static const _emergencyCooldownHours = 24;

  static Future<bool> completeUnlock({
    required String packageName,
    required int requiredCorrectAnswers,
    required int providedCorrectAnswers,
  }) async {
    if (providedCorrectAnswers < requiredCorrectAnswers) {
      return false;
    }

    await DatabaseHelper.instance.setTemporaryUnlock(
      packageName,
      DateTime.now().add(const Duration(minutes: 10)),
    );
    await OnboardingService.markUnlocked();
    await LaunchMetricsService.markFirstUnlockSuccess();
    return true;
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
    final cooldown = await emergencyUnlockCooldownRemaining();
    if (cooldown != null) {
      return false;
    }

    await DatabaseHelper.instance.setTemporaryUnlock(
      packageName,
      DateTime.now().add(const Duration(minutes: 5)),
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastEmergencyUnlockAtKey, DateTime.now().millisecondsSinceEpoch);
    return true;
  }
}
