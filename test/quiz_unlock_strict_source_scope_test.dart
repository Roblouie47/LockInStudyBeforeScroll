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
  const roundRobinPackageName = 'com.example.locked.round_robin';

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
    'strict assigned quiz rotates selected source quiz sets per question for round-robin mode',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final roundRobinConfig = LockedAppQuizConfig(
        requiredCorrectAnswers: 4,
        relockIntervalMinutes: 5,
        quizTypeIds: const <String>['true_false'],
        sourceFileNames: const <String>['set_a.txt', 'set_b.txt'],
        questionCountByType: const <QuizType, int>{QuizType.trueFalse: 4},
        sourceMode: LockedAppQuizSourceMode.roundRobinPerQuestion,
      );

      SharedPreferences.setMockInitialValues({
        LockedAppQuizService.configPrefsKey: jsonEncode(<String, Object?>{
          roundRobinPackageName: roundRobinConfig.toMap(),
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
                if (source == 'set_a.txt') {
                  return <Map<String, Object?>>[
                    _trueFalseQuestionRow(source, id: 1, prompt: 'A1'),
                    _trueFalseQuestionRow(source, id: 2, prompt: 'A2'),
                  ];
                }
                if (source == 'set_b.txt') {
                  return <Map<String, Object?>>[
                    _trueFalseQuestionRow(source, id: 11, prompt: 'B1'),
                    _trueFalseQuestionRow(source, id: 12, prompt: 'B2'),
                  ];
                }
                return <Map<String, Object?>>[];
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
              case 'setTemporaryUnlock':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: roundRobinPackageName,
            enforceAssignedQuiz: true,
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.textContaining('A1'), findsOneWidget);

      Future<void> answerCurrentQuestion() async {
        final trueButton = find.widgetWithText(FilledButton, 'True').first;
        await tester.ensureVisible(trueButton);
        await tester.pumpAndSettle();
        await tester.tap(trueButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
      }

      await answerCurrentQuestion();
      expect(find.textContaining('B1'), findsOneWidget);

      await answerCurrentQuestion();
      expect(find.textContaining('A2'), findsOneWidget);

      await answerCurrentQuestion();
      expect(find.textContaining('B2'), findsOneWidget);
    },
  );

  testWidgets(
    'strict unlock does not show setup card before first question render',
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
                final args = Map<String, Object?>.from(
                  call.arguments as Map<dynamic, dynamic>,
                );
                final source = (args['sourceFile'] as String?) ?? '';
                await Future<void>.delayed(const Duration(milliseconds: 180));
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
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Lock Quiz Settings'), findsNothing);
      expect(find.text('Quiz types (single or mixed)'), findsNothing);
      expect(find.text('Re-lock interval (minutes)'), findsNothing);

      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/2'), findsOneWidget);
      expect(find.text('Lock Quiz Settings'), findsNothing);
      expect(find.text('Quiz types (single or mixed)'), findsNothing);
    },
  );

  testWidgets(
    'practice fresh start uses frozen IDs instead of restoring prior membership',
    (tester) async {
      final sessionKey = _practiceSessionStorageKey(
        packageName: packageName,
        requestedSourceFiles: const <String>['set_a.txt', 'set_b.txt'],
        typeIds: const <String>['true_false'],
        typeCounts: const <String>['true_false:2'],
        practiceQuestionLimit: 2,
        shuffleQuestions: false,
      );

      SharedPreferences.setMockInitialValues({
        sessionKey: jsonEncode(<String, Object?>{
          'challenge_question_ids': <int>[1],
          'practice_pool_question_ids': <int>[1],
          'question_index': 0,
          'correct_count': 0,
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: packageName,
            practiceMode: true,
            shuffleQuestions: false,
            initialSourceFiles: <String>['set_a.txt', 'set_b.txt'],
            initialQuizTypeIds: <String>['true_false'],
            practiceQuestionCountByType: <QuizType, int>{
              QuizType.trueFalse: 2,
            },
            practiceQuestionLimit: 2,
            frozenPracticeQuestionIds: <int>[2],
            resetPersistedSessionOnLoad: true,
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/1'), findsOneWidget);
      expect(find.textContaining('prompt from set_b.txt'), findsOneWidget);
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
      expect(find.text('Spaced repetition mode'), findsNothing);
      expect(find.text('Weak-topic focus'), findsNothing);
      expect(find.textContaining('Weak topics:'), findsNothing);
      expect(find.text('Source file'), findsNothing);
      expect(find.text('All sources'), findsNothing);
      expect(find.text('Re-lock interval (minutes)'), findsOneWidget);
      expect(find.text('Custom interval (1-240)'), findsOneWidget);
    },
  );

  testWidgets(
    'unlock by studying shows Get New Quiz Items after exhausting a quiz type and handles no-new-items selection',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'set_a.txt'),
                  _studyFileRow(id: 2, name: 'set_b.txt'),
                ];
              case 'getQuestions':
                return <Map<String, Object?>>[
                  _trueFalseQuestionRow('set_a.txt'),
                ];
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

      expect(find.textContaining('Question 1/1'), findsOneWidget);

      final falseOption = find.widgetWithText(FilledButton, 'False');
      await tester.ensureVisible(falseOption);
      await tester.tap(falseOption);
      await tester.pumpAndSettle();

      final finishRoundButton = find.widgetWithText(FilledButton, 'Finish round');
      await tester.ensureVisible(finishRoundButton);
      expect(finishRoundButton, findsOneWidget);

      await tester.tap(finishRoundButton);
      await tester.pumpAndSettle();

      expect(find.text('All questions answered'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'No'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(FilledButton, 'Get New Quiz Items'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Get New Quiz Items'));
      await tester.pumpAndSettle();

      expect(find.text('True/False (new: 0, exhausted)'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Add Selected Type'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(FilledButton, 'Get New Quiz Items'),
        findsOneWidget,
      );
      expect(find.textContaining('Question 1/'), findsNothing);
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

String _practiceSessionStorageKey({
  required String packageName,
  required List<String> requestedSourceFiles,
  required List<String> typeIds,
  required List<String> typeCounts,
  required int practiceQuestionLimit,
  required bool shuffleQuestions,
}) {
  final normalizedSourceFiles = requestedSourceFiles
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .toList(growable: false)
    ..sort();
  final normalizedTypeIds = typeIds
      .map((value) => value.trim().toLowerCase())
      .where((value) => value.isNotEmpty)
      .toList(growable: false)
    ..sort();
  final normalizedTypeCounts = typeCounts
      .map((value) => value.trim().toLowerCase())
      .where((value) => value.isNotEmpty)
      .toList(growable: false)
    ..sort();

  final parts = <String>[
    packageName.trim().toLowerCase(),
    shuffleQuestions ? 'shuffle' : 'ordered',
    '',
    '10',
    practiceQuestionLimit.toString(),
    'practice',
    normalizedSourceFiles.join(','),
    normalizedTypeIds.join(','),
    normalizedTypeCounts.join(','),
  ];

  final scopeKey = base64Url.encode(utf8.encode(parts.join('|')));
  return 'quiz_unlock_session_$scopeKey';
}

Map<String, Object?> _trueFalseQuestionRow(
  String sourceFile, {
  int? id,
  String? prompt,
}) {
  final normalizedSource = sourceFile.trim().toLowerCase();
  final resolvedId =
      id ?? (normalizedSource == 'set_a.txt' ? 1 : 2);
  return <String, Object?>{
    'id': resolvedId,
    'note_id': 1,
    'question_text': prompt ?? 'True or False: prompt from $sourceFile',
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
