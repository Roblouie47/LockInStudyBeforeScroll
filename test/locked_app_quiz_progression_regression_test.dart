import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/locked_app_quiz_service.dart';
import 'package:lockin_study_before_scroll/core/services/sync_queue_service.dart';
import 'package:lockin_study_before_scroll/features/quiz/presentation/quiz_unlock_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const nativeChannel = MethodChannel('lockin/native');
  const packageName = 'com.example.progression.regression';
  const fullSetPackageName = 'com.example.progression.fullset';
  const addOtherTypePackageName = 'com.example.progression.add_other_types';
  const thresholdSeparateFinalPackageName =
      'com.example.progression.threshold_separate_final';
  const sevenItemsTwoCorrectPackageName =
      'com.example.progression.seven_items_two_correct';
  const continuationPersistencePackageName =
      'com.example.progression.continuation_persistence';
  const continuationPersistence24PackageName =
      'com.example.progression.continuation_persistence_24';
  const sharedPoolPackageA = 'com.example.progression.shared_pool_a';
  const sharedPoolPackageB = 'com.example.progression.shared_pool_b';
  const allSourceSharedPackageA = 'com.example.progression.all_source_shared_a';
  const allSourceSharedPackageB = 'com.example.progression.all_source_shared_b';
  const sharedNumberingPackageA = 'com.example.progression.shared_numbering_a';
  const sharedNumberingPackageB = 'com.example.progression.shared_numbering_b';
  const isolatedSourcePackageA = 'com.example.progression.isolated_source_a';
  const isolatedSourcePackageB = 'com.example.progression.isolated_source_b';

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

  setUp(() {
    final config = LockedAppQuizConfig(
      requiredCorrectAnswers: 2,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>[
        'true_false',
        'identification',
        'evaluation',
        'matching',
      ],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{
        QuizType.trueFalse: 3,
        QuizType.identification: 5,
        QuizType.evaluation: 1,
        QuizType.matching: 1,
      },
    );

    final fullSetConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
    );

    final thresholdSeparateFinalConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 2,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 3},
    );

    final addOtherTypeConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 3},
    );

    final sevenItemsTwoCorrectConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 2,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 7},
    );

    final continuationPersistenceConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 2,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
    );

    final sharedPoolConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
    );

    final isolatedSourceAConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 3},
    );

    final isolatedSourceBConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-b'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 3},
    );

    final allSourceSharedConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 1,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>[],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
    );

    final sharedNumberingConfig = LockedAppQuizConfig(
      requiredCorrectAnswers: 4,
      relockIntervalMinutes: 5,
      quizTypeIds: const <String>['true_false'],
      sourceFileNames: const <String>['lesson-a'],
      questionCountByType: const <QuizType, int>{QuizType.trueFalse: 3},
    );

    SharedPreferences.setMockInitialValues({
      LockedAppQuizService.configPrefsKey: jsonEncode(<String, Object?>{
        packageName: config.toMap(),
        fullSetPackageName: fullSetConfig.toMap(),
        addOtherTypePackageName: addOtherTypeConfig.toMap(),
        thresholdSeparateFinalPackageName: thresholdSeparateFinalConfig.toMap(),
        sevenItemsTwoCorrectPackageName: sevenItemsTwoCorrectConfig.toMap(),
        continuationPersistencePackageName: continuationPersistenceConfig
            .toMap(),
        continuationPersistence24PackageName: continuationPersistenceConfig
            .toMap(),
        sharedPoolPackageA: sharedPoolConfig.toMap(),
        sharedPoolPackageB: sharedPoolConfig.toMap(),
        allSourceSharedPackageA: allSourceSharedConfig.toMap(),
        allSourceSharedPackageB: allSourceSharedConfig.toMap(),
        sharedNumberingPackageA: sharedNumberingConfig.toMap(),
        sharedNumberingPackageB: sharedNumberingConfig.toMap(),
        isolatedSourcePackageA: isolatedSourceAConfig.toMap(),
        isolatedSourcePackageB: isolatedSourceBConfig.toMap(),
      }),
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, null);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'unlock threshold is 2 while configured pool remains 10 and next session continues with remaining items',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: _LockedQuizHost(packageName: packageName)),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/10'), findsOneWidget);
      expect(find.textContaining('Progress: 0/10'), findsOneWidget);

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      final debugTexts = tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data)
          .whereType<String>()
          .where((value) => value.trim().isNotEmpty)
          .toList(growable: false);
      // ignore: avoid_print
      print('DEBUG_AFTER_FIRST_ANSWER: $debugTexts');

      await tester.pump(const Duration(seconds: 5));
      final debugTextsAfterFiveSeconds = tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data)
          .whereType<String>()
          .where((value) => value.trim().isNotEmpty)
          .toList(growable: false);
      // ignore: avoid_print
      print('DEBUG_AFTER_FIVE_SECONDS: $debugTextsAfterFiveSeconds');
      final dynamic debugState = tester.state(find.byType(QuizUnlockScreen));
      // ignore: avoid_print
      print(
        'DEBUG_STATE: index=${debugState.debugCurrentQuestionIndex} count=${debugState.debugChallengeQuestionCount} correct=${debugState.debugCorrectCount} awaiting=${debugState.debugCurrentQuestionAwaitingNext}',
      );
      // ignore: avoid_print
      print('DEBUG_ANSWER_STATES: ${debugState.debugAnswerStates}');
      // ignore: avoid_print
      print(
        'DEBUG_SUBMITTING_SPINNERS: ${find.byType(CircularProgressIndicator).evaluate().length}',
      );

      expect(find.textContaining('Question 2/'), findsOneWidget);
      expect(find.textContaining('Progress: 1/10'), findsOneWidget);

      final secondTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(secondTrueButton);
      await tester.tap(secondTrueButton);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final debugAfterSecondAnswer = tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data)
          .whereType<String>()
          .where((value) => value.trim().isNotEmpty)
          .toList(growable: false);
      // ignore: avoid_print
      print('DEBUG_AFTER_SECOND_ANSWER: $debugAfterSecondAnswer');

      expect(temporaryUnlockCalls, 1);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      final savedConfig = await LockedAppQuizService.loadConfig(packageName);
      expect(savedConfig.requiredCorrectAnswers, 2);
      expect(savedConfig.totalItemCount, 10);
      expect(savedConfig.itemCountFor(QuizType.trueFalse), 3);
      expect(savedConfig.itemCountFor(QuizType.identification), 5);
      expect(savedConfig.itemCountFor(QuizType.evaluation), 1);
      expect(savedConfig.itemCountFor(QuizType.matching), 1);

      final progress = await LockedAppQuizService.loadProgress(packageName);
      expect(progress.masteredQuestionKeys.length, 2);

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/8'), findsOneWidget);
      expect(find.textContaining('Progress: 2/10'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'configured locked pool stays at 10 even when the source set has extra unused questions',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRowsWithExtras();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: _LockedQuizHost(packageName: packageName)),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/10'), findsOneWidget);
      expect(find.textContaining('Current pool: 0/10'), findsOneWidget);
      expect(find.textContaining('Statement 4'), findsNothing);
      expect(find.textContaining('Identification 6'), findsNothing);

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      final secondTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(secondTrueButton);
      await tester.tap(secondTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 1);

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/8'), findsOneWidget);
      expect(find.textContaining('Current pool: 2/10'), findsOneWidget);
      expect(find.textContaining('Statement 4'), findsNothing);
      expect(find.textContaining('Statement 5'), findsNothing);
      expect(find.textContaining('Identification 6'), findsNothing);
      expect(find.textContaining('Identification 7'), findsNothing);

      final savedConfig = await LockedAppQuizService.loadConfig(packageName);
      final savedProgress = await LockedAppQuizService.loadProgress(
        packageName,
      );
      expect(savedConfig.totalItemCount, 10);
      expect(savedConfig.requiredCorrectAnswers, 2);
      expect(savedProgress.currentPoolQuestionKeys.length, 10);
      expect(savedProgress.answeredCountSnapshot, 2);
      expect(savedProgress.totalPoolCountSnapshot, 10);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'shows final full-set score sheet when configured locked pool is fully completed',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: fullSetPackageName),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/2'), findsOneWidget);

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 1);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      final secondTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(secondTrueButton);
      await tester.tap(secondTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Quiz set completed'), findsOneWidget);
      expect(find.text('Final score'), findsOneWidget);
      expect(find.text('Retry Wrong Answers'), findsNothing);

      final openAppButton = find.widgetWithText(FilledButton, 'Open App');
      expect(openAppButton, findsOneWidget);
      await tester.tap(openAppButton);
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'final score shows Retry Wrong Answers when wrong answers exist and retries only wrong items',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: fullSetPackageName),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 1);

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      final secondFalseButton = find
          .widgetWithText(FilledButton, 'False')
          .first;
      await tester.ensureVisible(secondFalseButton);
      await tester.tap(secondFalseButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Quiz set completed'), findsOneWidget);
      expect(find.text('Final score'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Open App'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Close'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Retry Wrong Answers'),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(FilledButton, 'Retry Wrong Answers'),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/1'), findsOneWidget);
      expect(find.textContaining('Statement 2'), findsOneWidget);
      expect(find.textContaining('Statement 1'), findsNothing);
      expect(temporaryUnlockCalls, 1);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'retry wrong answers session survives recreation and still retries only wrong items',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      Future<void> pumpHost() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: _LockedQuizHost(packageName: fullSetPackageName),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      await pumpHost();
      await openLockedQuiz();

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 1);

      await openLockedQuiz();

      final secondFalseButton = find
          .widgetWithText(FilledButton, 'False')
          .first;
      await tester.ensureVisible(secondFalseButton);
      await tester.tap(secondFalseButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Quiz set completed'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Retry Wrong Answers'),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(FilledButton, 'Retry Wrong Answers'),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/1'), findsOneWidget);
      expect(find.textContaining('Statement 2'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await pumpHost();
      await openLockedQuiz();

      expect(find.textContaining('Question 1/1'), findsOneWidget);
      expect(find.textContaining('Statement 2'), findsOneWidget);

      final retryTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(retryTrueButton);
      await tester.tap(retryTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Quiz set completed'), findsNothing);
      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'final score Close action still works when Retry Wrong Answers is available',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: fullSetPackageName),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(temporaryUnlockCalls, 1);

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      final secondFalseButton = find
          .widgetWithText(FilledButton, 'False')
          .first;
      await tester.ensureVisible(secondFalseButton);
      await tester.tap(secondFalseButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Quiz set completed'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Retry Wrong Answers'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Close'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Close'));
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'Quiz Completed prompt offers continuation actions and Get New Quiz Items loads unused questions from current types',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: fullSetPackageName),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      Future<void> answerTrueAndExitIfNeeded() async {
        final trueButton = find.widgetWithText(FilledButton, 'True').first;
        await tester.ensureVisible(trueButton);
        await tester.tap(trueButton);
        await tester.pump();
        await tester.pumpAndSettle();

        final completionTitle = find.text('Quiz set completed');
        if (completionTitle.evaluate().isNotEmpty) {
          final openAppButton = find.widgetWithText(FilledButton, 'Open App');
          expect(openAppButton, findsOneWidget);
          await tester.tap(openAppButton);
          await tester.pumpAndSettle();
        }
      }

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();

      expect(find.text('Quiz Completed'), findsOneWidget);
      expect(find.text('Get New Quiz Items'), findsOneWidget);
      expect(find.text('Add Other Quiz Types'), findsOneWidget);
      expect(find.text('Reset Progress'), findsOneWidget);
      expect(find.text('No, Finish'), findsOneWidget);

      final beforeRequest = await LockedAppQuizService.loadProgress(
        fullSetPackageName,
      );
      expect(beforeRequest.requestedNewQuizItems, isFalse);

      await tester.tap(find.widgetWithText(FilledButton, 'Get New Quiz Items'));
      await tester.pumpAndSettle();
      final trueFalseChoice = find.byWidgetPredicate(
        (widget) =>
            widget is ChoiceChip &&
            widget.label is Text &&
            (((widget.label as Text).data ?? '').contains('True/False')),
      );
      expect(trueFalseChoice, findsOneWidget);
      await tester.tap(trueFalseChoice);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz Items'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/'), findsOneWidget);
      expect(find.textContaining('Progress: 2/10'), findsOneWidget);
      expect(find.textContaining('Current pool: 0/1'), findsOneWidget);
      expect(find.textContaining('Statement 1'), findsNothing);
      expect(find.textContaining('Statement 2'), findsNothing);
      expect(find.textContaining('Statement 3'), findsOneWidget);

      final afterRequest = await LockedAppQuizService.loadProgress(
        fullSetPackageName,
      );
      expect(afterRequest.requestedNewQuizItems, isTrue);
      expect(afterRequest.newQuizItemsRequestCount, greaterThanOrEqualTo(1));

      expect(temporaryUnlockCalls, 2);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    '7 total items with unlock threshold 2 unlocks early but only completes after all 7 items are exhausted',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _sevenTrueFalseQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: sevenItemsTwoCorrectPackageName),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      Future<void> answerTrueOnce() async {
        final trueButton = find.widgetWithText(FilledButton, 'True').first;
        await tester.ensureVisible(trueButton);
        await tester.tap(trueButton);
        await tester.pump();
        await tester.pumpAndSettle();
      }

      await openLockedQuiz();

      expect(find.textContaining('Question 1/7'), findsOneWidget);
      expect(find.textContaining('Progress: 0/7'), findsOneWidget);

      await answerTrueOnce();
      expect(temporaryUnlockCalls, 0);
      expect(find.textContaining('Question 2/7'), findsOneWidget);
      expect(find.textContaining('Progress: 1/7'), findsOneWidget);
      expect(find.text('Quiz set completed'), findsNothing);
      expect(find.text('Final score'), findsNothing);

      await answerTrueOnce();
      expect(temporaryUnlockCalls, 1);
      expect(find.textContaining('Last result: true'), findsOneWidget);
      expect(find.text('Quiz set completed'), findsNothing);
      expect(find.text('Final score'), findsNothing);

      await openLockedQuiz();
      expect(find.textContaining('Question 1/5'), findsOneWidget);
      expect(find.textContaining('Progress: 2/7'), findsOneWidget);
      expect(find.text('Quiz set completed'), findsNothing);
      expect(find.text('Final score'), findsNothing);

      await answerTrueOnce();
      await answerTrueOnce();
      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await openLockedQuiz();
      expect(find.textContaining('Question 1/3'), findsOneWidget);
      expect(find.textContaining('Progress: 4/7'), findsOneWidget);

      await answerTrueOnce();
      await answerTrueOnce();
      expect(temporaryUnlockCalls, 3);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await openLockedQuiz();
      expect(find.textContaining('Question 1/1'), findsOneWidget);
      expect(find.textContaining('Progress: 6/7'), findsOneWidget);

      await answerTrueOnce();
      expect(find.text('Quiz set completed'), findsOneWidget);
      expect(find.text('Final score'), findsOneWidget);

      final openAppButton = find.widgetWithText(FilledButton, 'Open App');
      expect(openAppButton, findsOneWidget);
      await tester.tap(openAppButton);
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 4);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'Add Other Quiz Types appears when current configured type is exhausted and loads remaining items from other types',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
              case 'setTemporaryUnlock':
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: addOtherTypePackageName),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      Future<void> answerTrueAndExitIfNeeded() async {
        final trueButton = find.widgetWithText(FilledButton, 'True').first;
        await tester.ensureVisible(trueButton);
        await tester.tap(trueButton);
        await tester.pump();
        await tester.pumpAndSettle();

        final openAppButton = find.widgetWithText(FilledButton, 'Open App');
        if (openAppButton.evaluate().isNotEmpty) {
          await tester.tap(openAppButton);
          await tester.pumpAndSettle();
        }
      }

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();

      expect(find.text('Current Quiz Types Exhausted'), findsOneWidget);
      expect(find.text('Get New Quiz Items'), findsOneWidget);
      expect(find.text('Add Other Quiz Types'), findsOneWidget);
      expect(find.text('Reset Progress'), findsOneWidget);

      tester.view.physicalSize = const Size(390, 780);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final addOtherButton = find.widgetWithText(
        FilledButton,
        'Add Other Quiz Types',
      );
      await tester.scrollUntilVisible(
        addOtherButton,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(addOtherButton);
      await tester.pumpAndSettle();
      await tester.tap(addOtherButton);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
      expect(chips, isNotEmpty);
      expect(chips.every((chip) => chip.selected == false), isTrue);

      final continueButtonFinder = find.widgetWithText(
        FilledButton,
        'Continue',
      );
      expect(continueButtonFinder, findsOneWidget);
      expect(
        tester.widget<FilledButton>(continueButtonFinder).onPressed,
        isNull,
      );

      final identificationChipFinder = find.byWidgetPredicate(
        (widget) =>
            widget is ChoiceChip &&
            widget.label is Text &&
            (((widget.label as Text).data ?? '').contains('Identification (')),
      );
      expect(identificationChipFinder, findsOneWidget);
      await tester.ensureVisible(identificationChipFinder);
      await tester.tap(identificationChipFinder);
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(continueButtonFinder).onPressed,
        isNotNull,
      );

      await tester.tap(continueButtonFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz Items'));
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      expect(find.textContaining('Identification 1'), findsOneWidget);
      expect(find.textContaining('Question 1/'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'added locked quiz type keeps its configured pool and resumes from remaining items after reappearance',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedContinuationPersistenceRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      Future<void> pumpHost() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: _LockedQuizHost(
              packageName: continuationPersistencePackageName,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      Future<void> answerLockedTrueFalseCorrectlyTwice() async {
        for (var attempt = 0; attempt < 2; attempt++) {
          final trueButton = find.widgetWithText(FilledButton, 'True').first;
          await tester.ensureVisible(trueButton);
          await tester.tap(trueButton);
          await tester.pump();
          await tester.pumpAndSettle();
        }
        final openAppButton = find.widgetWithText(FilledButton, 'Open App');
        if (openAppButton.evaluate().isNotEmpty) {
          await tester.tap(openAppButton);
          await tester.pumpAndSettle();
        }
      }

      Future<void> answerLockedMultipleChoiceCorrectlyTwice() async {
        for (var attempt = 0; attempt < 2; attempt++) {
          final alphaOption = find.text('Alpha').first;
          await tester.ensureVisible(alphaOption);
          await tester.tap(alphaOption);
          await tester.pump();
          await tester.pumpAndSettle();
        }
        final openAppButton = find.widgetWithText(FilledButton, 'Open App');
        if (openAppButton.evaluate().isNotEmpty) {
          await tester.tap(openAppButton);
          await tester.pumpAndSettle();
        }
      }

      await pumpHost();
      await openLockedQuiz();
      expect(find.textContaining('Question 1/2'), findsOneWidget);
      await answerLockedTrueFalseCorrectlyTwice();
      expect(temporaryUnlockCalls, 1);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await openLockedQuiz();
      expect(find.text('Current Quiz Types Exhausted'), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, 'Add Other Quiz Types'),
      );
      await tester.pumpAndSettle();

      final multipleChoiceChipFinder = find.byWidgetPredicate(
        (widget) =>
            widget is ChoiceChip &&
            widget.label is Text &&
            (((widget.label as Text).data ?? '').contains('Multiple Choice (')),
      );
      expect(multipleChoiceChipFinder, findsOneWidget);
      await tester.ensureVisible(multipleChoiceChipFinder);
      await tester.tap(multipleChoiceChipFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      final incrementButton = find.byIcon(Icons.add_circle_outline_rounded);
      await tester.tap(incrementButton);
      await tester.pumpAndSettle();
      await tester.tap(incrementButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz Items'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/4'), findsOneWidget);
      expect(find.textContaining('Current pool: 0/4'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 1'), findsOneWidget);

      await answerLockedMultipleChoiceCorrectlyTwice();
      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      final progressAfterTwoAnswers = await LockedAppQuizService.loadProgress(
        continuationPersistencePackageName,
      );
      expect(
        progressAfterTwoAnswers.activeQuestionCountByType,
        const <QuizType, int>{QuizType.multipleChoice: 4},
      );
      expect(
        progressAfterTwoAnswers.activatedQuizTypes,
        containsAll(const <QuizType>[
          QuizType.trueFalse,
          QuizType.multipleChoice,
        ]),
      );
      expect(progressAfterTwoAnswers.currentPoolQuestionKeys.length, 4);
      expect(progressAfterTwoAnswers.answeredCountSnapshot, 2);
      expect(progressAfterTwoAnswers.totalPoolCountSnapshot, 4);
      expect(progressAfterTwoAnswers.remainingPoolCountSnapshot, 2);

      await pumpHost();
      await openLockedQuiz();

      expect(find.textContaining('Question 1/2'), findsOneWidget);
      expect(find.textContaining('Current pool: 2/4'), findsOneWidget);
      expect(find.textContaining('Progress: 4/6'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 1'), findsNothing);
      expect(find.textContaining('Multiple Choice 2'), findsNothing);
      expect(find.textContaining('Multiple Choice 3'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    '24-item added quiz type keeps its exact pool through session restore and reappears with 22 remaining after two correct answers',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedContinuationPersistenceRowsWithCount(
                  multipleChoiceCount: 24,
                );
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      Future<void> pumpHost() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: _LockedQuizHost(
              packageName: continuationPersistence24PackageName,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      Future<void> answerLockedTrueFalseCorrectlyTwice() async {
        for (var attempt = 0; attempt < 2; attempt++) {
          final trueButton = find.widgetWithText(FilledButton, 'True').first;
          await tester.ensureVisible(trueButton);
          await tester.tap(trueButton);
          await tester.pump();
          await tester.pumpAndSettle();
        }
        final openAppButton = find.widgetWithText(FilledButton, 'Open App');
        if (openAppButton.evaluate().isNotEmpty) {
          await tester.tap(openAppButton);
          await tester.pumpAndSettle();
        }
      }

      Future<void> answerLockedMultipleChoiceCorrectlyOnce() async {
        final alphaOption = find.text('Alpha').first;
        await tester.ensureVisible(alphaOption);
        await tester.tap(alphaOption);
        await tester.pump();
        await tester.pumpAndSettle();
      }

      await pumpHost();
      await openLockedQuiz();
      await answerLockedTrueFalseCorrectlyTwice();
      expect(temporaryUnlockCalls, 1);

      await openLockedQuiz();
      expect(find.text('Current Quiz Types Exhausted'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Add Other Quiz Types'),
      );
      await tester.pumpAndSettle();

      final multipleChoiceChipFinder = find.byWidgetPredicate(
        (widget) =>
            widget is ChoiceChip &&
            widget.label is Text &&
            (((widget.label as Text).data ?? '').contains('Multiple Choice (')),
      );
      expect(multipleChoiceChipFinder, findsOneWidget);
      await tester.ensureVisible(multipleChoiceChipFinder);
      await tester.tap(multipleChoiceChipFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      final incrementButton = find.byIcon(Icons.add_circle_outline_rounded);
      for (var i = 0; i < 22; i++) {
        await tester.tap(incrementButton);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz Items'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/24'), findsOneWidget);
      expect(find.textContaining('Current pool: 0/24'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 1'), findsOneWidget);

      await answerLockedMultipleChoiceCorrectlyOnce();
      expect(find.textContaining('Question 2/24'), findsOneWidget);
      expect(find.textContaining('Current pool: 1/24'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 2'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await pumpHost();
      await openLockedQuiz();

      expect(find.textContaining('Question 2/24'), findsOneWidget);
      expect(find.textContaining('Current pool: 1/24'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 2'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 1'), findsNothing);

      await answerLockedMultipleChoiceCorrectlyOnce();
      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      final progressAfterTwoAnswers = await LockedAppQuizService.loadProgress(
        continuationPersistence24PackageName,
      );
      expect(
        progressAfterTwoAnswers.activeQuestionCountByType,
        const <QuizType, int>{QuizType.multipleChoice: 24},
      );
      expect(progressAfterTwoAnswers.currentPoolQuestionKeys.length, 24);
      expect(
        progressAfterTwoAnswers.poolQuestionKeysByType[QuizType.multipleChoice],
        isNotNull,
      );
      expect(
        progressAfterTwoAnswers
            .poolQuestionKeysByType[QuizType.multipleChoice]!
            .length,
        24,
      );
      expect(progressAfterTwoAnswers.answeredCountSnapshot, 2);
      expect(progressAfterTwoAnswers.totalPoolCountSnapshot, 24);
      expect(progressAfterTwoAnswers.remainingPoolCountSnapshot, 22);

      await pumpHost();
      await openLockedQuiz();

      expect(find.textContaining('Question 1/22'), findsOneWidget);
      expect(find.textContaining('Current pool: 2/24'), findsOneWidget);
      expect(find.textContaining('Multiple Choice 1'), findsNothing);
      expect(find.textContaining('Multiple Choice 2'), findsNothing);
      expect(find.textContaining('Multiple Choice 3'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'Reset Progress clears assigned locked quiz progress and restarts from initial assigned items',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
              case 'setTemporaryUnlock':
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: fullSetPackageName),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openLockedQuiz() async {
        await tester.tap(
          find.byKey(const ValueKey<String>('open-locked-quiz')),
        );
        await tester.pumpAndSettle();
      }

      Future<void> answerTrueAndExitIfNeeded() async {
        final trueButton = find.widgetWithText(FilledButton, 'True').first;
        await tester.ensureVisible(trueButton);
        await tester.tap(trueButton);
        await tester.pump();
        await tester.pumpAndSettle();

        final openAppButton = find.widgetWithText(FilledButton, 'Open App');
        if (openAppButton.evaluate().isNotEmpty) {
          await tester.tap(openAppButton);
          await tester.pumpAndSettle();
        }
      }

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();
      await answerTrueAndExitIfNeeded();

      await openLockedQuiz();

      expect(find.text('Quiz Completed'), findsOneWidget);
      expect(find.text('Reset Progress'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reset Progress'));
      await tester.pumpAndSettle();

      expect(find.text('Reset progress?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Reset Progress'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/2'), findsOneWidget);
      expect(find.textContaining('Statement 1'), findsOneWidget);

      final resetProgress = await LockedAppQuizService.loadProgress(
        fullSetPackageName,
      );
      expect(resetProgress.attemptedQuestionKeys, isEmpty);
      expect(resetProgress.masteredQuestionKeys, isEmpty);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'shared locked quiz pool skips previously answered questions across different locked apps',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: sharedPoolPackageA),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Progress: 0/10'), findsOneWidget);
      final appAFirstTrue = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(appAFirstTrue);
      await tester.tap(appAFirstTrue);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: sharedPoolPackageB),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Progress: 1/10'), findsOneWidget);
      expect(find.textContaining('Statement 1'), findsNothing);
      expect(find.textContaining('Question 2/10'), findsOneWidget);

      final appAProgress = await LockedAppQuizService.loadProgress(
        sharedPoolPackageA,
      );
      final appBProgress = await LockedAppQuizService.loadProgress(
        sharedPoolPackageB,
      );
      expect(appAProgress.attemptedQuestionKeys.length, 1);
      expect(appBProgress.attemptedQuestionKeys, isEmpty);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'different source-file pools stay independent across locked apps',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                  _studyFileRow(id: 2, name: 'lesson-b'),
                ];
              case 'getQuestionsBySourceFile':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<dynamic, dynamic>,
                );
                final sourceFile = '${args['sourceFile'] ?? ''}'.trim();
                if (sourceFile == 'lesson-b') {
                  return _threeTrueFalseQuestionRowsForSource(
                    sourceFile: 'lesson-b',
                    labelPrefix: 'B',
                  );
                }
                return _threeTrueFalseQuestionRowsForSource(
                  sourceFile: 'lesson-a',
                  labelPrefix: 'A',
                );
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
              case 'setTemporaryUnlock':
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: isolatedSourcePackageA),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Progress: 0/3'), findsOneWidget);
      final appAFirstTrue = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(appAFirstTrue);
      await tester.tap(appAFirstTrue);
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: isolatedSourcePackageB),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Progress: 0/3'), findsOneWidget);
      expect(find.textContaining('B Statement 1'), findsOneWidget);
      expect(find.textContaining('A Statement 1'), findsNothing);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets('all-source locked apps share the same remaining question pool', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[
                _studyFileRow(id: 1, name: 'lesson-a'),
                _studyFileRow(id: 2, name: 'lesson-b'),
              ];
            case 'getQuestionsBySourceFile':
              final args = Map<String, Object?>.from(
                call.arguments as Map<dynamic, dynamic>,
              );
              final sourceFile = '${args['sourceFile'] ?? ''}'.trim();
              if (sourceFile == 'lesson-b') {
                return _threeTrueFalseQuestionRowsForSource(
                  sourceFile: 'lesson-b',
                  labelPrefix: 'B',
                  startId: 101,
                );
              }
              return _threeTrueFalseQuestionRowsForSource(
                sourceFile: 'lesson-a',
                labelPrefix: 'A',
                startId: 1,
              );
            case 'recordStudyStat':
            case 'recordStudyAttempt':
            case 'recordQuizSessionDuration':
            case 'setTemporaryUnlock':
              return null;
            case 'launchAppByPackage':
            case 'moveTaskToBack':
              return false;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(
        home: _LockedQuizHost(packageName: allSourceSharedPackageA),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Progress: 0/6'), findsOneWidget);
    final appAFirstTrue = find.widgetWithText(FilledButton, 'True').first;
    await tester.ensureVisible(appAFirstTrue);
    await tester.tap(appAFirstTrue);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.textContaining('Last result: true'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: _LockedQuizHost(packageName: allSourceSharedPackageB),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Progress: 1/6'), findsOneWidget);
    expect(find.textContaining('Question 2/6'), findsOneWidget);
    expect(find.textContaining('A Statement 1'), findsNothing);

    await tester.pump(const Duration(milliseconds: 3000));
    await tester.pumpAndSettle();

    await SyncQueueService.instance.clearQueueForTesting();
  });

  testWidgets(
    'same-source shared question numbering continues without jumps mid-round',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
              case 'setTemporaryUnlock':
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            key: ValueKey<String>('shared-numbering-app-a'),
            packageName: sharedNumberingPackageA,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appAFirstTrue = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(appAFirstTrue);
      await tester.tap(appAFirstTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            key: ValueKey<String>('shared-numbering-app-b'),
            packageName: sharedNumberingPackageB,
            enforceAssignedQuiz: true,
            shuffleQuestions: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Progress: 1/10'), findsOneWidget);
      expect(find.textContaining('Question 2/10'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );

  testWidgets(
    'final completion sheet appears when remaining round is below unlock threshold',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var temporaryUnlockCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  _studyFileRow(id: 1, name: 'lesson-a'),
                ];
              case 'getQuestionsBySourceFile':
                return _lockedQuestionRows();
              case 'recordStudyStat':
              case 'recordStudyAttempt':
              case 'recordQuizSessionDuration':
                return null;
              case 'setTemporaryUnlock':
                temporaryUnlockCalls += 1;
                return null;
              case 'launchAppByPackage':
              case 'moveTaskToBack':
                return false;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(
          home: _LockedQuizHost(packageName: thresholdSeparateFinalPackageName),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/3'), findsOneWidget);
      expect(find.textContaining('Progress: 0/10'), findsOneWidget);

      final firstTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(firstTrueButton);
      await tester.tap(firstTrueButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      final secondTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(secondTrueButton);
      await tester.tap(secondTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 1);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('open-locked-quiz')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Question 1/1'), findsOneWidget);
      expect(find.textContaining('Progress: 2/10'), findsOneWidget);

      final finalTrueButton = find.widgetWithText(FilledButton, 'True').first;
      await tester.ensureVisible(finalTrueButton);
      await tester.tap(finalTrueButton);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Quiz set completed'), findsOneWidget);
      expect(find.text('Final score'), findsOneWidget);

      final openAppButton = find.widgetWithText(FilledButton, 'Open App');
      expect(openAppButton, findsOneWidget);
      await tester.tap(openAppButton);
      await tester.pumpAndSettle();

      expect(temporaryUnlockCalls, 2);
      expect(find.textContaining('Last result: true'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();

      await SyncQueueService.instance.clearQueueForTesting();
    },
  );
}

class _LockedQuizHost extends StatefulWidget {
  const _LockedQuizHost({required this.packageName});

  final String packageName;

  @override
  State<_LockedQuizHost> createState() => _LockedQuizHostState();
}

class _LockedQuizHostState extends State<_LockedQuizHost> {
  Object? _lastResult;

  Future<void> _openQuiz() async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => QuizUnlockScreen(
          packageName: widget.packageName,
          enforceAssignedQuiz: true,
          shuffleQuestions: false,
        ),
      ),
    );

    if (!mounted) {
      return;
    }
    setState(() => _lastResult = result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
              key: const ValueKey<String>('open-locked-quiz'),
              onPressed: _openQuiz,
              child: const Text('Open locked quiz'),
            ),
            const SizedBox(height: 8),
            Text('Last result: ${_lastResult ?? 'none'}'),
          ],
        ),
      ),
    );
  }
}

Map<String, Object?> _studyFileRow({required int id, required String name}) {
  return <String, Object?>{
    'id': id,
    'file_name': name,
    'file_type': 'text',
    'extracted_text': 'source text for $name',
    'created_at': DateTime.utc(2026, 1, 1).toIso8601String(),
  };
}

List<Map<String, Object?>> _lockedQuestionRows() {
  return <Map<String, Object?>>[
    _questionRow(
      id: 1,
      question: 'True or False: Statement 1',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 2,
      question: 'True or False: Statement 2',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 3,
      question: 'True or False: Statement 3',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 10,
      question: 'Identification 1',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 11,
      question: 'Identification 2',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 12,
      question: 'Identification 3',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 13,
      question: 'Identification 4',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 14,
      question: 'Identification 5',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 20,
      question: 'Evaluation 1',
      questionType: 'evaluation',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 30,
      question: 'Match each pair',
      questionType: 'matching',
      sourceFile: 'lesson-a',
      optionA: '',
      optionB: '',
      optionC: '',
      optionD: '',
      answerPayload: <String, Object?>{
        'matching_pairs': <Map<String, String>>[
          <String, String>{'left': 'Left A', 'right': 'Right A'},
        ],
      },
      correctIndex: 0,
    ),
  ];
}

List<Map<String, Object?>> _lockedQuestionRowsWithExtras() {
  return <Map<String, Object?>>[
    ..._lockedQuestionRows(),
    _questionRow(
      id: 4,
      question: 'True or False: Statement 4',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 5,
      question: 'True or False: Statement 5',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 15,
      question: 'Identification 6',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 16,
      question: 'Identification 7',
      questionType: 'identification',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
  ];
}

List<Map<String, Object?>> _lockedContinuationPersistenceRows() {
  return _lockedContinuationPersistenceRowsWithCount(multipleChoiceCount: 4);
}

List<Map<String, Object?>> _lockedContinuationPersistenceRowsWithCount({
  required int multipleChoiceCount,
}) {
  return <Map<String, Object?>>[
    _questionRow(
      id: 201,
      question: 'True or False: Seed Statement 1',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    _questionRow(
      id: 202,
      question: 'True or False: Seed Statement 2',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    ...List<Map<String, Object?>>.generate(
      multipleChoiceCount,
      (index) => _questionRow(
        id: 210 + index,
        question: 'Multiple Choice ${index + 1}',
        questionType: 'multiple_choice',
        optionA: 'Alpha',
        optionB: 'Beta',
        optionC: 'Gamma',
        optionD: 'Delta',
        sourceFile: 'lesson-a',
        correctIndex: 0,
      ),
      growable: false,
    ),
  ];
}

List<Map<String, Object?>> _sevenTrueFalseQuestionRows() {
  return List<Map<String, Object?>>.generate(
    7,
    (index) => _questionRow(
      id: 101 + index,
      question: 'True or False: Session item ${index + 1}',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: 'lesson-a',
      correctIndex: 0,
    ),
    growable: false,
  );
}

List<Map<String, Object?>> _threeTrueFalseQuestionRowsForSource({
  required String sourceFile,
  required String labelPrefix,
  int startId = 1,
}) {
  return List<Map<String, Object?>>.generate(
    3,
    (index) => _questionRow(
      id: startId + index,
      question: 'True or False: $labelPrefix Statement ${index + 1}',
      questionType: 'true_false',
      optionA: 'True',
      optionB: 'False',
      sourceFile: sourceFile,
      correctIndex: 0,
    ),
    growable: false,
  );
}

Map<String, Object?> _questionRow({
  required int id,
  required String question,
  required String questionType,
  required String sourceFile,
  required int correctIndex,
  String optionA = 'A',
  String optionB = 'B',
  String optionC = 'C',
  String optionD = 'D',
  Map<String, Object?>? answerPayload,
}) {
  return <String, Object?>{
    'id': id,
    'note_id': 1,
    'question_text': question,
    'option_a': optionA,
    'option_b': optionB,
    'option_c': optionC,
    'option_d': optionD,
    'correct_option': correctIndex,
    'difficulty': 'medium',
    'source_file': sourceFile,
    'question_type': questionType,
    if (answerPayload != null) 'answer_payload': answerPayload,
  };
}
