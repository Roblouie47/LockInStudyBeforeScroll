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
      'selectQuestions respects per-type counts and skips mastered items',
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
          masteredQuestionKeys: const {'id:1'},
        );

        expect(result.questions, hasLength(3));
        expect(result.selectedCounts, const <QuizType, int>{
          QuizType.trueFalse: 2,
          QuizType.multipleChoice: 1,
        });
        expect(result.shortfallCounts[QuizType.trueFalse], 0);
        expect(result.shortfallCounts[QuizType.multipleChoice], 0);
        expect(
          result.questions.map((question) => question.id),
          isNot(contains(1)),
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

        final summary = await LockedAppQuizService.loadSourceFileScoreSummary(
          'chapter-1',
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
