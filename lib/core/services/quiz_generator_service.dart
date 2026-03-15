import '../models/models.dart';
import '../models/quiz_type.dart';

class QuizGeneratorService {
  List<QuestionModel> generateQuestionsFromNote({
    required int noteId,
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    String? sourceFile,
  }) {
    final selectedTypes = (quizTypes == null || quizTypes.isEmpty)
        ? allQuizTypes()
        : quizTypes;

    final lines = noteText
        .split(RegExp(r'[\n\.]'))
        .map((e) => e.trim())
        .where((e) => e.length > 12)
        .toList();

    final limited = lines.take(20).toList();
    final globalTermPool = limited
        .expand((s) => s.split(RegExp(r'[^A-Za-z0-9+]')))
        .map((e) => e.trim())
        .where((e) => e.length >= 4)
        .toSet()
        .toList();

    final allQuestions = <QuestionModel>[];
    final countPerType = (targetCount / selectedTypes.length).ceil();

    if (selectedTypes.contains(QuizType.identification)) {
      allQuestions.addAll(
        _buildIdentificationQuestions(
          noteId: noteId,
          limited: limited,
          globalTermPool: globalTermPool,
          targetCount: countPerType,
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );
    }

    if (selectedTypes.contains(QuizType.evaluation)) {
      allQuestions.addAll(
        _buildEvaluationQuestions(
          noteId: noteId,
          limited: limited,
          targetCount: countPerType,
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );
    }

    if (selectedTypes.contains(QuizType.trueFalse)) {
      allQuestions.addAll(
        _buildTrueFalseQuestions(
          noteId: noteId,
          limited: limited,
          globalTermPool: globalTermPool,
          targetCount: countPerType,
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );
    }

    if (selectedTypes.contains(QuizType.flashcard)) {
      allQuestions.addAll(
        _buildFlashcardQuestions(
          noteId: noteId,
          limited: limited,
          globalTermPool: globalTermPool,
          targetCount: countPerType,
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );
    }

    allQuestions.shuffle();
    if (allQuestions.length > targetCount) {
      return allQuestions.take(targetCount).toList();
    }

    return allQuestions;
  }

  List<QuestionModel> _buildIdentificationQuestions({
    required int noteId,
    required List<String> limited,
    required List<String> globalTermPool,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
  }) {
    final questions = <QuestionModel>[];

    for (var i = 0; i < limited.length; i++) {
      final sentence = limited[i];
      final words = sentence.split(' ').where((w) => w.length > 4).toList();
      if (words.length < 2) {
        continue;
      }

      final answerWord = words.first;
      final masked = sentence.replaceFirst(answerWord, '_____');

      final distractors = globalTermPool
          .where((t) => t.toLowerCase() != answerWord.toLowerCase())
          .where((t) => !t.toLowerCase().contains(answerWord.toLowerCase()))
          .take(20)
          .toList()
        ..shuffle();

      if (distractors.length < 3) {
        continue;
      }

      final options = [
        answerWord,
        distractors[0],
        distractors[1],
        distractors[2],
      ]..shuffle();

      questions.add(
        QuestionModel(
          noteId: noteId,
          question: 'Fill in the blank: $masked',
          options: options,
          correctIndex: options.indexOf(answerWord),
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );

      if (questions.length >= targetCount) {
        break;
      }
    }

    return questions;
  }

  List<QuestionModel> _buildEvaluationQuestions({
    required int noteId,
    required List<String> limited,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
  }) {
    final questions = <QuestionModel>[];
    if (limited.length < 4) {
      return questions;
    }

    final statements = List<String>.from(limited);
    for (var i = 0; i < statements.length; i++) {
      final correct = statements[i];
      final distractors = statements
          .where((s) => s != correct)
          .take(10)
          .toList()
        ..shuffle();
      if (distractors.length < 3) {
        continue;
      }

      final stem = _stemFromSentence(correct);
      final prompt = 'Based on your notes, which statement best explains $stem?';
      final options = [correct, distractors[0], distractors[1], distractors[2]]..shuffle();

      questions.add(
        QuestionModel(
          noteId: noteId,
          question: prompt,
          options: options,
          correctIndex: options.indexOf(correct),
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );

      if (questions.length >= targetCount) {
        break;
      }
    }

    return questions;
  }

  List<QuestionModel> _buildTrueFalseQuestions({
    required int noteId,
    required List<String> limited,
    required List<String> globalTermPool,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
  }) {
    final questions = <QuestionModel>[];
    if (globalTermPool.length < 2) {
      return questions;
    }

    for (var i = 0; i < limited.length; i++) {
      final sentence = limited[i];
      final terms = sentence
          .split(RegExp(r'[^A-Za-z0-9+]'))
          .map((e) => e.trim())
          .where((e) => e.length >= 4)
          .toList();
      if (terms.isEmpty) {
        continue;
      }

      final flipToFalse = i.isOdd;
      var statement = sentence;
      var correctAnswer = 'True';

      if (flipToFalse) {
        final replace = terms.first;
        final replacement = globalTermPool.firstWhere(
          (t) => t.toLowerCase() != replace.toLowerCase(),
          orElse: () => replace,
        );
        if (replacement.toLowerCase() != replace.toLowerCase()) {
          statement = sentence.replaceFirst(replace, replacement);
          correctAnswer = 'False';
        }
      }

      final options = ['True', 'False'];
      questions.add(
        QuestionModel(
          noteId: noteId,
          question: 'True or False: $statement',
          options: options,
          correctIndex: options.indexOf(correctAnswer),
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );

      if (questions.length >= targetCount) {
        break;
      }
    }

    return questions;
  }

  List<QuestionModel> _buildFlashcardQuestions({
    required int noteId,
    required List<String> limited,
    required List<String> globalTermPool,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
  }) {
    final questions = <QuestionModel>[];
    if (limited.isEmpty || globalTermPool.length < 4) {
      return questions;
    }

    for (final sentence in limited) {
      final terms = sentence
          .split(RegExp(r'[^A-Za-z0-9+]'))
          .map((e) => e.trim())
          .where((e) => e.length >= 4)
          .toList();
      if (terms.isEmpty) {
        continue;
      }

      final keyword = terms.first;
      final distractors = globalTermPool
          .where((t) => t.toLowerCase() != keyword.toLowerCase())
          .take(12)
          .toList()
        ..shuffle();

      if (distractors.length < 3) {
        continue;
      }

      final options = [keyword, distractors[0], distractors[1], distractors[2]]..shuffle();

      questions.add(
        QuestionModel(
          noteId: noteId,
          question: 'Flashcard: Which key term best matches this idea? $sentence',
          options: options,
          correctIndex: options.indexOf(keyword),
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );

      if (questions.length >= targetCount) {
        break;
      }
    }

    return questions;
  }

  String _stemFromSentence(String sentence) {
    final words = sentence
        .split(RegExp(r'\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (words.length < 4) {
      return sentence;
    }
    return words.take(4).join(' ');
  }
}
