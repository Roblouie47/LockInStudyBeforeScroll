import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../models/quiz_type.dart';
import 'quiz_session_service.dart';

Map<QuizType, int> _normalizeLockedQuestionCountByType(
  Map<QuizType, int> rawCounts,
) {
  final normalized = <QuizType, int>{};
  final supportedTypes = studyQuizTypes().toSet();
  final orderedEntries = rawCounts.entries.toList(growable: false)
    ..sort((left, right) => left.key.id.compareTo(right.key.id));
  for (final entry in orderedEntries) {
    if (!supportedTypes.contains(entry.key) || entry.value <= 0) {
      continue;
    }
    normalized[entry.key] = entry.value;
  }
  return normalized;
}

Set<QuizType> _normalizeLockedQuizTypes(Iterable<QuizType> rawTypes) {
  final supportedTypes = studyQuizTypes().toSet();
  final normalized = <QuizType>{};
  for (final type in rawTypes) {
    if (supportedTypes.contains(type)) {
      normalized.add(type);
    }
  }
  return normalized;
}

Map<QuizType, Set<String>> _normalizeLockedQuestionKeysByType(
  Map<QuizType, Iterable<String>> rawQuestionKeysByType,
) {
  final normalized = <QuizType, Set<String>>{};
  final supportedTypes = studyQuizTypes().toSet();
  final orderedEntries = rawQuestionKeysByType.entries.toList(growable: false)
    ..sort((left, right) => left.key.id.compareTo(right.key.id));
  for (final entry in orderedEntries) {
    if (!supportedTypes.contains(entry.key)) {
      continue;
    }
    final normalizedKeys = entry.value
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    normalized[entry.key] = normalizedKeys;
  }
  return normalized;
}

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
    this.activeQuestionCountByType = const <QuizType, int>{},
    this.activatedQuizTypes = const <QuizType>{},
    this.activeQuestionCountSeedIdentity = '',
    this.currentPoolQuestionKeys = const <String>{},
    this.poolQuestionKeysByType = const <QuizType, Set<String>>{},
    this.currentPoolIdentity = '',
    this.answeredCountSnapshot = 0,
    this.totalPoolCountSnapshot = 0,
    this.remainingPoolCountSnapshot = 0,
    this.currentPoolExhausted = false,
    this.requestedNewQuizItems = false,
    this.newQuizItemsRequestCount = 0,
  });

  static const empty = LockedAppQuizProgress(
    attemptedQuestionKeys: <String>{},
    masteredQuestionKeys: <String>{},
    overallScore: LockedAppQuizScoreSummary.empty,
    sourceFileScores: <String, LockedAppQuizScoreSummary>{},
    activeQuestionCountByType: <QuizType, int>{},
    activatedQuizTypes: <QuizType>{},
    activeQuestionCountSeedIdentity: '',
    currentPoolQuestionKeys: <String>{},
    poolQuestionKeysByType: <QuizType, Set<String>>{},
    currentPoolIdentity: '',
    answeredCountSnapshot: 0,
    totalPoolCountSnapshot: 0,
    remainingPoolCountSnapshot: 0,
    currentPoolExhausted: false,
    requestedNewQuizItems: false,
    newQuizItemsRequestCount: 0,
  );

  final Set<String> attemptedQuestionKeys;
  final Set<String> masteredQuestionKeys;
  final LockedAppQuizScoreSummary overallScore;
  final Map<String, LockedAppQuizScoreSummary> sourceFileScores;
  final Map<QuizType, int> activeQuestionCountByType;
  final Set<QuizType> activatedQuizTypes;
  final String activeQuestionCountSeedIdentity;
  final Set<String> currentPoolQuestionKeys;
  final Map<QuizType, Set<String>> poolQuestionKeysByType;
  final String currentPoolIdentity;
  final int answeredCountSnapshot;
  final int totalPoolCountSnapshot;
  final int remainingPoolCountSnapshot;
  final bool currentPoolExhausted;
  final bool requestedNewQuizItems;
  final int newQuizItemsRequestCount;

  LockedAppQuizProgress copyWith({
    Set<String>? attemptedQuestionKeys,
    Set<String>? masteredQuestionKeys,
    LockedAppQuizScoreSummary? overallScore,
    Map<String, LockedAppQuizScoreSummary>? sourceFileScores,
    Map<QuizType, int>? activeQuestionCountByType,
    Set<QuizType>? activatedQuizTypes,
    String? activeQuestionCountSeedIdentity,
    Set<String>? currentPoolQuestionKeys,
    Map<QuizType, Set<String>>? poolQuestionKeysByType,
    String? currentPoolIdentity,
    int? answeredCountSnapshot,
    int? totalPoolCountSnapshot,
    int? remainingPoolCountSnapshot,
    bool? currentPoolExhausted,
    bool? requestedNewQuizItems,
    int? newQuizItemsRequestCount,
  }) {
    return LockedAppQuizProgress(
      attemptedQuestionKeys:
          attemptedQuestionKeys ?? this.attemptedQuestionKeys,
      masteredQuestionKeys: masteredQuestionKeys ?? this.masteredQuestionKeys,
      overallScore: overallScore ?? this.overallScore,
      sourceFileScores: sourceFileScores ?? this.sourceFileScores,
      activeQuestionCountByType:
          activeQuestionCountByType ?? this.activeQuestionCountByType,
      activatedQuizTypes: activatedQuizTypes ?? this.activatedQuizTypes,
      activeQuestionCountSeedIdentity:
          activeQuestionCountSeedIdentity ??
          this.activeQuestionCountSeedIdentity,
      currentPoolQuestionKeys:
          currentPoolQuestionKeys ?? this.currentPoolQuestionKeys,
      poolQuestionKeysByType:
          poolQuestionKeysByType ?? this.poolQuestionKeysByType,
      currentPoolIdentity: currentPoolIdentity ?? this.currentPoolIdentity,
      answeredCountSnapshot:
          answeredCountSnapshot ?? this.answeredCountSnapshot,
      totalPoolCountSnapshot:
          totalPoolCountSnapshot ?? this.totalPoolCountSnapshot,
      remainingPoolCountSnapshot:
          remainingPoolCountSnapshot ?? this.remainingPoolCountSnapshot,
      currentPoolExhausted: currentPoolExhausted ?? this.currentPoolExhausted,
      requestedNewQuizItems:
          requestedNewQuizItems ?? this.requestedNewQuizItems,
      newQuizItemsRequestCount:
          newQuizItemsRequestCount ?? this.newQuizItemsRequestCount,
    );
  }

  LockedAppQuizProgress withActiveQuizSelection({
    required Map<QuizType, int> questionCountByType,
    required String baseConfigIdentity,
    Iterable<QuizType> activatedQuizTypes = const <QuizType>[],
  }) {
    final normalizedQuestionCountByType = _normalizeLockedQuestionCountByType(
      questionCountByType,
    );
    final normalizedActivatedQuizTypes = _normalizeLockedQuizTypes(<QuizType>{
      ...this.activatedQuizTypes,
      ...activatedQuizTypes,
      ...normalizedQuestionCountByType.keys,
    });
    return copyWith(
      activeQuestionCountByType: normalizedQuestionCountByType,
      activatedQuizTypes: normalizedActivatedQuizTypes,
      activeQuestionCountSeedIdentity: baseConfigIdentity.trim(),
    );
  }

  LockedAppQuizProgress withCurrentPool({
    required Set<String> questionKeys,
    Map<QuizType, Iterable<String>> questionKeysByType =
        const <QuizType, Set<String>>{},
    required String poolIdentity,
  }) {
    final normalizedKeys = questionKeys
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    final normalizedQuestionKeysByType = _normalizeLockedQuestionKeysByType(
      questionKeysByType,
    );
    return copyWith(
      currentPoolQuestionKeys: normalizedKeys,
      poolQuestionKeysByType: normalizedQuestionKeysByType,
      currentPoolIdentity: poolIdentity.trim(),
    );
  }

  LockedAppQuizProgress withPoolSnapshot({
    required int answeredCount,
    required int totalPoolCount,
    required int remainingPoolCount,
    required bool poolExhausted,
  }) {
    final normalizedTotal = math.max(0, totalPoolCount);
    final normalizedAnswered = math.max(
      0,
      normalizedTotal > 0
          ? math.min(answeredCount, normalizedTotal)
          : answeredCount,
    );
    final normalizedRemaining = math.max(
      0,
      normalizedTotal > 0
          ? math.min(remainingPoolCount, normalizedTotal)
          : remainingPoolCount,
    );
    final normalizedExhausted = normalizedTotal > 0
        ? normalizedRemaining <= 0
        : poolExhausted;
    return copyWith(
      answeredCountSnapshot: normalizedAnswered,
      totalPoolCountSnapshot: normalizedTotal,
      remainingPoolCountSnapshot: normalizedRemaining,
      currentPoolExhausted: normalizedExhausted,
    );
  }

  LockedAppQuizProgress markNewQuizItemsRequested() {
    return copyWith(
      currentPoolQuestionKeys: const <String>{},
      currentPoolIdentity: '',
      requestedNewQuizItems: true,
      newQuizItemsRequestCount: newQuizItemsRequestCount + 1,
    );
  }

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

    final nextAnsweredSnapshot = currentPoolQuestionKeys.isNotEmpty
        ? currentPoolQuestionKeys.where(nextMastered.contains).length
        : math.max(answeredCountSnapshot, nextMastered.length);
    final nextRemainingSnapshot = totalPoolCountSnapshot > 0
        ? math.max(0, totalPoolCountSnapshot - nextAnsweredSnapshot)
        : remainingPoolCountSnapshot;
    final nextPoolExhausted = totalPoolCountSnapshot > 0
        ? nextRemainingSnapshot <= 0
        : currentPoolExhausted;

    return LockedAppQuizProgress(
      attemptedQuestionKeys: nextAttempted,
      masteredQuestionKeys: nextMastered,
      overallScore: overallScore.recordAttempt(
        type: type,
        isCorrect: isCorrect,
      ),
      sourceFileScores: nextSourceScores,
      activeQuestionCountByType: activeQuestionCountByType,
      activatedQuizTypes: activatedQuizTypes,
      activeQuestionCountSeedIdentity: activeQuestionCountSeedIdentity,
      currentPoolQuestionKeys: currentPoolQuestionKeys,
      poolQuestionKeysByType: poolQuestionKeysByType,
      currentPoolIdentity: currentPoolIdentity,
      answeredCountSnapshot: nextAnsweredSnapshot,
      totalPoolCountSnapshot: totalPoolCountSnapshot,
      remainingPoolCountSnapshot: nextRemainingSnapshot,
      currentPoolExhausted: nextPoolExhausted,
      requestedNewQuizItems: requestedNewQuizItems,
      newQuizItemsRequestCount: newQuizItemsRequestCount,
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
      'active_question_count_by_type': {
        for (final entry in activeQuestionCountByType.entries)
          entry.key.id: entry.value,
      },
      'activated_quiz_type_ids':
          activatedQuizTypes.map((type) => type.id).toList(growable: false)
            ..sort(),
      'active_question_count_seed_identity': activeQuestionCountSeedIdentity,
      'current_pool_question_keys': currentPoolQuestionKeys.toList(
        growable: false,
      )..sort(),
      'pool_question_keys_by_type': {
        for (final entry in poolQuestionKeysByType.entries)
          entry.key.id: entry.value.toList(growable: false)..sort(),
      },
      'current_pool_identity': currentPoolIdentity,
      'answered_count_snapshot': answeredCountSnapshot,
      'total_pool_count_snapshot': totalPoolCountSnapshot,
      'remaining_pool_count_snapshot': remainingPoolCountSnapshot,
      'current_pool_exhausted': currentPoolExhausted,
      'requested_new_quiz_items': requestedNewQuizItems,
      'new_quiz_items_request_count': newQuizItemsRequestCount,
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
    final currentPoolQuestionKeys =
        (json['current_pool_question_keys'] as List<dynamic>? ?? const [])
            .map((value) => '$value'.trim())
            .where((value) => value.isNotEmpty)
            .toSet();
    final poolQuestionKeysByType = <QuizType, Set<String>>{};
    final rawPoolQuestionKeysByType = json['pool_question_keys_by_type'];
    if (rawPoolQuestionKeysByType is Map) {
      for (final entry in rawPoolQuestionKeysByType.entries) {
        final type = QuizTypeX.fromId('${entry.key}');
        if (type == null || entry.value is! List) {
          continue;
        }
        poolQuestionKeysByType[type] = (entry.value as List<dynamic>)
            .map((value) => '$value'.trim())
            .where((value) => value.isNotEmpty)
            .toSet();
      }
    }
    final currentPoolIdentity =
        (json['current_pool_identity'] as String?)?.trim() ?? '';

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

    final activeQuestionCountByType = <QuizType, int>{};
    final rawActiveQuestionCountByType = json['active_question_count_by_type'];
    if (rawActiveQuestionCountByType is Map) {
      for (final entry in rawActiveQuestionCountByType.entries) {
        final type = QuizTypeX.fromId('${entry.key}');
        final count = (entry.value as num?)?.toInt();
        if (type == null || count == null || count <= 0) {
          continue;
        }
        activeQuestionCountByType[type] = count;
      }
    }

    final activatedQuizTypes =
        (json['activated_quiz_type_ids'] as List<dynamic>? ?? const [])
            .map((value) => QuizTypeX.fromId('$value'))
            .whereType<QuizType>()
            .toSet();
    final activeQuestionCountSeedIdentity =
        (json['active_question_count_seed_identity'] as String?)?.trim() ?? '';

    final rawOverallScore = json['overall_score'];
    final overallScore = rawOverallScore is Map
        ? LockedAppQuizScoreSummary.fromJson(
            Map<String, Object?>.from(rawOverallScore),
          )
        : LockedAppQuizScoreSummary.empty;

    final totalPoolCountSnapshot = math.max(
      0,
      (json['total_pool_count_snapshot'] as num?)?.toInt() ?? 0,
    );
    final answeredCountRaw = (json['answered_count_snapshot'] as num?)?.toInt();
    final answeredCountSnapshot = math.max(
      0,
      totalPoolCountSnapshot > 0
          ? math.min(
              answeredCountRaw ?? attemptedKeys.length,
              totalPoolCountSnapshot,
            )
          : (answeredCountRaw ?? attemptedKeys.length),
    );
    final remainingRaw = (json['remaining_pool_count_snapshot'] as num?)
        ?.toInt();
    final remainingPoolCountSnapshot = math.max(
      0,
      totalPoolCountSnapshot > 0
          ? math.min(
              remainingRaw ?? (totalPoolCountSnapshot - answeredCountSnapshot),
              totalPoolCountSnapshot,
            )
          : (remainingRaw ?? 0),
    );
    final currentPoolExhausted =
        (json['current_pool_exhausted'] as bool?) ??
        (totalPoolCountSnapshot > 0 && remainingPoolCountSnapshot <= 0);
    final requestedNewQuizItems =
        (json['requested_new_quiz_items'] as bool?) ?? false;
    final newQuizItemsRequestCount = math.max(
      0,
      (json['new_quiz_items_request_count'] as num?)?.toInt() ??
          (requestedNewQuizItems ? 1 : 0),
    );

    return LockedAppQuizProgress(
      attemptedQuestionKeys: attemptedKeys,
      masteredQuestionKeys: masteredKeys,
      overallScore: overallScore,
      sourceFileScores: sourceFileScores,
      activeQuestionCountByType: _normalizeLockedQuestionCountByType(
        activeQuestionCountByType,
      ),
      activatedQuizTypes: _normalizeLockedQuizTypes(<QuizType>{
        ...activatedQuizTypes,
        ...activeQuestionCountByType.keys,
        ...poolQuestionKeysByType.keys,
      }),
      activeQuestionCountSeedIdentity: activeQuestionCountSeedIdentity,
      currentPoolQuestionKeys: currentPoolQuestionKeys,
      poolQuestionKeysByType: _normalizeLockedQuestionKeysByType(
        poolQuestionKeysByType,
      ),
      currentPoolIdentity: currentPoolIdentity,
      answeredCountSnapshot: answeredCountSnapshot,
      totalPoolCountSnapshot: totalPoolCountSnapshot,
      remainingPoolCountSnapshot: remainingPoolCountSnapshot,
      currentPoolExhausted: currentPoolExhausted,
      requestedNewQuizItems: requestedNewQuizItems,
      newQuizItemsRequestCount: newQuizItemsRequestCount,
    );
  }
}

