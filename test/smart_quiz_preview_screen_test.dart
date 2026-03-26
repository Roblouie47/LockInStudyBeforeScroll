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
    expect(find.text('Flashcard (0)'), findsOneWidget);
    expect(find.text('Topic Groups'), findsNothing);

    expect(find.text('Which city is the capital of Japan?'), findsOneWidget);
    expect(find.text('Which element is needed for fire?'), findsOneWidget);
    expect(
      find.text(
        'Identify the term described by: sharing information between people.',
      ),
      findsOneWidget,
    );
    expect(find.text('The capital of Japan is Tokyo.'), findsOneWidget);

    await tester.ensureVisible(find.text('Multiple Choice (2)'));
    await tester.tap(find.text('Multiple Choice (2)'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.text('Which city is the capital of Japan?'), findsOneWidget);
    expect(find.text('Which element is needed for fire?'), findsOneWidget);
    expect(
      find.text(
        'Identify the term described by: sharing information between people.',
      ),
      findsNothing,
    );
    expect(find.text('The capital of Japan is Tokyo.'), findsNothing);

    await tester.ensureVisible(find.text('Flashcard (0)'));
    await tester.tap(find.text('Flashcard (0)'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(
      find.text('No Flashcard items are available from the current structure.'),
      findsOneWidget,
    );
  });

  testWidgets('Smart Quiz Preview shows structured records before final generation', (
    tester,
  ) async {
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
          fields: {'term': 'Communication', 'definition': 'sharing information'},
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
    expect(find.text('Communication'), findsWidgets);
    expect(find.text('Term / Definition'), findsWidgets);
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

    await tester.ensureVisible(find.byTooltip('Edit quiz item'));
    await tester.tap(find.byTooltip('Edit quiz item'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.text('Edit Multiple Choice item'), findsOneWidget);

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

    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    expect(find.text('Add quiz item'), findsOneWidget);
    await tester.tap(find.text('True or False'));
    await tester.pumpAndSettle();

    expect(find.text('Add True or False item'), findsOneWidget);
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

    expect(find.text('Which city is the capital of Japan?'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Delete quiz item'));
    await tester.tap(find.byTooltip('Delete quiz item'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.text('Delete quiz item?'), findsOneWidget);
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
