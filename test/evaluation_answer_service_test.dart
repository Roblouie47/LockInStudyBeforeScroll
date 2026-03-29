import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/evaluation_answer_service.dart';

void main() {
  group('EvaluationAnswerService', () {
    test('accepts close answers that cover the core concept and key points', () {
      final score = EvaluationAnswerService.scoreEvaluationAnswer(
        response:
            'Plants use light energy to make food from carbon dioxide and water.',
        referenceAnswer:
            'Photosynthesis is the process of using light energy to make food from carbon dioxide and water.',
        expectedKeywords: const [
          'photosynthesis',
          'light energy',
          'make food',
          'carbon dioxide',
          'water',
        ],
      );

      expect(score.isCorrect, isTrue);
      expect(score.matchedKeywords, isNotEmpty);
    });

    test(
      'accepts concise evaluation answers when they include the important key points',
      () {
        final score = EvaluationAnswerService.scoreEvaluationAnswer(
          response: 'Feedback helps the speaker adjust the message clearly.',
          referenceAnswer:
              'Feedback helps the speaker adjust the message for better understanding.',
          expectedKeywords: const [
            'feedback',
            'speaker',
            'adjust',
            'message',
            'understanding',
          ],
        );

        expect(score.isCorrect, isTrue);
        expect(score.matchedKeywords, containsAll(['feedback', 'speaker']));
      },
    );

    test('rejects vague evaluation answers that miss the lesson details', () {
      final score = EvaluationAnswerService.scoreEvaluationAnswer(
        response: 'It is important.',
        referenceAnswer:
            'Feedback helps the speaker adjust the message for better understanding.',
        expectedKeywords: const [
          'feedback',
          'speaker',
          'adjust',
          'message',
          'understanding',
        ],
      );

      expect(score.isCorrect, isFalse);
    });
  });
}