enum LockedAppQuizSourceMode {
  single('single', 'Single source'),
  inOrder('in_order', 'In Order'),
  randomized('randomized', 'Randomize'),
  roundRobinPerQuestion('round_robin_per_question', 'Switching');

  const LockedAppQuizSourceMode(this.id, this.label);

  final String id;
  final String label;

  static const List<LockedAppQuizSourceMode> multiSourceModes =
      <LockedAppQuizSourceMode>[
        LockedAppQuizSourceMode.inOrder,
        LockedAppQuizSourceMode.randomized,
        LockedAppQuizSourceMode.roundRobinPerQuestion,
      ];

  static LockedAppQuizSourceMode fromRaw(Object? rawValue) {
    final raw = '${rawValue ?? ''}'.trim();
    if (raw.isEmpty) {
      return LockedAppQuizSourceMode.single;
    }
    final normalized = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    switch (normalized) {
      case 'in_order':
      case 'ordered':
      case 'order':
        return LockedAppQuizSourceMode.inOrder;
      case 'randomized':
      case 'randomize':
      case 'random':
      case 'shuffled':
      case 'shuffle':
        return LockedAppQuizSourceMode.randomized;
      case 'round_robin_per_question':
      case 'round_robin':
      case 'switch_1_quiz_every_quiz_button':
      case 'switch_1_quiz_every_question':
      case 'switch_per_question':
      case 'rotate_per_question':
        return LockedAppQuizSourceMode.roundRobinPerQuestion;
      case 'single':
      default:
        return LockedAppQuizSourceMode.single;
    }
  }
}

