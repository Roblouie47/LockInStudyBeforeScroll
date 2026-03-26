import 'dart:math' as math;

import '../models/models.dart';
import '../models/quiz_type.dart';

enum QuizRoundCompletionAction { showPracticeResults, unlock, offerRetry }

class QuizSessionService {
  const QuizSessionService._();

  static List<QuestionModel> prepareChallengeQuestions({
    required List<QuestionModel> questions,
    required bool practiceMode,
    required bool shuffleQuestions,
    int? maxQuestionCount,
    math.Random? random,
  }) {
    final prepared = List<QuestionModel>.from(questions);

    if (practiceMode && !shuffleQuestions) {
      prepared.sort((left, right) {
        final leftId = left.id ?? -1;
        final rightId = right.id ?? -1;
        final byId = leftId.compareTo(rightId);
        if (byId != 0) {
          return byId;
        }
        return left.question.toLowerCase().compareTo(
          right.question.toLowerCase(),
        );
      });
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
}
