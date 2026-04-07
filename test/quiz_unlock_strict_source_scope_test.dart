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
  const packageName = 'com.example.locked';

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

  late List<String> requestedSourceFiles;

  setUp(() {
    requestedSourceFiles = <String>[];

    final config = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['set_a.txt', 'set_b.txt'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
    );

    SharedPreferences.setMockInitialValues({
      LockedAppQuizService.configPrefsKey: jsonEncode(<String, Object?>{
        packageName: config.toMap(),
      }),
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[
                _studyFileRow(id: 1, name: 'set_a.txt'),
                _studyFileRow(id: 2, name: 'set_b.txt'),
              ];
            case 'getQuestionsBySourceFile':
              final args = Map<String, Object?>.from(
                call.arguments as Map<dynamic, dynamic>,
              );
              final source = (args['sourceFile'] as String?) ?? '';
              requestedSourceFiles.add(source);
              return <Map<String, Object?>>[_trueFalseQuestionRow(source)];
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
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'strict assigned quiz keeps full source scope even with an initial source hint',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: packageName,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
            initialSourceFile: 'set_a.txt',
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(
        requestedSourceFiles.toSet(),
        equals(<String>{'set_a.txt', 'set_b.txt'}),
      );
      expect(find.textContaining('Question 1/2'), findsOneWidget);
      expect(find.textContaining('Difficulty:'), findsNothing);
    },
  );

  testWidgets(
    'unlock by studying config removes quiz setup difficulty controls and keeps the remaining settings visible',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'set_a.txt'),
                  _studyFileRow(id: 2, name: 'set_b.txt'),
                ];
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              case 'recordQuizSessionDuration':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: packageName,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Unlock by Studying'), findsOneWidget);
      expect(find.text('Quiz Setup'), findsNothing);
      expect(find.textContaining('Adaptive suggestion:'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Easy'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Medium'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Hard'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Exact'), findsNothing);

      expect(find.text('Quiz types (single or mixed)'), findsOneWidget);
      expect(find.text('Spaced repetition mode'), findsOneWidget);
      expect(find.text('Weak-topic focus'), findsNothing);
      expect(find.textContaining('Weak topics:'), findsNothing);
      expect(find.text('Source file'), findsNothing);
      expect(find.text('All sources'), findsNothing);
      expect(find.text('Re-lock interval (minutes)'), findsOneWidget);
      expect(find.text('Custom interval (1-240)'), findsOneWidget);
    },
  );

  testWidgets(
    'practice source scope chips stay overflow-free on compact screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(
                    id: 1,
                    name:
                        'very_long_compact_practice_source_scope_file_name_a.txt',
                  ),
                  _studyFileRow(
                    id: 2,
                    name:
                        'very_long_compact_practice_source_scope_file_name_b.txt',
                  ),
                ];
              case 'getQuestionsBySourceFile':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<dynamic, dynamic>,
                );
                final source = (args['sourceFile'] as String?) ?? '';
                return <Map<String, Object?>>[_trueFalseQuestionRow(source)];
              case 'recordQuizSessionDuration':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: packageName,
            practiceMode: true,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );
}

Map<String, Object?> _studyFileRow({required int id, required String name}) {
  return <String, Object?>{
    'id': id,
    'file_name': name,
    'file_type': 'text',
    'extracted_text': 'content for $name',
    'created_at': DateTime.utc(2026, 1, 1).toIso8601String(),
  };
}

Map<String, Object?> _trueFalseQuestionRow(String sourceFile) {
  final normalizedSource = sourceFile.trim().toLowerCase();
  final id = normalizedSource == 'set_a.txt' ? 1 : 2;
  return <String, Object?>{
    'id': id,
    'note_id': 1,
    'question_text': 'True or False: prompt from $sourceFile',
    'option_a': 'True',
    'option_b': 'False',
    'option_c': '',
    'option_d': '',
    'correct_option': 0,
    'difficulty': 'medium',
    'source_file': sourceFile,
    'question_type': 'true_false',
  };
}
