import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';

class OnboardingProgress {
  const OnboardingProgress({
    required this.uploaded,
    required this.generated,
    required this.unlocked,
  });

  final bool uploaded;
  final bool generated;
  final bool unlocked;

  bool get ready => generated || unlocked;

  int get completedSteps {
    var count = 0;
    if (uploaded) count++;
    if (generated) count++;
    if (ready) count++;
    return count;
  }

  bool get isComplete => completedSteps == 3;
}

class OnboardingService {
  OnboardingService._();

  static final DatabaseHelper _db = DatabaseHelper.instance;
  static const _uploadedKey = 'onboarding_uploaded';
  static const _generatedKey = 'onboarding_generated';
  static const _unlockedKey = 'onboarding_unlocked';
  static const _successShownKey = 'onboarding_success_shown';
  static const _quizTypeGuidePrefix = 'onboarding_quiz_type_guide_shown_';

  static Future<OnboardingProgress> getProgress() async {
    final prefs = await SharedPreferences.getInstance();
    final storedUploaded = prefs.getBool(_uploadedKey) ?? false;
    final storedGenerated = prefs.getBool(_generatedKey) ?? false;
    final storedUnlocked = prefs.getBool(_unlockedKey) ?? false;

    final snapshot = await _loadPersistedSetupSnapshot(
      needsUploadCheck: !storedUploaded,
      needsGeneratedCheck: !storedGenerated,
    );
    final uploaded = storedUploaded || snapshot.hasUploadedMaterial;
    final generated = storedGenerated || snapshot.hasGeneratedQuizContent;

    if (uploaded && !storedUploaded) {
      await prefs.setBool(_uploadedKey, true);
    }
    if (generated && !storedGenerated) {
      await prefs.setBool(_generatedKey, true);
    }

    return OnboardingProgress(
      uploaded: uploaded,
      generated: generated,
      unlocked: storedUnlocked,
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

  static Future<_PersistedSetupSnapshot> _loadPersistedSetupSnapshot({
    required bool needsUploadCheck,
    required bool needsGeneratedCheck,
  }) async {
    var hasUploadedMaterial = false;
    var hasGeneratedQuizContent = false;

    if (!needsUploadCheck && !needsGeneratedCheck) {
      return const _PersistedSetupSnapshot(
        hasUploadedMaterial: false,
        hasGeneratedQuizContent: false,
      );
    }

    if (needsGeneratedCheck) {
      try {
        final questions = await _db.getQuestions();
        hasGeneratedQuizContent = questions.isNotEmpty;
      } catch (_) {
        hasGeneratedQuizContent = false;
      }
    }

    if (hasGeneratedQuizContent) {
      hasUploadedMaterial = true;
    } else if (needsUploadCheck) {
      try {
        final studyFiles = await _db.getStudyFiles();
        hasUploadedMaterial = studyFiles.any(
          (file) =>
              file.fileName.trim().isNotEmpty &&
              file.extractedText.trim().isNotEmpty,
        );
      } catch (_) {
        hasUploadedMaterial = false;
      }
    }

    return _PersistedSetupSnapshot(
      hasUploadedMaterial: hasUploadedMaterial,
      hasGeneratedQuizContent: hasGeneratedQuizContent,
    );
  }
}

class _PersistedSetupSnapshot {
  const _PersistedSetupSnapshot({
    required this.hasUploadedMaterial,
    required this.hasGeneratedQuizContent,
  });

  final bool hasUploadedMaterial;
  final bool hasGeneratedQuizContent;
}
