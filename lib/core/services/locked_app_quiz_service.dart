import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../models/quiz_type.dart';

class LockedAppQuizTypeScoreSummary {
  const LockedAppQuizTypeScoreSummary({
    required this.attempted,
    required this.correct,
  });

  static const empty = LockedAppQuizTypeScoreSummary(attempted: 0, correct: 0);

  final int attempted;
  final int correct;

  int get wrong => math.max(0, attempted - correct);

  double get accuracyPercent {
    if (attempted <= 0) {
      return 0;
    }
    return (correct / attempted) * 100;
  }

  LockedAppQuizTypeScoreSummary recordAttempt(bool isCorrect) {
    return LockedAppQuizTypeScoreSummary(
      attempted: attempted + 1,
      correct: correct + (isCorrect ? 1 : 0),
    );
  }

  LockedAppQuizTypeScoreSummary merge(LockedAppQuizTypeScoreSummary other) {
    return LockedAppQuizTypeScoreSummary(
      attempted: attempted + other.attempted,
      correct: correct + other.correct,
    );
  }

  Map<String, Object?> toJson() {
    return {'attempted': attempted, 'correct': correct};
  }

  factory LockedAppQuizTypeScoreSummary.fromJson(Map<String, Object?> json) {
    final attempted = (json['attempted'] as num?)?.toInt() ?? 0;
    final correct = (json['correct'] as num?)?.toInt() ?? 0;
    return LockedAppQuizTypeScoreSummary(
      attempted: math.max(0, attempted),
      correct: math.max(0, math.min(correct, attempted)),
    );
  }
}

class LockedAppQuizScoreSummary {
  const LockedAppQuizScoreSummary({
    required this.attempted,
    required this.correct,
    required this.byType,
  });

  static const empty = LockedAppQuizScoreSummary(
    attempted: 0,
    correct: 0,
    byType: <QuizType, LockedAppQuizTypeScoreSummary>{},
  );

  final int attempted;
  final int correct;
  final Map<QuizType, LockedAppQuizTypeScoreSummary> byType;

  int get wrong => math.max(0, attempted - correct);

  double get accuracyPercent {
    if (attempted <= 0) {
      return 0;
    }
    return (correct / attempted) * 100;
  }

  LockedAppQuizTypeScoreSummary scoreForType(QuizType type) =>
      byType[type] ?? LockedAppQuizTypeScoreSummary.empty;

  LockedAppQuizScoreSummary recordAttempt({
    required QuizType type,
    required bool isCorrect,
  }) {
    return LockedAppQuizScoreSummary(
      attempted: attempted + 1,
      correct: correct + (isCorrect ? 1 : 0),
      byType: <QuizType, LockedAppQuizTypeScoreSummary>{
        ...byType,
        type: scoreForType(type).recordAttempt(isCorrect),
      },
    );
  }

  LockedAppQuizScoreSummary merge(LockedAppQuizScoreSummary other) {
    final merged = <QuizType, LockedAppQuizTypeScoreSummary>{};
    for (final type in <QuizType>{...byType.keys, ...other.byType.keys}) {
      merged[type] = scoreForType(type).merge(other.scoreForType(type));
    }
    return LockedAppQuizScoreSummary(
      attempted: attempted + other.attempted,
      correct: correct + other.correct,
      byType: merged,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'attempted': attempted,
      'correct': correct,
      'by_type': {
        for (final entry in byType.entries) entry.key.id: entry.value.toJson(),
      },
    };
  }

  factory LockedAppQuizScoreSummary.fromJson(Map<String, Object?> json) {
    final byType = <QuizType, LockedAppQuizTypeScoreSummary>{};
    final rawByType = json['by_type'];
    if (rawByType is Map) {
      for (final entry in rawByType.entries) {
        final type = QuizTypeX.fromId('${entry.key}');
        if (type == null || entry.value is! Map) {
          continue;
        }
        byType[type] = LockedAppQuizTypeScoreSummary.fromJson(
          Map<String, Object?>.from(entry.value as Map),
        );
      }
    }
    final attempted = (json['attempted'] as num?)?.toInt() ?? 0;
    final correct = (json['correct'] as num?)?.toInt() ?? 0;
    return LockedAppQuizScoreSummary(
      attempted: math.max(0, attempted),
      correct: math.max(0, math.min(correct, attempted)),
      byType: byType,
    );
  }
}

