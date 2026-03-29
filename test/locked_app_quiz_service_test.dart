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
    int correctIndex = 0,
  }) {
    return QuestionModel(
      id: id,
      noteId: 1,
      question: '${type.label} question $id',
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

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
          attemptedQuestionKeys: const {'id:1'},
          masteredQuestionKeys: const {'id:1'},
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
          containsAll(<QuizType>[
            QuizType.trueFalse,
            QuizType.multipleChoice,
          ]),
        );
      },
    );

    test(
      'single-type item count stays independent from unlock target',
      () {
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
          questionCountByType: const <QuizType, int>{
            QuizType.evaluation: 3,
          },
        );

        final result = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: config,
          shuffleQuestions: false,
        );

        expect(result.questions, hasLength(3));
        expect(result.selectedCounts[QuizType.evaluation], 3);
        expect(result.totalRequested, 3);
      },
    );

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
  });
}