class LockedAppQuizConfig {
  const LockedAppQuizConfig({
    required this.requiredCorrectAnswers,
    required this.relockIntervalMinutes,
    required this.quizTypeIds,
    required this.sourceFileNames,
    required this.questionCountByType,
    this.sourceMode = LockedAppQuizSourceMode.single,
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
    sourceMode: LockedAppQuizSourceMode.single,
  );

  final int requiredCorrectAnswers;
  final int relockIntervalMinutes;
  final List<String> quizTypeIds;
  final List<String> sourceFileNames;
  final Map<QuizType, int> questionCountByType;
  final LockedAppQuizSourceMode sourceMode;

  String get primaryQuizTypeId =>
      quizTypeIds.isEmpty ? _defaultQuizTypeId : quizTypeIds.first;

  Set<QuizType> get quizTypes =>
      quizTypeIds.map(QuizTypeX.fromId).whereType<QuizType>().toSet();

  int get totalItemCount =>
      questionCountByType.values.fold<int>(0, (sum, value) => sum + value);

  int itemCountFor(QuizType type) => questionCountByType[type] ?? 0;

  LockedAppQuizSourceMode get effectiveSourceMode {
    if (sourceFileNames.length < 2) {
      return LockedAppQuizSourceMode.single;
    }
    return sourceMode == LockedAppQuizSourceMode.single
        ? LockedAppQuizSourceMode.inOrder
        : sourceMode;
  }

  LockedAppQuizConfig normalizedForSourceSelection() {
    return this;
  }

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
    LockedAppQuizSourceMode? sourceMode,
  }) {
    return LockedAppQuizConfig(
      requiredCorrectAnswers:
          requiredCorrectAnswers ?? this.requiredCorrectAnswers,
      relockIntervalMinutes:
          relockIntervalMinutes ?? this.relockIntervalMinutes,
      quizTypeIds: quizTypeIds ?? this.quizTypeIds,
      sourceFileNames: sourceFileNames ?? this.sourceFileNames,
      questionCountByType: questionCountByType ?? this.questionCountByType,
      sourceMode: sourceMode ?? this.sourceMode,
    );
  }

  Map<String, dynamic> toMap() {
    final normalizedConfig = normalizedForSourceSelection();
    return {
      'requiredCorrectAnswers': normalizedConfig.requiredCorrectAnswers,
      'relockIntervalMinutes': normalizedConfig.relockIntervalMinutes,
      'quizType': normalizedConfig.primaryQuizTypeId,
      'quizTypes': normalizedConfig.quizTypeIds,
      'sourceFiles': normalizedConfig.sourceFileNames,
      'sourceMode': normalizedConfig.sourceMode.id,
      'questionCountByType': {
        for (final entry in normalizedConfig.questionCountByType.entries)
          entry.key.id: entry.value,
      },
    };
  }

  factory LockedAppQuizConfig.fromMap(Map<String, dynamic> map) {
    final allowedTypeIds = studyQuizTypes().map((e) => e.id).toSet();

    QuizType? parseQuizTypeValue(Object? rawValue) {
      final raw = '${rawValue ?? ''}'.trim();
      if (raw.isEmpty) {
        return null;
      }
      final direct = QuizTypeX.fromId(raw);
      if (direct != null) {
        return direct;
      }
      final normalized = raw
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'_+'), '_')
          .replaceAll(RegExp(r'^_|_$'), '');
      final normalizedWithoutOr = normalized.replaceAll('_or_', '_');
      for (final type in studyQuizTypes()) {
        final id = type.id
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
            .replaceAll(RegExp(r'_+'), '_')
            .replaceAll(RegExp(r'^_|_$'), '');
        final label = type.label
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
            .replaceAll(RegExp(r'_+'), '_')
            .replaceAll(RegExp(r'^_|_$'), '');
        if (normalized == id ||
            normalized == label ||
            normalizedWithoutOr == id ||
            normalizedWithoutOr == label) {
          return type;
        }
      }
      return null;
    }

    final required =
        (map['requiredCorrectAnswers'] as num?)?.toInt() ??
        _defaultRequiredCorrectAnswers;
    final relock =
        (map['relockIntervalMinutes'] as num?)?.toInt() ??
        _defaultRelockIntervalMinutes;

    final multiQuizTypes =
        (map['quizTypes'] as List<dynamic>?)
            ?.map(parseQuizTypeValue)
            .whereType<QuizType>()
            .map((type) => type.id)
            .toList(growable: false) ??
        const <String>[];
    final singleQuizType = parseQuizTypeValue(map['quizType'])?.id ?? '';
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
            .toList(growable: false) ??
        const <String>[];
    final normalizedUniqueSourceFiles = <String>[];
    final seenSourceFiles = <String>{};
    for (final sourceFile in normalizedSourceFiles) {
      final normalizedSourceFile =
          LockedAppQuizService._normalizeSourceIdentity(sourceFile);
      if (normalizedSourceFile.isEmpty ||
          !seenSourceFiles.add(normalizedSourceFile)) {
        continue;
      }
      normalizedUniqueSourceFiles.add(sourceFile);
    }
    final parsedSourceMode = LockedAppQuizSourceMode.fromRaw(
      map['sourceMode'] ?? map['source_mode'],
    );

    final parsedQuestionCountByType = <QuizType, int>{};
    final rawQuestionCountByType = map['questionCountByType'];
    if (rawQuestionCountByType is Map) {
      for (final entry in rawQuestionCountByType.entries) {
        final type = parseQuizTypeValue(entry.key);
        final count = entry.value is num
            ? (entry.value as num).toInt()
            : int.tryParse('${entry.value}');
        if (type != null && count != null && count > 0) {
          parsedQuestionCountByType[type] = count.clamp(1, 100);
        }
      }
    }

    final legacyQuestionPoolCount =
        (map['questionCount'] as num?)?.toInt() ??
        (map['question_count'] as num?)?.toInt() ??
        (map['totalQuestionCount'] as num?)?.toInt() ??
        (map['total_question_count'] as num?)?.toInt();

    if (parsedQuestionCountByType.isEmpty) {
      final resolvedTypes = normalizedQuizTypeIds
          .map(parseQuizTypeValue)
          .whereType<QuizType>()
          .toList(growable: false);
      if (resolvedTypes.length == 1) {
        final fallbackCount =
            (legacyQuestionPoolCount != null && legacyQuestionPoolCount > 0)
            ? legacyQuestionPoolCount.clamp(1, 100).toInt()
            : 1;
        parsedQuestionCountByType[resolvedTypes.first] = fallbackCount;
      } else {
        final fallbackPerType =
            (legacyQuestionPoolCount != null &&
                legacyQuestionPoolCount > resolvedTypes.length)
            ? (legacyQuestionPoolCount / resolvedTypes.length)
                  .ceil()
                  .clamp(1, 100)
                  .toInt()
            : 1;
        for (final type in resolvedTypes) {
          parsedQuestionCountByType[type] = fallbackPerType;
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
      sourceFileNames: normalizedUniqueSourceFiles,
      questionCountByType: normalizedQuestionCountByType.isEmpty
          ? defaultValue.questionCountByType
          : normalizedQuestionCountByType,
      sourceMode: parsedSourceMode,
    ).normalizedForSourceSelection();
  }
}