class LockedAppQuizProgress {
  const LockedAppQuizProgress({
    required this.attemptedQuestionKeys,
    required this.masteredQuestionKeys,
    required this.overallScore,
    required this.sourceFileScores,
  });

  static const empty = LockedAppQuizProgress(
    attemptedQuestionKeys: <String>{},
    masteredQuestionKeys: <String>{},
    overallScore: LockedAppQuizScoreSummary.empty,
    sourceFileScores: <String, LockedAppQuizScoreSummary>{},
  );

  final Set<String> attemptedQuestionKeys;
  final Set<String> masteredQuestionKeys;
  final LockedAppQuizScoreSummary overallScore;
  final Map<String, LockedAppQuizScoreSummary> sourceFileScores;

  LockedAppQuizProgress recordAnswer({
    required QuestionModel question,
    required bool isCorrect,
  }) {
    final type = inferQuizType(question);
    final normalizedSourceFile = (question.sourceFile ?? '').trim();
    final questionKey = LockedAppQuizService.questionKey(question);
    final nextAttempted = <String>{...attemptedQuestionKeys, questionKey};
    final nextMastered = <String>{...masteredQuestionKeys};
    if (isCorrect) {
      nextMastered.add(questionKey);
    }

    final nextSourceScores = <String, LockedAppQuizScoreSummary>{
      ...sourceFileScores,
    };
    if (normalizedSourceFile.isNotEmpty) {
      nextSourceScores[normalizedSourceFile] =
          (sourceFileScores[normalizedSourceFile] ??
                  LockedAppQuizScoreSummary.empty)
              .recordAttempt(type: type, isCorrect: isCorrect);
    }

    return LockedAppQuizProgress(
      attemptedQuestionKeys: nextAttempted,
      masteredQuestionKeys: nextMastered,
      overallScore: overallScore.recordAttempt(
        type: type,
        isCorrect: isCorrect,
      ),
      sourceFileScores: nextSourceScores,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'attempted_question_keys': attemptedQuestionKeys.toList(growable: false)
        ..sort(),
      'mastered_question_keys': masteredQuestionKeys.toList(growable: false)
        ..sort(),
      'overall_score': overallScore.toJson(),
      'source_file_scores': {
        for (final entry in sourceFileScores.entries)
          entry.key: entry.value.toJson(),
      },
    };
  }

  factory LockedAppQuizProgress.fromJson(Map<String, Object?> json) {
    final attemptedKeys =
        (json['attempted_question_keys'] as List<dynamic>? ?? const [])
            .map((value) => '$value'.trim())
            .where((value) => value.isNotEmpty)
            .toSet();
    final masteredKeys =
        (json['mastered_question_keys'] as List<dynamic>? ?? const [])
            .map((value) => '$value'.trim())
            .where((value) => value.isNotEmpty)
            .toSet();

    final sourceFileScores = <String, LockedAppQuizScoreSummary>{};
    final rawSourceScores = json['source_file_scores'];
    if (rawSourceScores is Map) {
      for (final entry in rawSourceScores.entries) {
        final fileName = '${entry.key}'.trim();
        if (fileName.isEmpty || entry.value is! Map) {
          continue;
        }
        sourceFileScores[fileName] = LockedAppQuizScoreSummary.fromJson(
          Map<String, Object?>.from(entry.value as Map),
        );
      }
    }

    final rawOverallScore = json['overall_score'];
    final overallScore = rawOverallScore is Map
        ? LockedAppQuizScoreSummary.fromJson(
            Map<String, Object?>.from(rawOverallScore),
          )
        : LockedAppQuizScoreSummary.empty;

    return LockedAppQuizProgress(
      attemptedQuestionKeys: attemptedKeys,
      masteredQuestionKeys: masteredKeys,
      overallScore: overallScore,
      sourceFileScores: sourceFileScores,
    );
  }
}

