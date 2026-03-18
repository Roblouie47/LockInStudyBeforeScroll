import '../models/models.dart';
import '../models/quiz_type.dart';

class QuizGeneratorService {
  static const Set<String> _commonLexicon = {
    'memory',
    'retention',
    'recall',
    'review',
    'concept',
    'definition',
    'example',
    'analysis',
    'evaluation',
    'identification',
    'question',
    'answer',
    'explanation',
    'practice',
    'spaced',
    'repetition',
    'algorithm',
    'function',
    'variable',
    'database',
    'application',
    'quiz',
    'learning',
    'understanding',
    'accuracy',
    'topic',
    'summary',
  };

  List<QuestionModel> generateQuestionsFromNote({
    required int noteId,
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    Map<QuizType, int>? perTypeTargetCounts,
    String difficulty = 'medium',
    String? sourceFile,
  }) {
    final normalizedText = _normalizeTypos(noteText);
    final selectedTypes =
        (quizTypes == null || quizTypes.isEmpty) ? allQuizTypes() : quizTypes;

    final lines = normalizedText
        .split(RegExp(r'[\n\.]'))
        .map((e) => e.trim())
        .where((e) => e.length > 12)
        .toList();

    final limited = lines.take(80).toList();
    final globalTermPool = limited
        .expand((s) => s.split(RegExp(r'[^A-Za-z0-9+]')))
        .map((e) => e.trim())
        .where((e) => e.length >= 4)
        .toSet()
        .toList();

    final allQuestions = <QuestionModel>[];
    final typeTargets = <QuizType, int>{};
    if (perTypeTargetCounts != null && perTypeTargetCounts.isNotEmpty) {
      for (final type in selectedTypes) {
        final raw = perTypeTargetCounts[type] ?? 0;
        if (raw > 0) {
          typeTargets[type] = raw.clamp(1, 100);
        }
      }
    }

    if (typeTargets.isEmpty) {
      final countPerType = (targetCount / selectedTypes.length).ceil();
      for (final type in selectedTypes) {
        typeTargets[type] = countPerType;
      }
    }

    final totalRequested = typeTargets.values.fold<int>(0, (a, b) => a + b);

    if (selectedTypes.contains(QuizType.fillInTheBlanks) ||
        selectedTypes.contains(QuizType.identification)) {
      final wanted = _targetForType(
        typeTargets,
        QuizType.fillInTheBlanks,
        aliases: const [QuizType.identification],
      );
      if (wanted > 0) {
        allQuestions.addAll(
          _buildIdentificationQuestions(
            noteId: noteId,
            limited: limited,
            globalTermPool: globalTermPool,
            targetCount: wanted,
            difficulty: difficulty,
            sourceFile: sourceFile,
          ),
        );
      }
    }

    if (selectedTypes.contains(QuizType.multipleChoice) ||
        selectedTypes.contains(QuizType.evaluation)) {
      final wanted = _targetForType(
        typeTargets,
        QuizType.multipleChoice,
        aliases: const [QuizType.evaluation],
      );
      if (wanted > 0) {
        allQuestions.addAll(
          _buildEvaluationQuestions(
            noteId: noteId,
            limited: limited,
            targetCount: wanted,
            difficulty: difficulty,
            sourceFile: sourceFile,
          ),
        );
      }
    }

    if (selectedTypes.contains(QuizType.matching)) {
      final wanted = _targetForType(typeTargets, QuizType.matching);
      if (wanted > 0) {
        allQuestions.addAll(
          _buildMatchingQuestions(
            noteId: noteId,
            limited: limited,
            globalTermPool: globalTermPool,
            targetCount: wanted,
            difficulty: difficulty,
            sourceFile: sourceFile,
          ),
        );
      }
    }

    if (selectedTypes.contains(QuizType.multipleResponse)) {
      final wanted = _targetForType(typeTargets, QuizType.multipleResponse);
      if (wanted > 0) {
        allQuestions.addAll(
          _buildMultipleResponseQuestions(
            noteId: noteId,
            limited: limited,
            globalTermPool: globalTermPool,
            targetCount: wanted,
            difficulty: difficulty,
            sourceFile: sourceFile,
          ),
        );
      }
    }

    if (selectedTypes.contains(QuizType.trueFalse)) {
      final wanted = _targetForType(typeTargets, QuizType.trueFalse);
      if (wanted > 0) {
        allQuestions.addAll(
          _buildTrueFalseQuestions(
            noteId: noteId,
            limited: limited,
            globalTermPool: globalTermPool,
            targetCount: wanted,
            difficulty: difficulty,
            sourceFile: sourceFile,
          ),
        );
      }
    }

    if (selectedTypes.contains(QuizType.flashcard)) {
      final wanted = _targetForType(typeTargets, QuizType.flashcard);
      if (wanted > 0) {
        allQuestions.addAll(
          _buildFlashcardQuestions(
            noteId: noteId,
            limited: limited,
            globalTermPool: globalTermPool,
            targetCount: wanted,
            difficulty: difficulty,
            sourceFile: sourceFile,
          ),
        );
      }
    }

    allQuestions.shuffle();
    final finalTarget = totalRequested > 0 ? totalRequested : targetCount;
    if (allQuestions.length > finalTarget) {
      return allQuestions.take(finalTarget).toList();
    }

    return allQuestions;
  }