class LockedAppQuizSelectionResult {
  const LockedAppQuizSelectionResult({
    required this.questions,
    required this.targetCounts,
    required this.availableCounts,
    required this.poolCounts,
    required this.remainingCounts,
    required this.selectedCounts,
    required this.shortfallCounts,
    required this.poolQuestionKeys,
    required this.poolQuestionKeysByType,
  });

  final List<QuestionModel> questions;
  final Map<QuizType, int> targetCounts;
  final Map<QuizType, int> availableCounts;
  final Map<QuizType, int> poolCounts;
  final Map<QuizType, int> remainingCounts;
  final Map<QuizType, int> selectedCounts;
  final Map<QuizType, int> shortfallCounts;
  final Set<String> poolQuestionKeys;
  final Map<QuizType, Set<String>> poolQuestionKeysByType;

  int get totalRequested =>
      targetCounts.values.fold<int>(0, (sum, value) => sum + value);

  int get totalPoolCount =>
      poolCounts.values.fold<int>(0, (sum, value) => sum + value);

  int get totalSelected => questions.length;

  Iterable<QuizType> get configuredTypes => targetCounts.keys;

  int remainingForType(QuizType type) => remainingCounts[type] ?? 0;

  int availableForType(QuizType type) => availableCounts[type] ?? 0;