class LockedAppQuizConfig {
  const LockedAppQuizConfig({
    required this.requiredCorrectAnswers,
    required this.relockIntervalMinutes,
    required this.quizTypeIds,
    required this.sourceFileNames,
    required this.questionCountByType,
  });

  static const int _defaultRequiredCorrectAnswers = 1;
  static const int _defaultRelockIntervalMinutes = 2;
  static const String _defaultQuizTypeId = 'true_false';

  static const defaultValue = LockedAppQuizConfig(
    requiredCorrectAnswers: _defaultRequiredCorrectAnswers,
    relockIntervalMinutes: _defaultRelockIntervalMinutes,
    quizTypeIds: <String>[_defaultQuizTypeId],
    sourceFileNames: <String>[],
    questionCountByType: <QuizType, int>{QuizType.trueFalse: 1},
  );

  final int requiredCorrectAnswers;
  final int relockIntervalMinutes;
  final List<String> quizTypeIds;
  final List<String> sourceFileNames;
  final Map<QuizType, int> questionCountByType;

  String get primaryQuizTypeId =>
      quizTypeIds.isEmpty ? _defaultQuizTypeId : quizTypeIds.first;

  Set<QuizType> get quizTypes =>
      quizTypeIds.map(QuizTypeX.fromId).whereType<QuizType>().toSet();

  int get totalItemCount =>
      questionCountByType.values.fold<int>(0, (sum, value) => sum + value);

  int itemCountFor(QuizType type) => questionCountByType[type] ?? 0;

  String get quizTypeLabel {
    final resolvedTypes = quizTypes;
    if (resolvedTypes.isEmpty) {
      return QuizType.trueFalse.label;
    }
    if (resolvedTypes.length == 1) {
      return resolvedTypes.first.label;
    }
    return '${resolvedTypes.length} quiz types';
  }

  String get sourceFilesLabel {
    if (sourceFileNames.isEmpty) {
      return 'All source sets';
    }
    if (sourceFileNames.length == 1) {
      return sourceFileNames.first;
    }
    return '${sourceFileNames.length} source sets';
  }

  LockedAppQuizConfig copyWith({
    int? requiredCorrectAnswers,
    int? relockIntervalMinutes,
    List<String>? quizTypeIds,
    List<String>? sourceFileNames,
    Map<QuizType, int>? questionCountByType,
  }) {
    return LockedAppQuizConfig(
      requiredCorrectAnswers:
          requiredCorrectAnswers ?? this.requiredCorrectAnswers,
      relockIntervalMinutes:
          relockIntervalMinutes ?? this.relockIntervalMinutes,
      quizTypeIds: quizTypeIds ?? this.quizTypeIds,
      sourceFileNames: sourceFileNames ?? this.sourceFileNames,
      questionCountByType: questionCountByType ?? this.questionCountByType,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'requiredCorrectAnswers': requiredCorrectAnswers,
      'relockIntervalMinutes': relockIntervalMinutes,
      'quizType': primaryQuizTypeId,
      'quizTypes': quizTypeIds,
      'sourceFiles': sourceFileNames,
      'questionCountByType': {
        for (final entry in questionCountByType.entries)
          entry.key.id: entry.value,
      },
    };
  }

  factory LockedAppQuizConfig.fromMap(Map<String, dynamic> map) {
    final allowedTypeIds = studyQuizTypes().map((e) => e.id).toSet();
    final required =
        (map['requiredCorrectAnswers'] as num?)?.toInt() ??
        _defaultRequiredCorrectAnswers;
    final relock =
        (map['relockIntervalMinutes'] as num?)?.toInt() ??
        _defaultRelockIntervalMinutes;

    final multiQuizTypes =
        (map['quizTypes'] as List<dynamic>?)
            ?.whereType<String>()
            .map((value) => value.trim().toLowerCase())
            .where(
              (value) => value.isNotEmpty && allowedTypeIds.contains(value),
            )
            .toList(growable: false) ??
        const <String>[];
    final singleQuizType =
        (map['quizType'] as String?)?.trim().toLowerCase() ?? '';
    final normalizedQuizTypeIds = multiQuizTypes.isNotEmpty
        ? multiQuizTypes.toSet().toList(growable: false)
        : (allowedTypeIds.contains(singleQuizType)
              ? <String>[singleQuizType]
              : <String>[_defaultQuizTypeId]);

    final normalizedSourceFiles =
        (map['sourceFiles'] as List<dynamic>?)
            ?.whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false) ??
        const <String>[];

