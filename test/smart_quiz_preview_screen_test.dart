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
    expect(find.text('True or False (1)'), findsOneWidget);
    expect(find.text('Identification (1)'), findsOneWidget);
    expect(find.text('Multiple Choice (2)'), findsOneWidget);
    expect(find.text('Flashcard (0)'), findsWidgets);
    expect(find.text('Topic Groups'), findsNothing);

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
    expect(find.text('Identification (1)'), findsOneWidget);
    expect(find.text('True or False (1)'), findsOneWidget);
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