  int get totalRemainingInConfiguredTypes =>
      configuredTypes.fold<int>(0, (sum, type) => sum + remainingForType(type));

  bool get hasConfiguredTypes => targetCounts.isNotEmpty;

  bool get hasRemainingInConfiguredTypes => totalRemainingInConfiguredTypes > 0;

  bool get configuredTypesFullyExhausted =>
      hasConfiguredTypes && totalSelected <= 0;

  bool get configuredTypesUnavailable =>
      hasConfiguredTypes &&
      configuredTypes.every((type) => availableForType(type) <= 0);

  bool get allConfiguredQuestionsExhausted => configuredTypesFullyExhausted;
}

class LockedAppQuizService {
  const LockedAppQuizService._();

  static const String configPrefsKey = 'locked_app_quiz_rules_v1';
  static const String progressPrefsKey = 'locked_app_quiz_progress_v1';

  static String _normalizeSourceIdentity(String sourceFileName) {
    return sourceFileName.trim().toLowerCase();
  }

  static Set<String> _normalizedSourceIdentitySet(
    Iterable<String> sourceFiles,
  ) {
    return sourceFiles
        .map(_normalizeSourceIdentity)
        .where((value) => value.isNotEmpty)
        .toSet();
  }

  static String _sharedQuizSetIdentity(LockedAppQuizConfig config) {
    final normalizedConfig = config.normalizedForSourceSelection();
    final normalizedSources = _normalizedOrderedSourceList(
      normalizedConfig.sourceFileNames,
    );
    final normalizedTypeCounts = <String, int>{
      for (final entry in normalizedConfig.questionCountByType.entries)
        if (entry.value > 0) entry.key.id: entry.value,
    };
    final sortedTypeIds = normalizedTypeCounts.keys.toList(growable: false)
      ..sort();
    final normalizedTypeCountsToken = sortedTypeIds
        .map((typeId) => '$typeId:${normalizedTypeCounts[typeId]}')
        .join(',');
    return '${normalizedConfig.effectiveSourceMode.id}|${normalizedSources.join(',')}|$normalizedTypeCountsToken';
  }

  static String configuredPoolIdentity(LockedAppQuizConfig config) {
    return _sharedQuizSetIdentity(config);
  }

  static LockedAppQuizConfig resolveEffectiveConfig({
    required LockedAppQuizConfig baseConfig,
    required LockedAppQuizProgress progress,
  }) {
    final baseConfigIdentity = configuredPoolIdentity(baseConfig);
    final persistedCounts = _normalizeLockedQuestionCountByType(
      progress.activeQuestionCountByType,
    );
    if (persistedCounts.isEmpty) {
      return baseConfig.normalizedForSourceSelection();
    }
    final persistedSeedIdentity = progress.activeQuestionCountSeedIdentity
        .trim();
    if (persistedSeedIdentity.isNotEmpty &&
        persistedSeedIdentity != baseConfigIdentity) {
      return baseConfig.normalizedForSourceSelection();
    }

    final totalConfigured = persistedCounts.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    return baseConfig
        .copyWith(
          quizTypeIds: persistedCounts.keys
              .map((type) => type.id)
              .toList(growable: false),
          questionCountByType: persistedCounts,
          requiredCorrectAnswers: baseConfig.requiredCorrectAnswers.clamp(
            1,
            totalConfigured > 0 ? totalConfigured : 1,
          ),
        )
        .normalizedForSourceSelection();
  }

  static Set<QuizType> resolveActivatedQuizTypes({
    required LockedAppQuizConfig baseConfig,
    required LockedAppQuizProgress progress,
  }) {
    final baseConfigIdentity = configuredPoolIdentity(baseConfig);
    final persistedSeedIdentity = progress.activeQuestionCountSeedIdentity
        .trim();
    final canUsePersistedActivatedTypes =
        persistedSeedIdentity.isEmpty ||
        persistedSeedIdentity == baseConfigIdentity;
    return _normalizeLockedQuizTypes(<QuizType>{
      ...baseConfig.quizTypes,
      if (canUsePersistedActivatedTypes) ...progress.activatedQuizTypes,
      if (canUsePersistedActivatedTypes)
        ...progress.activeQuestionCountByType.keys,
      if (canUsePersistedActivatedTypes)
        ...progress.poolQuestionKeysByType.keys,
    });
  }

  static bool _hasSourceScopeOverlap(
    Set<String> leftSources,
    Set<String> rightSources,
  ) {
    // Empty source selection means "All source sets"; treat as wildcard overlap.
    if (leftSources.isEmpty || rightSources.isEmpty) {
      return true;
    }
    return leftSources.intersection(rightSources).isNotEmpty;
  }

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
    final selected = _normalizedSourceIdentitySet(selectedSourceFiles);
    final sanitized = <String>[];
    final seen = <String>{};
    for (final availableSourceFile in availableSourceFiles) {
      final trimmed = availableSourceFile.trim();
      final normalized = _normalizeSourceIdentity(trimmed);
      if (trimmed.isEmpty ||
          !selected.contains(normalized) ||
          !seen.add(normalized)) {
        continue;
      }
      sanitized.add(trimmed);
    }
    return sanitized;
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

  static Set<String> resolveSharedScopePackages({
    required String packageName,
    required Map<String, LockedAppQuizConfig> configs,
    Iterable<String> sourceFileNames = const <String>[],
  }) {
    final packageConfig = configs[packageName];
    final selectedSources = _normalizedSourceIdentitySet(sourceFileNames);
    final packageSources = _normalizedSourceIdentitySet(
      packageConfig?.sourceFileNames ?? const <String>[],
    );
    final targetSources = selectedSources.isNotEmpty
        ? selectedSources
        : packageSources;
    final targetIdentity = _sharedQuizSetIdentity(
      packageConfig ?? LockedAppQuizConfig.defaultValue,
    );

    final scopedPackages = <String>{packageName};
    for (final entry in configs.entries) {
      if (entry.key == packageName) {
        continue;
      }
      final candidateSources = _normalizedSourceIdentitySet(
        entry.value.sourceFileNames,
      );
      final sharesSourceScope = _hasSourceScopeOverlap(
        targetSources,
        candidateSources,
      );
      final matchesQuizSetIdentity =
          _sharedQuizSetIdentity(entry.value) == targetIdentity;
      if (sharesSourceScope || matchesQuizSetIdentity) {
        scopedPackages.add(entry.key);
      }
    }
    return scopedPackages;
  }

