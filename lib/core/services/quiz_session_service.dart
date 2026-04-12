import 'dart:math' as math;

import '../models/models.dart';
import '../models/quiz_type.dart';

enum QuizRoundCompletionAction { showPracticeResults, unlock, offerRetry }

enum PracticeQuizRoundAction { retryWrongOnly, continueWithRemaining, finish }

class PracticeQuizQuestionProgress {
  const PracticeQuizQuestionProgress({
    required this.attempts,
    required this.wrongAttempts,
    required this.correctAttempts,
    required this.completed,
    required this.firstAttemptCorrect,
  });

  static const empty = PracticeQuizQuestionProgress(
    attempts: 0,
    wrongAttempts: 0,
    correctAttempts: 0,
    completed: false,
    firstAttemptCorrect: false,
  );

  final int attempts;
  final int wrongAttempts;
  final int correctAttempts;
  final bool completed;
  final bool firstAttemptCorrect;

  bool get hasAttempt => attempts > 0;
  bool get needsRetry => wrongAttempts > 0 && !completed;
  bool get wasRetried => attempts > 1;

  PracticeQuizQuestionProgress recordAttempt(bool isCorrect) {
    final nextAttempts = attempts + 1;
    return PracticeQuizQuestionProgress(
      attempts: nextAttempts,
      wrongAttempts: wrongAttempts + (isCorrect ? 0 : 1),
      correctAttempts: correctAttempts + (isCorrect ? 1 : 0),
      completed: completed || isCorrect,
      firstAttemptCorrect: attempts == 0 ? isCorrect : firstAttemptCorrect,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'attempts': attempts,
      'wrong_attempts': wrongAttempts,
      'correct_attempts': correctAttempts,
      'completed': completed,
      'first_attempt_correct': firstAttemptCorrect,
    };
  }

  factory PracticeQuizQuestionProgress.fromJson(Map<String, Object?> json) {
    return PracticeQuizQuestionProgress(
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      wrongAttempts: (json['wrong_attempts'] as num?)?.toInt() ?? 0,
      correctAttempts: (json['correct_attempts'] as num?)?.toInt() ?? 0,
      completed: json['completed'] == true,
      firstAttemptCorrect: json['first_attempt_correct'] == true,
    );
  }
}

class PracticeQuizTypeSummary {
  const PracticeQuizTypeSummary({
    required this.totalItems,
    required this.answeredItems,
    required this.completedItems,
    required this.firstTryCorrect,
    required this.wrongAttempts,
  });

  static const empty = PracticeQuizTypeSummary(
    totalItems: 0,
    answeredItems: 0,
    completedItems: 0,
    firstTryCorrect: 0,
    wrongAttempts: 0,
  );

  final int totalItems;
  final int answeredItems;
  final int completedItems;
  final int firstTryCorrect;
  final int wrongAttempts;

  double get scorePercent =>
      totalItems <= 0 ? 0 : (firstTryCorrect / totalItems) * 100;

  PracticeQuizTypeSummary copyWith({
    int? totalItems,
    int? answeredItems,
    int? completedItems,
    int? firstTryCorrect,
    int? wrongAttempts,
  }) {
    return PracticeQuizTypeSummary(
      totalItems: totalItems ?? this.totalItems,
      answeredItems: answeredItems ?? this.answeredItems,
      completedItems: completedItems ?? this.completedItems,
      firstTryCorrect: firstTryCorrect ?? this.firstTryCorrect,
      wrongAttempts: wrongAttempts ?? this.wrongAttempts,
    );
  }
}

class PracticeQuizProgressSummary {
  const PracticeQuizProgressSummary({
    required this.totalItems,
    required this.answeredItems,
    required this.completedItems,
    required this.firstTryCorrect,
    required this.wrongAttempts,
    required this.pendingWrongItems,
    required this.remainingUnansweredItems,
    required this.typeBreakdown,
  });

