import '../db/database_helper.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';
import 'file_text_extraction_service.dart';
import 'native_channel_service.dart';
import 'quiz_generator_service.dart';

class NoteToQuizResult {
  const NoteToQuizResult({
    required this.noteId,
    required this.questionCount,
    required this.extractedText,
  });

  final int noteId;
  final int questionCount;
  final String extractedText;
}

class NoteToQuizService {
  static const int _minimumQuestionCount = 10;
  static const double _qualityThreshold = 0.62;
  static const int _minimumWordCount = 70;
  static const int _minimumDistinctTerms = 20;

  NoteToQuizService({
    DatabaseHelper? db,
    QuizGeneratorService? generator,
  })  : _db = db ?? DatabaseHelper.instance,
        _generator = generator ?? QuizGeneratorService();

  final DatabaseHelper _db;
  final QuizGeneratorService _generator;

  Future<NoteToQuizResult> createQuestionsAndSave({
    required String title,
    String? rawNoteText,
    String? filePath,
    String difficulty = 'medium',
    bool exactMode = false,
    Set<QuizType> quizTypes = const {},
    Map<QuizType, int> questionCountByType = const {},
  }) async {
    final inputText = (rawNoteText ?? '').trim();

    String content = inputText;
    if (content.isEmpty && filePath != null && filePath.trim().isNotEmpty) {
      content =
          await FileTextExtractionService.extractTextFromFile(filePath.trim());
    }

    if (content.trim().isEmpty) {
      throw StateError('No text content found to generate questions.');
    }

    _assertSourceQuality(content);

    final sourceType = _resolveSourceType(
        filePath: filePath, hasRawText: inputText.isNotEmpty);
    final normalizedDifficulty = exactMode ? 'exact' : difficulty.toLowerCase();
    final normalizedQuizTypes = quizTypes.isEmpty ? allQuizTypes() : quizTypes;
    final normalizedQuestionCountByType = {
      for (final entry in questionCountByType.entries)
        if (normalizedQuizTypes.contains(entry.key) && entry.value > 0)
          entry.key: entry.value.clamp(1, 100),
    };
    final requestedTotal = normalizedQuestionCountByType.values
        .fold<int>(0, (sum, value) => sum + value);
    final requiredQuestionCount =
        requestedTotal > 0 ? requestedTotal : _minimumQuestionCount;
    final sourceFileName = _extractFileName(filePath);

    if (sourceFileName != null) {
      await _db.insertStudyFile(
        StudyFileModel(
          fileName: sourceFileName,
          fileType: sourceType,
          extractedText: content,
          createdAt: DateTime.now(),
        ),
      );
    }

    final noteId = await _db.insertNote(
      NoteModel(
        title: title.trim().isEmpty ? 'Imported Note' : title.trim(),
        content: content,
        sourceType: sourceType,
        createdAt: DateTime.now(),
      ),
    );

    var questions = <QuestionModel>[];
    if (normalizedQuestionCountByType.isEmpty) {
      final nativeGenerated =
          await NativeChannelService.generateQuestionsFromText(
        noteId: noteId,
        noteText: content,
        targetCount: requiredQuestionCount + 2,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        exactMode: exactMode,
      );

      questions = nativeGenerated
          .map((row) => QuestionModel.fromMap(Map<String, Object?>.from(row)))
          .toList();
    }

    if (questions.length < requiredQuestionCount) {
      final fallback = _generator.generateQuestionsFromNote(
        noteId: noteId,
        noteText: content,
        targetCount: requiredQuestionCount + 2,
        quizTypes: normalizedQuizTypes,
        perTypeTargetCounts: normalizedQuestionCountByType,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
      );
      questions = [
        ...questions,
        ...fallback.map(
          (q) => QuestionModel(
            id: q.id,
            noteId: q.noteId,
            question: q.question,
            options: q.options,
            correctIndex: q.correctIndex,
            difficulty: normalizedDifficulty,
            sourceFile: sourceFileName,
          ),
        ),
      ];
    }

    questions = _filterDuplicateQuestions(questions);
    questions = _applyQualityFilter(questions);

    if (_averageQualityScore(questions) < _qualityThreshold) {
      final fallback = _generator.generateQuestionsFromNote(
        noteId: noteId,
        noteText: content,
        targetCount: requiredQuestionCount + 2,
        quizTypes: normalizedQuizTypes,
        perTypeTargetCounts: normalizedQuestionCountByType,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
      );
      questions = _applyQualityFilter(
        _filterDuplicateQuestions([
          ...questions,
          ...fallback.map(
            (q) => QuestionModel(
              id: q.id,
              noteId: q.noteId,
              question: q.question,
              options: q.options,
              correctIndex: q.correctIndex,
              difficulty: normalizedDifficulty,
              sourceFile: sourceFileName,
            ),
          ),
        ]),
      );
    }

    if (questions.length < requiredQuestionCount) {
      final topup = _buildTopUpQuestions(
        noteId: noteId,
        noteText: content,
        existing: questions,
        targetCount: requiredQuestionCount,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        quizTypes: normalizedQuizTypes,
      );
      questions = _applyQualityFilter(
        _filterDuplicateQuestions([...questions, ...topup]),
      );
    }

    if (questions.length < requiredQuestionCount) {
      throw StateError('Unable to generate enough questions from this note.');
    }

    final finalQuestions = questions.take(requiredQuestionCount).toList();

    // Duplicate-question filtering before DB insert.
    await _db.insertQuestions(finalQuestions);

    return NoteToQuizResult(
      noteId: noteId,
      questionCount: finalQuestions.length,
      extractedText: content,
    );
  }

