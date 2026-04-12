import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generator_service.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';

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
      expect(questions.length, greaterThanOrEqualTo(2));
      expect(questions.every((q) => q.options.length == 4), isTrue);
      expect(
        questions.every(
          (q) => q.correctIndex >= 0 && q.correctIndex < q.options.length,
        ),
        isTrue,
      );
      expect(questions.every((q) => q.sourceFile == 'sample.docx'), isTrue);

      final corpus = questions
          .expand((q) => [q.question, ...q.options])
          .join(' ')
          .toLowerCase();

      final hitCount = [
        corpus.contains('memory') ||
            corpus.contains('memroy') ||
            corpus.contains('retention'),
        corpus.contains('database') ||
            corpus.contains('databse') ||
            corpus.contains('algorithm') ||
            corpus.contains('algorithim'),
        corpus.contains('evaluation') ||
            corpus.contains('identify') ||
            corpus.contains('explanation'),
      ].where((hit) => hit).length;
      expect(hitCount, greaterThanOrEqualTo(1));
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

      expect(questions.length, greaterThanOrEqualTo(8));

      final corpus = questions
          .expand((q) => [q.question, ...q.options])
          .join(' ')
          .toLowerCase();

      final representedTopics = [
        corpus.contains('photosynthesis') || corpus.contains('cellular'),
        corpus.contains('osmosis') || corpus.contains('enzyme'),
        corpus.contains('ecosystem') ||
            corpus.contains('food') ||
            corpus.contains('species'),
      ].where((hit) => hit).length;
      expect(representedTopics, greaterThanOrEqualTo(2));
    });

    test(
      'offline structured extraction parses hyphen, bullet, and asterisk definitions',
      () {
        final service = QuizGeneratorService();
        final noteText = '''
Communication - it is about interacting with someone.
• Photosynthesis - converts light into chemical energy.
* Osmosis - movement of water across a semipermeable membrane.
Homeostasis - maintaining stable internal conditions.
''';

        final questions = service.generateQuestionsFromNote(
          noteId: 3,
          noteText: noteText,
          targetCount: 8,
          difficulty: 'medium',
          preferStructuredExtraction: true,
          preserveSourceWording: true,
          quizTypes: {
            QuizType.fillInTheBlanks,
            QuizType.multipleChoice,
            QuizType.flashcard,
          },
        );

        expect(questions, isNotEmpty);
        expect(
          questions.any(
            (q) => '${q.question} ${q.options.join(' ')}'
                .toLowerCase()
                .contains('communication'),
          ),
          isTrue,
        );
        expect(
          questions.any(
            (q) => '${q.question} ${q.options.join(' ')}'
                .toLowerCase()
                .contains('photosynthesis'),
          ),
          isTrue,
        );
        expect(
          questions.any(
            (q) => '${q.question} ${q.options.join(' ')}'
                .toLowerCase()
                .contains('osmosis'),
          ),
          isTrue,
        );
        expect(questions.every((q) => q.options.length == 4), isTrue);
      },
    );

    test(
      'offline difficulty changes structure without inventing new facts',
      () {
        final service = QuizGeneratorService();
        const noteText = '''
Mitosis - creates identical daughter cells for growth.
Meiosis - creates gametes with half the chromosome number.
Enzymes - lower activation energy in biochemical reactions.
Ecosystem - includes producers, consumers, and decomposers.
''';

        final easy = service.generateQuestionsFromNote(
          noteId: 4,
          noteText: noteText,
          targetCount: 6,
          difficulty: 'easy',
          preferStructuredExtraction: true,
          preserveSourceWording: true,
          quizTypes: {QuizType.multipleChoice},
        );
        final hard = service.generateQuestionsFromNote(
          noteId: 5,
          noteText: noteText,
          targetCount: 6,
          difficulty: 'hard',
          preferStructuredExtraction: true,
          preserveSourceWording: true,
          quizTypes: {QuizType.multipleChoice},
        );

        expect(easy, isNotEmpty);
        expect(hard, isNotEmpty);
        expect(
          easy.any(
            (q) =>
                q.question.contains('Which term means:') ||
                q.question.contains('Which term refers to:'),
          ),
          isTrue,
        );
        expect(
          hard.any(
            (q) =>
                q.question.contains('Which concept matches this meaning:') ||
                q.question.contains(
                  'Identify the term described by this meaning:',
                ),
          ),
          isTrue,
        );
        final corpus = [
          ...easy,
          ...hard,
        ].expand((q) => [q.question, ...q.options]).join(' ').toLowerCase();
        expect(corpus.contains('mitosis'), isTrue);
        expect(corpus.contains('meiosis'), isTrue);
        expect(corpus.contains('enzymes') || corpus.contains('enzyme'), isTrue);
        expect(corpus.contains('ecosystem'), isTrue);
      },
    );

    test(
      'offline generation uses expanded definition patterns without inventing meanings',
      () {
        final service = QuizGeneratorService();
        const noteText = '''
Encoding = process of turning ideas into symbols.
Channel refers to the medium used to carry the message.
Meaning of noise is interference during communication.
Context
the situation surrounding the message.
''';

        final questions = service.generateQuestionsFromNote(
          noteId: 44,
          noteText: noteText,
          targetCount: 6,
          difficulty: 'medium',
          preferStructuredExtraction: true,
          preserveSourceWording: true,
          quizTypes: {
            QuizType.identification,
            QuizType.fillInTheBlanks,
            QuizType.flashcard,
          },
        );

        final corpus = questions
            .expand((q) => [q.question, ...q.options])
            .join(' ')
            .toLowerCase();
        expect(corpus, contains('encoding'));
        expect(corpus, contains('channel'));
        expect(corpus, contains('noise'));
        expect(corpus, contains('context'));
        expect(corpus, isNot(contains('unrelated')));
      },
    );

    test(
      'preserves offline quiz type payloads for flashcard and multiple response',
      () {
        final service = QuizGeneratorService();
        const noteText = '''
Elements of communication
- Sender
- Receiver
- Message
- Feedback

Barriers to communication
- Noise
- Delay

Communication - process of sharing information.
''';

        final questions = service.generateQuestionsFromNote(
          noteId: 6,
          noteText: noteText,
          targetCount: 6,
          perTypeTargetCounts: const {
            QuizType.flashcard: 2,
            QuizType.multipleResponse: 2,
          },
          difficulty: 'medium',
          preferStructuredExtraction: true,
          preserveSourceWording: true,
          quizTypes: {QuizType.flashcard, QuizType.multipleResponse},
        );

        final flashcard = questions.firstWhere(
          (q) => q.questionTypeId == QuizType.flashcard.id,
        );
        expect(flashcard.flashcardFront, isNotEmpty);
        expect(flashcard.flashcardBack, isNotEmpty);

        final multipleResponse = questions.firstWhere(
          (q) => q.questionTypeId == QuizType.multipleResponse.id,
        );
        expect(multipleResponse.correctIndices.length, greaterThanOrEqualTo(2));
        expect(
          multipleResponse.correctIndices.every(
            (index) => index >= 0 && index < multipleResponse.options.length,
          ),
          isTrue,
        );
      },
    );

    test(
      'keeps generated questions tied to structured source topics instead of unrelated noise',
      () {
        final service = QuizGeneratorService();
        const noteText = '''
Elements of Communication
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Feedback - response sent back to the speaker

@@ 11 xqz
''';

        final questions = service.generateQuestionsFromNote(
          noteId: 7,
          noteText: noteText,
          targetCount: 6,
          difficulty: 'medium',
          preferStructuredExtraction: true,
          preserveSourceWording: true,
          quizTypes: {QuizType.identification, QuizType.multipleChoice},
        );

        expect(questions, isNotEmpty);
        final corpus = questions
            .expand((q) => [q.question, ...q.options])
            .join(' ')
            .toLowerCase();
        expect(corpus, contains('sender'));
        expect(corpus, contains('receiver'));
        expect(corpus, isNot(contains('xqz')));
      },
    );

    test('uses edited preview candidates when preview overrides exist', () {
      final service = QuizGeneratorService();
      final editedCandidate = SmartQuizCandidate(
        id: 'edited-1',
        question: 'Which city serves as the capital of Japan?',
        options: ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
        correctIndex: 1,
        difficulty: 'medium',
        questionTypeId: 'multiple_choice',
        confidence: 0.93,
        traceability: QuizSourceTraceModel(
          sourceRaw: 'Tokyo is the capital of Japan.',
          parsedItemId: 'item-1',
          sourceIndex: 0,
          parserType: 'factual_statement',
          confidenceScore: 0.93,
        ),
      );

      final preview = SmartQuizPreview(
        fingerprint: 'preview-edited',
        rawText: 'Tokyo is the capital of Japan.',
        normalizedText: 'Tokyo is the capital of Japan.',
        items: [
          ParsedContentItem(
            id: 'item-1',
            type: ParsedContentType.factualStatement,
            title: 'Tokyo',
            content: 'Tokyo is the capital of Japan.',
            raw: 'Tokyo is the capital of Japan.',
            sourceIndex: 0,
            confidence: 0.93,
          ),
        ],
        groups: [],
        estimatedQuestionCount: 1,
        averageConfidence: 0.93,
        metadata: {
          QuizGeneratorService.previewCandidateOverrideKey: [
            editedCandidate
                .copyWith(metadata: const {'preview_edited': true})
                .toMap(),
          ],
        },
      );

      final result = service.generateFromPreview(
        noteId: 88,
        noteText: preview.rawText,
        preview: preview,
        targetCount: 1,
        quizTypes: const {QuizType.multipleChoice},
        perTypeTargetCounts: const {QuizType.multipleChoice: 1},
        difficulty: 'medium',
      );

      expect(result.candidates, hasLength(1));
      expect(result.candidates.single.question, editedCandidate.question);
      expect(result.candidates.single.metadata['preview_edited'], equals(true));
    });
  });
}