    final parsedQuestionCountByType = <QuizType, int>{};
    final rawQuestionCountByType = map['questionCountByType'];
    if (rawQuestionCountByType is Map) {
      for (final entry in rawQuestionCountByType.entries) {
        final type = QuizTypeX.fromId('${entry.key}');
        final count = entry.value is num
            ? (entry.value as num).toInt()
            : int.tryParse('${entry.value}');
        if (type != null && count != null && count > 0) {
          parsedQuestionCountByType[type] = count.clamp(1, 100);
        }
      }
    }

    if (parsedQuestionCountByType.isEmpty) {
      final resolvedTypes = normalizedQuizTypeIds
          .map(QuizTypeX.fromId)
          .whereType<QuizType>()
          .toList(growable: false);
      if (resolvedTypes.length == 1) {
        parsedQuestionCountByType[resolvedTypes.first] = required.clamp(1, 100);
      } else {
        for (final type in resolvedTypes) {
          parsedQuestionCountByType[type] = 1;
        }
      }
    }

    final normalizedQuestionCountByType = <QuizType, int>{
      for (final type
          in normalizedQuizTypeIds.map(QuizTypeX.fromId).whereType<QuizType>())
        if ((parsedQuestionCountByType[type] ?? 0) > 0)
          type: parsedQuestionCountByType[type]!.clamp(1, 100),
    };

    final totalConfigured = normalizedQuestionCountByType.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );

    return LockedAppQuizConfig(
      requiredCorrectAnswers: required.clamp(
        1,
        totalConfigured > 0 ? totalConfigured.clamp(1, 100) : 100,
      ),
      relockIntervalMinutes: relock.clamp(1, 60),
      quizTypeIds: normalizedQuizTypeIds,
      sourceFileNames: normalizedSourceFiles,
      questionCountByType: normalizedQuestionCountByType.isEmpty
          ? defaultValue.questionCountByType
          : normalizedQuestionCountByType,
    );
  }
}

class LockedAppQuizSelectionResult {
  const LockedAppQuizSelectionResult({
    required this.questions,
    required this.targetCounts,
    required this.availableCounts,
    required this.remainingCounts,
    required this.selectedCounts,
    required this.shortfallCounts,
  });

  final List<QuestionModel> questions;
  final Map<QuizType, int> targetCounts;
  final Map<QuizType, int> availableCounts;
  final Map<QuizType, int> remainingCounts;
  final Map<QuizType, int> selectedCounts;
  final Map<QuizType, int> shortfallCounts;

  int get totalRequested =>
      targetCounts.values.fold<int>(0, (sum, value) => sum + value);

  int get totalSelected => questions.length;

  bool get allConfiguredQuestionsExhausted =>
      totalRequested > 0 &&
      remainingCounts.entries.every((entry) => (entry.value) <= 0);
}

class LockedAppQuizService {
  const LockedAppQuizService._();

  static const String configPrefsKey = 'locked_app_quiz_rules_v1';
  static const String progressPrefsKey = 'locked_app_quiz_progress_v1';

