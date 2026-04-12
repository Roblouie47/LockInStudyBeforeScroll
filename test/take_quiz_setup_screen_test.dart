import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/available_quiz_set_service.dart';
import 'package:lockin_study_before_scroll/features/quiz/presentation/take_quiz_setup_screen.dart';

void main() {
  AvailableQuizSet buildSet({
    required int id,
    required String name,
    required int questionCount,
    required Set<QuizType> quizTypes,
    Map<QuizType, int>? questionCountByType,
    String difficulty = 'medium',
  }) {
    return AvailableQuizSet(
      file: StudyFileModel(
        id: id,
        fileName: name,
        fileType: 'pptx',
        extractedText: 'Sample extracted text',
        createdAt: DateTime(2026, 1, id),
      ),
      questionCount: questionCount,
      quizTypes: quizTypes,
      questionCountByType:
          questionCountByType ??
          <QuizType, int>{
            for (final type in quizTypes)
              type: quizTypes.length == 1 ? questionCount : 1,
          },
      difficulty: difficulty,
    );
  }

  testWidgets('quiz sets can be selected directly before choosing order', (
    tester,
  ) async {
    AvailableQuizSet? startedSet;
    Map<QuizType, int>? startedCounts;
    PracticeQuizOrderMode? startedOrder;
    int? startedItemCount;

    await tester.pumpWidget(
      MaterialApp(
        home: TakeQuizSetupScreen(
          quizSetLoader: () async => <AvailableQuizSet>[
            buildSet(
              id: 1,
              name: 'Lesson 1.pdf',
              questionCount: 8,
              quizTypes: {QuizType.identification, QuizType.multipleChoice},
              questionCountByType: const {
                QuizType.identification: 5,
                QuizType.multipleChoice: 3,
              },
            ),
            buildSet(
              id: 2,
              name: 'Lesson 2.docx',
              questionCount: 5,
              quizTypes: {QuizType.trueFalse},
              questionCountByType: const {QuizType.trueFalse: 5},
              difficulty: 'easy',
            ),
          ],
          onStartQuiz:
              (
                context,
                quizSet,
                selectedQuestionCountByType,
                orderMode,
                itemCount,
              ) async {
                startedSet = quizSet;
                startedCounts = selectedQuestionCountByType;
                startedOrder = orderMode;
                startedItemCount = itemCount;
              },
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Take a Quiz'), findsOneWidget);
    expect(find.textContaining('Watch Ad'), findsNothing);
    expect(find.textContaining('Watch ad'), findsNothing);
    expect(find.text('Lesson 1.pdf'), findsOneWidget);
    expect(find.text('Lesson 2.docx'), findsOneWidget);
    expect(find.text('Available: 8'), findsOneWidget);
    await tester.tap(find.text('Lesson 2.docx'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Random / Shuffled'), findsOneWidget);
    expect(find.text('In Order'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Quiz'));
    await tester.pumpAndSettle();

    expect(startedSet?.file.fileName, 'Lesson 2.docx');
    expect(startedCounts, const {QuizType.trueFalse: 5});
    expect(startedOrder, PracticeQuizOrderMode.shuffled);
    expect(startedItemCount, 5);
  });

  testWidgets(
    'item count customization respects the selected quiz set maximum and keeps order mode independent',
    (tester) async {
      AvailableQuizSet? startedSet;
      Map<QuizType, int>? startedCounts;
      PracticeQuizOrderMode? startedOrder;
      int? startedItemCount;

      await tester.pumpWidget(
        MaterialApp(
          home: TakeQuizSetupScreen(
            quizSetLoader: () async => <AvailableQuizSet>[
              buildSet(
                id: 1,
                name: 'Lesson 1.pdf',
                questionCount: 8,
                quizTypes: {QuizType.identification, QuizType.multipleChoice},
                questionCountByType: const {
                  QuizType.identification: 5,
                  QuizType.multipleChoice: 3,
                },
              ),
            ],
            onStartQuiz:
                (
                  context,
                  quizSet,
                  selectedQuestionCountByType,
                  orderMode,
                  itemCount,
                ) async {
                  startedSet = quizSet;
                  startedCounts = selectedQuestionCountByType;
                  startedOrder = orderMode;
                  startedItemCount = itemCount;
                },
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Available: 8'), findsOneWidget);
      expect(find.text('Selected: 8'), findsOneWidget);
      expect(find.text('Identification'), findsWidgets);
      expect(find.text('Multiple Choice'), findsWidgets);

      final decreaseButton = find.byTooltip('Decrease Multiple Choice count');
      await tester.scrollUntilVisible(decreaseButton, 200);
      await tester.pumpAndSettle();
      await tester.tap(decreaseButton);
      await tester.pumpAndSettle();
      await tester.tap(decreaseButton);
      await tester.pumpAndSettle();
      await tester.tap(decreaseButton);
      await tester.pumpAndSettle();

      expect(find.text('Selected: 5'), findsOneWidget);

      final increaseButton = find.byTooltip('Increase Multiple Choice count');
      await tester.scrollUntilVisible(increaseButton, 200);
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tester.tap(increaseButton);
        await tester.pumpAndSettle();
      }

      expect(find.text('Selected: 8'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('In Order'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pumpAndSettle();
      final decreaseIdentification = find.byTooltip(
        'Decrease Identification count',
      );
      await tester.scrollUntilVisible(decreaseIdentification, 200);
      await tester.pumpAndSettle();
      await tester.tap(decreaseIdentification);
      await tester.pumpAndSettle();

      expect(find.text('Selected: 7'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Quiz'));
      await tester.pumpAndSettle();

      expect(startedSet?.file.fileName, 'Lesson 1.pdf');
      expect(startedCounts, const {
        QuizType.identification: 4,
        QuizType.multipleChoice: 3,
      });
      expect(startedOrder, PracticeQuizOrderMode.inOrder);
      expect(startedItemCount, 7);
    },
  );

  testWidgets(
    'users can choose available quiz types and the quiz starts with only those types',
    (tester) async {
      Map<QuizType, int>? startedCounts;
      int? startedItemCount;

      await tester.pumpWidget(
        MaterialApp(
          home: TakeQuizSetupScreen(
            quizSetLoader: () async => <AvailableQuizSet>[
              buildSet(
                id: 1,
                name: 'Lesson 1.pdf',
                questionCount: 8,
                quizTypes: {
                  QuizType.identification,
                  QuizType.multipleChoice,
                  QuizType.flashcard,
                },
                questionCountByType: const {
                  QuizType.identification: 4,
                  QuizType.multipleChoice: 3,
                  QuizType.flashcard: 1,
                },
              ),
            ],
            onStartQuiz:
                (
                  context,
                  quizSet,
                  selectedQuestionCountByType,
                  orderMode,
                  itemCount,
                ) async {
                  startedCounts = selectedQuestionCountByType;
                  startedItemCount = itemCount;
                },
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('True/False (0)'), findsNothing);
      expect(find.text('Identification'), findsWidgets);
      expect(find.text('Multiple Choice'), findsWidgets);
      expect(find.text('Flashcard'), findsWidgets);

      await tester.scrollUntilVisible(find.text('Clear All'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear All'));
      await tester.pumpAndSettle();
      expect(
        find.text('Select at least one quiz type to continue.'),
        findsOneWidget,
      );
      expect(find.text('Available: 8'), findsNothing);

      await tester.tap(find.byTooltip('Increase Identification count'));
      await tester.pumpAndSettle();
      expect(find.text('Available: 4'), findsWidgets);
      expect(find.text('Selected: 1'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Quiz'));
      await tester.pumpAndSettle();

      expect(startedCounts, const {QuizType.identification: 1});
      expect(startedItemCount, 1);
    },
  );

  testWidgets(
    'plus and minus support tap-and-hold auto stepping while preserving single-step taps',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TakeQuizSetupScreen(
            quizSetLoader: () async => <AvailableQuizSet>[
              buildSet(
                id: 1,
                name: 'Lesson 1.pdf',
                questionCount: 12,
                quizTypes: {QuizType.identification},
                questionCountByType: const {
                  QuizType.identification: 12,
                },
              ),
            ],
            onStartQuiz:
                (
                  context,
                  quizSet,
                  selectedQuestionCountByType,
                  orderMode,
                  itemCount,
                ) async {},
          ),
        ),
      );

      await tester.pumpAndSettle();

      int selectedCount() {
        for (var count = 0; count <= 30; count++) {
          if (find.text('Selected: $count').evaluate().isNotEmpty) {
            return count;
          }
        }
        return 0;
      }

      final decreaseButton = find.byTooltip('Decrease Identification count');
      final increaseButton = find.byTooltip('Increase Identification count');

      await tester.scrollUntilVisible(decreaseButton, 200);
      await tester.pumpAndSettle();

      await tester.tap(decreaseButton);
      await tester.pumpAndSettle();
      expect(selectedCount(), 11);

      final holdDecreaseGesture = await tester.startGesture(
        tester.getCenter(decreaseButton),
      );
      await tester.pump(const Duration(milliseconds: 950));
      await holdDecreaseGesture.up();
      await tester.pumpAndSettle();

      final afterDecreaseHold = selectedCount();
      expect(afterDecreaseHold, lessThan(11));

      await tester.pump(const Duration(milliseconds: 400));
      expect(selectedCount(), afterDecreaseHold);

      final holdDecreaseToMinGesture = await tester.startGesture(
        tester.getCenter(decreaseButton),
      );
      await tester.pump(const Duration(seconds: 2));
      await holdDecreaseToMinGesture.up();
      await tester.pumpAndSettle();

      expect(selectedCount(), 0);

      await tester.tap(decreaseButton);
      await tester.pumpAndSettle();
      expect(selectedCount(), 0);

      await tester.tap(increaseButton);
      await tester.pumpAndSettle();
      expect(selectedCount(), 1);

      final holdIncreaseGesture = await tester.startGesture(
        tester.getCenter(increaseButton),
      );
      await tester.pump(const Duration(milliseconds: 950));
      await holdIncreaseGesture.up();
      await tester.pumpAndSettle();

      final afterIncreaseHold = selectedCount();
      expect(afterIncreaseHold, greaterThan(1));

      await tester.pump(const Duration(milliseconds: 400));
      expect(selectedCount(), afterIncreaseHold);

      final holdIncreaseToMaxGesture = await tester.startGesture(
        tester.getCenter(increaseButton),
      );
      await tester.pump(const Duration(seconds: 2));
      await holdIncreaseToMaxGesture.up();
      await tester.pumpAndSettle();

      expect(selectedCount(), 12);

      await tester.tap(increaseButton);
      await tester.pumpAndSettle();
      expect(selectedCount(), 12);
    },
  );

  testWidgets('shows empty state when no quiz sets exist', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TakeQuizSetupScreen(quizSetLoader: _emptyQuizSetLoader),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('No quiz sets yet'), findsOneWidget);
    expect(find.text('Create a quiz set in Upload first.'), findsOneWidget);
  });
}

Future<List<AvailableQuizSet>> _emptyQuizSetLoader() async =>
    const <AvailableQuizSet>[];
