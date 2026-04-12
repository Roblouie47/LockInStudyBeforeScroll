import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_session_service.dart';

void main() {
  QuestionModel buildQuestion({
    required int id,
    required String question,
    QuizType type = QuizType.multipleChoice,
  }) {
    return QuestionModel(
      id: id,
      noteId: 1,
      question: question,
      options: const ['A', 'B', 'C', 'D'],
      correctIndex: 0,
      difficulty: 'medium',
      sourceFile: 'lesson.pdf',
      questionTypeId: type.id,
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

    test('caps practice sessions to the selected item count', () {
      final questions = List<QuestionModel>.generate(
        8,
        (index) =>
            buildQuestion(id: index + 1, question: 'Question ${index + 1}'),
      );

      final prepared = QuizSessionService.prepareChallengeQuestions(
        questions: questions,
        practiceMode: true,
        shuffleQuestions: false,
        maxQuestionCount: 5,
      );

      expect(
        prepared.map((question) => question.id),
        orderedEquals([1, 2, 3, 4, 5]),
      );
    });

    test('deduplicates equivalent questions before preparing queue', () {
      final questions = [
        buildQuestion(id: 1, question: 'What is ATP?'),
        buildQuestion(id: 2, question: 'What is ATP?'),
      ];

      final prepared = QuizSessionService.prepareChallengeQuestions(
        questions: questions,
        practiceMode: true,
        shuffleQuestions: false,
      );

      expect(prepared, hasLength(1));
    });

    test('respects exact per-type practice counts', () {
      final questions = [
        buildQuestion(
          id: 1,
          question: 'Identification 1',
          type: QuizType.identification,
        ),
        buildQuestion(
          id: 2,
          question: 'Identification 2',
          type: QuizType.identification,
        ),
        buildQuestion(
          id: 3,
          question: 'Identification 3',
          type: QuizType.identification,
        ),
        buildQuestion(
          id: 4,
          question: 'True/False 1',
          type: QuizType.trueFalse,
        ),
        buildQuestion(
          id: 5,
          question: 'True/False 2',
          type: QuizType.trueFalse,
        ),
      ];

      final prepared = QuizSessionService.preparePracticeQuestionsForTypeCounts(
        questions: questions,
        questionCountByType: const {
          QuizType.identification: 2,
          QuizType.trueFalse: 1,
        },
        shuffleQuestions: true,
        random: math.Random(7),
      );

      expect(prepared, hasLength(3));
      expect(
        prepared.where(
          (question) => inferQuizType(question) == QuizType.identification,
        ),
        hasLength(2),
      );
      expect(
        prepared.where(
          (question) => inferQuizType(question) == QuizType.trueFalse,
        ),
        hasLength(1),
      );
    });

    test('shuffled per-type practice selection scrambles session order', () {
      final questions = List<QuestionModel>.generate(
        6,
        (index) => buildQuestion(
          id: index + 1,
          question: 'Question ${index + 1}',
          type: index < 3 ? QuizType.identification : QuizType.multipleChoice,
        ),
      );

      final first = QuizSessionService.preparePracticeQuestionsForTypeCounts(
        questions: questions,
        questionCountByType: const {
          QuizType.identification: 2,
          QuizType.multipleChoice: 2,
        },
        shuffleQuestions: true,
        random: math.Random(3),
      );
      final second = QuizSessionService.preparePracticeQuestionsForTypeCounts(
        questions: questions,
        questionCountByType: const {
          QuizType.identification: 2,
          QuizType.multipleChoice: 2,
        },
        shuffleQuestions: true,
        random: math.Random(9),
      );

      expect(
        first.map((question) => question.id).toList(),
        isNot(equals(second.map((question) => question.id).toList())),
      );
    });

    test('shuffled per-type practice selection keeps membership stable', () {
      final questions = List<QuestionModel>.generate(
        6,
        (index) => buildQuestion(
          id: index + 1,
          question: 'Question ${index + 1}',
          type: index < 3 ? QuizType.identification : QuizType.multipleChoice,
        ),
      );

      final first = QuizSessionService.preparePracticeQuestionsForTypeCounts(
        questions: questions,
        questionCountByType: const {
          QuizType.identification: 2,
          QuizType.multipleChoice: 2,
        },
        shuffleQuestions: true,
        random: math.Random(3),
      );
      final second = QuizSessionService.preparePracticeQuestionsForTypeCounts(
        questions: questions,
        questionCountByType: const {
          QuizType.identification: 2,
          QuizType.multipleChoice: 2,
        },
        shuffleQuestions: true,
        random: math.Random(9),
      );

      final firstIds = first.map((question) => question.id).whereType<int>().toList()
        ..sort();
      final secondIds = second
          .map((question) => question.id)
          .whereType<int>()
          .toList()
        ..sort();

      expect(firstIds, orderedEquals(secondIds));
      expect(firstIds, orderedEquals([1, 2, 4, 5]));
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

  group('QuizSessionService.shouldUnlockImmediately', () {
    test('unlocks immediately when a single required answer is correct', () {
      expect(
        QuizSessionService.shouldUnlockImmediately(
          practiceMode: false,
          nextCorrectCount: 1,
          requiredCorrectAnswers: 1,
        ),
        isTrue,
      );
    });

    test('unlocks once the required correct count is reached', () {
      expect(
        QuizSessionService.shouldUnlockImmediately(
          practiceMode: false,
          nextCorrectCount: 3,
          requiredCorrectAnswers: 3,
        ),
        isTrue,
      );
    });

    test(
      'does not unlock early during practice or before the target count',
      () {
        expect(
          QuizSessionService.shouldUnlockImmediately(
            practiceMode: true,
            nextCorrectCount: 3,
            requiredCorrectAnswers: 3,
          ),
          isFalse,
        );
        expect(
          QuizSessionService.shouldUnlockImmediately(
            practiceMode: false,
            nextCorrectCount: 2,
            requiredCorrectAnswers: 3,
          ),
          isFalse,
        );
      },
    );
  });

  group('QuizSessionService.completionAction', () {
    test('unlocks immediately after a passing locked-app round', () {
      expect(
        QuizSessionService.completionAction(practiceMode: false, passed: true),
        QuizRoundCompletionAction.unlock,
      );
    });

    test('offers retry only after a failed locked-app round', () {
      expect(
        QuizSessionService.completionAction(practiceMode: false, passed: false),
        QuizRoundCompletionAction.offerRetry,
      );
    });

    test('keeps practice sessions on the practice-results path', () {
      expect(
        QuizSessionService.completionAction(practiceMode: true, passed: true),
        QuizRoundCompletionAction.showPracticeResults,
      );
    });
  });

  group('Practice progress helpers', () {
    test('keep wrong-attempt history even after a later correct retry', () {
      var progress = QuizSessionService.recordPracticeAttempt(isCorrect: false);
      progress = QuizSessionService.recordPracticeAttempt(
        previous: progress,
        isCorrect: true,
      );

      expect(progress.completed, isTrue);
      expect(progress.wrongAttempts, 1);
      expect(progress.correctAttempts, 1);
      expect(progress.firstAttemptCorrect, isFalse);
      expect(progress.wasRetried, isTrue);
    });

    test(
      'continue picks only unanswered items and retry picks only wrong items',
      () {
        final q1 = buildQuestion(id: 1, question: 'Question 1');
        final q2 = buildQuestion(id: 2, question: 'Question 2');
        final q3 = buildQuestion(id: 3, question: 'Question 3');
        final sessionQuestions = [q1, q2, q3];

        final q1Key = QuizSessionService.sessionQuestionKey(q1);
        final q2Key = QuizSessionService.sessionQuestionKey(q2);

        final progress = <String, PracticeQuizQuestionProgress>{
          q1Key: QuizSessionService.recordPracticeAttempt(isCorrect: true),
          q2Key: QuizSessionService.recordPracticeAttempt(isCorrect: false),
        };

        final unanswered =
            QuizSessionService.preparePracticeContinuationQuestions(
              sessionQuestions: sessionQuestions,
              progressByQuestionKey: progress,
              questionKeyFor: QuizSessionService.sessionQuestionKey,
              retryWrongOnly: false,
              shuffleQuestions: false,
            );
        final wrongOnly =
            QuizSessionService.preparePracticeContinuationQuestions(
              sessionQuestions: sessionQuestions,
              progressByQuestionKey: progress,
              questionKeyFor: QuizSessionService.sessionQuestionKey,
              retryWrongOnly: true,
              shuffleQuestions: false,
            );

        expect(unanswered.map((question) => question.id), orderedEquals([3]));
        expect(wrongOnly.map((question) => question.id), orderedEquals([2]));
      },
    );

    test(
      'summarizes first-try correct answers and wrong attempts separately',
      () {
        final questions = [
          buildQuestion(id: 1, question: 'Question 1'),
          buildQuestion(id: 2, question: 'Question 2'),
          buildQuestion(id: 3, question: 'Question 3'),
        ];
        final progress = <String, PracticeQuizQuestionProgress>{
          QuizSessionService.sessionQuestionKey(questions[0]):
              QuizSessionService.recordPracticeAttempt(isCorrect: true),
          QuizSessionService.sessionQuestionKey(
            questions[1],
          ): QuizSessionService.recordPracticeAttempt(
            isCorrect: false,
          ).recordAttempt(true),
        };

        final summary = QuizSessionService.summarizePracticeProgress(
          sessionQuestions: questions,
          progressByQuestionKey: progress,
          questionKeyFor: QuizSessionService.sessionQuestionKey,
          quizTypeFor: (_) => QuizType.multipleChoice,
        );

        expect(summary.totalItems, 3);
        expect(summary.answeredItems, 2);
        expect(summary.completedItems, 2);
        expect(summary.firstTryCorrect, 1);
        expect(summary.wrongAttempts, 1);
        expect(summary.pendingWrongItems, 0);
        expect(summary.remainingUnansweredItems, 1);
      },
    );

    test('continuation ignores duplicate equivalents in session queue', () {
      final q1 = buildQuestion(id: 1, question: 'Question 1');
      final q1Duplicate = buildQuestion(id: 2, question: 'Question 1');
      final q2 = buildQuestion(id: 3, question: 'Question 2');
      final sessionQuestions = [q1, q1Duplicate, q2];

      final progress = <String, PracticeQuizQuestionProgress>{
        QuizSessionService.sessionQuestionKey(q1):
            QuizSessionService.recordPracticeAttempt(isCorrect: true),
      };

      final unanswered =
          QuizSessionService.preparePracticeContinuationQuestions(
            sessionQuestions: sessionQuestions,
            progressByQuestionKey: progress,
            questionKeyFor: QuizSessionService.sessionQuestionKey,
            retryWrongOnly: false,
            shuffleQuestions: false,
          );

      expect(unanswered.map((question) => question.id), orderedEquals([3]));
    });
  });
}
