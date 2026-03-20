import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/scoped_quiz_selection_service.dart';

void main() {
  group('ScopedQuizSelectionService', () {
    test(
      'keeps dedicated quiz selection inside the assigned type and source scope',
      () {
        final questions = [
          QuestionModel(
            id: 1,
            noteId: 1,
            question: 'Identify the term described by the definition.',
            options: const ['Communication', 'Noise', 'Feedback', 'Sender'],
            correctIndex: 0,
            difficulty: 'easy',
            sourceFile: 'assigned.docx',
            questionTypeId: QuizType.identification.id,
          ),
          QuestionModel(
            id: 2,
            noteId: 1,
            question: 'Which statement is most accurate?',
            options: const ['A', 'B', 'C', 'D'],
            correctIndex: 1,
            difficulty: 'hard',
            sourceFile: 'assigned.docx',
            questionTypeId: QuizType.evaluation.id,
          ),
        ];

        final result = ScopedQuizSelectionService.selectQuestions(
          candidates: questions,
          selectedQuizTypes: {QuizType.identification},
          preferredDifficulty: 'medium',
          enforceQuizTypes: true,
        );

        expect(result.questions, hasLength(1));
        expect(result.questions.single.id, 1);
        expect(result.usedQuizTypeFallback, isFalse);
        expect(result.usedDifficultyFallback, isTrue);
        expect(result.appliedDifficulty, 'easy');
      },
    );

    test(
      'falls back to available questions for normal scoped practice when stale type filters mismatch',
      () {
        final questions = [
          QuestionModel(
            id: 11,
            noteId: 2,
            question: 'Flashcard: Communication',
            options: const [
              'process of sharing information',
              'answer b',
              'answer c',
              'answer d',
            ],
            correctIndex: 0,
            difficulty: 'exact',
            sourceFile: 'reviewer.pdf',
            questionTypeId: QuizType.flashcard.id,
          ),
        ];

        final result = ScopedQuizSelectionService.selectQuestions(
          candidates: questions,
          selectedQuizTypes: {QuizType.multipleChoice},
          preferredDifficulty: 'medium',
          enforceQuizTypes: false,
        );

        expect(result.questions, hasLength(1));
        expect(result.questions.single.id, 11);
        expect(result.usedQuizTypeFallback, isTrue);
        expect(result.usedDifficultyFallback, isTrue);
        expect(result.appliedQuizTypes, contains(QuizType.flashcard));
        expect(result.appliedDifficulty, 'exact');
      },
    );

    test('deduplicates scoped batches by question id', () {
      final question = QuestionModel(
        id: 7,
        noteId: 3,
        question: 'What is noise?',
        options: const ['A', 'B', 'C', 'D'],
        correctIndex: 0,
        difficulty: 'medium',
        sourceFile: 'communication.pptx',
        questionTypeId: QuizType.identification.id,
      );

      final merged = ScopedQuizSelectionService.mergeScopedQuestions([
        [question],
        [question],
      ]);

      expect(merged, hasLength(1));
    });
  });
}