  int _targetForType(
    Map<QuizType, int> targets,
    QuizType primary, {
    List<QuizType> aliases = const [],
  }) {
    var total = targets[primary] ?? 0;
    for (final alias in aliases) {
      total += targets[alias] ?? 0;
    }
    return total;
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
      final distractors =
          statements.where((s) => s != correct).take(10).toList()..shuffle();
      if (distractors.length < 3) {
        continue;
      }

      final stem = _stemFromSentence(correct);
      final prompt =
          'Multiple Choice: Based on your notes, which statement best explains $stem?';
      final options = [correct, distractors[0], distractors[1], distractors[2]]
        ..shuffle();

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

  List<QuestionModel> _buildMatchingQuestions({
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
      if (terms.length < 2) {
        continue;
      }

      final left = terms.first;
      final right = terms[1];
      final distractors = globalTermPool
          .where((t) => t.toLowerCase() != left.toLowerCase())
          .where((t) => t.toLowerCase() != right.toLowerCase())
          .take(10)
          .toList()
        ..shuffle();
      if (distractors.length < 3) {
        continue;
      }

      final correct = '$left -> $right';
      final options = <String>[
        correct,
        '$left -> ${distractors[0]}',
        '${distractors[1]} -> $right',
        '${distractors[2]} -> ${distractors[0]}',
      ]..shuffle();

      questions.add(
        QuestionModel(
          noteId: noteId,
          question:
              'Matching: Which pair correctly matches related terms from your notes?',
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

  List<QuestionModel> _buildMultipleResponseQuestions({
    required int noteId,
    required List<String> limited,
    required List<String> globalTermPool,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
  }) {
    final questions = <QuestionModel>[];
    if (limited.isEmpty || globalTermPool.length < 6) {
      return questions;
    }

    for (final sentence in limited) {
      final terms = sentence
          .split(RegExp(r'[^A-Za-z0-9+]'))
          .map((e) => e.trim())
          .where((e) => e.length >= 4)
          .toSet()
          .toList();
      if (terms.length < 3) {
        continue;
      }

      final a = terms[0];
      final b = terms[1];
      final c = terms[2];
      final distractorPool = globalTermPool
          .where((t) => !{a.toLowerCase(), b.toLowerCase(), c.toLowerCase()}
              .contains(t.toLowerCase()))
          .take(10)
          .toList();
      if (distractorPool.length < 2) {
        continue;
      }

      final correct = '$a, $b, $c';
      final options = <String>[
        correct,
        '$a, $b',
        '$a, ${distractorPool[0]}, $c',
        '${distractorPool[1]}, $b, $c',
      ]..shuffle();

      questions.add(
        QuestionModel(
          noteId: noteId,
          question:
              'Multiple Response: Which option lists all terms that appear in this note idea?',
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

      final options = [keyword, distractors[0], distractors[1], distractors[2]]
        ..shuffle();

      questions.add(
        QuestionModel(
          noteId: noteId,
          question:
              'Flashcard: Which key term best matches this idea? $sentence',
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

  String _normalizeTypos(String text) {
    if (text.length < 80) {
      return text;
    }

    final tokenRegex = RegExp(r'[A-Za-z]{4,}');
    final tokens = tokenRegex
        .allMatches(text)
        .map((m) => m.group(0) ?? '')
        .where((t) => t.isNotEmpty)
        .toList(growable: false);

    if (tokens.length < 20) {
      return text;
    }

    final frequencies = <String, int>{};
    for (final token in tokens) {
      final key = token.toLowerCase();
      frequencies[key] = (frequencies[key] ?? 0) + 1;
    }

    final vocab = frequencies.entries
        .where((e) => e.value >= 2 || e.key.length >= 9)
        .map((e) => e.key)
        .toSet()
      ..addAll(_commonLexicon);

    if (vocab.isEmpty) {
      return text;
    }

    final grouped = <String, List<String>>{};
    for (final term in vocab) {
      final k = term.substring(0, 1);
      grouped.putIfAbsent(k, () => <String>[]).add(term);
    }

    final cache = <String, String>{};
    return text.replaceAllMapped(tokenRegex, (match) {
      final original = match.group(0) ?? '';
      if (original.isEmpty) {
        return original;
      }

      final lower = original.toLowerCase();
      if (vocab.contains(lower)) {
        return original;
      }

      if (original != original.toLowerCase() &&
          original.substring(1).contains(RegExp(r'[A-Z]'))) {
        return original;
      }

      final corrected = cache.putIfAbsent(lower, () {
        final bucket = grouped[lower.substring(0, 1)] ?? const <String>[];
        var best = lower;
        var bestDist = 99;
        for (final candidate in bucket) {
          final lenDiff = (candidate.length - lower.length).abs();
          if (lenDiff > 2) {
            continue;
          }
          final dist = _levenshtein(lower, candidate);
          if (dist < bestDist) {
            bestDist = dist;
            best = candidate;
          }
        }
        final maxAllowed = lower.length >= 8 ? 2 : 1;
        return bestDist <= maxAllowed ? best : lower;
      });

      if (corrected == lower) {
        return original;
      }
      if (original.toUpperCase() == original) {
        return corrected.toUpperCase();
      }
      if (original[0].toUpperCase() == original[0]) {
        return corrected[0].toUpperCase() + corrected.substring(1);
      }
      return corrected;
    });
  }

  int _levenshtein(String a, String b) {
    if (a.isEmpty) {
      return b.length;
    }
    if (b.isEmpty) {
      return a.length;
    }

    final dp = List.generate(a.length + 1, (_) => List<int>.filled(b.length + 1, 0));
    for (var i = 0; i <= a.length; i++) {
      dp[i][0] = i;
    }
    for (var j = 0; j <= b.length; j++) {
      dp[0][j] = j;
    }

    for (var i = 1; i <= a.length; i++) {
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        dp[i][j] = [
          dp[i - 1][j] + 1,
          dp[i][j - 1] + 1,
          dp[i - 1][j - 1] + cost,
        ].reduce((x, y) => x < y ? x : y);
      }
    }

    return dp[a.length][b.length];
  }
}
