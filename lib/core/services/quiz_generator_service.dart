import '../models/models.dart';
import '../models/quiz_type.dart';
import '../smart_quiz/smart_quiz_engine.dart';
import '../smart_quiz/smart_quiz_models.dart';

class QuizGeneratorService {
  static const String previewCandidateOverrideKey =
      'edited_generated_candidates';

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
    final requestedTypes = (quizTypes == null || quizTypes.isEmpty)
        ? allQuizTypes()
        : quizTypes;
    final overrideCandidates = _previewCandidateOverride(preview);
    final selectedTypes = overrideCandidates.isEmpty
        ? requestedTypes
        : {
            ...requestedTypes,
            ...overrideCandidates
                .map((candidate) => QuizTypeX.fromId(candidate.questionTypeId))
                .whereType<QuizType>(),
          };
    if (overrideCandidates.isNotEmpty) {
      return _overrideResultFromPreviewCandidates(
        preview: preview,
        candidates: overrideCandidates,
        selectedTypes: selectedTypes,
        targetCount: targetCount,
        perTypeTargetCounts: perTypeTargetCounts ?? const <QuizType, int>{},
      );
    }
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

  SmartQuizGenerationResult generateAvailabilityFromPreview({
    required String noteText,
    required SmartQuizPreview preview,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    String? sourceFile,
    bool preserveSourceWording = false,
    int perTypeCap = 100,
  }) {
    final requestedTypes = (quizTypes == null || quizTypes.isEmpty)
        ? allQuizTypes()
        : quizTypes;
    final safePerTypeCap = perTypeCap.clamp(1, 100);
    final overrideCandidates = _previewCandidateOverride(preview);
    final selectedTypes = overrideCandidates.isEmpty
        ? requestedTypes
        : {
            ...requestedTypes,
            ...overrideCandidates
                .map((candidate) => QuizTypeX.fromId(candidate.questionTypeId))
                .whereType<QuizType>(),
          };
    if (overrideCandidates.isNotEmpty) {
      return _overrideResultFromPreviewCandidates(
        preview: preview,
        candidates: overrideCandidates,
        selectedTypes: selectedTypes,
        targetCount: safePerTypeCap * selectedTypes.length,
        perTypeTargetCounts: {
          for (final type in selectedTypes) type: safePerTypeCap,
        },
      );
    }
    return _engine.generate(
      preview: preview,
      config: SmartQuizGenerationConfig(
        noteId: -1,
        sourceText: noteText,
        targetCount: safePerTypeCap * selectedTypes.length,
        quizTypes: selectedTypes,
        perTypeTargetCounts: {
          for (final type in selectedTypes) type: safePerTypeCap,
        },
        difficulty: difficulty,
        sourceFile: sourceFile,
        preserveSourceWording: preserveSourceWording,
      ),
    );
  }

  Map<QuizType, int> availableCandidateCountsFromPreview({
    required String noteText,
    required SmartQuizPreview preview,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    String? sourceFile,
    bool preserveSourceWording = false,
    int perTypeCap = 100,
  }) {
    final selectedTypes = (quizTypes == null || quizTypes.isEmpty)
        ? allQuizTypes()
        : quizTypes;
    final result = generateAvailabilityFromPreview(
      noteText: noteText,
      preview: preview,
      quizTypes: selectedTypes,
      difficulty: difficulty,
      sourceFile: sourceFile,
      preserveSourceWording: preserveSourceWording,
      perTypeCap: perTypeCap,
    );
    final counts = <QuizType, int>{for (final type in selectedTypes) type: 0};
    for (final candidate in result.candidates) {
      final type = QuizTypeX.fromId(candidate.questionTypeId);
      if (type != null) {
        counts[type] = (counts[type] ?? 0) + 1;
      }
    }
    return counts;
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

  List<SmartQuizCandidate> _previewCandidateOverride(SmartQuizPreview preview) {
    final raw = preview.metadata[previewCandidateOverrideKey];
    if (raw is! List) {
      return const <SmartQuizCandidate>[];
    }
    return raw
        .whereType<Map>()
        .map(
          (candidate) =>
              SmartQuizCandidate.fromMap(Map<String, Object?>.from(candidate)),
        )
        .where((candidate) => candidate.question.trim().isNotEmpty)
        .toList(growable: false);
  }

  SmartQuizGenerationResult _overrideResultFromPreviewCandidates({
    required SmartQuizPreview preview,
    required List<SmartQuizCandidate> candidates,
    required Set<QuizType> selectedTypes,
    required int targetCount,
    required Map<QuizType, int> perTypeTargetCounts,
  }) {
    final selected = <SmartQuizCandidate>[];
    final counts = <QuizType, int>{};

    for (final candidate in candidates) {
      final type = QuizTypeX.fromId(candidate.questionTypeId);
      if (type == null || !selectedTypes.contains(type)) {
        continue;
      }
      final currentCount = counts[type] ?? 0;
      final perTypeLimit = perTypeTargetCounts[type];
      if (perTypeLimit != null && currentCount >= perTypeLimit) {
        continue;
      }
      selected.add(candidate);
      counts[type] = currentCount + 1;
      if (perTypeTargetCounts.isEmpty && selected.length >= targetCount) {
        break;
      }
    }

    return SmartQuizGenerationResult(
      preview: preview,
      candidates: selected,
      discardedCount: (candidates.length - selected.length).clamp(
        0,
        candidates.length,
      ),
      validationWarnings: const <String>[],
      usedFallbackCount: 0,
    );
  }
}
