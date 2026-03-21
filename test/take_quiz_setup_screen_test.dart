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
      difficulty: difficulty,
    );
  }

  testWidgets(
    'shows available quiz sets and starts selected set in chosen order',
    (tester) async {
      AvailableQuizSet? startedSet;
      PracticeQuizOrderMode? startedOrder;

      await tester.pumpWidget(
        MaterialApp(
          home: TakeQuizSetupScreen(
            quizSetLoader: () async => <AvailableQuizSet>[
              buildSet(
                id: 1,
                name: 'Lesson 1.pdf',
                questionCount: 8,
                quizTypes: {QuizType.identification, QuizType.multipleChoice},
              ),
              buildSet(
                id: 2,
                name: 'Lesson 2.docx',
                questionCount: 5,
                quizTypes: {QuizType.trueFalse},
                difficulty: 'easy',
              ),
            ],
            onStartQuiz: (context, quizSet, orderMode) async {
              startedSet = quizSet;
              startedOrder = orderMode;
            },
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Take a Quiz'), findsOneWidget);
      expect(find.text('Lesson 1.pdf'), findsOneWidget);
      expect(find.text('Lesson 2.docx'), findsOneWidget);
      expect(find.text('Random / Shuffled'), findsOneWidget);
      expect(find.text('In Order'), findsOneWidget);

    await tester.tap(find.text('Lesson 2.docx'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In Order'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start Quiz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Quiz'));
    await tester.pumpAndSettle();

      expect(startedSet?.file.fileName, 'Lesson 2.docx');
      expect(startedOrder, PracticeQuizOrderMode.inOrder);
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
    expect(
      find.text(
        'Create a quiz set in Upload first, then come back here to start practicing.',
      ),
      findsOneWidget,
    );
  });
}

Future<List<AvailableQuizSet>> _emptyQuizSetLoader() async =>
    const <AvailableQuizSet>[];
