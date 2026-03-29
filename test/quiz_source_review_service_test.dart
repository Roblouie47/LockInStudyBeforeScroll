import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_source_review_service.dart';

void main() {
  StudyFileModel buildFile(int id, String name, String text) {
    return StudyFileModel(
      id: id,
      fileName: name,
      fileType: 'txt',
      extractedText: text,
      createdAt: DateTime(2026, 1, id),
    );
  }

  QuestionModel buildQuestion({
    required int id,
    required String question,
    required String sourceFile,
  }) {
    return QuestionModel(
      id: id,
      noteId: 1,
      question: question,
      options: const ['Tokyo', 'Seoul', 'Bangkok', 'Beijing'],
      correctIndex: 0,
      difficulty: 'medium',
      sourceFile: sourceFile,
      questionTypeId: QuizType.multipleChoice.id,
    );
  }

  group('QuizSourceReviewService.resolveLinkedFiles', () {
    test(
      'keeps the current question source first and filters unrelated files',
      () {
        final files = [
          buildFile(1, 'lesson-a.txt', 'Lesson A'),
          buildFile(2, 'lesson-b.txt', 'Lesson B'),
          buildFile(3, 'unrelated.txt', 'Other'),
        ];
        final questions = [
          buildQuestion(
            id: 1,
            question: 'What is the capital of Japan?',
            sourceFile: 'lesson-b.txt',
          ),
        ];

        final linked = QuizSourceReviewService.resolveLinkedFiles(
          availableFiles: files,
          challengeQuestions: questions,
          selectedSourceFile: 'lesson-a.txt',
          requestedSourceFiles: const ['lesson-a.txt', 'lesson-b.txt'],
          currentQuestionSourceFile: 'lesson-b.txt',
        );

        expect(linked.map((file) => file.fileName), [
          'lesson-b.txt',
          'lesson-a.txt',
        ]);
      },
    );
  });

  group('QuizSourceReviewService.extractRelevantBlocks', () {
    test(
      'finds the most relevant extracted text blocks for the current question',
      () {
        final text = '''
Communication
The process of sharing information.

Noise
Anything that disrupts the message.

Feedback
The response from the receiver.
''';

        final blocks = QuizSourceReviewService.extractRelevantBlocks(
          text: text,
          focusTokens: QuizSourceReviewService.buildFocusTokens(
            questionText:
                'Which term means anything that disrupts the message?',
            correctAnswer: 'Noise',
          ),
        );

        expect(blocks, isNotEmpty);
        expect(blocks.first.toLowerCase(), contains('noise'));
        expect(blocks.first.toLowerCase(), contains('disrupts the message'));
      },
    );

    test(
      'keeps helpful source focused on the current question instead of unrelated sections',
      () {
        final text = '''
Communication
The process of sharing information.

Noise
Anything that disrupts the message.

Feedback
The response from the receiver.
''';

        final blocks = QuizSourceReviewService.extractRelevantBlocks(
          text: text,
          focusTokens: QuizSourceReviewService.buildFocusTokens(
            questionText: 'Which term disrupts the message?',
            correctAnswer: 'Noise',
            sourceRaw: 'Anything that disrupts the message.',
          ),
          sourceRaw: 'Anything that disrupts the message.',
          maxBlocks: 2,
        );

        expect(blocks, isNotEmpty);
        expect(
          blocks.every(
            (block) =>
                block.toLowerCase().contains('noise') ||
                block.toLowerCase().contains('disrupts the message'),
          ),
          isTrue,
        );
        expect(blocks.join('\n').toLowerCase(), isNot(contains('feedback')));
      },
    );
  });
}
