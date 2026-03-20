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
  final explicit = QuizTypeX.fromId(question.questionTypeId ?? '');
  if (explicit != null) {
    return explicit;
  }
  for (final type in QuizType.values) {
    if (matchesQuizType(question, type)) {
      return type;
    }
  }
  return QuizType.multipleChoice;
}

bool matchesQuizType(QuestionModel question, QuizType type) {
  final explicit = QuizTypeX.fromId(question.questionTypeId ?? '');
  if (explicit != null) {
    return explicit == type;
  }
  final q = question.question.trim().toLowerCase();
  final options = question.nonEmptyOptions
      .map((e) => e.trim().toLowerCase())
      .toList(growable: false);
  final optionSet = options.toSet();
  final hasLongAnswerPayload =
      question.evaluationReferenceAnswer?.trim().isNotEmpty == true ||
      (question.answerPayload?['response_mode'] as String?)
              ?.trim()
              .toLowerCase() ==
          'long_text';
  final hasFillBlankPayload =
      question.acceptableAnswers.isNotEmpty ||
      (question.answerPayload?['response_mode'] as String?)
              ?.trim()
              .toLowerCase() ==
          'typed_blank';
  final hasMatchingPayload =
      question.matchingPairs.isNotEmpty ||
      ((question.answerPayload?['matching_mode'] as String?)
              ?.trim()
              .isNotEmpty ??
          false);
  final hasMultipleResponsePayload = question.correctIndices.length > 1;

  switch (type) {
    case QuizType.trueFalse:
      if (options.length == 2 &&
          optionSet.contains('true') &&
          optionSet.contains('false')) {
        return true;
      }
      return q.startsWith('true or false:');
    case QuizType.flashcard:
      return q.startsWith('flashcard:') ||
          question.flashcardFront?.trim().isNotEmpty == true;
    case QuizType.multipleChoice:
      return options.length == 4 &&
              !hasMultipleResponsePayload &&
              !hasMatchingPayload &&
              !hasLongAnswerPayload &&
              !hasFillBlankPayload &&
              !q.startsWith('flashcard:') &&
              !q.startsWith('true or false:') &&
              !q.startsWith('identify') &&
              !q.startsWith('explain') &&
              !q.startsWith('describe') &&
              !q.startsWith('analyze') &&
              !q.startsWith('discuss') &&
              !q.startsWith('compare') ||
          q.startsWith('multiple choice:') ||
          q.startsWith('based on your notes') ||
          q.startsWith('which statement') ||
          q.startsWith('which option best');
    case QuizType.fillInTheBlanks:
      if (hasFillBlankPayload) {
        return true;
      }
      return q.startsWith('fill in the blank:') ||
          q.startsWith('fill-in-the-blank:') ||
          q.contains('___');
    case QuizType.matching:
      return hasMatchingPayload ||
          q.startsWith('matching:') ||
          q.contains('which pair');
    case QuizType.multipleResponse:
      return hasMultipleResponsePayload ||
          q.startsWith('multiple response:') ||
          q.startsWith('select all') ||
          q.contains('lists all');
    case QuizType.identification:
      return q.startsWith('identify') ||
          q.contains('which term') ||
          q.contains('identify the term') ||
          q.contains('key term');
    case QuizType.evaluation:
      return hasLongAnswerPayload ||
          q.startsWith('what is the best evaluation') ||
          q.startsWith('explain') ||
          q.startsWith('describe') ||
          q.startsWith('analyze') ||
          q.startsWith('discuss') ||
          q.startsWith('compare') ||
          q.startsWith('evaluate') ||
          q.startsWith('why') ||
          q.startsWith('how');
  }
}
