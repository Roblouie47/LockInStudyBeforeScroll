import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../models/quiz_type.dart';

class SourceFileQuizSetConfig {
  const SourceFileQuizSetConfig({
    required this.difficulty,
    required this.quizTypes,
    required this.questionCountByType,
  });

  final String difficulty;
  final Set<QuizType> quizTypes;
  final Map<QuizType, int> questionCountByType;

  int get totalQuestionCount =>
      questionCountByType.values.fold<int>(0, (sum, value) => sum + value);

  SourceFileQuizSetConfig copyWith({
    String? difficulty,
    Set<QuizType>? quizTypes,
    Map<QuizType, int>? questionCountByType,
  }) {
    return SourceFileQuizSetConfig(
      difficulty: difficulty ?? this.difficulty,
      quizTypes: quizTypes ?? this.quizTypes,
      questionCountByType: questionCountByType ?? this.questionCountByType,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'difficulty': difficulty,
      'quiz_types': quizTypes.map((type) => type.id).toList(growable: false),
      'question_count_by_type': {
        for (final entry in questionCountByType.entries)
          entry.key.id: entry.value,
      },
    };
  }

  factory SourceFileQuizSetConfig.fromJson(Map<String, Object?> json) {
    final quizTypes = <QuizType>{};
    final rawQuizTypes = json['quiz_types'];
    if (rawQuizTypes is List) {
      for (final rawType in rawQuizTypes) {
        final parsed = QuizTypeX.fromId('$rawType');
        if (parsed != null) {
          quizTypes.add(parsed);
        }
      }
    }

    final questionCountByType = <QuizType, int>{};
    final rawQuestionCounts = json['question_count_by_type'];
    if (rawQuestionCounts is Map) {
      for (final entry in rawQuestionCounts.entries) {
        final parsed = QuizTypeX.fromId('${entry.key}');
        final countValue = entry.value;
        final count = countValue is num
            ? countValue.toInt()
            : int.tryParse('$countValue');
        if (parsed != null && count != null && count > 0) {
          questionCountByType[parsed] = count;
        }
      }
    }

    final difficulty = ('${json['difficulty'] ?? 'medium'}')
        .trim()
        .toLowerCase();
    return SourceFileQuizSetConfig(
      difficulty: difficulty.isEmpty ? 'medium' : difficulty,
      quizTypes: quizTypes,
      questionCountByType: questionCountByType,
    );
  }
}

class SourceFileQuizSetValidationResult {
  const SourceFileQuizSetValidationResult({
    required this.isValid,
    this.message,
  });

  final bool isValid;
  final String? message;
}

class SourceFileQuizSetConfigService {
  static const String _keyPrefix = 'source_file_quiz_set_config_v1_';
  static const String _manualOverrideKeyPrefix =
      'source_file_quiz_set_manual_override_v1_';
  static const int _defaultCountPerType = 3;

  const SourceFileQuizSetConfigService();

