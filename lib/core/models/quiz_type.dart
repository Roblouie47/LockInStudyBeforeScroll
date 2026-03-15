import 'models.dart';

enum QuizType {
  identification,
  evaluation,
  trueFalse,
  flashcard,
  multipleChoice,
  fillInTheBlanks,
  matching,
  multipleResponse,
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
      case QuizType.multipleChoice:
        return 'multiple_choice';
      case QuizType.fillInTheBlanks:
        return 'fill_in_the_blanks';
      case QuizType.matching:
        return 'matching';
      case QuizType.multipleResponse:
        return 'multiple_response';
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
      case QuizType.multipleChoice:
        return 'Multiple Choice';
      case QuizType.fillInTheBlanks:
        return 'Fill-in-the-Blanks';
      case QuizType.matching:
        return 'Matching';
      case QuizType.multipleResponse:
        return 'Multiple Response';
    }
  }

  static QuizType? fromId(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'fill_in_blank' ||
        normalized == 'fill_blank' ||
        normalized == 'fill_in_the_blank') {
      return QuizType.fillInTheBlanks;
    }
    if (normalized == 'multiple_choice_question') {
      return QuizType.multipleChoice;
    }
    for (final type in QuizType.values) {
      if (type.id == normalized) {
        return type;
      }
    }
    return null;
  }
}

Set<QuizType> studyQuizTypes() => QuizType.values.toSet();

Set<QuizType> lockChallengeQuizTypes() => {
      QuizType.trueFalse,
      QuizType.identification,
      QuizType.evaluation,
      QuizType.flashcard,
    };

Set<QuizType> allQuizTypes() => studyQuizTypes();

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
    case QuizType.multipleChoice:
      return q.startsWith('multiple choice:') ||
          q.startsWith('based on your notes') ||
          q.startsWith('which statement') ||
          q.startsWith('which option best');
    case QuizType.fillInTheBlanks:
      return q.startsWith('fill in the blank:') ||
          q.startsWith('fill-in-the-blank:');
    case QuizType.matching:
      return q.startsWith('matching:') || q.contains('which pair');
    case QuizType.multipleResponse:
      return q.startsWith('multiple response:') ||
          q.startsWith('select all') ||
          q.contains('lists all');
    case QuizType.identification:
      return q.startsWith('identify') ||
          q.startsWith('fill in the blank:') ||
          q.contains('key term');
    case QuizType.evaluation:
      return q.startsWith('based on your notes') ||
          q.startsWith('which statement') ||
          q.startsWith('what is the best evaluation') ||
          (!q.startsWith('flashcard:') &&
              !q.startsWith('true or false:') &&
              !q.startsWith('identify'));
  }
}