  static const empty = PracticeQuizProgressSummary(
    totalItems: 0,
    answeredItems: 0,
    completedItems: 0,
    firstTryCorrect: 0,
    wrongAttempts: 0,
    pendingWrongItems: 0,
    remainingUnansweredItems: 0,
    typeBreakdown: <QuizType, PracticeQuizTypeSummary>{},
  );

  final int totalItems;
  final int answeredItems;
  final int completedItems;
  final int firstTryCorrect;
  final int wrongAttempts;
  final int pendingWrongItems;
  final int remainingUnansweredItems;
  final Map<QuizType, PracticeQuizTypeSummary> typeBreakdown;

  double get overallScorePercent =>
      totalItems <= 0 ? 0 : (firstTryCorrect / totalItems) * 100;

  bool get hasRemainingWrongItems => pendingWrongItems > 0;
  bool get hasRemainingUnansweredItems => remainingUnansweredItems > 0;
  bool get isFullyExhausted =>
      remainingUnansweredItems <= 0 && pendingWrongItems <= 0;
}

class QuizSessionService {
  const QuizSessionService._();

  static String sessionQuestionKey(QuestionModel question) {
    final quizTypeId = inferQuizType(question).id;
    final trace = question.traceability;
    final payload = question.answerPayload ?? const <String, Object?>{};

    final traceRecordIdCandidates =
        <String>[
              '${payload['record_id'] ?? ''}',
              '${payload['source_record_id'] ?? ''}',
              '${payload['parsed_item_id'] ?? ''}',
              '${payload['source_item_id'] ?? ''}',
              '${trace?.parsedItemId ?? ''}',
            ]
            .map((value) => value.trim().toLowerCase())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);

    if (traceRecordIdCandidates.isNotEmpty) {
      final sourceIndex = trace?.sourceIndex ?? -1;
      final parserType = (trace?.parserType ?? '').trim().toLowerCase();
      return [
        'trace',
        quizTypeId,
        traceRecordIdCandidates.first,
        sourceIndex,
        parserType,
        _answerSignature(question),
      ].join('|');
    }

