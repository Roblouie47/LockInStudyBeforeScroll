import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generator_service.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/smart_quiz_preview_screen.dart';

void main() {
  Future<void> expectNoOverflow(WidgetTester tester) async {
    await tester.pump();
    final exception = tester.takeException();
    if (exception == null) {
      return;
    }
    expect(
      exception.toString(),
      isNot(contains('overflowed')),
      reason: exception.toString(),
    );
  }

  testWidgets('Smart Quiz Preview filters generated quiz items by type', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-1',
      rawText: 'Communication - sharing information',
      normalizedText: 'Communication - sharing information',
      items: [
        ParsedContentItem(
          id: 'item-1',
          type: ParsedContentType.termDefinition,
          title: 'Communication',
          content: 'sharing information',
          raw: 'Communication - sharing information',
          sourceIndex: 0,
          confidence: 0.94,
        ),
      ],
      groups: [],
      estimatedQuestionCount: 4,
      averageConfidence: 0.94,
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: [
          _candidate(
            id: 'tf-1',
            question: 'The capital of Japan is Tokyo.',
            type: QuizType.trueFalse,
            options: const ['True', 'False'],
            correctIndex: 0,
          ),
          _candidate(
            id: 'id-1',
            question:
                'Identify the term described by: sharing information between people.',
            type: QuizType.identification,
            options: const ['Communication', 'Noise', 'Feedback', 'Channel'],
            correctIndex: 0,
          ),
          _candidate(
            id: 'mcq-1',
            question: 'Which city is the capital of Japan?',
            type: QuizType.multipleChoice,
            options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
            correctIndex: 1,
          ),
          _candidate(
            id: 'mcq-2',
            question: 'Which element is needed for fire?',
            type: QuizType.multipleChoice,
            options: const ['Oxygen', 'Stone', 'Water', 'Sand'],
            correctIndex: 0,
          ),
        ],
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SmartQuizPreviewScreen(
          initialPreview: preview,
          difficulty: 'medium',
          quizTypes: const {
            QuizType.trueFalse,
            QuizType.identification,
            QuizType.multipleChoice,
            QuizType.flashcard,
          },
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: generator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('All (4)'), findsOneWidget);
    expect(find.text('True or False (1)'), findsWidgets);
    expect(find.text('Identification (1)'), findsWidgets);
    expect(find.text('Multiple Choice (2)'), findsWidgets);
    expect(find.text('Flashcard (0)'), findsWidgets);
    expect(find.text('Topic Groups'), findsOneWidget);
    expect(
      find.text(
        'No topic groups were detected yet. Structured records are still available for review below.',
      ),
      findsOneWidget,
    );

    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-mcq-1'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-mcq-2'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-id-1'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-tf-1'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    final multipleChoiceFilter = find.byKey(
      const ValueKey<String>('candidate-filter-multiple_choice'),
      skipOffstage: false,
    );
    await tester.ensureVisible(multipleChoiceFilter);
    await tester.pumpAndSettle();
    final generatedFilterChip = tester.widget<ChoiceChip>(
      find.descendant(
        of: multipleChoiceFilter,
        matching: find.byType(ChoiceChip),
      ),
    );
    generatedFilterChip.onSelected?.call(true);
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-mcq-1'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-mcq-2'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-id-1'),
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-tf-1'),
        skipOffstage: false,
      ),
      findsNothing,
    );

    final flashcardFilter = find.byKey(
      const ValueKey<String>('candidate-filter-flashcard'),
      skipOffstage: false,
    );
    await tester.ensureVisible(flashcardFilter);
    await tester.pumpAndSettle();
    final flashcardChip = tester.widget<ChoiceChip>(
      find.descendant(of: flashcardFilter, matching: find.byType(ChoiceChip)),
    );
    flashcardChip.onSelected?.call(true);
    await tester.pumpAndSettle();

    expect(
      find.text('No Flashcard items are available from the current structure.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Smart Quiz Preview stays overflow-free on compact portrait and landscape sizes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const preview = SmartQuizPreview(
        fingerprint: 'preview-compact',
        rawText:
            'Communication - sharing information\nFeedback - response sent back to the source',
        normalizedText:
            'Communication - sharing information\nFeedback - response sent back to the source',
        items: [
          ParsedContentItem(
            id: 'item-1',
            type: ParsedContentType.termDefinition,
            title: 'Communication',
            content: 'sharing information',
            raw: 'Communication - sharing information',
            sourceIndex: 0,
            confidence: 0.94,
          ),
          ParsedContentItem(
            id: 'item-2',
            type: ParsedContentType.termDefinition,
            title: 'Feedback',
            content: 'response sent back to the source',
            raw: 'Feedback - response sent back to the source',
            sourceIndex: 1,
            confidence: 0.9,
          ),
        ],
        groups: [],
        estimatedQuestionCount: 2,
        averageConfidence: 0.92,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [
            _candidate(
              id: 'id-1',
              question:
                  'Identify the term described by: sharing information between people.',
              type: QuizType.identification,
              options: const ['Communication', 'Noise', 'Feedback', 'Channel'],
              correctIndex: 0,
            ),
          ],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'exact',
            quizTypes: const {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );

  testWidgets(
    'Smart Quiz Preview shows parsed content when structured records are not available yet',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-parsed-content',
        rawText: 'Communication - sharing information',
        normalizedText: 'Communication - sharing information',
        items: [
          ParsedContentItem(
            id: 'parsed-item-1',
            type: ParsedContentType.termDefinition,
            title: 'Communication',
            content: 'sharing information',
            raw: 'Communication - sharing information',
            sourceIndex: 0,
            confidence: 0.93,
          ),
        ],
        groups: [],
        estimatedQuestionCount: 1,
        averageConfidence: 0.93,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: const <SmartQuizCandidate>[],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Parsed Content'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('parsed-item-parsed-item-1'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(find.text('Communication'), findsWidgets);
      expect(find.text('sharing information'), findsWidgets);
    },
  );

  testWidgets(
    'Smart Quiz Preview rehydrates visible review content from source text when the incoming preview is empty',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-empty-rehydrate',
        rawText: 'Communication is the process of sharing information.',
        normalizedText: 'Communication is the process of sharing information.',
        items: [],
        groups: [],
        estimatedQuestionCount: 0,
        averageConfidence: 0.0,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: const <SmartQuizCandidate>[],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'exact',
            quizTypes: const {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Parsed Content'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('parsed-item-parsed-0'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(find.text('Communication'), findsWidgets);
    },
  );

  testWidgets(
    'Smart Quiz Preview shows source-backed record evidence chips',
    (tester) async {
      final preview = SmartQuizPreview(
        fingerprint: 'preview-record-evidence',
        rawText: 'Kinetic Energy\nThe formula for kinetic energy is KE = 1/2mv^2',
        normalizedText:
            'Kinetic Energy\nThe formula for kinetic energy is KE = 1/2mv^2',
        items: [],
        groups: [],
        records: const [
          StructuredQuizRecord(
            id: 'record-formula',
            sourceRaw:
                'The formula for kinetic energy is KE = 1/2mv^2',
            sourceIndex: 1,
            sourceEndIndex: 1,
            sourceTrace: StructuredSourceTrace(
              sourceRaw:
                  'The formula for kinetic energy is KE = 1/2mv^2',
              startLineIndex: 1,
              endLineIndex: 1,
              parserType: 'formula_explanation_parser',
              blockIndex: 0,
              topicId: 'topic-kinetic_energy',
              sectionId: 'kinetic_energy',
              sourceItemIds: ['item-formula'],
            ),
            type: StructuredRecordType.formulaExplanation,
            title: 'Kinetic Energy',
            content: 'KE = 1/2mv^2',
            confidence: 0.93,
            topicId: 'topic-kinetic_energy',
            sectionId: 'kinetic_energy',
            fields: const {
              'concept': 'Kinetic Energy',
              'formula_expression': 'KE = 1/2mv^2',
            },
            metadata: const {
              'record_builder_parser_id': 'formula_explanation_record_parser',
              'generation_safety_score': 0.94,
              'definition_evidence_score': 0.91,
            },
          ),
        ],
        estimatedQuestionCount: 1,
        averageConfidence: 0.93,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: <SmartQuizCandidate>[],
          discardedCount: 0,
          validationWarnings: const <String>[],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'exact',
            quizTypes: const {QuizType.fillInTheBlanks, QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Evidence '), findsWidgets);
      expect(find.text('Section: Kinetic Energy'), findsOneWidget);
      expect(find.text('Topic: Kinetic Energy'), findsOneWidget);
      expect(find.text('Block 1'), findsOneWidget);
    },
  );

  testWidgets(
    'Smart Quiz Preview recovers structured content when the incoming preview is thin',
    (tester) async {
      const thinPreview = SmartQuizPreview(
        fingerprint: 'preview-thin-recovery',
        rawText: 'Sender - source of the message',
        normalizedText: 'Sender - source of the message',
        items: [],
        groups: [],
        records: [],
        estimatedQuestionCount: 0,
        averageConfidence: 0,
      );

      const recoveredPreview = SmartQuizPreview(
        fingerprint: 'preview-thin-recovery',
        rawText: 'Sender - source of the message',
        normalizedText: 'Sender - source of the message',
        items: [
          ParsedContentItem(
            id: 'recovered-item-1',
            type: ParsedContentType.termDefinition,
            title: 'Sender',
            content: 'source of the message',
            raw: 'Sender - source of the message',
            sourceIndex: 0,
            confidence: 0.94,
          ),
        ],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'recovered-record-1',
            sourceRaw: 'Sender - source of the message',
            sourceIndex: 0,
            type: StructuredRecordType.termDefinition,
            title: 'Sender',
            content: 'source of the message',
            confidence: 0.94,
            fields: {'term': 'Sender', 'definition': 'source of the message'},
            metadata: {
              'generation_safety_score': 0.91,
              'record_builder_parser_id': 'term_definition_record_parser',
            },
          ),
        ],
        estimatedQuestionCount: 1,
        averageConfidence: 0.94,
      );

      final generator = _RecoveringPreviewGeneratorService(
        result: const SmartQuizGenerationResult(
          preview: recoveredPreview,
          candidates: <SmartQuizCandidate>[],
          discardedCount: 0,
          validationWarnings: <String>[],
          usedFallbackCount: 0,
        ),
        thinPreview: thinPreview,
        recoveredPreview: recoveredPreview,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: thinPreview,
            difficulty: 'medium',
            quizTypes: const {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );

      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Sender'), findsWidgets);
      expect(
        find.byKey(
          const ValueKey<String>('structured-record-recovered-record-1'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(generator.buildPreviewCalls, greaterThanOrEqualTo(1));
    },
  );

  testWidgets(
    'Smart Quiz Preview shows all generated filters and grouped all-type sections',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-grouped-all',
        rawText: 'Tokyo is the capital of Japan.',
        normalizedText: 'Tokyo is the capital of Japan.',
        items: [
          ParsedContentItem(
            id: 'item-grouped-all',
            type: ParsedContentType.factualStatement,
            title: 'Tokyo',
            content: 'Tokyo is the capital of Japan.',
            raw: 'Tokyo is the capital of Japan.',
            sourceIndex: 0,
            confidence: 0.9,
          ),
        ],
        groups: [],
        estimatedQuestionCount: 2,
        averageConfidence: 0.9,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [
            _candidate(
              id: 'tf-grouped',
              question: 'The capital of Japan is Tokyo.',
              type: QuizType.trueFalse,
              options: const ['True', 'False'],
              correctIndex: 0,
            ),
            _candidate(
              id: 'mcq-grouped',
              question: 'Which city is the capital of Japan?',
              type: QuizType.multipleChoice,
              options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
              correctIndex: 1,
            ),
          ],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.trueFalse},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final type in QuizType.values) {
        expect(
          find.byKey(
            ValueKey<String>('candidate-filter-${type.id}'),
            skipOffstage: false,
          ),
          findsOneWidget,
        );
      }

      expect(
        find.byKey(
          const ValueKey<String>('candidate-section-true_false'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('candidate-section-multiple_choice'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('candidate-section-identification'),
          skipOffstage: false,
        ),
        findsNothing,
      );

      expect(
        find.byKey(
          const ValueKey<String>('generated-candidate-tf-grouped'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('generated-candidate-mcq-grouped'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Smart Quiz Preview shows structured records before final generation',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-structured',
        rawText: 'Communication - sharing information',
        normalizedText: 'Communication - sharing information',
        items: [
          ParsedContentItem(
            id: 'item-structured',
            type: ParsedContentType.termDefinition,
            title: 'Communication',
            content: 'sharing information',
            raw: 'Communication - sharing information',
            sourceIndex: 0,
            confidence: 0.94,
          ),
        ],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'record-structured',
            sourceRaw: 'Communication - sharing information',
            sourceIndex: 0,
            type: StructuredRecordType.termDefinition,
            title: 'Communication',
            content: 'sharing information',
            confidence: 0.94,
            fields: {
              'term': 'Communication',
              'definition': 'sharing information',
            },
          ),
        ],
        estimatedQuestionCount: 2,
        averageConfidence: 0.94,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: const [],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Structured Records'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('structured-record-record-structured'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(find.text('Term / Definition'), findsWidgets);
      expect(find.text('Covered lines'), findsOneWidget);
    },
  );

  testWidgets(
    'Smart Quiz Preview shows parser diagnostics and quality hints for structured records',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-diagnostics',
        rawText:
            'Kinetic Energy\nThe formula for kinetic energy is KE = 1/2mv^2',
        normalizedText:
            'Kinetic Energy\nThe formula for kinetic energy is KE = 1/2mv^2',
        items: [],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'record-formula',
            sourceRaw:
                'The formula for kinetic energy is KE = 1/2mv^2\nwhere m is mass (kg)',
            sourceIndex: 1,
            sourceEndIndex: 2,
            sourceTrace: StructuredSourceTrace(
              sourceRaw:
                  'The formula for kinetic energy is KE = 1/2mv^2\nwhere m is mass (kg)',
              startLineIndex: 1,
              endLineIndex: 2,
              parserType: 'formula_explanation_parser',
              blockIndex: 0,
              topicId: 'topic-kinetic-energy',
              sectionId: 'section-kinetic-energy',
              metadata: {
                'record_builder_parser_id': 'formula_explanation_record_parser',
              },
            ),
            type: StructuredRecordType.formulaExplanation,
            title: 'Kinetic Energy',
            content: 'KE = 1/2mv^2',
            confidence: 0.95,
            fields: {
              'concept': 'Kinetic Energy',
              'formula_expression': 'KE = 1/2mv^2',
              'explanation':
                  'Shows the relationship between mass and velocity.',
            },
            metadata: {
              'generation_safety_score': 0.93,
              'exact_mode_recommended': true,
              'record_builder_parser_id': 'formula_explanation_record_parser',
            },
          ),
        ],
        diagnostics: SmartQuizDiagnostics(
          subjectMode: SmartQuizSubjectMode.mathAlgebra,
          stageSummaries: [
            SmartQuizPipelineStageSummary(
              id: 'pass_1_normalize',
              label: 'Pass 1: Normalize',
              inputCount: 2,
              outputCount: 2,
            ),
            SmartQuizPipelineStageSummary(
              id: 'pass_4_records',
              label: 'Pass 4: Structured Records',
              inputCount: 2,
              outputCount: 1,
            ),
          ],
          sectionCoverage: {'section-kinetic-energy': 1.0},
          repairedRecordCount: 1,
          conflictResolvedCount: 1,
          secondPassRecoveredRecordCount: 1,
          weakAreas: ['Some low-confidence lines remain excluded.'],
          metadata: {
            'record_parser_counts': {'formula_explanation_record_parser': 1},
          },
        ),
        estimatedQuestionCount: 2,
        averageConfidence: 0.95,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: const [],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'exact',
            quizTypes: const {QuizType.fillInTheBlanks},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Diagnostics snapshot'), findsOneWidget);
      expect(
        find.text('Top parser: Formula Explanation Record'),
        findsOneWidget,
      );
      expect(find.text('Math / Algebra'), findsOneWidget);
      expect(find.text('Ready, exact wording preferred'), findsOneWidget);
      expect(find.text('Lines 2-3'), findsOneWidget);
      expect(find.text('Formula Explanation Record'), findsWidgets);
    },
  );

  testWidgets('Smart Quiz Preview filters structured records by quiz type', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-record-filter',
      rawText: 'Cell\nBasic unit of life\nPhotosynthesis is true.',
      normalizedText: 'Cell\nBasic unit of life\nPhotosynthesis is true.',
      items: [
        ParsedContentItem(
          id: 'record-item-1',
          type: ParsedContentType.termDefinition,
          title: 'Cell',
          content: 'Basic unit of life',
          raw: 'Cell\nBasic unit of life',
          sourceIndex: 0,
          confidence: 0.95,
        ),
      ],
      groups: [],
      records: [
        StructuredQuizRecord(
          id: 'record-term',
          sourceRaw: 'Cell\nBasic unit of life',
          sourceIndex: 0,
          type: StructuredRecordType.termDefinition,
          title: 'Cell',
          content: 'Basic unit of life',
          confidence: 0.95,
          fields: {'term': 'Cell', 'definition': 'Basic unit of life'},
        ),
        StructuredQuizRecord(
          id: 'record-truth',
          sourceRaw: 'Photosynthesis happens in chloroplasts.',
          sourceIndex: 1,
          type: StructuredRecordType.truthStatement,
          title: 'Photosynthesis',
          content: 'Photosynthesis happens in chloroplasts.',
          confidence: 0.9,
          fields: {
            'statement': 'Photosynthesis happens in chloroplasts.',
            'truth_value': true,
          },
        ),
      ],
      estimatedQuestionCount: 4,
      averageConfidence: 0.93,
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: const [],
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SmartQuizPreviewScreen(
          initialPreview: preview,
          difficulty: 'medium',
          quizTypes: const {
            QuizType.identification,
            QuizType.trueFalse,
            QuizType.flashcard,
          },
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: generator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('All (2)'), findsWidgets);
    expect(find.text('Identification (1)'), findsWidgets);
    expect(find.text('True or False (1)'), findsWidgets);
    expect(
      find.byKey(
        const ValueKey<String>('structured-record-record-term'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('structured-record-record-truth'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    final trueFalseFilter = find.byKey(
      const ValueKey<String>('record-filter-true_false'),
      skipOffstage: false,
    );
    await tester.ensureVisible(trueFalseFilter);
    await tester.pumpAndSettle();
    final recordFilterChip = tester.widget<ChoiceChip>(
      find.descendant(of: trueFalseFilter, matching: find.byType(ChoiceChip)),
    );
    recordFilterChip.onSelected?.call(true);
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        const ValueKey<String>('structured-record-record-truth'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('structured-record-record-term'),
        skipOffstage: false,
      ),
      findsNothing,
    );
  });

  testWidgets(
    'Smart Quiz Preview groups structured records by quiz type in All view',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-record-group-all',
        rawText: 'Cell\nBasic unit\nPhotosynthesis occurs in chloroplasts.',
        normalizedText:
            'Cell\nBasic unit\nPhotosynthesis occurs in chloroplasts.',
        items: [
          ParsedContentItem(
            id: 'record-group-item',
            type: ParsedContentType.termDefinition,
            title: 'Cell',
            content: 'Basic unit',
            raw: 'Cell\nBasic unit',
            sourceIndex: 0,
            confidence: 0.95,
          ),
        ],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'record-group-identification',
            sourceRaw: 'Cell\nBasic unit',
            sourceIndex: 0,
            type: StructuredRecordType.termDefinition,
            title: 'Cell',
            content: 'Basic unit',
            confidence: 0.95,
            fields: {'term': 'Cell', 'definition': 'Basic unit'},
          ),
          StructuredQuizRecord(
            id: 'record-group-true-false',
            sourceRaw: 'Photosynthesis occurs in chloroplasts.',
            sourceIndex: 1,
            type: StructuredRecordType.truthStatement,
            title: 'Photosynthesis',
            content: 'Photosynthesis occurs in chloroplasts.',
            confidence: 0.9,
            fields: {
              'statement': 'Photosynthesis occurs in chloroplasts.',
              'truth_value': true,
            },
          ),
        ],
        estimatedQuestionCount: 4,
        averageConfidence: 0.93,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: const [],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.identification, QuizType.trueFalse},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey<String>('record-section-identification'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('record-section-true_false'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('record-section-flashcard'),
          skipOffstage: false,
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Smart Quiz Preview removes blank true or false draft when canceled',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-add-cancel-true-false',
        rawText: 'Short source',
        normalizedText: 'Short source',
        items: [
          ParsedContentItem(
            id: 'item-add-cancel-true-false',
            type: ParsedContentType.factualStatement,
            title: 'Short source',
            content: 'Short source',
            raw: 'Short source',
            sourceIndex: 0,
            confidence: 0.9,
          ),
        ],
        groups: [],
        estimatedQuestionCount: 0,
        averageConfidence: 0.9,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: const [],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.trueFalse},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addButton = find.byKey(
        const ValueKey<String>('smart-preview-add-item'),
        skipOffstage: false,
      );
      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      tester.widget<FilledButton>(addButton).onPressed?.call();
      await tester.pumpAndSettle();

      final trueFalseTile = find.widgetWithText(
        ListTile,
        'True or False',
        skipOffstage: false,
      );
      tester.widget<ListTile>(trueFalseTile).onTap?.call();
      await tester.pumpAndSettle();

      expect(
        find.text('Add True or False item', skipOffstage: false),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'No True or False items are available from the current structure.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('Smart Quiz Preview lets the user edit a generated quiz item', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-2',
      rawText: 'Tokyo is the capital of Japan.',
      normalizedText: 'Tokyo is the capital of Japan.',
      items: [
        ParsedContentItem(
          id: 'item-2',
          type: ParsedContentType.factualStatement,
          title: 'Tokyo',
          content: 'Tokyo is the capital of Japan.',
          raw: 'Tokyo is the capital of Japan.',
          sourceIndex: 0,
          confidence: 0.9,
        ),
      ],
      groups: [],
      estimatedQuestionCount: 1,
      averageConfidence: 0.9,
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: [
          _candidate(
            id: 'mcq-edit',
            question: 'Which city is the capital of Japan?',
            type: QuizType.multipleChoice,
            options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
            correctIndex: 1,
          ),
        ],
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SmartQuizPreviewScreen(
          initialPreview: preview,
          difficulty: 'medium',
          quizTypes: const {QuizType.multipleChoice},
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: generator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editButton = find.byKey(
      const ValueKey<String>('edit-candidate-mcq-edit'),
      skipOffstage: false,
    );
    await tester.ensureVisible(editButton);
    await tester.pumpAndSettle();
    final editIconButton = tester.widget<IconButton>(editButton);
    editIconButton.onPressed?.call();
    await tester.pumpAndSettle();

    expect(
      find.text('Edit Multiple Choice item', skipOffstage: false),
      findsOneWidget,
    );

    await tester.enterText(
      find.byType(TextField).first,
      'Which city serves as the capital of Japan?',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    expect(
      find.text('Which city serves as the capital of Japan?'),
      findsOneWidget,
    );
    expect(find.text('Which city is the capital of Japan?'), findsNothing);
  });

  testWidgets('Smart Quiz Preview lets the user add a manual quiz item', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-add',
      rawText: 'Study notes',
      normalizedText: 'Study notes',
      items: [
        ParsedContentItem(
          id: 'item-add',
          type: ParsedContentType.factualStatement,
          title: 'Study notes',
          content: 'Study notes',
          raw: 'Study notes',
          sourceIndex: 0,
          confidence: 0.9,
        ),
      ],
      groups: [],
      estimatedQuestionCount: 0,
      averageConfidence: 0.9,
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: const [],
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SmartQuizPreviewScreen(
          initialPreview: preview,
          difficulty: 'medium',
          quizTypes: const {QuizType.trueFalse},
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: generator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final addButton = find.byKey(
      const ValueKey<String>('smart-preview-add-item'),
      skipOffstage: false,
    );
    await tester.ensureVisible(addButton);
    await tester.pumpAndSettle();
    final addFilledButton = tester.widget<FilledButton>(addButton);
    addFilledButton.onPressed?.call();
    await tester.pumpAndSettle();

    expect(find.text('Add quiz item', skipOffstage: false), findsOneWidget);
    final trueFalseTile = find.widgetWithText(
      ListTile,
      'True or False',
      skipOffstage: false,
    );
    tester.widget<ListTile>(trueFalseTile).onTap?.call();
    await tester.pumpAndSettle();

    expect(
      find.text('Add True or False item', skipOffstage: false),
      findsOneWidget,
    );
    await tester.enterText(
      find.byType(TextField).first,
      'The capital of Japan is Tokyo.',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add item'));
    await tester.pumpAndSettle();

    expect(find.text('The capital of Japan is Tokyo.'), findsOneWidget);
  });

  testWidgets(
    'Smart Quiz Preview keeps manual quiz items after deleting a structured record',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-record-edit-keep-manual',
        rawText: 'Communication - sharing information',
        normalizedText: 'Communication - sharing information',
        items: [
          ParsedContentItem(
            id: 'item-record-edit',
            type: ParsedContentType.termDefinition,
            title: 'Communication',
            content: 'sharing information',
            raw: 'Communication - sharing information',
            sourceIndex: 0,
            confidence: 0.95,
          ),
        ],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'record-keep',
            sourceRaw: 'Communication - sharing information',
            sourceIndex: 0,
            type: StructuredRecordType.termDefinition,
            title: 'Communication',
            content: 'sharing information',
            confidence: 0.95,
            fields: {
              'term': 'Communication',
              'definition': 'sharing information',
            },
          ),
        ],
        estimatedQuestionCount: 2,
        averageConfidence: 0.95,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [
            _candidate(
              id: 'generated-keep',
              question:
                  'Identify the term described by: sharing information between people.',
              type: QuizType.identification,
              options: const ['Communication', 'Noise', 'Feedback', 'Channel'],
              correctIndex: 0,
            ),
          ],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.identification, QuizType.trueFalse},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addButton = find.byKey(
        const ValueKey<String>('smart-preview-add-item'),
        skipOffstage: false,
      );
      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      tester.widget<FilledButton>(addButton).onPressed?.call();
      await tester.pumpAndSettle();

      final trueFalseTile = find.widgetWithText(
        ListTile,
        'True or False',
        skipOffstage: false,
      );
      tester.widget<ListTile>(trueFalseTile).onTap?.call();
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        'Manual statement for persistence check.',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add item'));
      await tester.pumpAndSettle();

      expect(
        find.text('Manual statement for persistence check.'),
        findsOneWidget,
      );

      final recordCard = find.byKey(
        const ValueKey<String>('structured-record-record-keep'),
        skipOffstage: false,
      );
      await tester.ensureVisible(recordCard);
      await tester.pumpAndSettle();

      final recordMenu = find.descendant(
        of: recordCard,
        matching: find.byType(PopupMenuButton<String>),
        skipOffstage: false,
      );
      final popup = tester.widget<PopupMenuButton<String>>(recordMenu);
      popup.onSelected?.call('delete');
      await tester.pumpAndSettle();

      expect(find.text('Delete structured record?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(
        find.text('Manual statement for persistence check.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Smart Quiz Preview switches to the added quiz type filter after adding an item',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-add-switch-filter',
        rawText: 'Tokyo is the capital of Japan.',
        normalizedText: 'Tokyo is the capital of Japan.',
        items: [
          ParsedContentItem(
            id: 'item-switch-filter',
            type: ParsedContentType.factualStatement,
            title: 'Tokyo',
            content: 'Tokyo is the capital of Japan.',
            raw: 'Tokyo is the capital of Japan.',
            sourceIndex: 0,
            confidence: 0.94,
          ),
        ],
        groups: [],
        estimatedQuestionCount: 1,
        averageConfidence: 0.94,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [
            _candidate(
              id: 'mcq-switch',
              question: 'Which city is the capital of Japan?',
              type: QuizType.multipleChoice,
              options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
              correctIndex: 1,
            ),
          ],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.multipleChoice, QuizType.trueFalse},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final multipleChoiceFilter = find.byKey(
        const ValueKey<String>('candidate-filter-multiple_choice'),
        skipOffstage: false,
      );
      await tester.ensureVisible(multipleChoiceFilter);
      await tester.pumpAndSettle();
      tester
          .widget<ChoiceChip>(
            find.descendant(
              of: multipleChoiceFilter,
              matching: find.byType(ChoiceChip),
            ),
          )
          .onSelected
          ?.call(true);
      await tester.pumpAndSettle();

      final addButton = find.byKey(
        const ValueKey<String>('smart-preview-add-item'),
        skipOffstage: false,
      );
      await tester.ensureVisible(addButton);
      await tester.pumpAndSettle();
      tester.widget<FilledButton>(addButton).onPressed?.call();
      await tester.pumpAndSettle();

      final trueFalseTile = find.widgetWithText(
        ListTile,
        'True or False',
        skipOffstage: false,
      );
      tester.widget<ListTile>(trueFalseTile).onTap?.call();
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        'The capital of Japan is Tokyo.',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add item'));
      await tester.pumpAndSettle();

      expect(find.text('The capital of Japan is Tokyo.'), findsOneWidget);
      expect(find.text('Which city is the capital of Japan?'), findsNothing);
    },
  );

  testWidgets('Smart Quiz Preview confirms before deleting a quiz item', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-delete',
      rawText: 'Tokyo is the capital of Japan.',
      normalizedText: 'Tokyo is the capital of Japan.',
      items: [
        ParsedContentItem(
          id: 'item-delete',
          type: ParsedContentType.factualStatement,
          title: 'Tokyo',
          content: 'Tokyo is the capital of Japan.',
          raw: 'Tokyo is the capital of Japan.',
          sourceIndex: 0,
          confidence: 0.92,
        ),
      ],
      groups: [],
      estimatedQuestionCount: 1,
      averageConfidence: 0.92,
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: [
          _candidate(
            id: 'delete-me',
            question: 'Which city is the capital of Japan?',
            type: QuizType.multipleChoice,
            options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
            correctIndex: 1,
          ),
        ],
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SmartQuizPreviewScreen(
          initialPreview: preview,
          difficulty: 'medium',
          quizTypes: const {QuizType.multipleChoice},
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: generator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        const ValueKey<String>('generated-candidate-delete-me'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    final deleteButton = find.byKey(
      const ValueKey<String>('delete-candidate-delete-me'),
      skipOffstage: false,
    );
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    final deleteIconButton = tester.widget<IconButton>(deleteButton);
    deleteIconButton.onPressed?.call();
    await tester.pumpAndSettle();

    expect(find.text('Delete quiz item?', skipOffstage: false), findsOneWidget);
    expect(
      find.text('Are you sure you want to delete this quiz item?'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Which city is the capital of Japan?'), findsNothing);
  });

  testWidgets('Smart Quiz Preview reopens from the top after closing', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-reopen-top',
      rawText: 'Tokyo is the capital of Japan.',
      normalizedText: 'Tokyo is the capital of Japan.',
      items: [
        ParsedContentItem(
          id: 'item-reopen-top',
          type: ParsedContentType.factualStatement,
          title: 'Tokyo',
          content: 'Tokyo is the capital of Japan.',
          raw: 'Tokyo is the capital of Japan.',
          sourceIndex: 0,
          confidence: 0.92,
        ),
      ],
      groups: [],
      estimatedQuestionCount: 12,
      averageConfidence: 0.92,
    );

    final generated = List<SmartQuizCandidate>.generate(
      28,
      (index) => _candidate(
        id: 'reopen-top-$index',
        question: 'Which city is the capital of Japan? #$index',
        type: QuizType.multipleChoice,
        options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
        correctIndex: 1,
      ),
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: generated,
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: _PreviewRouteHarness(
          preview: preview,
          quizGeneratorService: generator,
          quizTypes: const {QuizType.multipleChoice},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Open preview'));
    await tester.pumpAndSettle();

    final summaryHeader = find.byKey(
      const ValueKey<String>('smart-preview-summary-header'),
      skipOffstage: false,
    );
    expect(summaryHeader, findsOneWidget);
    expect(tester.getTopLeft(summaryHeader).dy, greaterThanOrEqualTo(0));

    final deepCandidate = find.byKey(
      const ValueKey<String>('generated-candidate-reopen-top-24'),
      skipOffstage: false,
    );
    await tester.ensureVisible(deepCandidate);
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(summaryHeader).dy, lessThan(0));

    await tester.tap(find.widgetWithText(FilledButton, 'Use these quiz items'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Open preview'));
    await tester.pumpAndSettle();

    final reopenedSummaryHeader = find.byKey(
      const ValueKey<String>('smart-preview-summary-header'),
      skipOffstage: false,
    );
    expect(reopenedSummaryHeader, findsOneWidget);
    expect(
      tester.getTopLeft(reopenedSummaryHeader).dy,
      greaterThanOrEqualTo(0),
    );
  });

  testWidgets(
    'Smart Quiz Preview opens when serialized candidate metadata is malformed',
    (tester) async {
      final preview = SmartQuizPreview(
        fingerprint: 'preview-malformed-candidates',
        rawText: 'Tokyo is the capital of Japan.',
        normalizedText: 'Tokyo is the capital of Japan.',
        items: const [
          ParsedContentItem(
            id: 'item-malformed',
            type: ParsedContentType.factualStatement,
            title: 'Tokyo',
            content: 'Tokyo is the capital of Japan.',
            raw: 'Tokyo is the capital of Japan.',
            sourceIndex: 0,
            confidence: 0.92,
          ),
        ],
        groups: const [],
        estimatedQuestionCount: 1,
        averageConfidence: 0.92,
        metadata: <String, Object?>{
          QuizGeneratorService.previewCandidateOverrideKey: <Object?>[
            <String, Object?>{
              'id': 'broken-candidate',
              'question': 'Broken candidate payload',
              'options': <String>['A', 'B', 'C', 'D'],
              'correct_index': 0,
              'difficulty': 'medium',
              'question_type_id': QuizType.multipleChoice.id,
              'confidence': 0.9,
              // Intentionally malformed: traceability must be a map.
              'traceability': 'not-a-map',
            },
          ],
        },
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [
            _candidate(
              id: 'fallback-candidate',
              question: 'Which city is the capital of Japan?',
              type: QuizType.multipleChoice,
              options: const ['Seoul', 'Tokyo', 'Bangkok', 'Beijing'],
              correctIndex: 1,
            ),
          ],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.multipleChoice},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review structure'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('generated-candidate-fallback-candidate'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('Smart Quiz Preview renders with malformed legacy payload fields', (
    tester,
  ) async {
    const preview = SmartQuizPreview(
      fingerprint: 'preview-malformed-legacy-payload',
      rawText: 'Communication sends information between people.',
      normalizedText: 'Communication sends information between people.',
      items: [
        ParsedContentItem(
          id: 'item-legacy',
          type: ParsedContentType.factualStatement,
          title: 'Communication',
          content: 'Communication sends information between people.',
          raw: 'Communication sends information between people.',
          sourceIndex: 0,
          confidence: 0.9,
        ),
      ],
      groups: [],
      records: [
        StructuredQuizRecord(
          id: 'record-legacy-malformed',
          sourceRaw: 'Communication basics',
          sourceIndex: 0,
          type: StructuredRecordType.categoryItems,
          title: 'Communication basics',
          content: 'Sender, Message, Receiver',
          confidence: 0.88,
          // Legacy payload from older app versions could persist as plain text.
          fields: <String, Object?>{'items': 'Sender, Message, Receiver'},
        ),
      ],
      estimatedQuestionCount: 1,
      averageConfidence: 0.9,
    );

    final malformedCandidate = SmartQuizCandidate(
      id: 'candidate-legacy-malformed',
      question: 'Describe communication in one sentence.',
      options: const ['A sample answer'],
      correctIndex: 0,
      difficulty: 'medium',
      questionTypeId: QuizType.evaluation.id,
      confidence: 0.91,
      traceability: const QuizSourceTraceModel(
        sourceRaw: 'Communication sends information between people.',
        parsedItemId: 'item-legacy',
        sourceIndex: 0,
        parserType: 'statement_fact',
        confidenceScore: 0.91,
      ),
      answerPayload: const <String, Object?>{
        // Deliberately malformed value types that must not crash rendering.
        'reference_answer': 1234,
        'expected_answer': true,
        'sample_answer': <String, String>{'value': 'fallback'},
      },
    );

    final generator = _FakeQuizGeneratorService(
      SmartQuizGenerationResult(
        preview: preview,
        candidates: [malformedCandidate],
        discardedCount: 0,
        validationWarnings: const [],
        usedFallbackCount: 0,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SmartQuizPreviewScreen(
          initialPreview: preview,
          difficulty: 'medium',
          quizTypes: const {QuizType.evaluation},
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: generator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Review structure'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>('structured-record-record-legacy-malformed'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>(
          'generated-candidate-candidate-legacy-malformed',
        ),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Smart Quiz Preview remains visible with non-finite confidence values',
    (tester) async {
      final preview = SmartQuizPreview(
        fingerprint: 'preview-non-finite-confidence',
        rawText: 'Communication enables message exchange.',
        normalizedText: 'Communication enables message exchange.',
        items: const [
          ParsedContentItem(
            id: 'item-non-finite',
            type: ParsedContentType.factualStatement,
            title: 'Communication',
            content: 'Communication enables message exchange.',
            raw: 'Communication enables message exchange.',
            sourceIndex: 0,
            confidence: 0.9,
          ),
        ],
        groups: const [],
        records: [
          const StructuredQuizRecord(
            id: 'record-non-finite',
            sourceRaw: 'Communication enables message exchange.',
            sourceIndex: 0,
            type: StructuredRecordType.statementFact,
            title: 'Communication',
            content: 'Communication enables message exchange.',
            confidence: double.nan,
          ),
        ],
        estimatedQuestionCount: 1,
        averageConfidence: double.nan,
      );

      final nonFiniteCandidate = SmartQuizCandidate(
        id: 'candidate-non-finite',
        question: 'Communication is used to share messages.',
        options: const ['True', 'False'],
        correctIndex: 0,
        difficulty: 'medium',
        questionTypeId: QuizType.trueFalse.id,
        confidence: double.nan,
        traceability: const QuizSourceTraceModel(
          sourceRaw: 'Communication enables message exchange.',
          parsedItemId: 'item-non-finite',
          sourceIndex: 0,
          parserType: 'statement_fact',
          confidenceScore: 0.9,
        ),
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [nonFiniteCandidate],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.trueFalse},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Use these quiz items'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('structured-record-record-non-finite'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('generated-candidate-candidate-non-finite'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(find.textContaining('% confidence'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Smart Quiz Preview keeps content visible on compact viewport with keyboard insets',
    (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 420);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);

      const preview = SmartQuizPreview(
        fingerprint: 'preview-compact-inset',
        rawText: 'Sender, receiver, and feedback in communication.',
        normalizedText: 'Sender, receiver, and feedback in communication.',
        items: [
          ParsedContentItem(
            id: 'compact-item',
            type: ParsedContentType.factualStatement,
            title: 'Communication',
            content: 'Sender, receiver, and feedback in communication.',
            raw: 'Sender, receiver, and feedback in communication.',
            sourceIndex: 0,
            confidence: 0.9,
          ),
        ],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'compact-record',
            sourceRaw: 'Sender, receiver, and feedback in communication.',
            sourceIndex: 0,
            type: StructuredRecordType.statementFact,
            title: 'Communication',
            content: 'Sender, receiver, and feedback in communication.',
            confidence: 0.9,
          ),
        ],
        estimatedQuestionCount: 1,
        averageConfidence: 0.9,
      );

      final generator = _FakeQuizGeneratorService(
        SmartQuizGenerationResult(
          preview: preview,
          candidates: [
            _candidate(
              id: 'compact-candidate',
              question: 'Who receives the message in communication?',
              type: QuizType.identification,
              options: const ['Sender', 'Receiver', 'Channel', 'Noise'],
              correctIndex: 1,
            ),
          ],
          discardedCount: 0,
          validationWarnings: const [],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: const {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review structure'), findsOneWidget);
      expect(find.text('Quiz items'), findsOneWidget);
      expect(find.text('Use these quiz items'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('generated-candidate-compact-candidate'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );

      Object? exception;
      while ((exception = tester.takeException()) != null) {
        fail('Unexpected preview exception: $exception');
      }
    },
  );

  testWidgets(
    'Smart Quiz Preview renders candidates with legacy unknown type ids',
    (tester) async {
      const preview = SmartQuizPreview(
        fingerprint: 'preview-legacy-type-id',
        rawText: 'Sender and receiver are communication elements.',
        normalizedText: 'Sender and receiver are communication elements.',
        items: [
          ParsedContentItem(
            id: 'legacy-item',
            type: ParsedContentType.factualStatement,
            title: 'Communication elements',
            content: 'Sender and receiver are communication elements.',
            raw: 'Sender and receiver are communication elements.',
            sourceIndex: 0,
            confidence: 0.9,
          ),
        ],
        groups: [],
        records: [
          StructuredQuizRecord(
            id: 'legacy-record',
            sourceRaw: 'Sender and receiver are communication elements.',
            sourceIndex: 0,
            type: StructuredRecordType.statementFact,
            title: 'Communication elements',
            content: 'Sender and receiver are communication elements.',
            confidence: 0.9,
          ),
        ],
        estimatedQuestionCount: 1,
        averageConfidence: 0.9,
      );

      const legacyCandidate = SmartQuizCandidate(
        id: 'legacy-candidate',
        question: 'Name one communication element.',
        options: ['Sender'],
        correctIndex: 0,
        difficulty: 'medium',
        questionTypeId: 'legacy_short_answer',
        confidence: 0.88,
        traceability: QuizSourceTraceModel(
          sourceRaw: 'Sender and receiver are communication elements.',
          parsedItemId: 'legacy-item',
          sourceIndex: 0,
          parserType: 'legacy',
          confidenceScore: 0.9,
        ),
      );

      final generator = _FakeQuizGeneratorService(
        const SmartQuizGenerationResult(
          preview: preview,
          candidates: [legacyCandidate],
          discardedCount: 0,
          validationWarnings: <String>[],
          usedFallbackCount: 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: 'medium',
            quizTypes: {QuizType.identification},
            usesOfflineExtraction: true,
            modeLabel: 'Offline Smart Mode',
            quizGeneratorService: generator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Quiz items'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('generated-candidate-legacy-candidate'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(find.text('Use these quiz items'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

SmartQuizCandidate _candidate({
  required String id,
  required String question,
  required QuizType type,
  required List<String> options,
  required int correctIndex,
}) {
  return SmartQuizCandidate(
    id: id,
    question: question,
    options: options,
    correctIndex: correctIndex,
    difficulty: 'medium',
    questionTypeId: type.id,
    confidence: 0.92,
    traceability: const QuizSourceTraceModel(
      sourceRaw: 'source text',
      parsedItemId: 'item-1',
      sourceIndex: 0,
      parserType: 'term_definition',
      confidenceScore: 0.92,
    ),
  );
}

class _FakeQuizGeneratorService extends QuizGeneratorService {
  _FakeQuizGeneratorService(this.result);

  final SmartQuizGenerationResult result;

  @override
  SmartQuizGenerationResult generateAvailabilityFromPreview({
    required String noteText,
    required SmartQuizPreview preview,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    String? sourceFile,
    bool preserveSourceWording = false,
    int perTypeCap = 100,
  }) {
    return result;
  }
}

class _RecoveringPreviewGeneratorService extends _FakeQuizGeneratorService {
  _RecoveringPreviewGeneratorService({
    required SmartQuizGenerationResult result,
    required this.thinPreview,
    required this.recoveredPreview,
  }) : super(result);

  final SmartQuizPreview thinPreview;
  final SmartQuizPreview recoveredPreview;
  int buildPreviewCalls = 0;

  @override
  SmartQuizPreview buildPreviewSync({
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    bool preserveSourceWording = false,
  }) {
    return thinPreview;
  }

  @override
  Future<SmartQuizPreview> buildPreview({
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    bool preserveSourceWording = false,
    bool forceRefresh = false,
  }) async {
    buildPreviewCalls += 1;
    return recoveredPreview;
  }
}

class _PreviewRouteHarness extends StatefulWidget {
  const _PreviewRouteHarness({
    required this.preview,
    required this.quizGeneratorService,
    required this.quizTypes,
  });

  final SmartQuizPreview preview;
  final QuizGeneratorService quizGeneratorService;
  final Set<QuizType> quizTypes;

  @override
  State<_PreviewRouteHarness> createState() => _PreviewRouteHarnessState();
}

class _PreviewRouteHarnessState extends State<_PreviewRouteHarness> {
  late SmartQuizPreview _latestPreview;

  @override
  void initState() {
    super.initState();
    _latestPreview = widget.preview;
  }

  Future<void> _openPreview() async {
    final reviewed = await Navigator.of(context).push<SmartQuizPreview>(
      MaterialPageRoute(
        builder: (_) => SmartQuizPreviewScreen(
          initialPreview: _latestPreview,
          difficulty: 'medium',
          quizTypes: widget.quizTypes,
          usesOfflineExtraction: true,
          modeLabel: 'Offline Smart Mode',
          quizGeneratorService: widget.quizGeneratorService,
        ),
      ),
    );
    if (!mounted || reviewed == null) {
      return;
    }
    setState(() {
      _latestPreview = reviewed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: _openPreview,
          child: const Text('Open preview'),
        ),
      ),
    );
  }
}
