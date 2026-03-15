import 'package:shared_preferences/shared_preferences.dart';

class OnboardingProgress {
  const OnboardingProgress({
    required this.uploaded,
    required this.generated,
    required this.unlocked,
  });

  final bool uploaded;
  final bool generated;
  final bool unlocked;

  int get completedSteps {
    var count = 0;
    if (uploaded) count++;
    if (generated) count++;
    if (unlocked) count++;
    return count;
  }

  bool get isComplete => completedSteps == 3;
}

class OnboardingService {
  OnboardingService._();

  static const _uploadedKey = 'onboarding_uploaded';
  static const _generatedKey = 'onboarding_generated';
  static const _unlockedKey = 'onboarding_unlocked';
  static const _successShownKey = 'onboarding_success_shown';
  static const _quizTypeGuidePrefix = 'onboarding_quiz_type_guide_shown_';

  static Future<OnboardingProgress> getProgress() async {
    final prefs = await SharedPreferences.getInstance();
    return OnboardingProgress(
      uploaded: prefs.getBool(_uploadedKey) ?? false,
      generated: prefs.getBool(_generatedKey) ?? false,
      unlocked: prefs.getBool(_unlockedKey) ?? false,
    );
  }

  static Future<void> markUploaded() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_uploadedKey, true);
  }

  static Future<void> markGenerated() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_generatedKey, true);
  }

  static Future<void> markUnlocked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_unlockedKey, true);
  }

  static Future<bool> consumeSetupSuccessFlag() async {
    final progress = await getProgress();
    if (!progress.isComplete) {
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final wasShown = prefs.getBool(_successShownKey) ?? false;
    if (wasShown) {
      return false;
    }
    await prefs.setBool(_successShownKey, true);
    return true;
  }

  static Future<bool> consumeQuizTypeGuideFlag(String quizTypeId) async {
    final normalized = quizTypeId.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }

    final prefs = await SharedPreferences.getInstance();
    final key = '$_quizTypeGuidePrefix$normalized';
    final alreadyShown = prefs.getBool(key) ?? false;
    if (alreadyShown) {
      return false;
    }

    await prefs.setBool(key, true);
    return true;
  }
}
