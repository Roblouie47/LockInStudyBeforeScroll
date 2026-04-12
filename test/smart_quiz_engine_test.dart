import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_engine.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';

String _normalizedSmartText(String value) {
  return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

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
      expect(preview.records, isNotEmpty);
      expect(
        preview.records.any(
          (record) => record.type == StructuredRecordType.termDefinition,
        ),
        isTrue,
      );
      expect(preview.estimatedQuestionCount, greaterThan(0));
    });

    test('deduplicates structured records before generation', () {
      final preview = engine.buildPreviewSync(
        sourceText: '''
Sender - source of the message
Sender - source of the message
Receiver - gets the message
''',
        quizTypes: {QuizType.identification, QuizType.flashcard},
        targetCount: 6,
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      final definitionRecords = preview.records
          .where((record) => record.type == StructuredRecordType.termDefinition)
          .toList(growable: false);

      expect(definitionRecords.length, 2);
      expect(definitionRecords.map((record) => record.title).toSet(), {
        'Sender',
        'Receiver',
      });
    });

    test(
      'generates from structured records even when parsed items are absent',
      () {
        final preview = engine
            .buildPreviewSync(
              sourceText: 'Communication - process of sharing information',
              quizTypes: {QuizType.identification},
              targetCount: 2,
              difficulty: 'medium',
              preserveSourceWording: true,
            )
            .copyWith(items: const [], groups: const []);

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 99,
            sourceText: 'Communication - process of sharing information',
            targetCount: 2,
            quizTypes: {QuizType.identification},
            perTypeTargetCounts: {QuizType.identification: 2},
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        expect(result.candidates, isNotEmpty);
        expect(
          result.candidates.first.traceability.metadata['record_id'],
          isNotNull,
        );
        expect(
          result.candidates.first.traceability.metadata['record_type'],
          StructuredRecordType.termDefinition.id,
        );
      },
    );

    test(
      'estimates questions for clean factual content in multiple choice mode',
      () {
        final preview = engine.buildPreviewSync(
          sourceText: '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''',
          quizTypes: {QuizType.multipleChoice},
          targetCount: 10,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        expect(preview.estimatedQuestionCount, greaterThan(0));
      },
    );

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
      expect(matching.options.length, greaterThanOrEqualTo(3));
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
        easy.candidates.isNotEmpty &&
            easy.candidates.any(
              (candidate) =>
                  candidate.question != exact.candidates.first.question,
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
        reason: hard.candidates
            .map((candidate) => candidate.question)
            .join(' || '),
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
      'keeps true false available with safe true items when no false variant exists',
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
          result.candidates.where(
            (candidate) => candidate.questionTypeId == QuizType.trueFalse.id,
          ),
          isNotEmpty,
        );
        expect(
          result.candidates.every(
            (candidate) =>
                candidate.options.length == 2 &&
                candidate.options.contains('True') &&
                candidate.options.contains('False'),
          ),
          isTrue,
        );
        expect(
          result.candidates.any(
            (candidate) =>
                candidate.question.contains(
                  'Photosynthesis means converts light into chemical energy',
                ) ||
                candidate.question.contains(
                  'Photosynthesis - converts light into chemical energy',
                ),
          ),
          isTrue,
        );
      },
    );

    test(
      'balances true and false outputs and keeps transformed false metadata strong',
      () {
        const source = '''
      Cell membrane - controls what enters and leaves the cell
      Nucleus - stores DNA instructions
      Mitochondria - produce ATP for the cell
      Ribosome - synthesizes proteins
      Cytoplasm - jelly-like substance that holds organelles
      Endoplasmic reticulum - transports proteins within the cell
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.trueFalse},
          targetCount: 10,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 105,
            sourceText: source,
            targetCount: 6,
            quizTypes: {QuizType.trueFalse},
            perTypeTargetCounts: {QuizType.trueFalse: 6},
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final trueFalse = result.candidates
            .where(
              (candidate) => candidate.questionTypeId == QuizType.trueFalse.id,
            )
            .toList(growable: false);

        expect(trueFalse, isNotEmpty);
        final trueCount = trueFalse.where((candidate) {
          final answer = candidate.options[candidate.correctIndex]
              .trim()
              .toLowerCase();
          return answer == 'true';
        }).length;
        final falseCount = trueFalse.where((candidate) {
          final answer = candidate.options[candidate.correctIndex]
              .trim()
              .toLowerCase();
          return answer == 'false';
        }).length;

        final debugSummary = [
          'warnings=${result.validationWarnings.join(' | ')}',
          'candidates=${trueFalse.map((candidate) => '${candidate.options[candidate.correctIndex]} :: ${candidate.metadata['strategy']} :: ${candidate.question}').join(' || ')}',
        ].join(' // ');

        expect(trueCount, greaterThan(0));
        expect(falseCount, greaterThan(0), reason: debugSummary);
        expect((trueCount - falseCount).abs(), lessThanOrEqualTo(2));

        final falseCandidates = trueFalse.where((candidate) {
          final answer = candidate.options[candidate.correctIndex]
              .trim()
              .toLowerCase();
          return answer == 'false';
        });

        for (final candidate in falseCandidates) {
          final transformation =
              '${candidate.metadata['false_transformation'] ?? ''}'.trim();
          final quality =
              (candidate.metadata['false_quality_score'] as num?)?.toDouble() ??
              0.0;
          final overlap =
              (candidate.metadata['false_source_overlap_score'] as num?)
                  ?.toDouble() ??
              0.0;
          final changed =
              (candidate.metadata['false_changed_token_count'] as num?)
                  ?.toInt() ??
              0;

          expect(transformation, isNotEmpty);
          expect(quality, greaterThanOrEqualTo(0.58));
          expect(overlap, greaterThanOrEqualTo(0.34));
          expect(changed, greaterThanOrEqualTo(1));
          expect(candidate.metadata['false_ambiguous'], isNot(true));
          expect(candidate.metadata['false_natural'], isTrue);
        }
      },
    );

    test(
      'avoids unsafe formula false transformations in subject-sensitive content',
      () {
        const source = '''
Ohm's law - V = I * R
Voltage - electric potential difference measured in volts
Current - rate of flow of electric charge
Resistance - opposition to current flow
Power - rate of electrical energy transfer
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.trueFalse},
          targetCount: 6,
          difficulty: 'hard',
          preserveSourceWording: true,
        );

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 106,
            sourceText: source,
            targetCount: 6,
            quizTypes: {QuizType.trueFalse},
            perTypeTargetCounts: {QuizType.trueFalse: 6},
            difficulty: 'hard',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final trueFalse = result.candidates
            .where(
              (candidate) => candidate.questionTypeId == QuizType.trueFalse.id,
            )
            .toList(growable: false);
        expect(trueFalse, isNotEmpty);

        final formulaSensitiveFalse = trueFalse.where((candidate) {
          final answer = candidate.options[candidate.correctIndex]
              .trim()
              .toLowerCase();
          final statement = candidate.question.toLowerCase();
          return answer == 'false' &&
              (statement.contains('=') || statement.contains('formula'));
        });

        for (final candidate in formulaSensitiveFalse) {
          expect(candidate.metadata['false_subject_safe'], isTrue);
          expect(
            '${candidate.metadata['false_transformation'] ?? ''}',
            isNot('numeric_detail_shift'),
          );
        }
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

      final editedRecord = preview.records.firstWhere(
        (record) => record.type == StructuredRecordType.termDefinition,
      );
      final editedPreview = preview.copyWith(
        records: preview.records
            .map(
              (record) => record.id == editedRecord.id
                  ? record.copyWith(
                      title: 'Human communication',
                      fields: {
                        ...record.fields,
                        'term': 'Human communication',
                        'definition': record.content,
                        'primary_term': 'Human communication',
                      },
                    )
                  : record,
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
      'supports broader separator, phrase, quote, reverse, and acronym definition patterns',
      () {
        final preview = engine.buildPreviewSync(
          sourceText: '''
ICT = Information and Communications Technology
Encoder -> process of turning ideas into symbols
Channel | medium used to send a message
“Noise” refers to anything that disrupts the message
Definition of context is the situation around communication
Feedback is called the response sent back to the speaker
Information and Communications Technology (ICT)
''',
          quizTypes: {QuizType.identification, QuizType.flashcard},
          targetCount: 8,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final structured = preview.items
            .where((item) => item.isStructuredDefinition)
            .toList(growable: false);
        final titles = structured
            .map((item) => item.displayTitle.toLowerCase())
            .toSet();
        expect(titles, contains('ict'));
        expect(titles, contains('encoder'));
        expect(titles, contains('channel'));
        expect(titles, contains('noise'));
        expect(titles, contains('context'));
        expect(titles, contains('feedback'));

        final ict = structured.firstWhere(
          (item) => item.displayTitle.toLowerCase() == 'ict',
        );
        expect(
          ict.displayContent.toLowerCase(),
          contains('information and communications technology'),
        );
      },
    );

    test(
      'uses sentence-based English patterns and nearby lines without needing separators',
      () {
        final preview = engine.buildPreviewSync(
          sourceText: '''
Communication is the process of sharing information.
The function of feedback is to help the speaker adjust the message.
Channel is used for carrying the message from sender to receiver.
Context
The situation that surrounds the message and affects meaning.
Nonverbal communication
For example, hand gestures and facial expressions.
Noise causes misunderstanding during message exchange.
''',
          quizTypes: {
            QuizType.identification,
            QuizType.multipleChoice,
            QuizType.flashcard,
          },
          targetCount: 12,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final structuredTitles = preview.items
            .where((item) => item.isStructuredDefinition)
            .map((item) => item.displayTitle.toLowerCase())
            .toSet();
        expect(structuredTitles, contains('communication'));
        expect(structuredTitles, contains('feedback'));
        expect(
          preview.items.any(
            (item) =>
                item.displayTitle.toLowerCase().contains('context') ||
                item.displayContent.toLowerCase().contains('context') ||
                item.raw.toLowerCase().contains('context'),
          ),
          isTrue,
        );

        final exampleItem = preview.items.firstWhere(
          (item) =>
              item.type == ParsedContentType.exampleBased &&
              item.displayTitle.toLowerCase().contains(
                'nonverbal communication',
              ),
        );
        expect(
          exampleItem.displayContent.toLowerCase(),
          contains('hand gestures'),
        );

        final factKinds = preview.items
            .where((item) => item.type == ParsedContentType.factualStatement)
            .map((item) => '${item.metadata['relationship_kind'] ?? ''}')
            .toSet();
        expect(factKinds, contains('cause_effect'));
        expect(preview.estimatedQuestionCount, greaterThan(0));
      },
    );

    test(
      'keeps inline categories, examples, functions, and causes grouped',
      () {
        final preview = engine.buildPreviewSync(
          sourceText: '''
Elements of Communication: Sender, Receiver, Message, Feedback
Functions of the Receiver: listens, interprets, responds
Examples of Nonverbal Communication are gestures, facial expressions, posture
Communication helps people share information.
Noise causes message misunderstanding.
''',
          quizTypes: {
            QuizType.multipleChoice,
            QuizType.multipleResponse,
            QuizType.matching,
          },
          targetCount: 10,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        expect(
          preview.groups.any(
            (group) =>
                group.title.toLowerCase().contains('elements of communication'),
          ),
          isTrue,
        );
        expect(
          preview.groups.any(
            (group) =>
                group.title.toLowerCase().contains('functions of the receiver'),
          ),
          isTrue,
        );
        expect(
          preview.groups.any(
            (group) => group.title.toLowerCase().contains(
              'examples of nonverbal communication',
            ),
          ),
          isTrue,
        );

        final factKinds = preview.items
            .where((item) => item.type == ParsedContentType.factualStatement)
            .map((item) => item.metadata['relationship_kind'])
            .toSet();
        expect(factKinds, contains('function_purpose'));
        expect(factKinds, contains('cause_effect'));
      },
    );

    test(
      'generates only grouped, topic-aligned items from inline category data',
      () {
        const source = '''
Elements of Communication: Sender, Receiver, Message, Feedback
Barriers to Communication: Noise, Delay, Confusion, Distraction
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.multipleResponse, QuizType.multipleChoice},
          targetCount: 6,
          difficulty: 'hard',
          preserveSourceWording: true,
        );
        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 11,
            sourceText: source,
            targetCount: 6,
            quizTypes: {QuizType.multipleResponse, QuizType.multipleChoice},
            perTypeTargetCounts: {
              QuizType.multipleResponse: 2,
              QuizType.multipleChoice: 4,
            },
            difficulty: 'hard',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final communicationCandidate = result.candidates.firstWhere(
          (candidate) => candidate.question.toLowerCase().contains(
            'elements of communication',
          ),
        );
        final corpus = communicationCandidate.options.join(' ').toLowerCase();
        expect(corpus, contains('sender'));
        expect(corpus, contains('receiver'));
        expect(corpus, isNot(contains('noise')));
        expect(corpus, isNot(contains('confusion')));
      },
    );

    test(
      'meets exact matching and multiple response counts when grouped content is sufficient',
      () {
        const source = '''
Communication Definitions
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Feedback - response sent back to the speaker
Noise - anything that disrupts the message
Channel - pathway used to carry the message
Encoding - process of turning ideas into symbols
Decoding - process of interpreting the message
Context - situation surrounding the message
Barrier - obstacle that blocks understanding
Clarity - quality of being easy to understand
Medium - means used to transmit the message

Elements of Communication
- Sender
- Receiver
- Message
- Feedback
- Noise
- Channel
- Encoding
- Decoding
- Context
- Barrier
- Clarity
- Medium
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.matching, QuizType.multipleResponse},
          targetCount: 20,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 12,
            sourceText: source,
            targetCount: 20,
            quizTypes: {QuizType.matching, QuizType.multipleResponse},
            perTypeTargetCounts: {
              QuizType.matching: 10,
              QuizType.multipleResponse: 10,
            },
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final matchingCount = result.candidates
            .where(
              (candidate) => candidate.questionTypeId == QuizType.matching.id,
            )
            .length;
        final multipleResponseCount = result.candidates
            .where(
              (candidate) =>
                  candidate.questionTypeId == QuizType.multipleResponse.id,
            )
            .length;

        expect(matchingCount, 10);
        expect(multipleResponseCount, 10);
      },
    );

    test('builds fill in the blank items from safe source-based answers', () {
      const source = '''
The capital of Japan is Tokyo.
Feedback helps the speaker adjust the message.
''';

      final preview = engine.buildPreviewSync(
        sourceText: source,
        quizTypes: {QuizType.fillInTheBlanks},
        targetCount: 4,
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      final result = engine.generate(
        preview: preview,
        config: const SmartQuizGenerationConfig(
          noteId: 13,
          sourceText: source,
          targetCount: 2,
          quizTypes: {QuizType.fillInTheBlanks},
          perTypeTargetCounts: {QuizType.fillInTheBlanks: 2},
          difficulty: 'medium',
          sourceFile: null,
          preserveSourceWording: true,
        ),
      );

      expect(result.candidates, isNotEmpty);
      for (final candidate in result.candidates) {
        expect(candidate.question, startsWith('Fill in the blank:'));
        expect(candidate.answerPayload['blank_source'], contains('_____'));
        final answer = candidate.options[candidate.correctIndex].toLowerCase();
        expect(answer, isNot('the'));
      }
    });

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
      'multiple choice uses extracted terms only with same-topic distractors and shuffled answer positions',
      () {
        const source = '''
Routing
Router - Device that forwards packets between different networks
Gateway - Address used to send traffic to other networks
Subnet Mask - Value that separates network and host portions of an IP address
Switch - Device that connects multiple devices within a local network

Security
Firewall - System that filters incoming and outgoing network traffic
Encryption - Method used to protect data by converting it into coded form
Authentication - Process that verifies the identity of a user or system
Authorization - Process that determines which resources an authenticated user can access
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.multipleChoice},
          targetCount: 8,
          difficulty: 'medium',
          preserveSourceWording: true,
        );
        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 12,
            sourceText: source,
            targetCount: 8,
            quizTypes: {QuizType.multipleChoice},
            perTypeTargetCounts: {QuizType.multipleChoice: 8},
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        const canonicalDefinitions = <String>{
          'device that forwards packets between different networks',
          'address used to send traffic to other networks',
          'value that separates network and host portions of an ip address',
          'device that connects multiple devices within a local network',
          'system that filters incoming and outgoing network traffic',
          'method used to protect data by converting it into coded form',
          'process that verifies the identity of a user or system',
          'process that determines which resources an authenticated user can access',
        };

        expect(result.candidates.length, greaterThanOrEqualTo(8));
        expect(
          result.candidates.every(
            (candidate) =>
                candidate.questionTypeId == QuizType.multipleChoice.id &&
                candidate.options.length == 4,
          ),
          isTrue,
        );

        final routerQuestion = result.candidates.firstWhere(
          (candidate) => candidate.traceability.sourceRaw
              .toLowerCase()
              .contains('router -'),
        );
        final normalizedOptions = routerQuestion.options
            .map(_normalizedSmartText)
            .toList(growable: false);

        expect(
          _normalizedSmartText(routerQuestion.question),
          contains('device that forwards packets between different networks'),
        );
        expect(normalizedOptions.toSet().length, 4);
        expect(normalizedOptions.any(canonicalDefinitions.contains), isFalse);
        expect(
          normalizedOptions.every((option) => option.split(' ').length <= 4),
          isTrue,
        );
        expect(normalizedOptions[routerQuestion.correctIndex], 'router');

        final optionCorpus = normalizedOptions.join(' ');
        expect(optionCorpus, contains('gateway'));
        expect(optionCorpus, contains('switch'));
        expect(optionCorpus, isNot(contains('firewall')));
        expect(optionCorpus, isNot(contains('encryption')));

        final correctIndices = result.candidates
            .map((candidate) => candidate.correctIndex)
            .toSet();
        expect(correctIndices.length, greaterThan(1));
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

    test(
      'rejects random nearby keyword bags instead of inventing fake definitions',
      () {
        const source = '''
Photosynthesis
leaf chlorophyll sunlight plant

Mitochondria
process of producing usable energy for the cell
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: allQuizTypes(),
          targetCount: 8,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        expect(
          preview.records.any(
            (record) =>
                record.title == 'Photosynthesis' &&
                (record.type == StructuredRecordType.termDefinition ||
                    record.type == StructuredRecordType.conceptExplanation),
          ),
          isFalse,
        );
        expect(
          preview.records.any(
            (record) =>
                record.title == 'Mitochondria' &&
                (record.type == StructuredRecordType.termDefinition ||
                    record.type == StructuredRecordType.conceptExplanation),
          ),
          isTrue,
        );
        final mitochondriaRecord = preview.records.firstWhere(
          (record) =>
              record.title == 'Mitochondria' &&
              (record.type == StructuredRecordType.termDefinition ||
                  record.type == StructuredRecordType.conceptExplanation),
        );
        expect(
          (mitochondriaRecord.metadata['definition_evidence_score'] as num?)
                  ?.toDouble() ??
              0,
          greaterThanOrEqualTo(0.72),
        );
      },
    );

    test(
      'builds richer structured records and tracks extraction coverage by topic',
      () {
        const source = '''
Communication
The process of sharing information between people in a clear context.

ICT means Information and Communications Technology.
The function of feedback is to help the speaker adjust the message.
Noise causes misunderstanding in the communication process.
Verbal communication, unlike nonverbal communication, uses spoken words.
Steps in Communication Process: Sender, Message, Receiver
@@ broken %%
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: allQuizTypes(),
          targetCount: 12,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final recordTypes = preview.records
            .map((record) => record.type)
            .toSet();

        expect(recordTypes, contains(StructuredRecordType.conceptExplanation));
        expect(recordTypes, contains(StructuredRecordType.acronymMeaning));
        expect(recordTypes, contains(StructuredRecordType.functionPurpose));
        expect(recordTypes, contains(StructuredRecordType.causeEffect));
        expect(recordTypes, contains(StructuredRecordType.processSteps));

        expect(preview.coverage.totalLineCount, greaterThanOrEqualTo(7));
        expect(preview.coverage.coveredLineCount, greaterThanOrEqualTo(6));
        expect(preview.coverage.topics, isNotEmpty);
        expect(
          preview.coverage.skipReasons.keys.join(' ').toLowerCase(),
          contains('validated structured relationship'),
        );
      },
    );

    test(
      'recovers heading-owned paragraph explanations across blank-separated sections',
      () {
        const source = '''
Communication

The process of sharing information between people to create common understanding.

Barriers to Communication

Noise is anything that disrupts the message.
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: allQuizTypes(),
          targetCount: 8,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final communicationRecord = preview.records.firstWhere(
          (record) =>
              record.type == StructuredRecordType.conceptExplanation &&
              record.title == 'Communication',
        );
        expect(
          '${communicationRecord.fields['concept'] ?? ''}',
          'Communication',
        );
        expect(
          communicationRecord.content.toLowerCase(),
          contains('sharing information'),
        );
        expect(communicationRecord.sectionId, 'communication');

        final noiseRecord = preview.records.firstWhere(
          (record) =>
              record.type == StructuredRecordType.termDefinition &&
              record.title == 'Noise',
        );
        expect(noiseRecord.sectionId, 'barriers_to_communication');
      },
    );

    test(
      'balances validated generation across later sections instead of taking only the earliest section',
      () {
        const source = '''
Cell Parts
Nucleus - control center of the cell
Mitochondria - produces energy for the cell
Ribosome - makes proteins
Membrane - regulates what enters and leaves the cell

Forces
Mass - amount of matter in an object
Force - push or pull on an object
Acceleration - rate of change in velocity
Velocity - speed with direction
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.identification},
          targetCount: 4,
          difficulty: 'medium',
          preserveSourceWording: true,
        );
        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 12,
            sourceText: source,
            targetCount: 4,
            quizTypes: {QuizType.identification},
            perTypeTargetCounts: {QuizType.identification: 4},
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final sections = result.candidates
            .map(
              (candidate) =>
                  '${candidate.traceability.metadata['record_section_id'] ?? ''}'
                      .trim(),
            )
            .where((value) => value.isNotEmpty)
            .toSet();

        expect(sections, contains('cell_parts'));
        expect(sections, contains('forces'));
      },
    );

    test(
      'preserves formula expressions and variable meanings for exact subject content',
      () {
        const source = '''
Kinetic Energy
The formula for kinetic energy is KE = 1/2mv^2
where m is mass (kg)
where v is velocity (m/s)
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.fillInTheBlanks, QuizType.identification},
          targetCount: 6,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        expect(
          preview.items,
          isNotEmpty,
          reason: 'normalized=${preview.normalizedText}',
        );
        expect(
          preview.records.map((record) => record.type).toList(),
          contains(StructuredRecordType.formulaExplanation),
          reason: preview.records
              .map(
                (record) =>
                    '${record.type.id}:${record.title}:${record.content}',
              )
              .join(' || '),
        );
        final formulaRecord = preview.records.firstWhere(
          (record) => record.type == StructuredRecordType.formulaExplanation,
        );
        expect(
          '${formulaRecord.fields['formula_expression'] ?? ''}'
              .replaceAll(' ', '')
              .toLowerCase(),
          'ke=1/2mv^2',
        );
        expect(
          preview.records.any(
            (record) =>
                record.type == StructuredRecordType.variableMeaning &&
                '${record.fields['variable_symbol'] ?? ''}' == 'm' &&
                '${record.fields['meaning'] ?? record.content}'
                    .toLowerCase()
                    .contains('mass'),
          ),
          isTrue,
        );
        expect(
          preview.records.any(
            (record) =>
                record.type == StructuredRecordType.variableMeaning &&
                '${record.fields['variable_symbol'] ?? ''}' == 'v' &&
                '${record.fields['meaning'] ?? record.content}'
                    .toLowerCase()
                    .contains('velocity'),
          ),
          isTrue,
        );

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 13,
            sourceText: source,
            targetCount: 4,
            quizTypes: {QuizType.fillInTheBlanks, QuizType.identification},
            perTypeTargetCounts: {
              QuizType.fillInTheBlanks: 2,
              QuizType.identification: 2,
            },
            difficulty: 'medium',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );

        final formulaCandidates = result.candidates
            .where(
              (candidate) =>
                  candidate.questionTypeId == QuizType.fillInTheBlanks.id &&
                  ((candidate.answerPayload['acceptable_answers'] as List?) ??
                          const [])
                      .map(
                        (value) => '$value'.replaceAll(' ', '').toLowerCase(),
                      )
                      .contains('ke=1/2mv^2'),
            )
            .toList(growable: false);
        expect(
          formulaCandidates,
          isNotEmpty,
          reason:
              'warnings=${result.validationWarnings.join(" || ")} candidates=${result.candidates.map((candidate) => "${candidate.questionTypeId}:${candidate.question}:${candidate.answerPayload["acceptable_answers"] ?? candidate.options}").join(" || ")}',
        );
        final formulaItem = formulaCandidates.first;
        final acceptableAnswers =
            (formulaItem.answerPayload['acceptable_answers'] as List)
                .map((value) => '$value'.replaceAll(' ', '').toLowerCase())
                .toSet();
        expect(acceptableAnswers, contains('ke=1/2mv^2'));
        expect(
          result.candidates.any(
            (candidate) =>
                candidate.questionTypeId == QuizType.fillInTheBlanks.id &&
                ((candidate.answerPayload['acceptable_answers'] as List?) ??
                        const [])
                    .map((value) => '$value'.trim().toLowerCase())
                    .contains('m'),
          ),
          isTrue,
        );
      },
    );

    test(
      'uses heading-based section and topic ids for plain English fact blocks',
      () {
        const source = '''
Network Devices
Router connects networks and forwards data packets.
Switch connects devices inside the same local network.

Storage
SSD stores data using flash memory.
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: allQuizTypes(),
          targetCount: 10,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final routerRecord = preview.records.firstWhere(
          (record) => '${record.title} ${record.content}'
              .toLowerCase()
              .contains('router'),
        );
        final storageRecord = preview.records.firstWhere(
          (record) =>
              '${record.title} ${record.content}'.toLowerCase().contains('ssd'),
        );

        expect(routerRecord.sectionId, 'network_devices');
        expect(routerRecord.topicId, 'topic-network_devices');
        expect(storageRecord.sectionId, 'storage');
        expect(storageRecord.topicId, 'topic-storage');
        expect(
          preview.coverage.topics.any(
            (topic) => topic.label.toLowerCase().contains('network devices'),
          ),
          isTrue,
        );
      },
    );

    test(
      'records subject mode, source trace, and ranked diagnostics for math-heavy content',
      () {
        const source = '''
Kinetic Energy
The formula for kinetic energy is KE = 1/2mv^2
where m is mass (kg)
where v is velocity (m/s)
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: {QuizType.fillInTheBlanks, QuizType.identification},
          targetCount: 6,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        expect(
          preview.diagnostics.subjectMode,
          SmartQuizSubjectMode.mathAlgebra,
        );
        expect(
          preview.diagnostics.stageSummaries.length,
          greaterThanOrEqualTo(6),
        );
        expect(
          preview.diagnostics.parserCounts.containsKey(
            'formula_explanation_parser',
          ),
          isTrue,
        );

        final formulaRecord = preview.records.firstWhere(
          (record) => record.type == StructuredRecordType.formulaExplanation,
        );
        expect(formulaRecord.sourceTrace, isNotNull);
        expect(
          formulaRecord.sourceTrace!.parserType,
          'formula_explanation_parser',
        );
        expect(
          formulaRecord.sourceTrace!.startLineIndex,
          greaterThanOrEqualTo(0),
        );
        expect(
          formulaRecord.sourceTrace!.endLineIndex,
          greaterThanOrEqualTo(formulaRecord.sourceTrace!.startLineIndex),
        );
        expect(
          formulaRecord.metadata['record_builder_parser_id'],
          'formula_explanation_record_parser',
        );
        final recordParserCounts = Map<String, Object?>.from(
          preview.diagnostics.metadata['record_parser_counts'] as Map? ??
              const <String, Object?>{},
        );
        expect(
          recordParserCounts['formula_explanation_record_parser'],
          isNotNull,
        );
        expect(
          preview.diagnostics.stageSummaries.map((stage) => stage.id),
          containsAll(const <String>[
            'pass_1_normalize',
            'pass_2_segment_parse',
            'pass_3_relationships',
            'pass_4_records',
            'pass_5_validate_recover',
            'pass_6_generation_gate',
          ]),
        );
        expect(
          (formulaRecord.metadata['generation_safety_score'] as num?)
              ?.toDouble(),
          greaterThan(0.8),
        );
        expect(
          (formulaRecord.metadata['source_traceability_score'] as num?)
                  ?.toDouble() ??
              0,
          greaterThanOrEqualTo(0.7),
        );
        expect(
          (formulaRecord.metadata['structural_relationship_score'] as num?)
                  ?.toDouble() ??
              0,
          greaterThanOrEqualTo(0.7),
        );
        expect(
          formulaRecord.metadata['record_quality_bucket'],
          anyOf('high', 'medium'),
        );
        expect(formulaRecord.metadata['exact_mode_recommended'], isTrue);
        final qualityBucketCounts = Map<String, Object?>.from(
          preview.diagnostics.metadata['quality_bucket_counts'] as Map? ??
              const <String, Object?>{},
        );
        expect(qualityBucketCounts.isNotEmpty, isTrue);
        expect(
          (preview.diagnostics.metadata['traceable_record_count'] as num?)
                  ?.toInt() ??
              0,
          greaterThan(0),
        );
        expect(
          Map<String, Object?>.from(
            preview.diagnostics.metadata['coverage_totals'] as Map? ??
                const <String, Object?>{},
          )['total_lines'],
          isNotNull,
        );
        final topicCoverageSummary = Map<String, Object?>.from(
          preview.diagnostics.metadata['topic_coverage_summary'] as Map? ??
              const <String, Object?>{},
        );
        expect(topicCoverageSummary, isNotEmpty);

        final topicDistribution = Map<String, Object?>.from(
          preview.diagnostics.metadata['record_topic_distribution'] as Map? ??
              const <String, Object?>{},
        );
        expect(topicDistribution, isNotEmpty);
        final dominantTopicShare =
            (preview.diagnostics.metadata['dominant_record_topic_share']
                    as num?)
                ?.toDouble();
        expect(dominantTopicShare, isNotNull);
        expect(dominantTopicShare, inInclusiveRange(0.0, 1.0));

        final secondPassRecovery = Map<String, Object?>.from(
          preview.diagnostics.metadata['second_pass_recovery'] as Map? ??
              const <String, Object?>{},
        );
        expect(secondPassRecovery, isNotEmpty);
        expect(secondPassRecovery['candidate_line_count'], isA<num>());
        expect(secondPassRecovery['recovered_item_count'], isA<num>());
        expect(secondPassRecovery['recovered_record_count'], isA<num>());
        expect(
          Map<String, Object?>.from(
            secondPassRecovery['reason_counts'] as Map? ??
                const <String, Object?>{},
          ),
          isA<Map<String, Object?>>(),
        );
        expect(
          Map<String, Object?>.from(
            secondPassRecovery['candidate_topic_counts'] as Map? ??
                const <String, Object?>{},
          ),
          isA<Map<String, Object?>>(),
        );
        expect(
          (preview.diagnostics.metadata['fully_uncovered_topic_count'] as num?)
                  ?.toInt() ??
              0,
          greaterThanOrEqualTo(0),
        );
        expect(
          (preview.diagnostics.metadata['heavily_skipped_topic_count'] as num?)
                  ?.toInt() ??
              0,
          greaterThanOrEqualTo(0),
        );
        final skippedTopicDiagnostics =
            ((preview.diagnostics.metadata['skipped_topic_diagnostics']
                        as List?) ??
                    const <Object?>[])
                .whereType<Map>()
                .map((entry) => Map<String, Object?>.from(entry))
                .toList(growable: false);
        expect(skippedTopicDiagnostics, isA<List<Map<String, Object?>>>());

        final result = engine.generate(
          preview: preview,
          config: const SmartQuizGenerationConfig(
            noteId: 7,
            sourceText: source,
            targetCount: 4,
            quizTypes: {QuizType.fillInTheBlanks, QuizType.identification},
            perTypeTargetCounts: {
              QuizType.fillInTheBlanks: 2,
              QuizType.identification: 2,
            },
            difficulty: 'exact',
            sourceFile: null,
            preserveSourceWording: true,
          ),
        );
        final formulaCandidate = result.candidates.firstWhere(
          (candidate) =>
              '${candidate.traceability.metadata['record_type'] ?? ''}' ==
                  StructuredRecordType.formulaExplanation.id &&
              candidate.traceability.metadata['record_builder_parser_id'] ==
                  'formula_explanation_record_parser',
        );
        expect(
          formulaCandidate.traceability.metadata['generation_safety_score'],
          isNotNull,
        );
        expect(
          formulaCandidate.traceability.metadata['source_traceability_score'],
          isNotNull,
        );
        expect(
          formulaCandidate.traceability.metadata['definition_evidence_score'],
          isNotNull,
        );
      },
    );

    test(
      'rejects unresolved competing meanings for the same term instead of keeping ambiguous records',
      () {
        const source = '''
Mass is the amount of matter in an object.
Mass is the force caused by gravity on an object.
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: allQuizTypes(),
          targetCount: 6,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        expect(
          preview.records.any((record) => record.title.toLowerCase() == 'mass'),
          isFalse,
        );
        expect(
          preview.diagnostics.unresolvedConflictCount,
          greaterThanOrEqualTo(2),
        );
      },
    );

    test(
      'keeps the stronger structured meaning when a weaker nearby conflict competes for the same term',
      () {
        const source = '''
Velocity
The rate of change of displacement with respect to time.
Velocity is distance traveled over time.
''';

        final preview = engine.buildPreviewSync(
          sourceText: source,
          quizTypes: allQuizTypes(),
          targetCount: 6,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final velocityRecords = preview.records
            .where(
              (record) =>
                  record.title.toLowerCase() == 'velocity' &&
                  record.type == StructuredRecordType.conceptExplanation,
            )
            .toList(growable: false);

        expect(velocityRecords.length, 1);
        expect(
          velocityRecords.single.content.toLowerCase(),
          contains('displacement'),
        );
      },
    );

    test(
      'preserves coverage and record metadata through preview serialization',
      () {
        final preview = engine.buildPreviewSync(
          sourceText: '''
CPU
The component that processes instructions.

Q: What is RAM?
A: It stores working data temporarily.
''',
          quizTypes: {QuizType.identification, QuizType.flashcard},
          targetCount: 6,
          difficulty: 'medium',
          preserveSourceWording: true,
        );

        final restored = SmartQuizPreview.fromMap(preview.toMap());

        expect(restored.records, isNotEmpty);
        expect(
          restored.coverage.totalLineCount,
          preview.coverage.totalLineCount,
        );
        expect(
          restored.coverage.coveredLineCount,
          preview.coverage.coveredLineCount,
        );
        expect(
          restored.diagnostics.subjectMode,
          preview.diagnostics.subjectMode,
        );
        expect(
          restored.diagnostics.stageSummaries.length,
          preview.diagnostics.stageSummaries.length,
        );
        expect(
          restored.records.every(
            (record) =>
                record.topicId == null || record.topicId!.trim().isNotEmpty,
          ),
          isTrue,
        );
        expect(
          restored.records.every(
            (record) =>
                record.sourceTrace != null &&
                record.sourceTrace!.sourceRaw.trim().isNotEmpty &&
                record.sourceTrace!.parserType.trim().isNotEmpty,
          ),
          isTrue,
        );
      },
    );
  });
}
