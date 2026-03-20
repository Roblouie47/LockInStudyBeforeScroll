import '../models/models.dart';
import '../models/quiz_type.dart';
import '../smart_quiz/smart_quiz_engine.dart';
import '../smart_quiz/smart_quiz_models.dart';

class QuizGeneratorService {
  QuizGeneratorService({SmartQuizEngine? engine})
    : _engine = engine ?? SmartQuizEngine();

  final SmartQuizEngine _engine;

  Future<SmartQuizPreview> buildPreview({
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    bool preserveSourceWording = false,
    bool forceRefresh = false,
  }) {
    return _engine.buildPreview(
      sourceText: noteText,
      quizTypes: (quizTypes == null || quizTypes.isEmpty)
          ? allQuizTypes()
          : quizTypes,
      targetCount: targetCount,
      difficulty: difficulty,
      preserveSourceWording: preserveSourceWording,
      forceRefresh: forceRefresh,
    );
  }

  SmartQuizPreview buildPreviewSync({
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    bool preserveSourceWording = false,
  }) {
    return _engine.buildPreviewSync(
      sourceText: noteText,
      quizTypes: (quizTypes == null || quizTypes.isEmpty)
          ? allQuizTypes()
          : quizTypes,
      targetCount: targetCount,
      difficulty: difficulty,
      preserveSourceWording: preserveSourceWording,
    );
  }

  List<QuestionModel> generateQuestionsFromNote({
    required int noteId,
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    Map<QuizType, int>? perTypeTargetCounts,
    String difficulty = 'medium',
    String? sourceFile,
    bool preferStructuredExtraction = false,
    bool preserveSourceWording = false,
    SmartQuizPreview? preparedPreview,
  }) {
    final selectedTypes = (quizTypes == null || quizTypes.isEmpty)
        ? allQuizTypes()
        : quizTypes;
    final preview =
        preparedPreview ??
        _engine.buildPreviewSync(
          sourceText: noteText,
          quizTypes: selectedTypes,
          targetCount: targetCount,
          difficulty: difficulty,
          preserveSourceWording:
              preserveSourceWording || preferStructuredExtraction,
        );
    final result = _engine.generate(
      preview: preview,
      config: SmartQuizGenerationConfig(
        noteId: noteId,
        sourceText: noteText,
        targetCount: targetCount,
        quizTypes: selectedTypes,
        perTypeTargetCounts: perTypeTargetCounts ?? const <QuizType, int>{},
        difficulty: difficulty,
        sourceFile: sourceFile,
        preserveSourceWording:
            preserveSourceWording || preferStructuredExtraction,
      ),
    );
    return _engine.toQuestionModels(
      result: result,
      noteId: noteId,
      difficulty: difficulty,
      sourceFile: sourceFile,
    );
  }

  SmartQuizGenerationResult generateFromPreview({
    required int noteId,
    required String noteText,
    required SmartQuizPreview preview,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    Map<QuizType, int>? perTypeTargetCounts,
    String difficulty = 'medium',
    String? sourceFile,
    bool preserveSourceWording = false,
  }) {
    final selectedTypes = (quizTypes == null || quizTypes.isEmpty)
        ? allQuizTypes()
        : quizTypes;
    return _engine.generate(
      preview: preview,
      config: SmartQuizGenerationConfig(
        noteId: noteId,
        sourceText: noteText,
        targetCount: targetCount,
        quizTypes: selectedTypes,
        perTypeTargetCounts: perTypeTargetCounts ?? const <QuizType, int>{},
        difficulty: difficulty,
        sourceFile: sourceFile,
        preserveSourceWording: preserveSourceWording,
      ),
    );
  }

  List<QuestionModel> toQuestionModels({
    required SmartQuizGenerationResult result,
    required int noteId,
    required String difficulty,
    required String? sourceFile,
  }) {
    return _engine.toQuestionModels(
      result: result,
      noteId: noteId,
      difficulty: difficulty,
      sourceFile: sourceFile,
    );
  }
}
