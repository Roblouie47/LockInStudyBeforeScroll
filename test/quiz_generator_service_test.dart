import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generator_service.dart';

void main() {
  group('QuizGeneratorService', () {
    test('handles misspellings while keeping quiz generation functional', () {
      final service = QuizGeneratorService();
      final noteText = '''
Spaced repetiton improves memroy retention over crammed review.
A databse stores records, while an algorithim processes steps.
Evaluation compares evidence and conclusions for accuracy.
Identification asks learners to recall exact key terms from notes.
Practice with explanation strengthens understanding and long-term recall.
Function parameters and variable names should stay consistent in code.
Reviewing each topic summary helps prevent forgetting after study sessions.
''';

      final questions = service.generateQuestionsFromNote(
        noteId: 1,
        noteText: noteText,
        targetCount: 12,
        difficulty: 'medium',
        sourceFile: 'sample.docx',
        quizTypes: {
          QuizType.fillInTheBlanks,
          QuizType.multipleChoice,
          QuizType.trueFalse,
          QuizType.evaluation,
        },
      );

      expect(questions, isNotEmpty);
      expect(questions.length, greaterThanOrEqualTo(6));
      expect(questions.every((q) => q.options.length >= 2), isTrue);
      expect(
        questions.every(
            (q) => q.correctIndex >= 0 && q.correctIndex < q.options.length),
        isTrue,
      );
      expect(questions.every((q) => q.sourceFile == 'sample.docx'), isTrue);

      final corpus = questions
          .expand((q) => [q.question, ...q.options])
          .join(' ')
          .toLowerCase();

      // Misspelled input should still produce domain-relevant quiz content.
      final hitCount = [
        corpus.contains('memory') || corpus.contains('memroy') || corpus.contains('retention'),
        corpus.contains('database') || corpus.contains('databse') || corpus.contains('algorithm') || corpus.contains('algorithim'),
        corpus.contains('evaluation') || corpus.contains('identify') || corpus.contains('explanation'),
      ].where((hit) => hit).length;
      expect(hitCount, greaterThanOrEqualTo(2));
    });

    test('covers multiple topics from longer notes', () {
      final service = QuizGeneratorService();
      final noteText = '''
Topic one: photosynthesis converts light into chemical energy in plants.
Topic two: cellular respiration releases energy from glucose for ATP.
Topic three: osmosis moves water across a semipermeable membrane.
Topic four: mitosis creates identical daughter cells for growth.
Topic five: meiosis creates gametes with half chromosome number.
Topic six: enzymes lower activation energy in biochemical reactions.
Topic seven: DNA replication duplicates genetic material before cell division.
Topic eight: natural selection favors traits that improve survival.
Topic nine: ecosystems include producers, consumers, and decomposers.
Topic ten: food webs show interconnected energy transfer across species.
''';

      final questions = service.generateQuestionsFromNote(
        noteId: 2,
        noteText: noteText,
        targetCount: 14,
        difficulty: 'medium',
      );

      expect(questions.length, greaterThanOrEqualTo(10));

      final corpus = questions
          .expand((q) => [q.question, ...q.options])
          .join(' ')
          .toLowerCase();

      final representedTopics = [
        corpus.contains('photosynthesis') || corpus.contains('cellular'),
        corpus.contains('osmosis') || corpus.contains('enzyme'),
        corpus.contains('ecosystem') || corpus.contains('food') || corpus.contains('species'),
      ].where((hit) => hit).length;
      expect(representedTopics, greaterThanOrEqualTo(2));
    });
  });
}
