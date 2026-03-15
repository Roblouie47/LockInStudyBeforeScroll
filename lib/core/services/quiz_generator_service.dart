import '../models/models.dart';

class QuizGeneratorService {
  List<QuestionModel> generateQuestionsFromNote({
    required int noteId,
    required String noteText,
    int targetCount = 12,
  }) {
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
        ),
      );

      if (questions.length >= targetCount) {
        break;
      }
    }

    return questions;
  }
}
