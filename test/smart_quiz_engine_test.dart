import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_engine.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';

void main() {
  group('SmartQuizEngine', () {
    final engine = SmartQuizEngine();

    test('parses structured offline content without skipping key formats', () {
      final preview = engine.buildPreviewSync(
        sourceText: '''
Communication - process of sharing information
Noise: anything that disrupts the message
• Feedback - the response to a message
Types of Communication
• Verbal
• Nonverbal
Elements of communication:
1. Sender
2. Receiver
What is communication? It is the process of sharing information.
Verbal communication uses words, while nonverbal communication uses gestures.
Example of nonverbal communication: hand gestures
''',
        quizTypes: allQuizTypes(),
        targetCount: 12,
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      final counts = preview.typeCounts;
      expect(
        (counts[ParsedContentType.termDefinition.id] ?? 0) +
            (counts[ParsedContentType.bulletTermDefinition.id] ?? 0),
        greaterThanOrEqualTo(3),
      );
      expect(
        counts[ParsedContentType.questionAnswer.id] ?? 0,
        greaterThanOrEqualTo(1),
      );
      expect(
        counts[ParsedContentType.compareContrast.id] ?? 0,
        greaterThanOrEqualTo(1),
      );
      expect(
        counts[ParsedContentType.exampleBased.id] ?? 0,
        greaterThanOrEqualTo(1),
      );
      expect(preview.groups, isNotEmpty);
      expect(preview.estimatedQuestionCount, greaterThan(0));
    });

    test('keeps traceability and builds topic-aligned matching questions', () {
      const source = '''
Elements of communication
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Feedback - response sent back to the speaker
Noise - anything that disrupts the message
''';

      final preview = engine.buildPreviewSync(
        sourceText: source,
        quizTypes: {QuizType.matching, QuizType.multipleChoice},
        targetCount: 6,
        difficulty: 'hard',
        preserveSourceWording: true,
      );

      final result = engine.generate(
        preview: preview,
        config: const SmartQuizGenerationConfig(
          noteId: 1,
          sourceText: source,
          targetCount: 6,
          quizTypes: {QuizType.matching, QuizType.multipleChoice},
          perTypeTargetCounts: {
            QuizType.matching: 2,
            QuizType.multipleChoice: 4,
          },
          difficulty: 'hard',
          sourceFile: 'communication.txt',
          preserveSourceWording: true,
        ),
      );

      expect(result.candidates, isNotEmpty);
      expect(
        result.candidates.every(
          (candidate) =>
              candidate.traceability.sourceRaw.trim().isNotEmpty &&
              candidate.traceability.parsedItemId.trim().isNotEmpty &&
              candidate.traceability.parserType.trim().isNotEmpty,
        ),
        isTrue,
      );
      expect(
        result.candidates.any(
          (candidate) => candidate.questionTypeId == QuizType.matching.id,
        ),
        isTrue,
      );

      final matching = result.candidates.firstWhere(
        (candidate) => candidate.questionTypeId == QuizType.matching.id,
      );
      expect(matching.options.length, 4);
      final pairs = matching.answerPayload['matching_pairs'] as List;
      expect(
        pairs.any(
          (pair) => '${(pair as Map)['left']}'.toLowerCase().contains('sender'),
        ),
        isTrue,
      );
    });

    test('difficulty modes change direction without inventing facts', () {
      const source = '''
Mitosis - creates identical daughter cells for growth
Meiosis - creates gametes with half the chromosome number
Enzymes - lower activation energy in biochemical reactions
Ecosystem - includes producers, consumers, and decomposers
''';

      final preview = engine.buildPreviewSync(
        sourceText: source,
        quizTypes: {QuizType.multipleChoice, QuizType.identification},
        targetCount: 6,
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      final exact = engine.generate(
        preview: preview,
        config: const SmartQuizGenerationConfig(
          noteId: 2,
          sourceText: source,
          targetCount: 4,
          quizTypes: {QuizType.identification},
          perTypeTargetCounts: {QuizType.identification: 4},
          difficulty: 'exact',
          sourceFile: null,
          preserveSourceWording: true,
        ),
      );
      final easy = engine.generate(
        preview: preview,
        config: const SmartQuizGenerationConfig(
          noteId: 3,
          sourceText: source,
          targetCount: 4,
          quizTypes: {QuizType.multipleChoice},
          perTypeTargetCounts: {QuizType.multipleChoice: 4},
          difficulty: 'easy',
          sourceFile: null,
          preserveSourceWording: true,
        ),
      );
      final hard = engine.generate(
        preview: preview,
        config: const SmartQuizGenerationConfig(
          noteId: 4,
          sourceText: source,
          targetCount: 4,
          quizTypes: {QuizType.multipleChoice, QuizType.identification},
          perTypeTargetCounts: {
            QuizType.multipleChoice: 2,
            QuizType.identification: 2,
          },
          difficulty: 'hard',
          sourceFile: null,
          preserveSourceWording: true,
        ),
      );

      expect(
        exact.candidates.any(
          (candidate) => candidate.question.contains('Which term means:'),
        ),
        isTrue,
      );
      expect(
        easy.candidates.any(
          (candidate) => candidate.question.contains('What does "'),
        ),
        isTrue,
      );
      expect(
        hard.candidates.any(
          (candidate) =>
              candidate.question.contains(
                'Which concept matches this meaning:',
              ) ||
              candidate.question.contains(
                'Identify the term described by this meaning:',
              ),
        ),
        isTrue,
      );

      final corpus =
          [...exact.candidates, ...easy.candidates, ...hard.candidates]
              .expand((candidate) => [candidate.question, ...candidate.options])
              .join(' ')
              .toLowerCase();
      expect(corpus.contains('mitosis'), isTrue);
      expect(corpus.contains('meiosis'), isTrue);
      expect(corpus.contains('enzymes') || corpus.contains('enzyme'), isTrue);
    });

    test(
      'avoids unsafe true false generation when no safe false variant exists',
      () {
        const source = 'Photosynthesis - converts light into chemical energy';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.trueFalse},
          targetCount: 2,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 5,
            sourceText: source,
            targetCount: 2,
            quizTypes: {QuizType.trueFalse},
            perTypeTargetCounts: {QuizType.trueFalse: 2},
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        expect(
          result.candidates.any(
            (candidate) => candidate.questionTypeId == QuizType.trueFalse.id,
          ),
          isFalse,
        );
        expect(result.usedFallbackCount, greaterThanOrEqualTo(1));
      },
    );

    test('builds flashcard payloads and multiple response payloads safely', () {
      const source = '''
Elements of communication
- Sender
- Receiver
- Message
- Feedback

Barriers to communication
- Noise
- Delay

Communication - process of sharing information
''';

      final preview = engine.buildPreviewSync(
        sourceText: source,
        quizTypes: {QuizType.flashcard, QuizType.multipleResponse},
        targetCount: 4,
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      final result = engine.generate(
        preview: preview,
        config: const SmartQuizGenerationConfig(
          noteId: 7,
          sourceText: source,
          targetCount: 4,
          quizTypes: {QuizType.flashcard, QuizType.multipleResponse},
          perTypeTargetCounts: {
            QuizType.flashcard: 2,
            QuizType.multipleResponse: 2,
          },
          difficulty: 'medium',
          sourceFile: 'communication.txt',
          preserveSourceWording: true,
        ),
      );

      final flashcard = result.candidates.firstWhere(
        (candidate) => candidate.questionTypeId == QuizType.flashcard.id,
      );
      expect(flashcard.answerPayload['flashcard_front'], isA<String>());
      expect(flashcard.answerPayload['flashcard_back'], isA<String>());

      final multipleResponse = result.candidates.firstWhere(
        (candidate) => candidate.questionTypeId == QuizType.multipleResponse.id,
      );
      final indices =
          (multipleResponse.answerPayload['correct_indices'] as List)
              .cast<int>();
      expect(indices.length, greaterThanOrEqualTo(2));
      expect(
        indices.every(
          (index) => index >= 0 && index < multipleResponse.options.length,
        ),
        isTrue,
      );
      expect(
        multipleResponse.options.join(' ').toLowerCase(),
        contains('sender'),
      );
    });

    test('respects corrected preview data during final generation', () {
      const source = '''
Communication - process of sharing information
Noise - anything that disrupts the message
Feedback - the response to a message
Context - the situation around the message
''';

      final preview = engine.buildPreviewSync(
        sourceText: source,
        quizTypes: {QuizType.multipleChoice, QuizType.identification},
        targetCount: 2,
        difficulty: 'easy',
        preserveSourceWording: true,
      );

      final editedItem = preview.items.firstWhere(
        (item) => item.isStructuredDefinition,
      );
      final editedPreview = preview.copyWith(
        items: preview.items
            .map(
              (item) => item.id == editedItem.id
                  ? item.copyWith(
                      title: 'Human communication',
                      metadata: {
                        ...item.metadata,
                        'term': 'Human communication',
                        'definition': item.content,
                        'primary_term': 'Human communication',
                      },
                    )
                  : item,
            )
            .toList(growable: false),
      );

      final result = engine.generate(
        preview: editedPreview,
        config: const SmartQuizGenerationConfig(
          noteId: 6,
          sourceText: source,
          targetCount: 2,
          quizTypes: {QuizType.multipleChoice, QuizType.identification},
          perTypeTargetCounts: {
            QuizType.multipleChoice: 1,
            QuizType.identification: 1,
          },
          difficulty: 'easy',
          sourceFile: null,
          preserveSourceWording: true,
        ),
      );

      expect(
        result.candidates.any(
          (candidate) =>
              candidate.question.contains('Human communication') ||
              candidate.options.any(
                (option) => option.contains('Human communication'),
              ),
        ),
        isTrue,
      );
    });

    test('merges wrapped definitions and keeps grouped sections intact', () {
      final preview = engine.buildPreviewSync(
        sourceText: '''
Elements of Communication
Sender - source of the
message
Receiver - person who gets the
message
Feedback - response sent by the
receiver
''',
        quizTypes: {QuizType.identification, QuizType.multipleChoice},
        targetCount: 6,
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      expect(
        preview.items.where((item) => item.isStructuredDefinition).length,
        greaterThanOrEqualTo(3),
      );
      expect(
        preview.groups.any(
          (group) =>
              group.title.toLowerCase().contains('elements of communication'),
        ),
        isTrue,
      );
      final sender = preview.items.firstWhere(
        (item) => item.displayTitle.toLowerCase() == 'sender',
      );
      expect(
        sender.displayContent.toLowerCase(),
        contains('source of the message'),
      );
    });

    test(
      'detects expanded definition patterns and adjacent term-definition lines safely',
      () {
        final preview = engine.buildPreviewSync(
          sourceText: '''
Encoding = process of turning ideas into symbols
Channel refers to the medium used to send a message
Meaning of noise is interference during communication
Feedback is the response to a message
Context
the situation surrounding a message
• Message
information being communicated
1. Receiver
person who gets the message
Noise (anything that disrupts the message)
What is sender?
The source of the message.
''',
          quizTypes: {QuizType.identification, QuizType.fillInTheBlanks},
          targetCount: 10,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final terms = preview.items
            .where(
              (item) =>
                  item.isStructuredDefinition ||
                  item.type == ParsedContentType.questionAnswer,
            )
            .map((item) => item.displayTitle.toLowerCase())
            .toSet();

        expect(terms, contains('encoding'));
        expect(terms, contains('channel'));
        expect(terms, contains('noise'));
        expect(terms, contains('feedback'));
        expect(terms, contains('context'));
        expect(terms, contains('message'));
        expect(terms, contains('receiver'));

        final qa = preview.items.firstWhere(
          (item) => item.type == ParsedContentType.questionAnswer,
        );
        expect(qa.displayTitle.toLowerCase(), contains('sender'));
        expect(
          qa.displayContent.toLowerCase(),
          contains('source of the message'),
        );
      },
    );

    test(
      'keeps distractors inside the same topic when a related group exists',
      () {
        const source = '''
Elements of Communication
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Feedback - response sent back to the speaker

Biology Terms
Photosynthesis - converts light into chemical energy
Mitosis - creates identical daughter cells
Osmosis - movement of water across a membrane
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.identification},
          targetCount: 8,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 9,
            sourceText: source,
            targetCount: 8,
            quizTypes: {QuizType.identification},
            perTypeTargetCounts: {QuizType.identification: 8},
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final senderQuestion = result.candidates.firstWhere(
          (candidate) => candidate.traceability.sourceRaw
              .toLowerCase()
              .contains('sender -'),
        );
        final optionCorpus = senderQuestion.options.join(' ').toLowerCase();
        expect(optionCorpus, contains('receiver'));
        expect(optionCorpus, contains('message'));
        expect(optionCorpus, isNot(contains('photosynthesis')));
        expect(optionCorpus, isNot(contains('mitosis')));
        expect(optionCorpus, isNot(contains('osmosis')));
      },
    );

    test(
      'filters malformed OCR-like fragments and generates from clear lines only',
      () {
        const source = '''
S3nd3r ##%% m3ss@g3
Noise - anything that disrupts the message
xqz // 11 77 @@
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.identification, QuizType.multipleChoice},
          targetCount: 4,
          difficulty: 'medium',
          preserveSourceWording: true,
        );
        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 10,
            sourceText: source,
            targetCount: 4,
            quizTypes: {QuizType.identification, QuizType.multipleChoice},
            perTypeTargetCounts: {
              QuizType.identification: 2,
              QuizType.multipleChoice: 2,
            },
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final corpus = result.candidates
            .expand((candidate) => [candidate.question, ...candidate.options])
            .join(' ')
            .toLowerCase();
        expect(corpus, contains('noise'));
        expect(corpus, isNot(contains('xqz')));
        expect(corpus, isNot(contains('##%%')));
      },
    );
  });
}
