import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/locked_app_quiz_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  QuestionModel buildQuestion({
    required int id,
    required QuizType type,
    required String sourceFile,
    String? questionText,
    int correctIndex = 0,
  }) {
    return QuestionModel(
      id: id,
      noteId: 1,
      question: questionText ?? '${type.label} question $id',
      options: const ['A', 'B', 'C', 'D'],
      correctIndex: correctIndex,
      difficulty: 'medium',
      sourceFile: sourceFile,
      questionTypeId: type.id,
      answerPayload: type == QuizType.multipleResponse
          ? <String, Object?>{
              'correct_indices': const [0, 2],
            }
          : null,
    );
  }

  group('LockedAppQuizService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'selectQuestions respects per-type counts, skips attempted items, and reports remaining counts after selection',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 1,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 2,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 3,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 4,
            type: QuizType.multipleChoice,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 5,
            type: QuizType.multipleChoice,
            sourceFile: 'lesson-a',
          ),
        ];

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 2,
          relockIntervalMinutes: 5,
          quizTypeIds: const ['true_false', 'multiple_choice'],
          sourceFileNames: const ['lesson-a'],
          questionCountByType: const <QuizType, int>{
            QuizType.trueFalse: 2,
            QuizType.multipleChoice: 1,
          },
        );

        final firstQuestionKey = LockedAppQuizService.questionKey(questions[0]);

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
          attemptedQuestionKeys: <String>{firstQuestionKey},
          masteredQuestionKeys: <String>{firstQuestionKey},
        );

        expect(result.questions, hasLength(3));
        expect(result.selectedCounts, const <QuizType, int>{
          QuizType.trueFalse: 2,
          QuizType.multipleChoice: 1,
        });
        expect(result.shortfallCounts[QuizType.trueFalse], 0);
        expect(result.shortfallCounts[QuizType.multipleChoice], 0);
        expect(result.remainingCounts[QuizType.trueFalse], 0);
        expect(result.remainingCounts[QuizType.multipleChoice], 1);
        expect(
          result.questions.map((question) => question.id),
          isNot(contains(1)),
        );
        expect(
          result.questions.map((question) => inferQuizType(question)).toSet(),
          containsAll(<QuizType>[QuizType.trueFalse, QuizType.multipleChoice]),
        );
      },
    );

    test(
      'selectQuestions removes duplicate-equivalent questions from active pool',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 1001,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
            questionText: 'A chloroplast contains chlorophyll.',
          ),
          buildQuestion(
            id: 1002,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
            questionText: 'A chloroplast contains chlorophyll.',
          ),
          buildQuestion(
            id: 1003,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
            questionText: 'Mitochondria generate ATP.',
          ),
        ];

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 3},
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
        );

        expect(result.questions, hasLength(2));
        expect(result.totalPoolCount, 2);
        expect(
          result.questions.map(LockedAppQuizService.questionKey).toSet().length,
          2,
        );
      },
    );

    test('single-type item count stays independent from unlock target', () {
      final questions = <QuestionModel>[
        buildQuestion(
          id: 21,
          type: QuizType.evaluation,
          sourceFile: 'lesson-b',
        ),
        buildQuestion(
          id: 22,
          type: QuizType.evaluation,
          sourceFile: 'lesson-b',
        ),
        buildQuestion(
          id: 23,
          type: QuizType.evaluation,
          sourceFile: 'lesson-b',
        ),
        buildQuestion(
          id: 24,
          type: QuizType.evaluation,
          sourceFile: 'lesson-b',
        ),
      ];

      final config = LockedAppQuizConfig(
        requiredCorrectAnswers: 1,
        relockIntervalMinutes: 5,
        quizTypeIds: const ['evaluation'],
        sourceFileNames: const ['lesson-b'],
        questionCountByType: const <QuizType, int>{QuizType.evaluation: 3},
      );

      final result = LockedAppQuizService.selectQuestions(
        questions: questions,
        config: config,
        shuffleQuestions: false,
      );

      expect(result.questions, hasLength(3));
      expect(result.selectedCounts[QuizType.evaluation], 3);
      expect(result.totalRequested, 3);
    });

    test(
      'clampConfigToAvailability keeps unlock target separate from per-type counts',
      () {
        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 3,
          relockIntervalMinutes: 5,
          quizTypeIds: const ['evaluation', 'matching'],
          sourceFileNames: const ['lesson-c'],
          questionCountByType: const <QuizType, int>{
            QuizType.evaluation: 3,
            QuizType.matching: 2,
          },
        );

        final clamped = LockedAppQuizService.clampConfigToAvailability(
          config: config,
          availableCounts: const <QuizType, int>{
            QuizType.evaluation: 6,
            QuizType.matching: 4,
          },
        );

        expect(clamped.requiredCorrectAnswers, 3);
        expect(clamped.itemCountFor(QuizType.evaluation), 3);
        expect(clamped.itemCountFor(QuizType.matching), 2);
        expect(clamped.totalItemCount, 5);
      },
    );

    test(
      'sanitizeSourceFileSelection removes unavailable source sets and keeps real quiz sets selectable',
      () {
        final sanitized = LockedAppQuizService.sanitizeSourceFileSelection(
          selectedSourceFiles: const <String>[
            'Lesson B',
            'Missing Set',
            'Lesson A',
            'Lesson B',
          ],
          availableSourceFiles: const <String>[
            'Lesson A',
            'Lesson B',
            'Lesson C',
          ],
        );

        expect(sanitized, const <String>['Lesson A', 'Lesson B']);
      },
    );

    test(
      'single-source configs keep stored multi-source mode but still fall back to single-source behavior',
      () {
        final singleSourceConfig = LockedAppQuizConfig.fromMap(
          <String, dynamic>{
            'requiredCorrectAnswers': 1,
            'relockIntervalMinutes': 5,
            'quizTypes': const <String>['true_false'],
            'sourceFiles': const <String>['Lesson A'],
            'sourceMode': 'randomized',
            'questionCountByType': <String, int>{'true_false': 1},
          },
        );

        expect(
          singleSourceConfig.sourceMode,
          LockedAppQuizSourceMode.randomized,
        );
        expect(
          singleSourceConfig.effectiveSourceMode,
          LockedAppQuizSourceMode.single,
        );

        final multiSourceConfig = LockedAppQuizConfig.fromMap(<String, dynamic>{
          'requiredCorrectAnswers': 1,
          'relockIntervalMinutes': 5,
          'quizTypes': const <String>['true_false'],
          'sourceFiles': const <String>['Lesson A', 'Lesson B'],
          'sourceMode': 'randomized',
          'questionCountByType': <String, int>{'true_false': 2},
        });

        expect(
          multiSourceConfig.sourceMode,
          LockedAppQuizSourceMode.randomized,
        );
        expect(
          multiSourceConfig.effectiveSourceMode,
          LockedAppQuizSourceMode.randomized,
        );
      },
    );

    test(
      'configuredPoolIdentity changes when multi-source mode or source order changes',
      () {
        final inOrderConfig = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a', 'lesson-b'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
          sourceMode: LockedAppQuizSourceMode.inOrder,
        );
        final randomizedConfig = inOrderConfig.copyWith(
          sourceMode: LockedAppQuizSourceMode.randomized,
        );
        final reversedSourceConfig = inOrderConfig.copyWith(
          sourceFileNames: const <String>['lesson-b', 'lesson-a'],
        );

        expect(
          LockedAppQuizService.configuredPoolIdentity(inOrderConfig),
          isNot(LockedAppQuizService.configuredPoolIdentity(randomizedConfig)),
        );
        expect(
          LockedAppQuizService.configuredPoolIdentity(inOrderConfig),
          isNot(
            LockedAppQuizService.configuredPoolIdentity(reversedSourceConfig),
          ),
        );
      },
    );

    test(
      'selectQuestions uses selected source-set order for multi-source in-order mode',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 1,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-b',
          ),
          buildQuestion(
            id: 2,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-b',
          ),
          buildQuestion(
            id: 10,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 11,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 99,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-c',
          ),
        ];

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a', 'lesson-b'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 4},
          sourceMode: LockedAppQuizSourceMode.inOrder,
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: true,
        );

        expect(
          result.questions.map((question) => question.sourceFile).toList(),
          equals(const <String?>[
            'lesson-a',
            'lesson-a',
            'lesson-b',
            'lesson-b',
          ]),
        );
        expect(result.questions.map((question) => question.id), <int>[
          10,
          11,
          1,
          2,
        ]);
      },
    );

    test(
      'selectQuestions rotates source quiz sets per question and skips exhausted sets',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 10,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 11,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 12,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 20,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-b',
          ),
          buildQuestion(
            id: 30,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-c',
          ),
          buildQuestion(
            id: 31,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-c',
          ),
          buildQuestion(
            id: 40,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-d',
          ),
        ];

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a', 'lesson-b', 'lesson-c'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 6},
          sourceMode: LockedAppQuizSourceMode.roundRobinPerQuestion,
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: true,
        );

        expect(
          result.questions.map((question) => question.sourceFile).toList(),
          equals(const <String?>[
            'lesson-a',
            'lesson-b',
            'lesson-c',
            'lesson-a',
            'lesson-c',
            'lesson-a',
          ]),
        );
        expect(
          result.questions.map((question) => question.id).toList(),
          equals(const <int>[10, 20, 30, 11, 31, 12]),
        );
      },
    );

    test(
      'selectQuestions randomizes across selected source quiz sets only',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 10,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 11,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 20,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-b',
          ),
          buildQuestion(
            id: 21,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-b',
          ),
          buildQuestion(
            id: 30,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-c',
          ),
          buildQuestion(
            id: 31,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-c',
          ),
        ];

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a', 'lesson-b'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 4},
          sourceMode: LockedAppQuizSourceMode.randomized,
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
          random: math.Random(7),
        );

        expect(
          result.questions.map((question) => question.sourceFile).toSet(),
          equals(const <String?>{'lesson-a', 'lesson-b'}),
        );
        expect(
          result.questions.map((question) => question.sourceFile).toList(),
          isNot(
            equals(const <String?>[
              'lesson-a',
              'lesson-a',
              'lesson-b',
              'lesson-b',
            ]),
          ),
        );
        expect(
          result.questions.map((question) => question.id).toList(),
          equals(const <int>[20, 11, 21, 10]),
        );
      },
    );

    test(
      'recordAnswer aggregates per-source and per-type score summaries',
      () async {
        final identification = buildQuestion(
          id: 11,
          type: QuizType.identification,
          sourceFile: 'chapter-1',
        );
        final trueFalse = buildQuestion(
          id: 12,
          type: QuizType.trueFalse,
          sourceFile: 'chapter-1',
        );
        final matching = buildQuestion(
          id: 13,
          type: QuizType.matching,
          sourceFile: 'chapter-1',
        );

        await LockedAppQuizService.recordAnswer(
          packageName: 'app.one',
          question: identification,
          isCorrect: true,
        );
        await LockedAppQuizService.recordAnswer(
          packageName: 'app.one',
          question: trueFalse,
          isCorrect: false,
        );
        await LockedAppQuizService.recordAnswer(
          packageName: 'app.two',
          question: matching,
          isCorrect: true,
        );

        final progress = await LockedAppQuizService.loadProgress('app.one');

        final summary = await LockedAppQuizService.loadSourceFileScoreSummary(
          'chapter-1',
        );

        expect(
          progress.attemptedQuestionKeys,
          containsAll(<String>[
            LockedAppQuizService.questionKey(identification),
            LockedAppQuizService.questionKey(trueFalse),
          ]),
        );
        expect(
          progress.masteredQuestionKeys,
          contains(LockedAppQuizService.questionKey(identification)),
        );
        expect(
          progress.masteredQuestionKeys,
          isNot(contains(LockedAppQuizService.questionKey(trueFalse))),
        );
        expect(summary.attempted, 3);
        expect(summary.correct, 2);
        expect(summary.scoreForType(QuizType.identification).correct, 1);
        expect(summary.scoreForType(QuizType.trueFalse).wrong, 1);
        expect(summary.scoreForType(QuizType.matching).correct, 1);
      },
    );

    test(
      'pool snapshot and new-item request metadata persist across reload',
      () async {
        final baseConfig = LockedAppQuizConfig(
          requiredCorrectAnswers: 2,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
        );
        final snapshot = LockedAppQuizProgress.empty
            .withActiveQuizSelection(
              questionCountByType: const <QuizType, int>{
                QuizType.identification: 4,
              },
              baseConfigIdentity: LockedAppQuizService.configuredPoolIdentity(
                baseConfig,
              ),
              activatedQuizTypes: const <QuizType>{
                QuizType.trueFalse,
                QuizType.identification,
              },
            )
            .withCurrentPool(
              questionKeys: const <String>{'id:11', 'id:12'},
              questionKeysByType: const <QuizType, Set<String>>{
                QuizType.trueFalse: <String>{'id:11', 'id:12'},
              },
              poolIdentity: 'lesson-a|true_false:2',
            )
            .withPoolSnapshot(
              answeredCount: 5,
              totalPoolCount: 12,
              remainingPoolCount: 7,
              poolExhausted: false,
            );

        await LockedAppQuizService.saveProgress('app.snapshot', snapshot);
        final loaded = await LockedAppQuizService.loadProgress('app.snapshot');

        expect(loaded.answeredCountSnapshot, 5);
        expect(loaded.totalPoolCountSnapshot, 12);
        expect(loaded.remainingPoolCountSnapshot, 7);
        expect(
          loaded.currentPoolQuestionKeys,
          containsAll(const <String>['id:11', 'id:12']),
        );
        expect(
          loaded.poolQuestionKeysByType[QuizType.trueFalse],
          containsAll(const <String>['id:11', 'id:12']),
        );
        expect(loaded.currentPoolIdentity, 'lesson-a|true_false:2');
        expect(loaded.activeQuestionCountByType, const <QuizType, int>{
          QuizType.identification: 4,
        });
        expect(
          loaded.activatedQuizTypes,
          containsAll(const <QuizType>[
            QuizType.trueFalse,
            QuizType.identification,
          ]),
        );
        expect(loaded.currentPoolExhausted, isFalse);
        expect(loaded.requestedNewQuizItems, isFalse);
        expect(loaded.newQuizItemsRequestCount, 0);

        final marked = await LockedAppQuizService.markNewQuizItemsRequested(
          'app.snapshot',
        );
        expect(marked.answeredCountSnapshot, 5);
        expect(marked.totalPoolCountSnapshot, 12);
        expect(marked.remainingPoolCountSnapshot, 7);
        expect(marked.requestedNewQuizItems, isTrue);
        expect(marked.newQuizItemsRequestCount, 1);
        expect(marked.currentPoolQuestionKeys, isEmpty);
        expect(marked.currentPoolIdentity, isEmpty);
        expect(marked.activeQuestionCountByType, const <QuizType, int>{
          QuizType.identification: 4,
        });
        expect(
          marked.activatedQuizTypes,
          containsAll(const <QuizType>[
            QuizType.trueFalse,
            QuizType.identification,
          ]),
        );

        final reloadedAfterRequest = await LockedAppQuizService.loadProgress(
          'app.snapshot',
        );
        expect(reloadedAfterRequest.requestedNewQuizItems, isTrue);
        expect(reloadedAfterRequest.newQuizItemsRequestCount, 1);
        expect(reloadedAfterRequest.currentPoolQuestionKeys, isEmpty);
        expect(reloadedAfterRequest.currentPoolIdentity, isEmpty);
        expect(
          LockedAppQuizService.resolveEffectiveConfig(
            baseConfig: baseConfig,
            progress: reloadedAfterRequest,
          ).questionCountByType,
          const <QuizType, int>{QuizType.identification: 4},
        );

        final incremented =
            await LockedAppQuizService.markNewQuizItemsRequested(
              'app.snapshot',
            );
        expect(incremented.requestedNewQuizItems, isTrue);
        expect(incremented.newQuizItemsRequestCount, 2);
        expect(incremented.currentPoolQuestionKeys, isEmpty);
        expect(incremented.currentPoolIdentity, isEmpty);
      },
    );

    test(
      'resolveEffectiveConfig ignores stale continuation state after base config changes',
      () {
        final originalBaseConfig = LockedAppQuizConfig(
          requiredCorrectAnswers: 2,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
        );
        final changedBaseConfig = LockedAppQuizConfig(
          requiredCorrectAnswers: 2,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['evaluation'],
          sourceFileNames: const <String>['lesson-a'],
          questionCountByType: const <QuizType, int>{QuizType.evaluation: 3},
        );
        final persistedProgress = LockedAppQuizProgress.empty
            .withActiveQuizSelection(
              questionCountByType: const <QuizType, int>{
                QuizType.identification: 4,
              },
              baseConfigIdentity: LockedAppQuizService.configuredPoolIdentity(
                originalBaseConfig,
              ),
              activatedQuizTypes: const <QuizType>{
                QuizType.trueFalse,
                QuizType.identification,
              },
            );

        final resolvedConfig = LockedAppQuizService.resolveEffectiveConfig(
          baseConfig: changedBaseConfig,
          progress: persistedProgress,
        );
        final resolvedActivatedTypes =
            LockedAppQuizService.resolveActivatedQuizTypes(
              baseConfig: changedBaseConfig,
              progress: persistedProgress,
            );

        expect(
          resolvedConfig.questionCountByType,
          changedBaseConfig.questionCountByType,
        );
        expect(resolvedActivatedTypes, changedBaseConfig.quizTypes);
      },
    );

    test(
      'recordAnswer keeps pool snapshot scoped to the current configured pool',
      () {
        final staleTrueFalseA = buildQuestion(
          id: 31,
          type: QuizType.trueFalse,
          sourceFile: 'lesson-a',
        );
        final staleTrueFalseB = buildQuestion(
          id: 32,
          type: QuizType.trueFalse,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceOne = buildQuestion(
          id: 41,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceTwo = buildQuestion(
          id: 42,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceThree = buildQuestion(
          id: 43,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceFour = buildQuestion(
          id: 44,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );

        final progress = LockedAppQuizProgress(
          attemptedQuestionKeys: <String>{
            LockedAppQuizService.questionKey(staleTrueFalseA),
            LockedAppQuizService.questionKey(staleTrueFalseB),
          },
          masteredQuestionKeys: <String>{
            LockedAppQuizService.questionKey(staleTrueFalseA),
            LockedAppQuizService.questionKey(staleTrueFalseB),
          },
          overallScore: LockedAppQuizScoreSummary.empty,
          sourceFileScores: const <String, LockedAppQuizScoreSummary>{},
          currentPoolQuestionKeys: <String>{
            LockedAppQuizService.questionKey(multipleChoiceOne),
            LockedAppQuizService.questionKey(multipleChoiceTwo),
            LockedAppQuizService.questionKey(multipleChoiceThree),
            LockedAppQuizService.questionKey(multipleChoiceFour),
          },
          currentPoolIdentity: 'lesson-a|multiple_choice:4',
          answeredCountSnapshot: 0,
          totalPoolCountSnapshot: 4,
          remainingPoolCountSnapshot: 4,
          currentPoolExhausted: false,
        );

        final afterFirstCorrect = progress.recordAnswer(
          question: multipleChoiceOne,
          isCorrect: true,
        );
        expect(afterFirstCorrect.answeredCountSnapshot, 1);
        expect(afterFirstCorrect.remainingPoolCountSnapshot, 3);
        expect(afterFirstCorrect.currentPoolExhausted, isFalse);

        final afterSecondCorrect = afterFirstCorrect.recordAnswer(
          question: multipleChoiceTwo,
          isCorrect: true,
        );
        expect(afterSecondCorrect.answeredCountSnapshot, 2);
        expect(afterSecondCorrect.remainingPoolCountSnapshot, 2);
        expect(afterSecondCorrect.currentPoolExhausted, isFalse);
      },
    );

    test(
      'selectQuestions preserves persisted pool membership for each quiz type when the active config changes',
      () {
        final trueFalseOne = buildQuestion(
          id: 51,
          type: QuizType.trueFalse,
          sourceFile: 'lesson-a',
        );
        final trueFalseTwo = buildQuestion(
          id: 52,
          type: QuizType.trueFalse,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceOne = buildQuestion(
          id: 61,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceTwo = buildQuestion(
          id: 62,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceThree = buildQuestion(
          id: 63,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceFour = buildQuestion(
          id: 64,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceFive = buildQuestion(
          id: 65,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );
        final multipleChoiceSix = buildQuestion(
          id: 66,
          type: QuizType.multipleChoice,
          sourceFile: 'lesson-a',
        );

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 2,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false', 'multiple_choice'],
          sourceFileNames: const <String>['lesson-a'],
          questionCountByType: const <QuizType, int>{
            QuizType.trueFalse: 2,
            QuizType.multipleChoice: 4,
          },
        );

        final persistedMultipleChoicePool = <String>{
          LockedAppQuizService.questionKey(multipleChoiceThree),
          LockedAppQuizService.questionKey(multipleChoiceFour),
          LockedAppQuizService.questionKey(multipleChoiceFive),
          LockedAppQuizService.questionKey(multipleChoiceSix),
        };

        final result = LockedAppQuizService.selectQuestions(
          questions: <QuestionModel>[
            trueFalseOne,
            trueFalseTwo,
            multipleChoiceOne,
            multipleChoiceTwo,
            multipleChoiceThree,
            multipleChoiceFour,
            multipleChoiceFive,
            multipleChoiceSix,
          ],
          config: config,
          shuffleQuestions: false,
          currentPoolQuestionKeysByType: <QuizType, Set<String>>{
            QuizType.multipleChoice: persistedMultipleChoicePool,
          },
        );

        expect(
          result.poolQuestionKeysByType[QuizType.multipleChoice],
          persistedMultipleChoicePool,
        );
        expect(
          result.questions
              .where(
                (question) =>
                    inferQuizType(question) == QuizType.multipleChoice,
              )
              .map(LockedAppQuizService.questionKey)
              .toSet(),
          persistedMultipleChoicePool,
        );
      },
    );

    test(
      'aggregateExhaustedQuestionKeys supports shared pool behavior across apps',
      () async {
        final questionOne = buildQuestion(
          id: 401,
          type: QuizType.trueFalse,
          sourceFile: 'shared-set',
        );
        final questionTwo = buildQuestion(
          id: 402,
          type: QuizType.trueFalse,
          sourceFile: 'shared-set',
        );
        final questionThree = buildQuestion(
          id: 403,
          type: QuizType.trueFalse,
          sourceFile: 'shared-set',
        );

        await LockedAppQuizService.recordAnswer(
          packageName: 'app.alpha',
          question: questionOne,
          isCorrect: false,
        );
        await LockedAppQuizService.recordAnswer(
          packageName: 'app.beta',
          question: questionTwo,
          isCorrect: true,
        );

        final allProgress = await LockedAppQuizService.loadAllProgress();
        final exhaustedKeys =
            LockedAppQuizService.aggregateExhaustedQuestionKeys(allProgress);

        expect(
          exhaustedKeys,
          contains(LockedAppQuizService.questionKey(questionOne)),
        );
        expect(
          exhaustedKeys,
          contains(LockedAppQuizService.questionKey(questionTwo)),
        );

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['shared-set'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: <QuestionModel>[questionOne, questionTwo, questionThree],
          config: config,
          shuffleQuestions: false,
          attemptedQuestionKeys: exhaustedKeys,
          masteredQuestionKeys: exhaustedKeys,
        );

        expect(
          result.questions.map((question) => question.id),
          isNot(contains(401)),
        );
        expect(
          result.questions.map((question) => question.id),
          isNot(contains(402)),
        );
        expect(result.questions.map((question) => question.id), contains(403));
      },
    );

    test(
      'resolveSharedScopePackages includes same-source packages and all-source wildcard configs',
      () {
        LockedAppQuizConfig configForSources(List<String> sourceFiles) {
          return LockedAppQuizConfig(
            requiredCorrectAnswers: 1,
            relockIntervalMinutes: 5,
            quizTypeIds: const <String>['true_false'],
            sourceFileNames: sourceFiles,
            questionCountByType: const <QuizType, int>{QuizType.trueFalse: 1},
          );
        }

        final configs = <String, LockedAppQuizConfig>{
          'app.a': configForSources(const <String>['lesson-a']),
          'app.b': configForSources(const <String>['lesson-a']),
          'app.c': configForSources(const <String>['lesson-c']),
          'app.d': configForSources(const <String>['lesson-a', 'lesson-d']),
          'app.e': configForSources(const <String>[]),
        };

        final sharedPackages = LockedAppQuizService.resolveSharedScopePackages(
          packageName: 'app.a',
          configs: configs,
          sourceFileNames: const <String>['lesson-a'],
        );

        expect(
          sharedPackages,
          containsAll(<String>['app.a', 'app.b', 'app.d', 'app.e']),
        );
        expect(sharedPackages, isNot(contains('app.c')));
      },
    );

    test(
      'aggregateExhaustedQuestionKeysForPackages excludes unrelated package progress',
      () {
        final progressByPackage = <String, LockedAppQuizProgress>{
          'app.a': const LockedAppQuizProgress(
            attemptedQuestionKeys: <String>{'id:1'},
            masteredQuestionKeys: <String>{},
            overallScore: LockedAppQuizScoreSummary.empty,
            sourceFileScores: <String, LockedAppQuizScoreSummary>{},
          ),
          'app.b': const LockedAppQuizProgress(
            attemptedQuestionKeys: <String>{'id:2'},
            masteredQuestionKeys: <String>{'id:2'},
            overallScore: LockedAppQuizScoreSummary.empty,
            sourceFileScores: <String, LockedAppQuizScoreSummary>{},
          ),
          'app.c': const LockedAppQuizProgress(
            attemptedQuestionKeys: <String>{'id:3'},
            masteredQuestionKeys: <String>{},
            overallScore: LockedAppQuizScoreSummary.empty,
            sourceFileScores: <String, LockedAppQuizScoreSummary>{},
          ),
        };

        final exhausted =
            LockedAppQuizService.aggregateExhaustedQuestionKeysForPackages(
              progressByPackage,
              const <String>{'app.a', 'app.b'},
            );

        expect(exhausted, contains('id:1'));
        expect(exhausted, contains('id:2'));
        expect(exhausted, isNot(contains('id:3')));
      },
    );

    test(
      'resetProgressForPackages clears only the requested package scope',
      () async {
        final appAQuestion = buildQuestion(
          id: 501,
          type: QuizType.trueFalse,
          sourceFile: 'lesson-a',
        );
        final appBQuestion = buildQuestion(
          id: 601,
          type: QuizType.identification,
          sourceFile: 'lesson-b',
        );

        await LockedAppQuizService.recordAnswer(
          packageName: 'app.a',
          question: appAQuestion,
          isCorrect: true,
        );
        await LockedAppQuizService.recordAnswer(
          packageName: 'app.b',
          question: appBQuestion,
          isCorrect: false,
        );

        await LockedAppQuizService.resetProgressForPackages(const <String>{
          'app.a',
        });

        final appAProgress = await LockedAppQuizService.loadProgress('app.a');
        final appBProgress = await LockedAppQuizService.loadProgress('app.b');

        expect(appAProgress.attemptedQuestionKeys, isEmpty);
        expect(appAProgress.masteredQuestionKeys, isEmpty);
        expect(appAProgress.overallScore.attempted, 0);

        expect(appBProgress.attemptedQuestionKeys, hasLength(1));
        expect(
          appBProgress.attemptedQuestionKeys,
          contains(LockedAppQuizService.questionKey(appBQuestion)),
        );
        expect(appBProgress.overallScore.attempted, 1);
      },
    );

    test(
      'unlock threshold stays separate from configured pool across locked-session progression',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 1,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 2,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 3,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 10,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 11,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 12,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 13,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 14,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 20,
            type: QuizType.evaluation,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 30,
            type: QuizType.matching,
            sourceFile: 'lesson-a',
          ),
        ];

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

        final firstRound = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
        );

        expect(firstRound.totalRequested, 10);
        expect(firstRound.questions, hasLength(10));
        expect(firstRound.selectedCounts[QuizType.trueFalse], 3);
        expect(firstRound.selectedCounts[QuizType.identification], 5);
        expect(firstRound.selectedCounts[QuizType.evaluation], 1);
        expect(firstRound.selectedCounts[QuizType.matching], 1);

        final masteredKeys = <String>{
          LockedAppQuizService.questionKey(questions[0]),
          LockedAppQuizService.questionKey(questions[1]),
        };

        final secondRound = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
          attemptedQuestionKeys: masteredKeys,
          masteredQuestionKeys: masteredKeys,
          currentPoolQuestionKeys: firstRound.poolQuestionKeys,
        );

        expect(secondRound.totalRequested, 10);
        expect(secondRound.totalPoolCount, 10);
        expect(secondRound.questions, hasLength(8));
        expect(secondRound.selectedCounts[QuizType.trueFalse], 1);
        expect(secondRound.selectedCounts[QuizType.identification], 5);
        expect(secondRound.selectedCounts[QuizType.evaluation], 1);
        expect(secondRound.selectedCounts[QuizType.matching], 1);
        expect(
          secondRound.questions.map((question) => question.id),
          isNot(containsAll(<int>[1, 2])),
        );

        expect(config.requiredCorrectAnswers, 2);
        expect(config.totalItemCount, 10);
      },
    );

    test(
      'persisted current pool keeps configured totals stable when extra source questions exist',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 1,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 2,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 3,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 4,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 5,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 10,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 11,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 12,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 13,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 14,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 15,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 16,
            type: QuizType.identification,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 20,
            type: QuizType.evaluation,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 30,
            type: QuizType.matching,
            sourceFile: 'lesson-a',
          ),
        ];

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

        final firstRound = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
        );

        final overflowKeys = <String>{
          LockedAppQuizService.questionKey(questions[3]),
          LockedAppQuizService.questionKey(questions[4]),
          LockedAppQuizService.questionKey(questions[10]),
          LockedAppQuizService.questionKey(questions[11]),
        };

        expect(firstRound.totalPoolCount, 10);
        expect(firstRound.poolQuestionKeys, isNot(containsAll(overflowKeys)));

        final masteredKeys = <String>{
          LockedAppQuizService.questionKey(questions[0]),
          LockedAppQuizService.questionKey(questions[1]),
        };
        final secondRound = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
          attemptedQuestionKeys: masteredKeys,
          masteredQuestionKeys: masteredKeys,
          currentPoolQuestionKeys: firstRound.poolQuestionKeys,
        );

        expect(secondRound.totalPoolCount, 10);
        expect(secondRound.questions, hasLength(8));
        expect(
          secondRound.questions.map((question) => question.id),
          isNot(containsAll(<int>[4, 5, 15, 16])),
        );
        expect(secondRound.remainingCounts[QuizType.trueFalse], 2);
        expect(secondRound.remainingCounts[QuizType.identification], 2);
        expect(config.requiredCorrectAnswers, 2);
        expect(config.totalItemCount, 10);
      },
    );

    test(
      'attempted but unmastered questions remain eligible while mastered are skipped',
      () {
        final questions = <QuestionModel>[
          buildQuestion(
            id: 101,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 102,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
          buildQuestion(
            id: 103,
            type: QuizType.trueFalse,
            sourceFile: 'lesson-a',
          ),
        ];

        final config = LockedAppQuizConfig(
          requiredCorrectAnswers: 1,
          relockIntervalMinutes: 5,
          quizTypeIds: const <String>['true_false'],
          sourceFileNames: const <String>['lesson-a'],
          questionCountByType: const <QuizType, int>{QuizType.trueFalse: 2},
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
          attemptedQuestionKeys: <String>{
            LockedAppQuizService.questionKey(questions[0]),
            LockedAppQuizService.questionKey(questions[1]),
          },
          masteredQuestionKeys: <String>{
            LockedAppQuizService.questionKey(questions[1]),
          },
        );

        expect(result.questions, hasLength(2));
        expect(
          result.questions.map((question) => question.id).toSet(),
          equals(<int>{101, 103}),
        );

        final remaining = LockedAppQuizService.remainingCountsByType(
          questions: questions,
          attemptedQuestionKeys: <String>{
            LockedAppQuizService.questionKey(questions[0]),
            LockedAppQuizService.questionKey(questions[1]),
          },
          masteredQuestionKeys: <String>{
            LockedAppQuizService.questionKey(questions[1]),
          },
          quizTypes: const <QuizType>{QuizType.trueFalse},
        );

        expect(remaining[QuizType.trueFalse], 2);
      },
    );

    test(
      'fromMap accepts legacy quiz-type labels and keeps pool independent',
      () {
        final config = LockedAppQuizConfig.fromMap(<String, dynamic>{
          'requiredCorrectAnswers': 2,
          'relockIntervalMinutes': 5,
          'quizTypes': const <String>[
            'True or False',
            'Identification',
            'Evaluation',
            'Matching',
          ],
          'questionCountByType': <String, int>{
            'True or False': 3,
            'Identification': 5,
            'Evaluation': 1,
            'Matching': 1,
          },
        });

        expect(config.requiredCorrectAnswers, 2);
        expect(config.totalItemCount, 10);
        expect(config.itemCountFor(QuizType.trueFalse), 3);
        expect(config.itemCountFor(QuizType.identification), 5);
        expect(config.itemCountFor(QuizType.evaluation), 1);
        expect(config.itemCountFor(QuizType.matching), 1);

        final singleTypeLegacy = LockedAppQuizConfig.fromMap(<String, dynamic>{
          'requiredCorrectAnswers': 2,
          'relockIntervalMinutes': 5,
          'quizType': 'True or False',
          'questionCount': 10,
        });

        expect(singleTypeLegacy.requiredCorrectAnswers, 2);
        expect(singleTypeLegacy.itemCountFor(QuizType.trueFalse), 10);
        expect(singleTypeLegacy.totalItemCount, 10);
      },
    );
  });
}
