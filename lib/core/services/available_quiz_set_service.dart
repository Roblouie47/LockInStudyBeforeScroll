import '../db/database_helper.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';
import 'source_file_quiz_set_config_service.dart';

class AvailableQuizSet {
  const AvailableQuizSet({
    required this.file,
    required this.questionCount,
    required this.quizTypes,
    required this.questionCountByType,
    required this.difficulty,
  });

  final StudyFileModel file;
  final int questionCount;
  final Set<QuizType> quizTypes;
  final Map<QuizType, int> questionCountByType;
  final String difficulty;

  List<String> get quizTypeIds =>
      quizTypes.map((type) => type.id).toList(growable: false);

  int countForType(QuizType type) => questionCountByType[type] ?? 0;
}

class AvailableQuizSetService {
  AvailableQuizSetService({DatabaseHelper? database})
    : _database = database ?? DatabaseHelper.instance;

  final DatabaseHelper _database;
  static const SourceFileQuizSetConfigService _configService =
      SourceFileQuizSetConfigService();

  Future<List<AvailableQuizSet>> loadSourceFileQuizSets() async {
    final files = await _database.getStudyFiles();
    if (files.isEmpty) {
      return const <AvailableQuizSet>[];
    }
    final fileNames = files
        .map((file) => file.fileName.trim())
        .where((name) => name.isNotEmpty)
        .toList(growable: false);
    final questions = await _database.getQuestionsBySourceFiles(fileNames);
    final questionsBySource = <String, List<QuestionModel>>{};
    for (final question in questions) {
      final sourceFile = (question.sourceFile ?? '').trim();
      if (sourceFile.isEmpty) {
        continue;
      }
      questionsBySource
          .putIfAbsent(sourceFile, () => <QuestionModel>[])
          .add(question);
    }

    final results = files.map((file) {
      final sourceQuestions =
          questionsBySource[file.fileName.trim()] ?? const <QuestionModel>[];
      if (sourceQuestions.isEmpty) {
        return null;
      }

      final inferredConfig = _configService.inferFromQuestions(sourceQuestions);

      return AvailableQuizSet(
        file: file,
        questionCount: sourceQuestions.length,
        quizTypes: inferredConfig.quizTypes,
        questionCountByType: inferredConfig.questionCountByType,
        difficulty: inferredConfig.difficulty,
      );
    });

    final available =
        results.whereType<AvailableQuizSet>().toList(growable: false)
          ..sort((left, right) {
            final byDate = right.file.createdAt.compareTo(left.file.createdAt);
            if (byDate != 0) {
              return byDate;
            }
            return left.file.fileName.toLowerCase().compareTo(
              right.file.fileName.toLowerCase(),
            );
          });

    return available;
  }
}
