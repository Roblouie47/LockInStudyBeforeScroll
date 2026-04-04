import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/features/quiz/presentation/quiz_unlock_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lockin/native');

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getQuestions':
              return <Map<String, Object?>>[
                _questionRow(
                  id: 1,
                  prompt: 'Question 1 prompt',
                  correctIndex: 0,
                  optionA: 'Correct 1',
                  optionB: 'Wrong 1',
                ),
                _questionRow(
                  id: 2,
                  prompt: 'Question 2 prompt',
                  correctIndex: 1,
                  optionA: 'Wrong 2',
                  optionB: 'Correct 2',
                ),
              ];
            case 'recordQuizSessionDuration':
              return null;
            default:
              return null;
          }
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'quiz answers play happy then sad persona reactions without stacking',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: 'manual.practice.reaction',
            practiceMode: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Question 1 prompt'), findsOneWidget);

      await tester.tap(find.text('Correct 1'));
      await tester.pump();

      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-container'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-happy-1'),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 280));
      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-happy-5'),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('Question 2 prompt'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-container'),
        ),
        findsNothing,
      );

      await tester.tap(find.text('Wrong 2'));
      await tester.pump();

      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-container'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-sad-1'),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 280));
      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-sad-5'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('quiz-answer-reaction-container'),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 4));
    },
  );
}

Map<String, Object?> _questionRow({
  required int id,
  required String prompt,
  required int correctIndex,
  required String optionA,
  required String optionB,
}) {
  return <String, Object?>{
    'id': id,
    'note_id': 1,
    'question_text': prompt,
    'option_a': optionA,
    'option_b': optionB,
    'option_c': '',
    'option_d': '',
    'correct_option': correctIndex,
    'difficulty': 'medium',
    'source_file': 'reaction_source.txt',
    'question_type': 'multiple_choice',
  };
}