  static Set<String> aggregateAttemptedQuestionKeysForPackages(
    Map<String, LockedAppQuizProgress> progressByPackage,
    Iterable<String> packageNames,
  ) {
    final packageSet = packageNames.map((value) => value.trim()).toSet();
    if (packageSet.isEmpty) {
      return const <String>{};
    }
    final keys = <String>{};
    for (final entry in progressByPackage.entries) {
      if (!packageSet.contains(entry.key)) {
        continue;
      }
      keys.addAll(entry.value.attemptedQuestionKeys);
    }
    return keys;
  }

  static Set<String> aggregateMasteredQuestionKeysForPackages(
    Map<String, LockedAppQuizProgress> progressByPackage,
    Iterable<String> packageNames,
  ) {
    final packageSet = packageNames.map((value) => value.trim()).toSet();
    if (packageSet.isEmpty) {
      return const <String>{};
    }
    final keys = <String>{};
    for (final entry in progressByPackage.entries) {
      if (!packageSet.contains(entry.key)) {
        continue;
      }
      keys.addAll(entry.value.masteredQuestionKeys);
    }
    return keys;
  }

  static Set<String> aggregateExhaustedQuestionKeysForPackages(
    Map<String, LockedAppQuizProgress> progressByPackage,
    Iterable<String> packageNames,
  ) {
    return <String>{
      ...aggregateAttemptedQuestionKeysForPackages(
        progressByPackage,
        packageNames,
      ),
      ...aggregateMasteredQuestionKeysForPackages(
        progressByPackage,
        packageNames,
      ),
    };
  }

  static Set<String> aggregateAttemptedQuestionKeys(
    Map<String, LockedAppQuizProgress> progressByPackage,
  ) {
    final keys = <String>{};
    for (final progress in progressByPackage.values) {
      keys.addAll(progress.attemptedQuestionKeys);
    }
    return keys;
  }

  static Set<String> aggregateMasteredQuestionKeys(
    Map<String, LockedAppQuizProgress> progressByPackage,
  ) {
    final keys = <String>{};
    for (final progress in progressByPackage.values) {
      keys.addAll(progress.masteredQuestionKeys);
    }
    return keys;
  }

  static Set<String> aggregateExhaustedQuestionKeys(
    Map<String, LockedAppQuizProgress> progressByPackage,
  ) {
    return <String>{
      ...aggregateAttemptedQuestionKeys(progressByPackage),
      ...aggregateMasteredQuestionKeys(progressByPackage),
    };
  }

  static Future<void> saveProgress(
    String packageName,
    LockedAppQuizProgress progress,
  ) async {
    final progressByPackage = await loadAllProgress();
    progressByPackage[packageName] = progress;
    await _saveAllProgress(progressByPackage);
  }

  static Future<LockedAppQuizProgress> markNewQuizItemsRequested(
    String packageName,
  ) async {
    final progressByPackage = await loadAllProgress();
    final current =
        progressByPackage[packageName] ?? LockedAppQuizProgress.empty;
    final updated = current.markNewQuizItemsRequested();
    progressByPackage[packageName] = updated;
    await _saveAllProgress(progressByPackage);
    return updated;
  }

