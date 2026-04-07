import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/locked_app_quiz_service.dart';
import 'package:lockin_study_before_scroll/features/quiz/presentation/quiz_unlock_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lockin/native');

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

  Future<void> configureStrictReactionHarness() async {
    final strictConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 3,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['reaction_source.txt'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 4},
    );

    SharedPreferences.setMockInitialValues(<String, Object>{
      LockedAppQuizService.configPrefsKey: jsonEncode(<String, Object>{
        'manual.strict.reaction.happy': strictConfig.toMap(),
        'manual.strict.reaction.sad': strictConfig.toMap(),
        'manual.strict.reaction.status': strictConfig.toMap(),
      }),
      LockedAppQuizService.progressPrefsKey: jsonEncode(<String, Object>{}),
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'id': 11,
                  'file_name': 'reaction_source.txt',
                  'file_type': 'txt',
                  'extracted_text': 'reaction source',
                  'created_at': DateTime(2026, 1, 1).toIso8601String(),
                },
              ];
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[
                _questionRow(
                  id: 101,
                  prompt: 'Strict Question 1',
                  correctIndex: 0,
                  optionA: 'True',
                  optionB: 'False',
                  questionType: QuizType.trueFalse.id,
                ),
                _questionRow(
                  id: 102,
                  prompt: 'Strict Question 2',
                  correctIndex: 1,
                  optionA: 'True',
                  optionB: 'False',
                  questionType: QuizType.trueFalse.id,
                ),
                _questionRow(
                  id: 103,
                  prompt: 'Strict Question 3',
                  correctIndex: 0,
                  optionA: 'True',
                  optionB: 'False',
                  questionType: QuizType.trueFalse.id,
                ),
                _questionRow(
                  id: 104,
                  prompt: 'Strict Question 4',
                  correctIndex: 0,
                  optionA: 'True',
                  optionB: 'False',
                  questionType: QuizType.trueFalse.id,
                ),
              ];
            case 'recordStudyStat':
            case 'recordStudyAttempt':
            case 'recordQuizSessionDuration':
            case 'setTemporaryUnlock':
              return null;
            default:
              return null;
          }
        });
  }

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
                _questionRow(
                  id: 3,
                  prompt: 'Question 3 prompt',
                  correctIndex: 0,
                  optionA: 'Correct 3',
                  optionB: 'Wrong 3',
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
    'correct answers show an upper-right happy overlay for about four seconds',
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
      expect(find.text('Correct'), findsNothing);
      expect(find.text('Incorrect'), findsNothing);

      await tester.ensureVisible(find.text('Correct 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Correct 1'));
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-happy-1')),
        findsOneWidget,
      );

      final overlayCenter = tester.getCenter(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
      );
      final screenSize =
          tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(overlayCenter.dx, greaterThan(screenSize.width * 0.68));
      expect(overlayCenter.dy, lessThan(screenSize.height * 0.34));

      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-happy-4')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 3200));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 900));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsNothing,
      );

      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'wrong answers show an upper-right sad overlay for about four seconds',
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

      await tester.ensureVisible(find.text('Wrong 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wrong 1'));
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-sad-1')),
        findsOneWidget,
      );

      final overlayCenter = tester.getCenter(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
      );
      final screenSize =
          tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(overlayCenter.dx, greaterThan(screenSize.width * 0.68));
      expect(overlayCenter.dy, lessThan(screenSize.height * 0.34));
      expect(find.text('Review the correct answer'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-sad-4')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 3200));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 900));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsNothing,
      );

      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'Unlock by Studying uses a readable status panel and stays overflow-free on compact sizes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await configureStrictReactionHarness();

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: 'manual.strict.reaction.status',
            practiceMode: false,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      expect(
        find.byKey(const ValueKey<String>('quiz-unlock-status-panel')),
        findsOneWidget,
      );
      expect(find.textContaining('Question 1/'), findsOneWidget);
      expect(find.text('Correct: 0'), findsOneWidget);
      expect(find.textContaining('Progress: 0/'), findsOneWidget);
      expect(find.textContaining('Current pool:'), findsOneWidget);

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );

  testWidgets(
    'strict unlock flow shows happy reaction overlay for correct answers',
    (tester) async {
      await configureStrictReactionHarness();

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: 'manual.strict.reaction.happy',
            practiceMode: false,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Strict Question 1'), findsOneWidget);

      final trueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(trueButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'True').first);
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-happy-1')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-happy-4')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'strict unlock flow shows sad reaction overlay for wrong answers',
    (tester) async {
      await configureStrictReactionHarness();

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: 'manual.strict.reaction.sad',
            practiceMode: false,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Strict Question 1'), findsOneWidget);

      final falseButton = find.widgetWithText(FilledButton, 'False').first;
      await tester.ensureVisible(falseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'False').first);
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-overlay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-sad-1')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey<String>('quiz-answer-reaction-sad-4')),
        findsOneWidget,
      );
    },
  );
}

Map<String, Object?> _questionRow({
  required int id,
  required String prompt,
  required int correctIndex,
  required String optionA,
  required String optionB,
  String questionType = 'multiple_choice',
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
    'question_type': questionType,
  };
}
