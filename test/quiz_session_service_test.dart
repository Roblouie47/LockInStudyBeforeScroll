import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_session_service.dart';

void main() {
  QuestionModel buildQuestion({required int id, required String question}) {
    return QuestionModel(
      id: id,
      noteId: 1,
      question: question,
      options: const ['A', 'B', 'C', 'D'],
      correctIndex: 0,
      difficulty: 'medium',
      sourceFile: 'lesson.pdf',
      questionTypeId: QuizType.multipleChoice.id,
    );
  }

  group('QuizSessionService.prepareChallengeQuestions', () {
    test('keeps ordered practice sessions in source order', () {
      final questions = [
        buildQuestion(id: 9, question: 'Question 9'),
        buildQuestion(id: 2, question: 'Question 2'),
        buildQuestion(id: 5, question: 'Question 5'),
      ];

      final prepared = QuizSessionService.prepareChallengeQuestions(
        questions: questions,
        practiceMode: true,
        shuffleQuestions: false,
      );

      expect(prepared.map((question) => question.id), orderedEquals([2, 5, 9]));
    });

    test('caps locked sessions to the requested question count', () {
      final questions = List<QuestionModel>.generate(
        6,
        (index) =>
            buildQuestion(id: index + 1, question: 'Question ${index + 1}'),
      );

      final prepared = QuizSessionService.prepareChallengeQuestions(
        questions: questions,
        practiceMode: false,
        shuffleQuestions: true,
        maxQuestionCount: 3,
        random: math.Random(7),
      );

      expect(prepared, hasLength(3));
    });
  });

  group('QuizSessionService.shouldRequireManualNextReview', () {
    test('requires manual next review after wrong graded answers', () {
      expect(
        QuizSessionService.shouldRequireManualNextReview(
          quizType: QuizType.multipleChoice,
          isCorrect: false,
        ),
        isTrue,
      );
      expect(
        QuizSessionService.shouldRequireManualNextReview(
          quizType: QuizType.evaluation,
          isCorrect: false,
        ),
        isTrue,
      );
    });

    test('does not require manual next for correct answers or flashcards', () {
      expect(
        QuizSessionService.shouldRequireManualNextReview(
          quizType: QuizType.multipleChoice,
          isCorrect: true,
        ),
        isFalse,
      );
      expect(
        QuizSessionService.shouldRequireManualNextReview(
          quizType: QuizType.flashcard,
          isCorrect: false,
        ),
        isFalse,
      );
    });
  });

  group('QuizSessionService.completionAction', () {
    test('unlocks immediately after a passing locked-app round', () {
      expect(
        QuizSessionService.completionAction(
          practiceMode: false,
          passed: true,
        ),
        QuizRoundCompletionAction.unlock,
      );
    });

    test('offers retry only after a failed locked-app round', () {
      expect(
        QuizSessionService.completionAction(
          practiceMode: false,
          passed: false,
        ),
        QuizRoundCompletionAction.offerRetry,
      );
    });

    test('keeps practice sessions on the practice-results path', () {
      expect(
        QuizSessionService.completionAction(
          practiceMode: true,
          passed: true,
        ),
        QuizRoundCompletionAction.showPracticeResults,
      );
    });
  });
}
