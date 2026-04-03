import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generator_service.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/smart_quiz_preview_screen.dart';

void main() {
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