  void _assertSourceQuality(String content) {
    final words = content
        .split(RegExp(r'\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final distinctTerms = words
        .map((w) => w.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), ''))
        .where((w) => w.length >= 4)
        .toSet();

    if (words.length < _minimumWordCount ||
        distinctTerms.length < _minimumDistinctTerms) {
      throw StateError(
        'Source content is too short or repetitive for high-quality quiz generation. Add more detailed notes and try again.',
      );
    }
  }

  List<QuestionModel> _filterDuplicateQuestions(List<QuestionModel> input) {
    final seen = <String>{};
    final out = <QuestionModel>[];

    for (final q in input) {
      final key = _normalizeQuestion(q.question);
      if (key.isEmpty || seen.contains(key)) {
        continue;
      }
      seen.add(key);
      out.add(q);
    }

    return out;
  }

  List<QuestionModel> _applyQualityFilter(List<QuestionModel> input) {
    final scored = input
        .map((q) => MapEntry(q, _questionQualityScore(q)))
        .where((entry) => entry.value >= _qualityThreshold)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    if (scored.length >= _minimumQuestionCount) {
      return scored.map((e) => e.key).toList();
    }

    final fallbackSorted = input
        .map((q) => MapEntry(q, _questionQualityScore(q)))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return fallbackSorted.map((e) => e.key).toList();
  }

  double _averageQualityScore(List<QuestionModel> input) {
    if (input.isEmpty) {
      return 0;
    }
    final total = input.map(_questionQualityScore).reduce((a, b) => a + b);
    return total / input.length;
  }

  double _questionQualityScore(QuestionModel q) {
    var score = 0.0;

    final question = q.question.trim();
    if (question.length >= 28) {
      score += 0.20;
    }
    if (question.contains('_____')) {
      score += 0.15;
    }

    final normalizedOptions = q.options
        .map((o) => o.trim().toLowerCase())
        .where((o) => o.isNotEmpty)
        .toList();

    if (normalizedOptions.length == 4) {
      score += 0.20;
    }
    if (normalizedOptions.toSet().length == normalizedOptions.length) {
      score += 0.20;
    }
    if (q.correctIndex >= 0 && q.correctIndex < q.options.length) {
      score += 0.15;
    }

    final meanLength = normalizedOptions.isEmpty
        ? 0.0
        : normalizedOptions.map((o) => o.length).reduce((a, b) => a + b) /
            normalizedOptions.length;
    if (meanLength >= 4 && meanLength <= 22) {
      score += 0.10;
    }

    final lexicalSpread = _lexicalSpread(normalizedOptions);
    score += lexicalSpread * 0.10;

    if (score > 1.0) {
      return 1.0;
    }
    return score;
  }

  double _lexicalSpread(List<String> options) {
    if (options.length < 2) {
      return 0.0;
    }
    var comparisons = 0;
    var dissimilarity = 0.0;

    for (var i = 0; i < options.length; i++) {
      for (var j = i + 1; j < options.length; j++) {
        comparisons++;
        dissimilarity += 1.0 - _jaccardSimilarity(options[i], options[j]);
      }
    }

    return comparisons == 0
        ? 0.0
        : (dissimilarity / comparisons).clamp(0.0, 1.0);
  }

  double _jaccardSimilarity(String a, String b) {
    final sa =
        a.split(RegExp(r'[^a-z0-9]+')).where((e) => e.isNotEmpty).toSet();
    final sb =
        b.split(RegExp(r'[^a-z0-9]+')).where((e) => e.isNotEmpty).toSet();
    if (sa.isEmpty && sb.isEmpty) {
      return 1.0;
    }
    final intersection = sa.intersection(sb).length.toDouble();
    final union = sa.union(sb).length.toDouble();
    return union == 0 ? 0.0 : intersection / union;
  }