    return [
      'content',
      quizTypeId,
      _normalizeText(question.question),
      _answerSignature(question),
    ].join('|');
  }

  static List<QuestionModel> deduplicateSessionQuestions(
    Iterable<QuestionModel> questions,
  ) {
    final seen = <String>{};
    final deduplicated = <QuestionModel>[];

    for (final question in questions) {
      final key = sessionQuestionKey(question);
      if (!seen.add(key)) {
        continue;
      }
      deduplicated.add(question);
    }

    return deduplicated;
  }

  static List<QuestionModel> preparePracticeQuestionsForTypeCounts({
    required List<QuestionModel> questions,
    required Map<QuizType, int> questionCountByType,
    required bool shuffleQuestions,
    math.Random? random,
  }) {
    final uniqueQuestions = deduplicateSessionQuestions(questions);
    final normalizedCounts = <QuizType, int>{
      for (final entry in questionCountByType.entries)
        if (entry.value > 0) entry.key: entry.value,
    };
    if (normalizedCounts.isEmpty || uniqueQuestions.isEmpty) {
      return const <QuestionModel>[];
    }

    final randomizer = random ?? math.Random();
    final selected = <QuestionModel>[];

    for (final type in studyQuizTypes()) {
      final requested = normalizedCounts[type] ?? 0;
      if (requested <= 0) {
        continue;
      }
      final candidates = uniqueQuestions
          .where((question) => matchesQuizType(question, type))
          .toList(growable: false);
      if (candidates.isEmpty) {
        continue;
      }
      final orderedCandidates = List<QuestionModel>.from(candidates)
        ..sort(_compareQuestions);
      selected.addAll(
        orderedCandidates.take(math.min(requested, orderedCandidates.length)),
      );
    }

    if (selected.isEmpty) {
      return const <QuestionModel>[];
    }

    if (shuffleQuestions) {
      final shuffled = List<QuestionModel>.from(selected);
      shuffled.shuffle(randomizer);
      return shuffled;
    } else {
      selected.sort(_compareQuestions);
    }

    return selected;
  }

  static List<QuestionModel> prepareChallengeQuestions({
    required List<QuestionModel> questions,
    required bool practiceMode,
    required bool shuffleQuestions,
    int? maxQuestionCount,
    math.Random? random,
  }) {
    final prepared = deduplicateSessionQuestions(questions);

    if (prepared.isEmpty) {
      return const <QuestionModel>[];
    }

    if (practiceMode && !shuffleQuestions) {
      prepared.sort(_compareQuestions);
    } else {
      prepared.shuffle(random);
    }

    if (maxQuestionCount != null && maxQuestionCount > 0) {
      return prepared.take(maxQuestionCount).toList(growable: false);
    }

    return prepared;
  }

  static bool shouldRequireManualNextReview({
    required QuizType quizType,
    required bool isCorrect,
  }) {
    if (isCorrect) {
      return false;
    }
    return quizType != QuizType.flashcard;
  }

  static bool shouldUnlockImmediately({
    required bool practiceMode,
    required int nextCorrectCount,
    required int requiredCorrectAnswers,
  }) {
    if (practiceMode) {
      return false;
    }
    final required = requiredCorrectAnswers <= 0 ? 1 : requiredCorrectAnswers;
    return nextCorrectCount >= required;
  }

  static QuizRoundCompletionAction completionAction({
    required bool practiceMode,
    required bool passed,
  }) {
    if (practiceMode) {
      return QuizRoundCompletionAction.showPracticeResults;
    }
    if (passed) {
      return QuizRoundCompletionAction.unlock;
    }
    return QuizRoundCompletionAction.offerRetry;
  }

  static PracticeQuizQuestionProgress recordPracticeAttempt({
    PracticeQuizQuestionProgress? previous,
    required bool isCorrect,
  }) {
    return (previous ?? PracticeQuizQuestionProgress.empty).recordAttempt(
      isCorrect,
    );
  }

  static List<QuestionModel> preparePracticeContinuationQuestions({
    required List<QuestionModel> sessionQuestions,
    required Map<String, PracticeQuizQuestionProgress> progressByQuestionKey,
    required String Function(QuestionModel question) questionKeyFor,
    required bool retryWrongOnly,
    required bool shuffleQuestions,
    int? maxQuestionCount,
    math.Random? random,
  }) {
    final deduplicatedSession = deduplicateSessionQuestions(sessionQuestions);
    final candidates = deduplicatedSession
        .where((question) {
          final progress = progressByQuestionKey[questionKeyFor(question)];
          if (retryWrongOnly) {
            return progress?.needsRetry == true;
          }
          return progress == null || !progress.hasAttempt;
        })
        .toList(growable: false);

    if (candidates.isEmpty) {
      return const <QuestionModel>[];
    }

    return prepareChallengeQuestions(
      questions: candidates,
      practiceMode: true,
      shuffleQuestions: shuffleQuestions,
      maxQuestionCount: maxQuestionCount,
      random: random,
    );
  }

  static PracticeQuizProgressSummary summarizePracticeProgress({
    required List<QuestionModel> sessionQuestions,
    required Map<String, PracticeQuizQuestionProgress> progressByQuestionKey,
    required String Function(QuestionModel question) questionKeyFor,
    required QuizType Function(QuestionModel question) quizTypeFor,
  }) {
    final deduplicatedSession = deduplicateSessionQuestions(sessionQuestions);
    if (deduplicatedSession.isEmpty) {
      return PracticeQuizProgressSummary.empty;
    }

    var answeredItems = 0;
    var completedItems = 0;
    var firstTryCorrect = 0;
    var wrongAttempts = 0;
    var pendingWrongItems = 0;
    final typeBreakdown = <QuizType, PracticeQuizTypeSummary>{};

    for (final question in deduplicatedSession) {
      final type = quizTypeFor(question);
      final progress =
          progressByQuestionKey[questionKeyFor(question)] ??
          PracticeQuizQuestionProgress.empty;
      final currentType = typeBreakdown[type] ?? PracticeQuizTypeSummary.empty;
      typeBreakdown[type] = currentType.copyWith(
        totalItems: currentType.totalItems + 1,
        answeredItems:
            currentType.answeredItems + (progress.hasAttempt ? 1 : 0),
        completedItems:
            currentType.completedItems + (progress.completed ? 1 : 0),
        firstTryCorrect:
            currentType.firstTryCorrect +
            (progress.firstAttemptCorrect ? 1 : 0),
        wrongAttempts: currentType.wrongAttempts + progress.wrongAttempts,
      );

      if (progress.hasAttempt) {
        answeredItems += 1;
      }
      if (progress.completed) {
        completedItems += 1;
      }
      if (progress.firstAttemptCorrect) {
        firstTryCorrect += 1;
      }
      wrongAttempts += progress.wrongAttempts;
      if (progress.needsRetry) {
        pendingWrongItems += 1;
      }
    }

    return PracticeQuizProgressSummary(
      totalItems: deduplicatedSession.length,
      answeredItems: answeredItems,
      completedItems: completedItems,
      firstTryCorrect: firstTryCorrect,
      wrongAttempts: wrongAttempts,
      pendingWrongItems: pendingWrongItems,
      remainingUnansweredItems: math.max(
        0,
        deduplicatedSession.length - answeredItems,
      ),
      typeBreakdown: typeBreakdown,
    );
  }

  static String _normalizeText(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  static String _answerSignature(QuestionModel question) {
    switch (inferQuizType(question)) {
      case QuizType.multipleResponse:
        final indices = question.correctIndices.toList(growable: false)..sort();
        final options = question.options
            .map(_normalizeText)
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        return ['multi', options.join('||'), indices.join(',')].join('|');
      case QuizType.matching:
        final pairs =
            question.matchingPairs
                .map(
                  (pair) =>
                      '${_normalizeText('${pair['left'] ?? ''}')}=>${_normalizeText('${pair['right'] ?? ''}')}',
                )
                .where(
                  (value) => !value.startsWith('=>') && !value.endsWith('=>'),
                )
                .toList(growable: false)
              ..sort();
        return ['matching', pairs.join('|')].join('|');
      case QuizType.fillInTheBlanks:
        final answers =
            question.acceptableAnswers
                .map(_normalizeText)
                .where((value) => value.isNotEmpty)
                .toSet()
                .toList(growable: false)
              ..sort();
        return ['blank', answers.join('|')].join('|');
      case QuizType.flashcard:
        return [
          'flashcard',
          _normalizeText(question.flashcardFront ?? question.question),
          _normalizeText(question.flashcardBack ?? ''),
        ].join('|');
      case QuizType.evaluation:
        final keywords =
            question.evaluationKeywords
                .map(_normalizeText)
                .where((value) => value.isNotEmpty)
                .toSet()
                .toList(growable: false)
              ..sort();
        return [
          'evaluation',
          _normalizeText(question.evaluationReferenceAnswer ?? ''),
          keywords.join(','),
        ].join('|');
      case QuizType.trueFalse:
      case QuizType.identification:
      case QuizType.multipleChoice:
        final correct =
            question.correctIndex >= 0 &&
                question.correctIndex < question.options.length
            ? question.options[question.correctIndex]
            : '';
        return ['single', _normalizeText(correct)].join('|');
    }
  }

  static int _compareQuestions(QuestionModel left, QuestionModel right) {
    final leftId = left.id ?? -1;
    final rightId = right.id ?? -1;
    final byId = leftId.compareTo(rightId);
    if (byId != 0) {
      return byId;
    }
    return left.question.toLowerCase().compareTo(right.question.toLowerCase());
  }
}
