import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/source_file_quiz_set_config_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('saves and restores quiz set config for a source file', () async {
    final service = SourceFileQuizSetConfigService();
    final file = StudyFileModel(
      id: 7,
      fileName: 'Purposive-Comm-MIDL1_choladeck.pptx',
      fileType: 'pptx',
      extractedText: 'Communication - process of sharing information',
      createdAt: DateTime(2026, 3, 20),
    );
    const config = SourceFileQuizSetConfig(
      difficulty: 'hard',
      quizTypes: {
        QuizType.multipleChoice,
        QuizType.identification,
        QuizType.flashcard,
      },
      questionCountByType: {
        QuizType.multipleChoice: 6,
        QuizType.identification: 4,
        QuizType.flashcard: 3,
      },
    );

    await service.saveForFile(file, config);
    final loaded = await service.loadForFile(file);

    expect(loaded, isNotNull);
    expect(loaded!.difficulty, 'hard');
    expect(loaded.quizTypes, config.quizTypes);
    expect(loaded.questionCountByType, config.questionCountByType);
    expect(loaded.totalQuestionCount, 13);
  });

  test('infers missing config details from current questions safely', () {
    final service = SourceFileQuizSetConfigService();
    final questions = [
      QuestionModel(
        noteId: 1,
        question: 'Which term refers to the source of the message?',
        options: const ['Sender', 'Receiver', 'Noise', 'Feedback'],
        correctIndex: 0,
        difficulty: 'hard',
        sourceFile: 'lesson.docx',
        questionTypeId: QuizType.identification.id,
      ),
      QuestionModel(
        noteId: 1,
        question: 'Flashcard: Noise',
        options: const ['Anything that disrupts the message'],
        correctIndex: 0,
        difficulty: 'hard',
        sourceFile: 'lesson.docx',
        questionTypeId: QuizType.flashcard.id,
        answerPayload: const {
          'flashcard_front': 'Noise',
          'flashcard_back': 'Anything that disrupts the message',
        },
      ),
    ];

    final config = service.inferFromQuestions(questions);

    expect(config.difficulty, 'hard');
    expect(config.quizTypes, {QuizType.identification, QuizType.flashcard});
    expect(config.questionCountByType[QuizType.identification], 1);
    expect(config.questionCountByType[QuizType.flashcard], 1);
  });

  test('keeps per-type counts above the legacy 25-item cap', () {
    final service = SourceFileQuizSetConfigService();

    final normalized = service.normalizeQuestionCountByType(
      quizTypes: const {QuizType.multipleChoice, QuizType.identification},
      rawCounts: const {
        QuizType.multipleChoice: 94,
        QuizType.identification: 63,
      },
    );

    expect(normalized[QuizType.multipleChoice], 94);
    expect(normalized[QuizType.identification], 63);
  });

  test('persists the manual question override flag per source file', () async {
    final service = SourceFileQuizSetConfigService();
    final file = StudyFileModel(
      id: 12,
      fileName: 'biology-notes.txt',
      fileType: 'txt',
      extractedText: 'Cells are the basic unit of life.',
      createdAt: DateTime(2026, 4, 1),
    );

    expect(await service.hasManualQuestionOverrides(file), isFalse);

    await service.setManualQuestionOverrides(file, value: true);
    expect(await service.hasManualQuestionOverrides(file), isTrue);

    await service.removeForFile(file);
    expect(await service.hasManualQuestionOverrides(file), isFalse);
  });
}