  String _normalizeQuestion(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  List<QuestionModel> _buildTopUpQuestions({
    required int noteId,
    required String noteText,
    required List<QuestionModel> existing,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
    required Set<QuizType> quizTypes,
  }) {
    final existingKeys =
        existing.map((q) => _normalizeQuestion(q.question)).toSet();
    final terms = noteText
        .split(RegExp(r'[^A-Za-z0-9+]'))
        .map((e) => e.trim())
        .where((e) => e.length >= 4)
        .where((e) => !RegExp(r'^\d+$').hasMatch(e))
        .toSet()
        .take(120)
        .toList();

    final out = <QuestionModel>[];
    if (terms.length < 4) {
      return out;
    }

    var pointer = 0;
    final typeCycle = quizTypes.isEmpty
        ? studyQuizTypes().toList(growable: false)
        : quizTypes.toList(growable: false);

    while (existing.length + out.length < targetCount &&
        pointer < terms.length * 3) {
      final answer = terms[pointer % terms.length];
      pointer++;

      final distractors = terms
          .where((e) => e.toLowerCase() != answer.toLowerCase())
          .where((e) => !e.toLowerCase().contains(answer.toLowerCase()))
          .take(12)
          .toList()
        ..shuffle();

      if (distractors.length < 3) {
        continue;
      }

      final selectedType = typeCycle[out.length % typeCycle.length];

      late final String questionTextByType;
      late final List<String> optionsByType;
      late final String correctAnswer;

      switch (selectedType) {
        case QuizType.multipleChoice:
          questionTextByType =
              'Multiple Choice: Based on your notes, which statement is most accurate about "$answer"?';
          optionsByType = [
            '$answer is directly supported by your source notes.',
            '$answer is unrelated to your source notes.',
            '$answer is only a formatting artifact.',
            '$answer appears as a random typo with no meaning.',
          ]..shuffle();
          correctAnswer = '$answer is directly supported by your source notes.';
          break;
        case QuizType.fillInTheBlanks:
          questionTextByType =
              'Fill in the blank: The missing key term from your notes is ____ ($answer).';
          optionsByType = [
            answer,
            distractors[0],
            distractors[1],
            distractors[2]
          ]..shuffle();
          correctAnswer = answer;
          break;
        case QuizType.matching:
          questionTextByType =
              'Matching: Which pair correctly links "$answer" with a related note term?';
          optionsByType = [
            '$answer -> ${distractors[0]}',
            '${distractors[1]} -> $answer',
            '$answer -> ${distractors[2]}',
            '$answer -> $answer',
          ]..shuffle();
          correctAnswer = '$answer -> $answer';
          break;
        case QuizType.multipleResponse:
          questionTextByType =
              'Multiple Response: Select the option that includes all valid terms from your notes around "$answer".';
          optionsByType = [
            '$answer, ${distractors[0]}, ${distractors[1]}',
            '$answer, ${distractors[0]}',
            '$answer',
            '${distractors[2]}, ${distractors[1]}',
          ]..shuffle();
          correctAnswer = '$answer, ${distractors[0]}, ${distractors[1]}';
          break;
        case QuizType.identification:
          questionTextByType =
              'Identify the key term from your notes that best matches this concept: $answer';
          optionsByType = [
            answer,
            distractors[0],
            distractors[1],
            distractors[2]
          ]..shuffle();
          correctAnswer = answer;
          break;
        case QuizType.evaluation:
          questionTextByType =
              'Which statement is the best evaluation of "$answer" based on your notes?';
          optionsByType = [
            '$answer is directly supported by your source notes.',
            '$answer is unrelated to your source notes.',
            '$answer is only a formatting artifact.',
            '$answer appears as a random typo with no meaning.',
          ]..shuffle();
          correctAnswer = '$answer is directly supported by your source notes.';
          break;
        case QuizType.trueFalse:
          questionTextByType =
              'True or False: $answer is a key term in your current notes.';
          optionsByType = const ['True', 'False'];
          correctAnswer = 'True';
          break;
        case QuizType.flashcard:
          questionTextByType =
              'Flashcard: Which key term best matches this clue? "$answer"';
          optionsByType = [
            answer,
            distractors[0],
            distractors[1],
            distractors[2]
          ]..shuffle();
          correctAnswer = answer;
          break;
      }

      final key = _normalizeQuestion(questionTextByType);
      if (existingKeys.contains(key) ||
          out.any((q) => _normalizeQuestion(q.question) == key)) {
        continue;
      }

      final correctIndex = optionsByType.indexOf(correctAnswer);

      out.add(
        QuestionModel(
          noteId: noteId,
          question: questionTextByType,
          options: optionsByType,
          correctIndex: correctIndex,
          difficulty: difficulty,
          sourceFile: sourceFile,
        ),
      );
    }

    return out;
  }

  String _resolveSourceType(
      {required String? filePath, required bool hasRawText}) {
    if (hasRawText) {
      return 'manual';
    }
    if (filePath == null || filePath.trim().isEmpty) {
      return 'manual';
    }

    final lower = filePath.toLowerCase();
    if (lower.endsWith('.pdf')) {
      return 'pdf';
    }
    if (lower.endsWith('.docx') || lower.endsWith('.doc')) {
      return 'docx';
    }
    if (lower.endsWith('.pptx') || lower.endsWith('.ppt')) {
      return 'pptx';
    }
    if (lower.endsWith('.txt') || lower.endsWith('.md')) {
      return 'text';
    }
    return 'file';
  }

  String? _extractFileName(String? filePath) {
    if (filePath == null || filePath.trim().isEmpty) {
      return null;
    }
    final normalized = filePath.replaceAll('\\', '/');
    final parts = normalized.split('/');
    if (parts.isEmpty) {
      return null;
    }
    return parts.last;
  }
}
