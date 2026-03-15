import 'models.dart';

enum QuizType {
  identification,
  evaluation,
  trueFalse,
  flashcard,
}

extension QuizTypeX on QuizType {
  String get id {
    switch (this) {
      case QuizType.identification:
        return 'identification';
      case QuizType.evaluation:
        return 'evaluation';
      case QuizType.trueFalse:
        return 'true_false';
      case QuizType.flashcard:
        return 'flashcard';
    }
  }

  String get label {
    switch (this) {
      case QuizType.identification:
        return 'Identification';
      case QuizType.evaluation:
        return 'Evaluation';
      case QuizType.trueFalse:
        return 'True/False';
      case QuizType.flashcard:
        return 'Flashcard';
    }
  }

  static QuizType? fromId(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in QuizType.values) {
      if (type.id == normalized) {
        return type;
      }
    }
    return null;
  }
}

Set<QuizType> allQuizTypes() => QuizType.values.toSet();

QuizType inferQuizType(QuestionModel question) {
  for (final type in QuizType.values) {
    if (matchesQuizType(question, type)) {
      return type;
    }
  }
  return QuizType.evaluation;
}

bool matchesQuizType(QuestionModel question, QuizType type) {
  final q = question.question.trim().toLowerCase();
  final options = question.options.map((e) => e.trim().toLowerCase()).toList();

  switch (type) {
    case QuizType.trueFalse:
      if (options.length == 2) {
        final optionSet = options.toSet();
        return optionSet.contains('true') && optionSet.contains('false');
      }
      return q.startsWith('true or false:');
    case QuizType.flashcard:
      return q.startsWith('flashcard:');
    case QuizType.identification:
      return q.startsWith('identify') ||
          q.startsWith('fill in the blank:') ||
          q.contains('key term');
    case QuizType.evaluation:
      return q.startsWith('based on your notes') ||
          q.startsWith('which statement') ||
          q.startsWith('what is the best evaluation') ||
          (!q.startsWith('flashcard:') && !q.startsWith('true or false:') && !q.startsWith('identify'));
  }
}