  static Future<Map<String, LockedAppQuizConfig>> loadConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(configPrefsKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, LockedAppQuizConfig>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return <String, LockedAppQuizConfig>{};
      }
      return decoded.map((key, value) {
        final map = value is Map<String, dynamic>
            ? value
            : Map<String, dynamic>.from(value as Map);
        return MapEntry(key, LockedAppQuizConfig.fromMap(map));
      });
    } catch (_) {
      return <String, LockedAppQuizConfig>{};
    }
  }

  static Future<void> saveConfigs(
    Map<String, LockedAppQuizConfig> configs,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = {
      for (final entry in configs.entries) entry.key: entry.value.toMap(),
    };
    await prefs.setString(configPrefsKey, jsonEncode(payload));
  }

  static Future<LockedAppQuizConfig> loadConfig(String packageName) async {
    final configs = await loadConfigs();
    return configs[packageName] ?? LockedAppQuizConfig.defaultValue;
  }

  static Future<void> saveConfig(
    String packageName,
    LockedAppQuizConfig config,
  ) async {
    final configs = await loadConfigs();
    configs[packageName] = config;
    await saveConfigs(configs);
  }

  static List<String> sanitizeSourceFileSelection({
    required Iterable<String> selectedSourceFiles,
    required Iterable<String> availableSourceFiles,
  }) {
    final available = availableSourceFiles
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    return selectedSourceFiles
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty && available.contains(value))
        .toSet()
        .toList(growable: false)
      ..sort(
        (left, right) => left.toLowerCase().compareTo(right.toLowerCase()),
      );
  }

  static Future<Map<String, LockedAppQuizProgress>> loadAllProgress() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(progressPrefsKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, LockedAppQuizProgress>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return <String, LockedAppQuizProgress>{};
      }
      return decoded.map((key, value) {
        final map = value is Map<String, dynamic>
            ? value
            : Map<String, Object?>.from(value as Map);
        return MapEntry(key, LockedAppQuizProgress.fromJson(map));
      });
    } catch (_) {
      return <String, LockedAppQuizProgress>{};
    }
  }

  static Future<LockedAppQuizProgress> loadProgress(String packageName) async {
    final progressByPackage = await loadAllProgress();
    return progressByPackage[packageName] ?? LockedAppQuizProgress.empty;
  }

  static Future<void> _saveAllProgress(
    Map<String, LockedAppQuizProgress> progressByPackage,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = {
      for (final entry in progressByPackage.entries)
        entry.key: entry.value.toJson(),
    };
    await prefs.setString(progressPrefsKey, jsonEncode(payload));
  }

  static Future<void> recordAnswer({
    required String packageName,
    required QuestionModel question,
    required bool isCorrect,
  }) async {
    final progressByPackage = await loadAllProgress();
    final current =
        progressByPackage[packageName] ?? LockedAppQuizProgress.empty;
    progressByPackage[packageName] = current.recordAnswer(
      question: question,
      isCorrect: isCorrect,
    );
    await _saveAllProgress(progressByPackage);
  }

  static Future<LockedAppQuizScoreSummary> loadSourceFileScoreSummary(
    String sourceFileName,
  ) async {
    final progressByPackage = await loadAllProgress();
    var summary = LockedAppQuizScoreSummary.empty;
    for (final progress in progressByPackage.values) {
      summary = summary.merge(
        progress.sourceFileScores[sourceFileName] ??
            LockedAppQuizScoreSummary.empty,
      );
    }
    return summary;
  }

  static Map<QuizType, int> availableCountsByType(
    List<QuestionModel> questions, {
    Iterable<QuizType>? quizTypes,
  }) {
    final types = (quizTypes ?? studyQuizTypes()).toSet();
    final counts = <QuizType, int>{for (final type in types) type: 0};
    for (final question in questions) {
      final type = inferQuizType(question);
      if (!types.contains(type)) {
        continue;
      }
      counts[type] = (counts[type] ?? 0) + 1;
    }
    return counts;
  }

  static Map<QuizType, int> remainingCountsByType({
    required List<QuestionModel> questions,
    Set<String> attemptedQuestionKeys = const <String>{},
    Set<String> masteredQuestionKeys = const <String>{},
    Iterable<QuizType>? quizTypes,
  }) {
    final types = (quizTypes ?? studyQuizTypes()).toSet();
    final counts = <QuizType, int>{for (final type in types) type: 0};
    for (final question in questions) {
      final type = inferQuizType(question);
      if (!types.contains(type)) {
        continue;
      }
      final key = questionKey(question);
      if (attemptedQuestionKeys.contains(key) ||
          masteredQuestionKeys.contains(key)) {
        continue;
      }
      counts[type] = (counts[type] ?? 0) + 1;
    }
    return counts;
  }

  static LockedAppQuizConfig clampConfigToAvailability({
    required LockedAppQuizConfig config,
    required Map<QuizType, int> availableCounts,
  }) {
    final sanitizedCounts = <QuizType, int>{};
    for (final type in config.quizTypes) {
      final available = availableCounts[type] ?? 0;
      if (available <= 0) {
        continue;
      }
      final requested = config.itemCountFor(type);
      sanitizedCounts[type] = requested <= 0
          ? 1
          : requested.clamp(1, available);
    }
    final totalConfigured = sanitizedCounts.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    return config.copyWith(
      quizTypeIds: sanitizedCounts.keys.map((type) => type.id).toList(),
      questionCountByType: sanitizedCounts,
      requiredCorrectAnswers: config.requiredCorrectAnswers.clamp(
        1,
        totalConfigured > 0 ? totalConfigured : 1,
      ),
    );
  }

  static LockedAppQuizSelectionResult selectQuestions({
    required List<QuestionModel> questions,
    required LockedAppQuizConfig config,
    required bool shuffleQuestions,
    Set<String> masteredQuestionKeys = const <String>{},
    Set<String> attemptedQuestionKeys = const <String>{},
    math.Random? random,
  }) {
    final requestedTypes = config.quizTypes;
    final targetCounts = <QuizType, int>{
      for (final type in requestedTypes)
        if (config.itemCountFor(type) > 0) type: config.itemCountFor(type),
    };
    final availableCounts = availableCountsByType(
      questions,
      quizTypes: targetCounts.keys,
    );

    final remainingByType = <QuizType, List<QuestionModel>>{};
    for (final type in targetCounts.keys) {
      remainingByType[type] = questions
          .where((question) => matchesQuizType(question, type))
          .where(
            (question) =>
                !masteredQuestionKeys.contains(questionKey(question)) &&
                !attemptedQuestionKeys.contains(questionKey(question)),
          )
          .toList(growable: true);
      remainingByType[type]!.sort(_compareQuestions);
      if (shuffleQuestions) {
        remainingByType[type]!.shuffle(random);
      }
    }

    final selectedCounts = <QuizType, int>{};
    final shortfallCounts = <QuizType, int>{};
    final remainingCounts = <QuizType, int>{};
    final selectedQuestions = <QuestionModel>[];

    for (final type in studyQuizTypes()) {
      final target = targetCounts[type] ?? 0;
      if (target <= 0) {
        continue;
      }
      final remaining = remainingByType[type] ?? const <QuestionModel>[];
      final takeCount = math.min(target, remaining.length);
      selectedQuestions.addAll(remaining.take(takeCount));
      selectedCounts[type] = takeCount;
      shortfallCounts[type] = math.max(0, target - takeCount);
      remainingCounts[type] = math.max(0, remaining.length - takeCount);
    }

    if (shuffleQuestions) {
      selectedQuestions.shuffle(random);
    } else {
      selectedQuestions.sort(_compareQuestions);
    }

    return LockedAppQuizSelectionResult(
      questions: selectedQuestions,
      targetCounts: targetCounts,
      availableCounts: availableCounts,
      remainingCounts: remainingCounts,
      selectedCounts: selectedCounts,
      shortfallCounts: shortfallCounts,
    );
  }

  static String questionKey(QuestionModel question) {
    final id = question.id;
    if (id != null) {
      return 'id:$id';
    }
    return [
      question.noteId,
      question.sourceFile ?? '',
      inferQuizType(question).id,
      question.question.trim().toLowerCase(),
      question.correctIndex,
    ].join('|');
  }

  static int _compareQuestions(QuestionModel left, QuestionModel right) {
    final leftId = left.id ?? -1;
    final rightId = right.id ?? -1;
    final byId = leftId.compareTo(rightId);
    if (byId != 0) {
      return byId;
    }
    final bySource = (left.sourceFile ?? '').toLowerCase().compareTo(
      (right.sourceFile ?? '').toLowerCase(),
    );
    if (bySource != 0) {
      return bySource;
    }
    return left.question.toLowerCase().compareTo(right.question.toLowerCase());
  }
}