  Future<SourceFileQuizSetConfig?> loadForFile(StudyFileModel file) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyForFile(file));
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SourceFileQuizSetConfig.fromJson(
          Map<String, Object?>.from(decoded),
        );
      }
    } catch (_) {}
    return null;
  }

  Future<Map<int, SourceFileQuizSetConfig>> loadForFiles(
    List<StudyFileModel> files,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final results = <int, SourceFileQuizSetConfig>{};
    for (final file in files) {
      final fileId = file.id;
      if (fileId == null) {
        continue;
      }
      final raw = prefs.getString(_keyForFile(file));
      if (raw == null || raw.trim().isEmpty) {
        continue;
      }
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          results[fileId] = SourceFileQuizSetConfig.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      } catch (_) {}
    }
    return results;
  }

  Future<void> saveForFile(
    StudyFileModel file,
    SourceFileQuizSetConfig config,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyForFile(file), jsonEncode(config.toJson()));
  }

  Future<void> removeForFile(StudyFileModel file) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyForFile(file));
    await prefs.remove(_manualOverrideKeyForFile(file));
  }

  Future<bool> hasManualQuestionOverrides(StudyFileModel file) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_manualOverrideKeyForFile(file)) ?? false;
  }

  Future<void> setManualQuestionOverrides(
    StudyFileModel file, {
    required bool value,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_manualOverrideKeyForFile(file), value);
  }

  SourceFileQuizSetConfig resolveForFile({
    required StudyFileModel file,
    required List<QuestionModel> questions,
    SourceFileQuizSetConfig? storedConfig,
  }) {
    final base = storedConfig ?? inferFromQuestions(questions);
    final normalizedQuizTypes = base.quizTypes.isEmpty
        ? _fallbackTypesFromQuestions(questions)
        : base.quizTypes;
    final normalizedCounts = normalizeQuestionCountByType(
      quizTypes: normalizedQuizTypes,
      rawCounts: base.questionCountByType,
      questions: questions,
    );
    return SourceFileQuizSetConfig(
      difficulty: _normalizeDifficulty(base.difficulty),
      quizTypes: normalizedQuizTypes,
      questionCountByType: normalizedCounts,
    );
  }

  SourceFileQuizSetConfig inferFromQuestions(List<QuestionModel> questions) {
    final quizTypes = <QuizType>{};
    final questionCountByType = <QuizType, int>{};
    final difficultyCounts = <String, int>{};

    for (final question in questions) {
      final type = inferQuizType(question);
      quizTypes.add(type);
      questionCountByType[type] = (questionCountByType[type] ?? 0) + 1;
      final difficulty = _normalizeDifficulty(question.difficulty);
      difficultyCounts[difficulty] = (difficultyCounts[difficulty] ?? 0) + 1;
    }

    final sortedDifficultyCounts = difficultyCounts.entries.toList(
      growable: false,
    )..sort((a, b) => b.value.compareTo(a.value));
    final difficulty = sortedDifficultyCounts.isEmpty
        ? 'medium'
        : _normalizeDifficulty(sortedDifficultyCounts.first.key);
    final effectiveQuizTypes = quizTypes.isEmpty
        ? {QuizType.multipleChoice}
        : quizTypes;

    return SourceFileQuizSetConfig(
      difficulty: difficulty,
      quizTypes: effectiveQuizTypes,
      questionCountByType: normalizeQuestionCountByType(
        quizTypes: effectiveQuizTypes,
        rawCounts: questionCountByType,
        questions: questions,
      ),
    );
  }

  Map<QuizType, int> normalizeQuestionCountByType({
    required Set<QuizType> quizTypes,
    required Map<QuizType, int> rawCounts,
    List<QuestionModel> questions = const <QuestionModel>[],
  }) {
    final normalized = <QuizType, int>{};
    for (final type in quizTypes) {
      final rawCount = rawCounts[type];
      if (rawCount != null && rawCount > 0) {
        normalized[type] = rawCount;
        continue;
      }
      final existingCount = questions
          .where((question) => inferQuizType(question) == type)
          .length;
      normalized[type] = existingCount > 0
          ? existingCount
          : _defaultCountPerType;
    }
    return normalized;
  }

  SourceFileQuizSetValidationResult validate({
    required String extractedText,
    required Set<QuizType> quizTypes,
    required Map<QuizType, int> questionCountByType,
  }) {
    if (extractedText.trim().isEmpty) {
      return const SourceFileQuizSetValidationResult(
        isValid: false,
        message: 'Add readable source text before regenerating this quiz set.',
      );
    }
    if (quizTypes.isEmpty) {
      return const SourceFileQuizSetValidationResult(
        isValid: false,
        message: 'Select at least one quiz type.',
      );
    }
    for (final type in quizTypes) {
      final count = questionCountByType[type] ?? 0;
      if (count <= 0) {
        return SourceFileQuizSetValidationResult(
          isValid: false,
          message: 'Set a question count for ${type.label}.',
        );
      }
    }
    return const SourceFileQuizSetValidationResult(isValid: true);
  }

  String difficultyLabel(String difficulty) {
    switch (_normalizeDifficulty(difficulty)) {
      case 'easy':
        return 'Easy';
      case 'hard':
        return 'Hard';
      case 'exact':
        return 'Exact';
      case 'medium':
      default:
        return 'Medium';
    }
  }

  String _keyForFile(StudyFileModel file) {
    final fileId = file.id;
    if (fileId != null) {
      return '$_keyPrefix$fileId';
    }
    return '$_keyPrefix${file.fileName.trim().toLowerCase()}';
  }

  String _manualOverrideKeyForFile(StudyFileModel file) {
    final fileId = file.id;
    if (fileId != null) {
      return '$_manualOverrideKeyPrefix$fileId';
    }
    return '$_manualOverrideKeyPrefix${file.fileName.trim().toLowerCase()}';
  }

  static String _normalizeDifficulty(String difficulty) {
    final normalized = difficulty.trim().toLowerCase();
    switch (normalized) {
      case 'easy':
      case 'hard':
      case 'exact':
        return normalized;
      case 'medium':
      default:
        return 'medium';
    }
  }

  static Set<QuizType> _fallbackTypesFromQuestions(
    List<QuestionModel> questions,
  ) {
    if (questions.isEmpty) {
      return {QuizType.multipleChoice};
    }
    return questions.map(inferQuizType).toSet();
  }
}