  static Future<void> resetProgressForPackages(
    Iterable<String> packageNames,
  ) async {
    final normalizedPackages = packageNames
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    if (normalizedPackages.isEmpty) {
      return;
    }
    final progressByPackage = await loadAllProgress();
    var changed = false;
    for (final packageName in normalizedPackages) {
      if (progressByPackage.remove(packageName) != null) {
        changed = true;
      }
    }
    if (!changed) {
      return;
    }
    await _saveAllProgress(progressByPackage);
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
    final uniqueQuestions = QuizSessionService.deduplicateSessionQuestions(
      questions,
    );
    final types = (quizTypes ?? studyQuizTypes()).toSet();
    final counts = <QuizType, int>{for (final type in types) type: 0};
    for (final question in uniqueQuestions) {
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
    final uniqueQuestions = QuizSessionService.deduplicateSessionQuestions(
      questions,
    );
    final types = (quizTypes ?? studyQuizTypes()).toSet();
    final counts = <QuizType, int>{for (final type in types) type: 0};
    for (final question in uniqueQuestions) {
      final type = inferQuizType(question);
      if (!types.contains(type)) {
        continue;
      }
      final key = questionKey(question);
      if (masteredQuestionKeys.contains(key)) {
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
    Set<String> currentPoolQuestionKeys = const <String>{},
    Map<QuizType, Set<String>> currentPoolQuestionKeysByType =
        const <QuizType, Set<String>>{},
    math.Random? random,
  }) {
    final normalizedConfig = config.normalizedForSourceSelection();
    final deduplicatedQuestions = _filterQuestionsToConfiguredSources(
      QuizSessionService.deduplicateSessionQuestions(questions),
      normalizedConfig.sourceFileNames,
    );
    final requestedTypes = config.quizTypes;
    final targetCounts = <QuizType, int>{
      for (final type in requestedTypes)
        if (normalizedConfig.itemCountFor(type) > 0)
          type: normalizedConfig.itemCountFor(type),
    };
    final effectiveSourceMode = normalizedConfig.effectiveSourceMode;
    final orderedSourceIds = _normalizedOrderedSourceList(
      normalizedConfig.sourceFileNames,
    );
    final availableCounts = availableCountsByType(
      deduplicatedQuestions,
      quizTypes: targetCounts.keys,
    );

    final poolByType = <QuizType, List<QuestionModel>>{};
    final remainingByType = <QuizType, List<QuestionModel>>{};
    for (final type in targetCounts.keys) {
      final configuredCount = targetCounts[type] ?? 0;
      final availablePool = deduplicatedQuestions
          .where((question) => matchesQuizType(question, type))
          .toList(growable: true);
      final persistedPoolQuestionKeysForType =
          currentPoolQuestionKeysByType[type] ?? currentPoolQuestionKeys;

      availablePool.sort((left, right) {
        final byOrder = _compareQuestions(left, right);
        if (byOrder != 0) {
          return byOrder;
        }
        return questionKey(left).compareTo(questionKey(right));
      });

      final configuredPool =
          effectiveSourceMode == LockedAppQuizSourceMode.single
          ? _selectConfiguredPoolForSingleSourceBehavior(
              availablePool: availablePool,
              configuredCount: configuredCount,
              currentPoolQuestionKeys: persistedPoolQuestionKeysForType,
              masteredQuestionKeys: masteredQuestionKeys,
            )
          : _selectConfiguredPoolForMultiSourceBehavior(
              availablePool: availablePool,
              configuredCount: configuredCount,
              sourceMode: effectiveSourceMode,
              orderedSourceIds: orderedSourceIds,
              currentPoolQuestionKeys: persistedPoolQuestionKeysForType,
              masteredQuestionKeys: masteredQuestionKeys,
              random: random,
            );
      poolByType[type] = configuredPool;

      final pool = configuredPool
          .where(
            (question) => !masteredQuestionKeys.contains(questionKey(question)),
          )
          .toList(growable: true);

      if (effectiveSourceMode == LockedAppQuizSourceMode.single) {
        pool.sort((left, right) {
          final leftAttempted = attemptedQuestionKeys.contains(
            questionKey(left),
          );
          final rightAttempted = attemptedQuestionKeys.contains(
            questionKey(right),
          );
          if (leftAttempted != rightAttempted) {
            return leftAttempted ? 1 : -1;
          }
          return _compareQuestions(left, right);
        });
      }

      if (shuffleQuestions &&
          effectiveSourceMode == LockedAppQuizSourceMode.single) {
        final unseen = pool
            .where(
              (question) =>
                  !attemptedQuestionKeys.contains(questionKey(question)),
            )
            .toList(growable: true);
        final attempted = pool
            .where(
              (question) =>
                  attemptedQuestionKeys.contains(questionKey(question)),
            )
            .toList(growable: true);
        unseen.shuffle(random);
        attempted.shuffle(random);
        remainingByType[type] = <QuestionModel>[...unseen, ...attempted];
      } else {
        remainingByType[type] = pool;
      }
    }

    final selectedCounts = <QuizType, int>{};
    final shortfallCounts = <QuizType, int>{};
    final remainingCounts = <QuizType, int>{};
    final poolCounts = <QuizType, int>{};
    final selectedQuestions = <QuestionModel>[];
    final poolQuestionKeys = <String>{};
    final poolQuestionKeysByType = <QuizType, Set<String>>{};

    for (final type in studyQuizTypes()) {
      final target = targetCounts[type] ?? 0;
      if (target <= 0) {
        continue;
      }
      final configuredPool = poolByType[type] ?? const <QuestionModel>[];
      final remaining = remainingByType[type] ?? const <QuestionModel>[];
      final takeCount = remaining.length;
      selectedQuestions.addAll(remaining.take(takeCount));
      selectedCounts[type] = takeCount;
      poolCounts[type] = configuredPool.length;
      shortfallCounts[type] = math.max(0, target - configuredPool.length);
      final configuredPoolKeys = configuredPool.map(questionKey).toSet();
      poolQuestionKeysByType[type] = configuredPoolKeys;
      remainingCounts[type] = deduplicatedQuestions
          .where((question) => matchesQuizType(question, type))
          .where((question) {
            final key = questionKey(question);
            return !configuredPoolKeys.contains(key) &&
                !masteredQuestionKeys.contains(key);
          })
          .length;
      for (final question in configuredPool) {
        poolQuestionKeys.add(questionKey(question));
      }
    }

    if (effectiveSourceMode == LockedAppQuizSourceMode.single &&
        shuffleQuestions) {
      selectedQuestions.shuffle(random);
    } else if (effectiveSourceMode == LockedAppQuizSourceMode.single) {
      selectedQuestions.sort(_compareQuestions);
    } else {
      final orderedQuestions = _orderQuestionsForMultiSourceMode(
        questions: selectedQuestions,
        sourceMode: effectiveSourceMode,
        orderedSourceIds: orderedSourceIds,
        random: random,
      );
      selectedQuestions
        ..clear()
        ..addAll(orderedQuestions);
    }

    return LockedAppQuizSelectionResult(
      questions: selectedQuestions,
      targetCounts: targetCounts,
      availableCounts: availableCounts,
      poolCounts: poolCounts,
      remainingCounts: remainingCounts,
      selectedCounts: selectedCounts,
      shortfallCounts: shortfallCounts,
      poolQuestionKeys: poolQuestionKeys,
      poolQuestionKeysByType: poolQuestionKeysByType,
    );
  }

  static String questionKey(QuestionModel question) {
    return QuizSessionService.sessionQuestionKey(question);
  }

  static List<String> _normalizedOrderedSourceList(
    Iterable<String> sourceFiles,
  ) {
    final orderedSources = <String>[];
    final seen = <String>{};
    for (final sourceFile in sourceFiles) {
      final normalized = _normalizeSourceIdentity(sourceFile);
      if (normalized.isEmpty || !seen.add(normalized)) {
        continue;
      }
      orderedSources.add(normalized);
    }
    return orderedSources;
  }

  static List<QuestionModel> _filterQuestionsToConfiguredSources(
    List<QuestionModel> questions,
    Iterable<String> selectedSourceFiles,
  ) {
    final selectedSources = _normalizedSourceIdentitySet(selectedSourceFiles);
    if (selectedSources.isEmpty) {
      return questions;
    }
    return questions
        .where(
          (question) => selectedSources.contains(
            _normalizeSourceIdentity(question.sourceFile ?? ''),
          ),
        )
        .toList(growable: false);
  }

  static List<QuestionModel> _selectConfiguredPoolForSingleSourceBehavior({
    required List<QuestionModel> availablePool,
    required int configuredCount,
    required Set<String> currentPoolQuestionKeys,
    required Set<String> masteredQuestionKeys,
  }) {
    final persistedPool = <QuestionModel>[];
    final persistedPoolKeys = <String>{};
    for (final question in availablePool) {
      final key = questionKey(question);
      if (!currentPoolQuestionKeys.contains(key) ||
          !persistedPoolKeys.add(key)) {
        continue;
      }
      persistedPool.add(question);
    }

    final configuredPool = <QuestionModel>[];
    final configuredPoolKeys = <String>{};
    if (configuredCount <= 0) {
      return configuredPool;
    }

    for (final question in persistedPool.take(configuredCount)) {
      final key = questionKey(question);
      if (configuredPoolKeys.add(key)) {
        configuredPool.add(question);
      }
    }

    for (final question in availablePool) {
      if (configuredPool.length >= configuredCount) {
        break;
      }
      final key = questionKey(question);
      if (configuredPoolKeys.contains(key) ||
          masteredQuestionKeys.contains(key)) {
        continue;
      }
      configuredPoolKeys.add(key);
      configuredPool.add(question);
    }
    return configuredPool;
  }

  static List<QuestionModel> _selectConfiguredPoolForMultiSourceBehavior({
    required List<QuestionModel> availablePool,
    required int configuredCount,
    required LockedAppQuizSourceMode sourceMode,
    required List<String> orderedSourceIds,
    required Set<String> currentPoolQuestionKeys,
    required Set<String> masteredQuestionKeys,
    math.Random? random,
  }) {
    final configuredPool = <QuestionModel>[];
    final configuredPoolKeys = <String>{};
    if (configuredCount <= 0) {
      return configuredPool;
    }

    for (final question in availablePool) {
      final key = questionKey(question);
      if (!currentPoolQuestionKeys.contains(key) ||
          !configuredPoolKeys.add(key)) {
        continue;
      }
      configuredPool.add(question);
      if (configuredPool.length >= configuredCount) {
        return configuredPool;
      }
    }

    final availableBySource = _groupQuestionsBySource(
      questions: availablePool,
      orderedSourceIds: orderedSourceIds,
      configuredPoolKeys: configuredPoolKeys,
      masteredQuestionKeys: masteredQuestionKeys,
      shuffleWithinSource: sourceMode == LockedAppQuizSourceMode.randomized,
      random: random,
    );

    switch (sourceMode) {
      case LockedAppQuizSourceMode.inOrder:
        for (final sourceId in availableBySource.keys) {
          for (final question in availableBySource[sourceId]!) {
            configuredPool.add(question);
            if (configuredPool.length >= configuredCount) {
              return configuredPool;
            }
          }
        }
        return configuredPool;
      case LockedAppQuizSourceMode.randomized:
        final randomizer = random ?? math.Random();
        while (configuredPool.length < configuredCount) {
          final availableSources = availableBySource.entries
              .where((entry) => entry.value.isNotEmpty)
              .map((entry) => entry.key)
              .toList(growable: false);
          if (availableSources.isEmpty) {
            break;
          }
          final sourceId =
              availableSources[randomizer.nextInt(availableSources.length)];
          final sourceQuestions = availableBySource[sourceId]!;
          configuredPool.add(sourceQuestions.removeAt(0));
        }
        return configuredPool;
      case LockedAppQuizSourceMode.roundRobinPerQuestion:
        while (configuredPool.length < configuredCount) {
          var advanced = false;
          for (final sourceId in availableBySource.keys) {
            final sourceQuestions = availableBySource[sourceId]!;
            if (sourceQuestions.isEmpty) {
              continue;
            }
            configuredPool.add(sourceQuestions.removeAt(0));
            advanced = true;
            if (configuredPool.length >= configuredCount) {
              return configuredPool;
            }
          }
          if (!advanced) {
            break;
          }
        }
        return configuredPool;
      case LockedAppQuizSourceMode.single:
        return configuredPool;
    }
  }

  static Map<String, List<QuestionModel>> _groupQuestionsBySource({
    required List<QuestionModel> questions,
    required List<String> orderedSourceIds,
    required Set<String> configuredPoolKeys,
    required Set<String> masteredQuestionKeys,
    required bool shuffleWithinSource,
    math.Random? random,
  }) {
    final orderedBuckets = <String, List<QuestionModel>>{
      for (final sourceId in orderedSourceIds) sourceId: <QuestionModel>[],
    };
    for (final question in questions) {
      final key = questionKey(question);
      if (configuredPoolKeys.contains(key) ||
          masteredQuestionKeys.contains(key)) {
        continue;
      }
      final sourceId = _normalizeSourceIdentity(question.sourceFile ?? '');
      (orderedBuckets[sourceId] ??= <QuestionModel>[]).add(question);
    }

    final overflowSourceIds =
        orderedBuckets.keys
            .where((sourceId) => !orderedSourceIds.contains(sourceId))
            .toList(growable: false)
          ..sort();
    for (final sourceId in overflowSourceIds) {
      final overflowQuestions = orderedBuckets.remove(sourceId);
      if (overflowQuestions == null) {
        continue;
      }
      orderedBuckets[sourceId] = overflowQuestions;
    }

    for (final questionsForSource in orderedBuckets.values) {
      questionsForSource.sort((left, right) {
        final byOrder = _compareQuestions(left, right);
        if (byOrder != 0) {
          return byOrder;
        }
        return questionKey(left).compareTo(questionKey(right));
      });
      if (shuffleWithinSource) {
        questionsForSource.shuffle(random ?? math.Random());
      }
    }
    return orderedBuckets;
  }

  static List<QuestionModel> _orderQuestionsForMultiSourceMode({
    required List<QuestionModel> questions,
    required LockedAppQuizSourceMode sourceMode,
    required List<String> orderedSourceIds,
    math.Random? random,
  }) {
    final orderedBySource = _groupQuestionsBySource(
      questions: questions,
      orderedSourceIds: orderedSourceIds,
      configuredPoolKeys: const <String>{},
      masteredQuestionKeys: const <String>{},
      shuffleWithinSource: sourceMode == LockedAppQuizSourceMode.randomized,
      random: random,
    );
    final orderedQuestions = <QuestionModel>[];

    switch (sourceMode) {
      case LockedAppQuizSourceMode.inOrder:
        for (final sourceId in orderedBySource.keys) {
          orderedQuestions.addAll(orderedBySource[sourceId]!);
        }
        return orderedQuestions;
      case LockedAppQuizSourceMode.randomized:
        final randomizer = random ?? math.Random();
        while (true) {
          final availableSources = orderedBySource.entries
              .where((entry) => entry.value.isNotEmpty)
              .map((entry) => entry.key)
              .toList(growable: false);
          if (availableSources.isEmpty) {
            return orderedQuestions;
          }
          final sourceId =
              availableSources[randomizer.nextInt(availableSources.length)];
          orderedQuestions.add(orderedBySource[sourceId]!.removeAt(0));
        }
      case LockedAppQuizSourceMode.roundRobinPerQuestion:
        while (true) {
          var advanced = false;
          for (final sourceId in orderedBySource.keys) {
            final sourceQuestions = orderedBySource[sourceId]!;
            if (sourceQuestions.isEmpty) {
              continue;
            }
            orderedQuestions.add(sourceQuestions.removeAt(0));
            advanced = true;
          }
          if (!advanced) {
            return orderedQuestions;
          }
        }
      case LockedAppQuizSourceMode.single:
        return List<QuestionModel>.from(questions, growable: false);
    }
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
