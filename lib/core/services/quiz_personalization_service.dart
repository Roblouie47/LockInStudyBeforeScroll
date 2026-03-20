import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../models/quiz_type.dart';
import 'quiz_generator_service.dart';

class QuizTypePerformance {
  const QuizTypePerformance({
    required this.type,
    required this.attempts,
    required this.correct,
  });

  final QuizType type;
  final int attempts;
  final int correct;

  double get accuracy => attempts == 0 ? 0 : correct / attempts;
}

class WeakTopicPerformance {
  const WeakTopicPerformance({
    required this.topic,
    required this.attempts,
    required this.correct,
  });

  final String topic;
  final int attempts;
  final int correct;

  double get accuracy => attempts == 0 ? 0 : correct / attempts;
}

class QuizPersonalizationService {
  static const _typeStatsKey = 'quiz_perf_by_type_v1';
  static const _topicStatsKey = 'quiz_perf_by_topic_v1';
  static const _questionStateKey = 'quiz_question_state_v1';
  static const _missedQuestionReviewKey = 'quiz_missed_review_v1';

  static Future<void> recordAttempt({
    required QuestionModel question,
    required QuizType quizType,
    required bool correct,
    Map<String, Object?>? answerState,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    final typeStats = _readMap(prefs, _typeStatsKey);
    final topicStats = _readMap(prefs, _topicStatsKey);
    final questionState = _readMap(prefs, _questionStateKey);
    final missedQuestionReviews = _readMap(prefs, _missedQuestionReviewKey);

    final now = DateTime.now().millisecondsSinceEpoch;

    _incrementCounter(typeStats, quizType.id, correct);

    final topics = _extractTopics(question);
    for (final topic in topics) {
      _incrementCounter(topicStats, topic, correct);
    }

    final qid = _questionId(question);
    final state = Map<String, dynamic>.from(
      questionState[qid] as Map? ?? <String, dynamic>{},
    );
    final attempts = (state['attempts'] as int? ?? 0) + 1;
    final successful = (state['correct'] as int? ?? 0) + (correct ? 1 : 0);
    final prevIntervalMinutes = (state['intervalMinutes'] as int? ?? 10);

    final nextIntervalMinutes = correct
        ? (prevIntervalMinutes < 60
              ? 60
              : (prevIntervalMinutes * 2).clamp(60, 60 * 24 * 14))
        : 15;

    state['attempts'] = attempts;
    state['correct'] = successful;
    state['lastAttemptAtMs'] = now;
    if (correct) {
      state['lastCorrectAtMs'] = now;
    }
    state['intervalMinutes'] = nextIntervalMinutes;
    state['nextDueAtMs'] = now + (nextIntervalMinutes * 60 * 1000);

    questionState[qid] = state;
    _upsertMissedQuestionReview(
      reviews: missedQuestionReviews,
      question: question,
      quizType: quizType,
      correct: correct,
      topics: topics,
      answerState: answerState,
      nowMs: now,
    );

    await _writeMap(prefs, _typeStatsKey, typeStats);
    await _writeMap(prefs, _topicStatsKey, topicStats);
    await _writeMap(prefs, _questionStateKey, questionState);
    await _writeMap(prefs, _missedQuestionReviewKey, missedQuestionReviews);
  }

  static Future<List<MissedQuizReviewModel>> getMissedQuestionReviews({
    String? topicFilter,
    int limit = 30,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readMap(prefs, _missedQuestionReviewKey);
    final normalizedFilter = _normalizeTopic(topicFilter);

    final items =
        map.values
            .whereType<Map>()
            .map(
              (entry) => MissedQuizReviewModel.fromMap(
                Map<String, Object?>.from(entry),
              ),
            )
            .where((item) => item.missedAttempts > 0)
            .where(
              (item) =>
                  normalizedFilter.isEmpty ||
                  _matchesTopic(item, normalizedFilter),
            )
            .toList(growable: false)
          ..sort((a, b) {
            final byRecent =
                (b.lastMissedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
                    .compareTo(
                      a.lastMissedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
                    );
            if (byRecent != 0) {
              return byRecent;
            }
            return b.missedAttempts.compareTo(a.missedAttempts);
          });

    if (items.length > limit) {
      return items.take(limit).toList(growable: false);
    }
    return items;
  }

  static Future<List<QuizTypePerformance>> getPerTypePerformance() async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readMap(prefs, _typeStatsKey);

    return QuizType.values
        .map((type) {
          final row = Map<String, dynamic>.from(
            map[type.id] as Map? ?? <String, dynamic>{},
          );
          return QuizTypePerformance(
            type: type,
            attempts: row['attempts'] as int? ?? 0,
            correct: row['correct'] as int? ?? 0,
          );
        })
        .toList(growable: false);
  }

  static Future<List<WeakTopicPerformance>> getWeakTopics({
    int minAttempts = 2,
    int limit = 6,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readMap(prefs, _topicStatsKey);

    final rows =
        map.entries
            .map((entry) {
              final row = Map<String, dynamic>.from(
                entry.value as Map? ?? <String, dynamic>{},
              );
              return WeakTopicPerformance(
                topic: entry.key,
                attempts: row['attempts'] as int? ?? 0,
                correct: row['correct'] as int? ?? 0,
              );
            })
            .where((item) => item.attempts >= minAttempts)
            .toList()
          ..sort((a, b) {
            final byAccuracy = a.accuracy.compareTo(b.accuracy);
            if (byAccuracy != 0) {
              return byAccuracy;
            }
            return b.attempts.compareTo(a.attempts);
          });

    if (rows.length > limit) {
      return rows.take(limit).toList(growable: false);
    }
    return rows;
  }

  static Future<String> suggestDifficultyForWeakAreas(
    String selectedDifficulty,
  ) async {
    if (selectedDifficulty == 'exact') {
      return 'exact';
    }

    final weakTopics = await getWeakTopics(minAttempts: 2, limit: 5);
    if (weakTopics.isEmpty) {
      return selectedDifficulty;
    }

    final avg =
        weakTopics
            .map((e) => e.accuracy)
            .fold<double>(0, (sum, item) => sum + item) /
        weakTopics.length;

    if (avg < 0.45) {
      return 'easy';
    }
    if (avg < 0.70) {
      return 'medium';
    }
    return 'hard';
  }

  static Future<List<QuestionModel>> sortForSpacedRepetition(
    List<QuestionModel> input,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final stateMap = _readMap(prefs, _questionStateKey);
    final now = DateTime.now().millisecondsSinceEpoch;

    final out = List<QuestionModel>.from(input);
    out.sort((a, b) {
      final aState = Map<String, dynamic>.from(
        stateMap[_questionId(a)] as Map? ?? <String, dynamic>{},
      );
      final bState = Map<String, dynamic>.from(
        stateMap[_questionId(b)] as Map? ?? <String, dynamic>{},
      );

      final aDue = aState['nextDueAtMs'] as int? ?? 0;
      final bDue = bState['nextDueAtMs'] as int? ?? 0;

      final aOverdue = aDue == 0 ? 1 : (aDue <= now ? 0 : 1);
      final bOverdue = bDue == 0 ? 1 : (bDue <= now ? 0 : 1);

      if (aOverdue != bOverdue) {
        return aOverdue.compareTo(bOverdue);
      }
      return aDue.compareTo(bDue);
    });

    return out;
  }

  static List<QuestionModel> filterWeakTopicQuestions(
    List<QuestionModel> input,
    List<WeakTopicPerformance> weakTopics,
  ) {
    if (weakTopics.isEmpty) {
      return input;
    }
    final topicSet = weakTopics.map((e) => e.topic).toSet();

    return input
        .where((q) {
          final qTopics = _extractTopics(q);
          return qTopics.any(topicSet.contains);
        })
        .toList(growable: false);
  }

  static Future<List<QuestionModel>> generateWeakTopicQuestions({
    required int noteId,
    required String noteText,
    required String difficulty,
    required Set<QuizType> quizTypes,
    required int targetCount,
    String? sourceFile,
  }) async {
    final weakTopics = await getWeakTopics(minAttempts: 2, limit: 8);
    if (weakTopics.isEmpty) {
      return const [];
    }

    final generator = QuizGeneratorService();
    final generated = generator.generateQuestionsFromNote(
      noteId: noteId,
      noteText: noteText,
      targetCount: targetCount * 3,
      quizTypes: quizTypes,
      difficulty: difficulty,
      sourceFile: sourceFile,
    );

    final filtered = filterWeakTopicQuestions(generated, weakTopics);
    if (filtered.isEmpty) {
      return const [];
    }

    final deduped = <String, QuestionModel>{};
    for (final question in filtered) {
      final key = _questionId(question);
      deduped[key] = question;
      if (deduped.length >= targetCount) {
        break;
      }
    }

    return deduped.values.toList(growable: false);
  }

  static void _upsertMissedQuestionReview({
    required Map<String, dynamic> reviews,
    required QuestionModel question,
    required QuizType quizType,
    required bool correct,
    required List<String> topics,
    required Map<String, Object?>? answerState,
    required int nowMs,
  }) {
    final qid = _questionId(question);
    final row = Map<String, dynamic>.from(
      reviews[qid] as Map? ?? <String, dynamic>{},
    );
    row['id'] = qid;
    row['question'] = question.question;
    row['options'] = question.nonEmptyOptions;
    row['correct_answer'] = _formatCorrectAnswer(question, quizType);
    row['question_type_id'] = quizType.id;
    row['difficulty'] = question.difficulty;
    row['source_file'] = question.sourceFile;
    row['topics'] = topics;
    row['attempts'] = (row['attempts'] as int? ?? 0) + 1;
    row['correct_attempts'] =
        (row['correct_attempts'] as int? ?? 0) + (correct ? 1 : 0);
    row['missed_attempts'] =
        (row['missed_attempts'] as int? ?? 0) + (correct ? 0 : 1);
    row['last_attempt_at_ms'] = nowMs;
    if (!correct) {
      row['last_missed_at_ms'] = nowMs;
      row['last_user_answer'] = _formatUserAnswer(
        question: question,
        quizType: quizType,
        answerState: answerState,
      );
    }
    reviews[qid] = row;
    _pruneMissedQuestionReviews(reviews);
  }

  static void _pruneMissedQuestionReviews(Map<String, dynamic> reviews) {
    if (reviews.length <= 60) {
      return;
    }
    final entries = reviews.entries.toList()
      ..sort((left, right) {
        final leftMap = Map<String, dynamic>.from(left.value as Map);
        final rightMap = Map<String, dynamic>.from(right.value as Map);
        final leftTime = (leftMap['last_attempt_at_ms'] as int?) ?? 0;
        final rightTime = (rightMap['last_attempt_at_ms'] as int?) ?? 0;
        return rightTime.compareTo(leftTime);
      });
    for (final entry in entries.skip(60)) {
      reviews.remove(entry.key);
    }
  }

  static bool _matchesTopic(
    MissedQuizReviewModel item,
    String normalizedFilter,
  ) {
    if (normalizedFilter.isEmpty) {
      return true;
    }
    if (item.topics.any(
      (topic) => _normalizeTopic(topic).contains(normalizedFilter),
    )) {
      return true;
    }
    final haystack = [
      item.question,
      item.correctAnswer,
      item.lastUserAnswer ?? '',
      item.sourceFile ?? '',
    ].map(_normalizeTopic).join(' ');
    return haystack.contains(normalizedFilter);
  }

  static String _normalizeTopic(String? value) {
    return (value ?? '')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _formatCorrectAnswer(
    QuestionModel question,
    QuizType quizType,
  ) {
    switch (quizType) {
      case QuizType.flashcard:
        return question.flashcardBack?.trim().isNotEmpty == true
            ? question.flashcardBack!.trim()
            : question.options[question.correctIndex].trim();
      case QuizType.multipleResponse:
        return question.correctIndices
            .map((index) => _optionLabel(question, index))
            .join(', ');
      case QuizType.fillInTheBlanks:
        return question.acceptableAnswers.join(', ');
      case QuizType.evaluation:
        return question.evaluationReferenceAnswer?.trim().isNotEmpty == true
            ? question.evaluationReferenceAnswer!.trim()
            : 'Review the lesson reference.';
      case QuizType.matching:
        return question.matchingPairs
            .map((pair) => '${pair['left']} -> ${pair['right']}')
            .join(', ');
      default:
        return _optionLabel(question, question.correctIndex);
    }
  }

  static String _formatUserAnswer({
    required QuestionModel question,
    required QuizType quizType,
    required Map<String, Object?>? answerState,
  }) {
    if (answerState == null) {
      return 'Not answered yet';
    }
    switch (quizType) {
      case QuizType.flashcard:
        final remembered = answerState['flashcard_remembered'] == true;
        return remembered ? 'I remembered it' : 'Need review';
      case QuizType.multipleResponse:
        final raw = answerState['selected_indices'];
        if (raw is! List) {
          return 'Not answered yet';
        }
        return raw
            .map(
              (value) => value is num ? value.toInt() : int.tryParse('$value'),
            )
            .whereType<int>()
            .where((index) => index >= 0 && index < question.options.length)
            .map((index) => _optionLabel(question, index))
            .join(', ');
      case QuizType.fillInTheBlanks:
      case QuizType.evaluation:
        final typed = (answerState['typed_answer'] as String?)?.trim() ?? '';
        return typed.isEmpty ? 'Not answered yet' : typed;
      case QuizType.matching:
        final raw = answerState['matching_selections'];
        if (raw is! Map) {
          return 'Not answered yet';
        }
        final rightItems = question.matchingRightItems;
        final leftItems = question.matchingLeftItems;
        final parts = <String>[];
        for (final entry in raw.entries) {
          final leftIndex = int.tryParse('${entry.key}');
          final rightIndex = (entry.value as num?)?.toInt();
          if (leftIndex == null ||
              rightIndex == null ||
              leftIndex < 0 ||
              leftIndex >= leftItems.length ||
              rightIndex < 0 ||
              rightIndex >= rightItems.length) {
            continue;
          }
          parts.add('${leftItems[leftIndex]} -> ${rightItems[rightIndex]}');
        }
        return parts.isEmpty ? 'Not answered yet' : parts.join(', ');
      default:
        final selected = (answerState['selected_index'] as num?)?.toInt();
        if (selected == null ||
            selected < 0 ||
            selected >= question.options.length) {
          return 'Not answered yet';
        }
        return _optionLabel(question, selected);
    }
  }

  static String _optionLabel(QuestionModel question, int index) {
    if (index < 0 || index >= question.options.length) {
      return '';
    }
    return '${String.fromCharCode(65 + index)}. ${question.options[index].trim()}';
  }

  static void _incrementCounter(
    Map<String, dynamic> map,
    String key,
    bool correct,
  ) {
    final row = Map<String, dynamic>.from(
      map[key] as Map? ?? <String, dynamic>{},
    );
    row['attempts'] = (row['attempts'] as int? ?? 0) + 1;
    row['correct'] = (row['correct'] as int? ?? 0) + (correct ? 1 : 0);
    map[key] = row;
  }

  static List<String> _extractTopics(QuestionModel question) {
    final source = (question.sourceFile ?? '').trim().toLowerCase();
    final sourceToken = source
        .replaceAll(RegExp(r'\.[a-z0-9]+$'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();

    final words = question.question
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
        .split(RegExp(r'\s+'))
        .where((e) => e.length >= 4)
        .where((e) => !_stopWords.contains(e))
        .toList();

    final out = <String>{};
    if (sourceToken.isNotEmpty) {
      out.add(sourceToken);
    }
    out.addAll(words.take(2));
    if (out.isEmpty) {
      out.add('general');
    }
    return out.toList(growable: false);
  }

  static String _questionId(QuestionModel question) {
    final normalized =
        '${question.question}|${question.options.join('|')}|${question.correctIndex}'
            .toLowerCase()
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    return normalized;
  }

  static Map<String, dynamic> _readMap(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null || raw.trim().isEmpty) {
      return <String, dynamic>{};
    }
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<void> _writeMap(
    SharedPreferences prefs,
    String key,
    Map<String, dynamic> value,
  ) {
    return prefs.setString(key, jsonEncode(value));
  }

  static const Set<String> _stopWords = {
    'about',
    'above',
    'after',
    'again',
    'against',
    'being',
    'below',
    'between',
    'could',
    'does',
    'from',
    'have',
    'into',
    'just',
    'more',
    'most',
    'only',
    'over',
    'such',
    'than',
    'that',
    'their',
    'there',
    'these',
    'they',
    'this',
    'those',
    'under',
    'what',
    'when',
    'where',
    'which',
    'while',
    'with',
    'your',
    'true',
    'false',
    'based',
    'notes',
    'statement',
    'flashcard',
  };
}
