import '../models/models.dart';
import '../models/quiz_type.dart';

class ScopedQuizSelectionResult {
  const ScopedQuizSelectionResult({
    required this.questions,
    required this.appliedQuizTypes,
    required this.appliedDifficulty,
    this.usedQuizTypeFallback = false,
    this.usedDifficultyFallback = false,
  });

  final List<QuestionModel> questions;
  final Set<QuizType> appliedQuizTypes;
  final String appliedDifficulty;
  final bool usedQuizTypeFallback;
  final bool usedDifficultyFallback;
}

class ScopedQuizSelectionService {
  const ScopedQuizSelectionService._();

  static List<QuestionModel> mergeScopedQuestions(
    Iterable<List<QuestionModel>> batches,
  ) {
    final merged = <QuestionModel>[];
    final seen = <String>{};

    for (final batch in batches) {
      for (final question in batch) {
        final key = _questionKey(question);
        if (seen.add(key)) {
          merged.add(question);
        }
      }
    }

    return merged;
  }

  static ScopedQuizSelectionResult selectQuestions({
    required List<QuestionModel> candidates,
    required Set<QuizType> selectedQuizTypes,
    required String preferredDifficulty,
    bool enforceQuizTypes = false,
  }) {
    if (candidates.isEmpty) {
      return ScopedQuizSelectionResult(
        questions: const <QuestionModel>[],
        appliedQuizTypes: selectedQuizTypes,
        appliedDifficulty: preferredDifficulty,
      );
    }

    final normalizedDifficulty = preferredDifficulty.trim().toLowerCase();
    final requestedTypes = selectedQuizTypes.isEmpty
        ? _availableQuizTypes(candidates)
        : selectedQuizTypes;

    var typeFiltered = candidates
        .where((question) {
          for (final type in requestedTypes) {
            if (matchesQuizType(question, type)) {
              return true;
            }
          }
          return false;
        })
        .toList(growable: false);

    var usedQuizTypeFallback = false;
    var appliedQuizTypes = requestedTypes;
    if (typeFiltered.isEmpty && !enforceQuizTypes) {
      typeFiltered = List<QuestionModel>.from(candidates, growable: false);
      appliedQuizTypes = _availableQuizTypes(typeFiltered);
      usedQuizTypeFallback = selectedQuizTypes.isNotEmpty;
    }

    if (typeFiltered.isEmpty) {
      return ScopedQuizSelectionResult(
        questions: const <QuestionModel>[],
        appliedQuizTypes: appliedQuizTypes,
        appliedDifficulty: normalizedDifficulty,
      );
    }

    final difficultyFiltered = typeFiltered
        .where(
          (question) =>
              question.difficulty.trim().toLowerCase() == normalizedDifficulty,
        )
        .toList(growable: false);

    if (difficultyFiltered.isNotEmpty) {
      return ScopedQuizSelectionResult(
        questions: difficultyFiltered,
        appliedQuizTypes: appliedQuizTypes,
        appliedDifficulty: normalizedDifficulty,
        usedQuizTypeFallback: usedQuizTypeFallback,
      );
    }

    return ScopedQuizSelectionResult(
      questions: typeFiltered,
      appliedQuizTypes: appliedQuizTypes,
      appliedDifficulty: _dominantDifficulty(
        typeFiltered,
        normalizedDifficulty,
      ),
      usedQuizTypeFallback: usedQuizTypeFallback,
      usedDifficultyFallback: true,
    );
  }

  static Set<QuizType> _availableQuizTypes(List<QuestionModel> questions) {
    return questions.map(inferQuizType).toSet();
  }

  static String _questionKey(QuestionModel question) {
    final id = question.id;
    if (id != null) {
      return 'id:$id';
    }
    return [
      question.noteId,
      question.sourceFile ?? '',
      question.question.trim().toLowerCase(),
      question.correctIndex,
    ].join('|');
  }

  static String _dominantDifficulty(
    List<QuestionModel> questions,
    String fallback,
  ) {
    final counts = <String, int>{};
    for (final question in questions) {
      final difficulty = question.difficulty.trim().toLowerCase();
      if (difficulty.isEmpty) {
        continue;
      }
      counts.update(difficulty, (value) => value + 1, ifAbsent: () => 1);
    }

    if (counts.isEmpty) {
      return fallback;
    }

    final ordered = counts.entries.toList(growable: false)
      ..sort((left, right) {
        final byCount = right.value.compareTo(left.value);
        if (byCount != 0) {
          return byCount;
        }
        return left.key.compareTo(right.key);
      });
    return ordered.first.key;
  }
}
