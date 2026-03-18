import '../db/database_helper.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';
import 'file_text_extraction_service.dart';
import 'local_ai_quiz_service.dart';
import 'native_channel_service.dart';
import 'operational_event_service.dart';
import 'quiz_generator_service.dart';

class NoteToQuizResult {
  const NoteToQuizResult({
    required this.noteId,
    required this.questionCount,
    required this.extractedText,
    required this.reportCard,
    required this.evidence,
  });

  final int noteId;
  final int questionCount;
  final String extractedText;
  final QuizGenerationReportCard reportCard;
  final List<QuizQuestionEvidence> evidence;
}

class QuizGenerationReportCard {
  const QuizGenerationReportCard({
    required this.relevanceScore,
    required this.coveragePercent,
    required this.coverageScore,
    required this.duplicateRemovedPercent,
    required this.totalBeforeDedup,
    required this.totalAfterDedup,
    required this.finalQuestionCount,
    required this.rejectedCountOffTopic,
    required this.rejectedCountDuplicateSameType,
    required this.acceptedCount,
  });

  final double relevanceScore;
  final double coveragePercent;
  final double coverageScore;
  final double duplicateRemovedPercent;
  final int totalBeforeDedup;
  final int totalAfterDedup;
  final int finalQuestionCount;
  final int rejectedCountOffTopic;
  final int rejectedCountDuplicateSameType;
  final int acceptedCount;
}

class QuizQuestionEvidence {
  const QuizQuestionEvidence({
    required this.question,
    required this.correctAnswer,
    required this.evidenceSnippet,
    required this.sourceLink,
  });

  final String question;
  final String correctAnswer;
  final String evidenceSnippet;
  final String sourceLink;
}

class QuizGenerationConfig {
  const QuizGenerationConfig({
    required this.title,
    this.rawNoteText,
    this.filePath,
    this.difficulty = 'medium',
    this.exactMode = false,
    this.aiOnlyMode = false,
    this.quizTypes = const <QuizType>{},
    this.questionCountByType = const <QuizType, int>{},
  });

  final String title;
  final String? rawNoteText;
  final String? filePath;
  final String difficulty;
  final bool exactMode;
  final bool aiOnlyMode;
  final Set<QuizType> quizTypes;
  final Map<QuizType, int> questionCountByType;
}

class NoteToQuizService {
  static const int _minimumQuestionCount = 10;
  static const double _qualityThreshold = 0.62;
  static const double _relevanceHardFailThreshold = 0.22;
  static const int _minimumWordCount = 70;
  static const int _minimumDistinctTerms = 20;
  static const int _maxTopicKeywords = 40;

  NoteToQuizService({
    DatabaseHelper? db,
    QuizGeneratorService? generator,
      LocalAiQuizService? localAi,
  })  : _db = db ?? DatabaseHelper.instance,
      _generator = generator ?? QuizGeneratorService(),
      _localAi = localAi ?? const LocalAiQuizService();

  final DatabaseHelper _db;
  final QuizGeneratorService _generator;
    final LocalAiQuizService _localAi;

  Future<NoteToQuizResult> createQuestionsAndSave({
    required String title,
    String? rawNoteText,
    String? filePath,
    String difficulty = 'medium',
    bool exactMode = false,
    bool aiOnlyMode = false,
    Set<QuizType> quizTypes = const {},
    Map<QuizType, int> questionCountByType = const {},
  }) {
    return createQuestionsAndSaveWithConfig(
      config: QuizGenerationConfig(
        title: title,
        rawNoteText: rawNoteText,
        filePath: filePath,
        difficulty: difficulty,
        exactMode: exactMode,
        aiOnlyMode: aiOnlyMode,
        quizTypes: quizTypes,
        questionCountByType: questionCountByType,
      ),
    );
  }

  Future<NoteToQuizResult> createQuestionsAndSaveWithConfig({
    required QuizGenerationConfig config,
  }) async {
    final title = config.title;
    final rawNoteText = config.rawNoteText;
    final filePath = config.filePath;
    final difficulty = config.difficulty;
    final exactMode = config.exactMode;
    final aiOnlyMode = config.aiOnlyMode;
    final quizTypes = config.quizTypes;
    final questionCountByType = config.questionCountByType;

    final inputText = (rawNoteText ?? '').trim();

    String content = inputText;
    if (content.isEmpty && filePath != null && filePath.trim().isNotEmpty) {
      content =
          await FileTextExtractionService.extractTextFromFile(filePath.trim());
    }

    if (content.trim().isEmpty) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'empty_source_content',
          'ai_only_mode': aiOnlyMode,
        },
      );
      throw StateError('No text content found to generate questions.');
    }

    try {
      _assertSourceQuality(content);
    } on StateError catch (e) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'source_quality_gate',
          'message': e.message,
          'ai_only_mode': aiOnlyMode,
        },
      );
      rethrow;
    }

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

    await OperationalEventService.logEvent(
      'quiz_generation_started',
      fields: {
        'difficulty': normalizedDifficulty,
        'ai_only_mode': aiOnlyMode,
        'target_count': requiredQuestionCount,
        'quiz_type_count': normalizedQuizTypes.length,
        'has_source_file': sourceFileName != null,
      },
    );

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

    final existingNotes = await _db.getNotes();
    final allNotesContext = _buildAllNotesContext(
      primaryTitle: title,
      primaryContent: content,
      notes: existingNotes,
    );

    var questions = <QuestionModel>[];
    final localAiGenerated = await _localAi.generateQuestions(
      noteId: noteId,
      noteText: content,
      allNotesContext: allNotesContext,
      targetCount: requiredQuestionCount + 2,
      difficulty: normalizedDifficulty,
      quizTypes: normalizedQuizTypes,
      questionCountByType: normalizedQuestionCountByType,
      sourceFile: sourceFileName,
    );

    final aiValid = _isAiGenerationValid(
      generated: localAiGenerated,
      requiredQuestionCount: requiredQuestionCount,
      expectedDifficulty: normalizedDifficulty,
      selectedTypes: normalizedQuizTypes,
      requestedCounts: normalizedQuestionCountByType,
    );

    if (aiOnlyMode && !aiValid) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'ai_only_validation_failed',
          'required_question_count': requiredQuestionCount,
          'generated_count': localAiGenerated.length,
          'difficulty': normalizedDifficulty,
        },
      );
      throw StateError(
        'AI-only mode is enabled, but GPT4All did not return a valid quiz for your selected difficulty and quiz types. Ensure GPT4All local API is running, then retry.',
      );
    }

    if (localAiGenerated.isNotEmpty) {
      questions = localAiGenerated;
    }

    if (!aiOnlyMode && normalizedQuestionCountByType.isEmpty) {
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

      if (localAiGenerated.isNotEmpty) {
        questions = _filterDuplicateQuestions([
          ...localAiGenerated,
          ...questions,
        ]);
      }
    }

    if (!aiOnlyMode && questions.length < requiredQuestionCount) {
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

    final totalBeforeDedup = questions.length;
    questions = _filterDuplicateQuestions(questions);
    final totalAfterDedup = questions.length;
    final rejectedDuplicateSameTypeCount =
      (totalBeforeDedup - totalAfterDedup).clamp(0, totalBeforeDedup);
    questions = _applyQualityFilter(questions);

    if (!aiOnlyMode && _averageQualityScore(questions) < _qualityThreshold) {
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

    if (!aiOnlyMode && questions.length < requiredQuestionCount) {
      final topup = _buildTopUpQuestions(
        noteId: noteId,
        noteText: content,
        existing: questions,
        targetCount: requiredQuestionCount,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
      );
      questions = _applyQualityFilter(
        _filterDuplicateQuestions([...questions, ...topup]),
      );
    }

    final topicKeywords = _extractTopicKeywords(content);
    final beforeTopicFilterCount = questions.length;
    questions = _filterTopicRelevantQuestions(
      questions,
      topicKeywords,
      minOverlap: 1,
    );
    final rejectedOffTopicCount =
        (beforeTopicFilterCount - questions.length).clamp(0, beforeTopicFilterCount);
    questions = _selectCoverageBalancedQuestions(
      questions,
      targetCount: requiredQuestionCount,
      topicKeywords: topicKeywords,
    );

    final relevanceScore = _averageTopicRelevance(questions, topicKeywords);
    if (relevanceScore < _relevanceHardFailThreshold) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'relevance_hard_fail',
          'relevance_score': relevanceScore.toStringAsFixed(4),
          'threshold': _relevanceHardFailThreshold,
          'difficulty': normalizedDifficulty,
        },
      );
      throw StateError(
        'Generation blocked: relevance score is too low for reliable results. Improve topic detail or provide cleaner source text, then retry.',
      );
    }

    if (questions.length < requiredQuestionCount) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'insufficient_questions_after_filtering',
          'required_question_count': requiredQuestionCount,
          'available_question_count': questions.length,
          'difficulty': normalizedDifficulty,
        },
      );
      throw StateError('Unable to generate enough questions from this note.');
    }

    final finalQuestions = questions.take(requiredQuestionCount).toList();
    final coveragePercent = _topicCoveragePercent(finalQuestions, topicKeywords);
    final coverageScore = (coveragePercent / 100.0).clamp(0.0, 1.0);
    final duplicateRemovedPercent = totalBeforeDedup == 0
      ? 0.0
        : ((totalBeforeDedup - totalAfterDedup) / totalBeforeDedup) * 100;
    final evidence =
        _buildQuestionEvidence(finalQuestions, content, sourceFileName);

    // Duplicate-question filtering before DB insert.
    await _db.insertQuestions(finalQuestions);

    await OperationalEventService.logEvent(
      'quiz_generation_succeeded',
      fields: {
        'difficulty': normalizedDifficulty,
        'ai_only_mode': aiOnlyMode,
        'accepted_count': finalQuestions.length,
        'rejected_count_off_topic': rejectedOffTopicCount,
        'rejected_count_duplicate_same_type': rejectedDuplicateSameTypeCount,
        'coverage_score': coverageScore.toStringAsFixed(4),
        'relevance_score': relevanceScore.toStringAsFixed(4),
      },
    );

    return NoteToQuizResult(
      noteId: noteId,
      questionCount: finalQuestions.length,
      extractedText: content,
      reportCard: QuizGenerationReportCard(
        relevanceScore: relevanceScore,
        coveragePercent: coveragePercent,
        coverageScore: coverageScore,
        duplicateRemovedPercent: duplicateRemovedPercent,
        totalBeforeDedup: totalBeforeDedup,
        totalAfterDedup: totalAfterDedup,
        finalQuestionCount: finalQuestions.length,
        rejectedCountOffTopic: rejectedOffTopicCount,
        rejectedCountDuplicateSameType: rejectedDuplicateSameTypeCount,
        acceptedCount: finalQuestions.length,
      ),
      evidence: evidence,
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
      final typeId = inferQuizType(q).id;
      final correct =
          q.correctIndex >= 0 && q.correctIndex < q.options.length
              ? q.options[q.correctIndex]
              : '';
      final key =
          '$typeId|${_normalizeQuestion(q.question)}|${_normalizeQuestion(correct)}';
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

  Set<String> _tokenizeContent(String text) {
    return text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 4)
        .where((e) => !RegExp(r'^\d+$').hasMatch(e))
        .toSet();
  }

  Set<String> _extractTopicKeywords(String content) {
    final frequencies = <String, int>{};
    final tokens = content
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 4)
        .where((e) => !RegExp(r'^\d+$').hasMatch(e));
    for (final token in tokens) {
      frequencies[token] = (frequencies[token] ?? 0) + 1;
    }

    final sorted = frequencies.entries.toList()
      ..sort((a, b) {
        final score = b.value.compareTo(a.value);
        if (score != 0) {
          return score;
        }
        return b.key.length.compareTo(a.key.length);
      });

    return sorted
        .take(_maxTopicKeywords)
        .map((e) => e.key)
        .toSet();
  }

  int _questionTopicOverlap(QuestionModel q, Set<String> topicKeywords) {
    if (topicKeywords.isEmpty) {
      return 0;
    }
    final correct =
        q.correctIndex >= 0 && q.correctIndex < q.options.length
            ? q.options[q.correctIndex]
            : '';
    final bag = '${q.question} ${q.options.join(' ')} $correct';
    final tokens = _tokenizeContent(bag);
    return tokens.intersection(topicKeywords).length;
  }

  List<QuestionModel> _filterTopicRelevantQuestions(
    List<QuestionModel> questions,
    Set<String> topicKeywords, {
    required int minOverlap,
  }) {
    if (questions.isEmpty || topicKeywords.isEmpty) {
      return questions;
    }

    final filtered = questions
        .where((q) => _questionTopicOverlap(q, topicKeywords) >= minOverlap)
        .toList(growable: false);

    // Keep the quiz functional if source text is noisy and strict overlap prunes too much.
    if (filtered.length < (_minimumQuestionCount ~/ 2)) {
      return questions;
    }
    return filtered;
  }

  List<QuestionModel> _selectCoverageBalancedQuestions(
    List<QuestionModel> input, {
    required int targetCount,
    required Set<String> topicKeywords,
  }) {
    if (input.length <= targetCount || topicKeywords.isEmpty) {
      return input;
    }

    final remaining = List<QuestionModel>.from(input);
    final selected = <QuestionModel>[];
    final covered = <String>{};

    while (selected.length < targetCount && remaining.isNotEmpty) {
      remaining.sort((a, b) {
        final aTokens = _tokenizeContent('${a.question} ${a.options.join(' ')}');
        final bTokens = _tokenizeContent('${b.question} ${b.options.join(' ')}');

        final aGain = aTokens.intersection(topicKeywords.difference(covered)).length;
        final bGain = bTokens.intersection(topicKeywords.difference(covered)).length;
        if (bGain != aGain) {
          return bGain.compareTo(aGain);
        }

        final aScore = _questionQualityScore(a) + (_questionTopicOverlap(a, topicKeywords) * 0.03);
        final bScore = _questionQualityScore(b) + (_questionTopicOverlap(b, topicKeywords) * 0.03);
        return bScore.compareTo(aScore);
      });

      final best = remaining.removeAt(0);
      selected.add(best);
      covered.addAll(
        _tokenizeContent('${best.question} ${best.options.join(' ')}')
            .intersection(topicKeywords),
      );
    }

    return selected;
  }

  double _averageTopicRelevance(
    List<QuestionModel> questions,
    Set<String> topicKeywords,
  ) {
    if (questions.isEmpty || topicKeywords.isEmpty) {
      return 0;
    }

    var total = 0.0;
    for (final q in questions) {
      final overlap = _questionTopicOverlap(q, topicKeywords);
      final normalized = overlap / topicKeywords.length;
      total += normalized.clamp(0.0, 1.0);
    }

    return (total / questions.length).clamp(0.0, 1.0);
  }

  double _topicCoveragePercent(
    List<QuestionModel> questions,
    Set<String> topicKeywords,
  ) {
    if (questions.isEmpty || topicKeywords.isEmpty) {
      return 0;
    }

    final covered = <String>{};
    for (final q in questions) {
      covered.addAll(
        _tokenizeContent('${q.question} ${q.options.join(' ')}')
            .intersection(topicKeywords),
      );
    }
    return ((covered.length / topicKeywords.length) * 100).clamp(0.0, 100.0);
  }

  List<QuizQuestionEvidence> _buildQuestionEvidence(
    List<QuestionModel> questions,
    String sourceText,
    String? sourceFileName,
  ) {
    final source = sourceText.trim();
    if (source.isEmpty) {
      return const [];
    }

    final sentences = source
        .split(RegExp(r'(?<=[\.!?])\s+|\n+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 20)
        .toList(growable: false);

    if (sentences.isEmpty) {
      return const [];
    }

    final fileLabel = (sourceFileName == null || sourceFileName.isEmpty)
        ? 'manual-note'
        : sourceFileName;

    final evidence = <QuizQuestionEvidence>[];
    for (final q in questions) {
      final correct = (q.correctIndex >= 0 && q.correctIndex < q.options.length)
          ? q.options[q.correctIndex]
          : '';
      final queryTokens = {
        ..._tokenizeContent(q.question),
        ..._tokenizeContent(correct),
      };

      var bestSentence = sentences.first;
      var bestScore = -1;
      var bestIndex = 0;
      for (var i = 0; i < sentences.length; i++) {
        final s = sentences[i];
        final score = _tokenizeContent(s).intersection(queryTokens).length +
            (s.toLowerCase().contains(correct.toLowerCase()) ? 4 : 0);
        if (score > bestScore) {
          bestScore = score;
          bestSentence = s;
          bestIndex = i;
        }
      }

      final snippet = bestSentence.length > 260
          ? '${bestSentence.substring(0, 260)}...'
          : bestSentence;

      evidence.add(
        QuizQuestionEvidence(
          question: q.question,
          correctAnswer: correct,
          evidenceSnippet: snippet,
          sourceLink: 'source://$fileLabel#sentence-${bestIndex + 1}',
        ),
      );
    }

    return evidence;
  }

  List<QuestionModel> _buildTopUpQuestions({
    required int noteId,
    required String noteText,
    required List<QuestionModel> existing,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
  }) {
    final existingKeys =
        existing.map((q) => _normalizeQuestion(q.question)).toSet();
    final sentences = noteText
        .split(RegExp(r'(?<=[\.!?])\s+|\n+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 24)
        .take(220)
        .toList();

    final out = <QuestionModel>[];
    if (sentences.isEmpty) {
      return out;
    }

    final globalTerms = noteText
        .split(RegExp(r'[^A-Za-z0-9+]'))
        .map((e) => e.trim())
        .where((e) => e.length >= 4)
        .where((e) => !RegExp(r'^\d+$').hasMatch(e))
        .map((e) => e.toLowerCase())
        .toSet()
        .take(220)
        .toList();
    if (globalTerms.length < 4) {
      return out;
    }

    var pointer = 0;

    while (existing.length + out.length < targetCount &&
        pointer < sentences.length * 6) {
      final sentence = sentences[pointer % sentences.length];
      pointer++;

      final sentenceTerms = sentence
          .split(RegExp(r'[^A-Za-z0-9+]'))
          .map((e) => e.trim())
          .where((e) => e.length >= 4)
          .where((e) => !RegExp(r'^\d+$').hasMatch(e))
          .toList();

      if (sentenceTerms.length < 2) {
        continue;
      }

      final answer = sentenceTerms.first;
      final answerRegex = RegExp(
        '\\b${RegExp.escape(answer)}\\b',
        caseSensitive: false,
      );
      if (!answerRegex.hasMatch(sentence)) {
        continue;
      }

      final questionTextByType =
          'Based on your uploaded text, fill in the blank: ${sentence.replaceFirst(answerRegex, '_____')}';

      final distractors = globalTerms
          .where((e) => e != answer.toLowerCase())
          .where((e) => !e.contains(answer.toLowerCase()))
          .where((e) => !answer.toLowerCase().contains(e))
          .take(40)
          .toList()
        ..shuffle();

      if (distractors.length < 3) {
        continue;
      }

      final optionsByType = [
        answer,
        distractors[0],
        distractors[1],
        distractors[2],
      ]..shuffle();
      final correctAnswer = answer;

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

  String _buildAllNotesContext({
    required String primaryTitle,
    required String primaryContent,
    required List<NoteModel> notes,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('Primary input title: $primaryTitle');
    buffer.writeln(primaryContent.trim());

    for (final note in notes) {
      final title = note.title.trim();
      final content = note.content.trim();
      if (content.isEmpty) {
        continue;
      }
      buffer.writeln('\nExisting note: ${title.isEmpty ? 'Untitled' : title}');
      buffer.writeln(content);
    }

    final out = buffer.toString().trim();
    if (out.length <= 26000) {
      return out;
    }
    return out.substring(0, 26000);
  }

  bool _isAiGenerationValid({
    required List<QuestionModel> generated,
    required int requiredQuestionCount,
    required String expectedDifficulty,
    required Set<QuizType> selectedTypes,
    required Map<QuizType, int> requestedCounts,
  }) {
    if (generated.length < requiredQuestionCount) {
      return false;
    }

    final expected = selectedTypes.isEmpty ? allQuizTypes() : selectedTypes;
    final expectedIds = expected.map((e) => e.id).toSet();
    final typeCounts = <String, int>{};

    for (final q in generated) {
      if (q.options.length != 4) {
        return false;
      }
      if (q.correctIndex < 0 || q.correctIndex >= q.options.length) {
        return false;
      }
      if (q.difficulty.toLowerCase() != expectedDifficulty.toLowerCase()) {
        return false;
      }

      final inferred = inferQuizType(q).id;
      if (!expectedIds.contains(inferred)) {
        return false;
      }
      typeCounts[inferred] = (typeCounts[inferred] ?? 0) + 1;
    }

    if (requestedCounts.isNotEmpty) {
      for (final entry in requestedCounts.entries) {
        final id = entry.key.id;
        if ((typeCounts[id] ?? 0) < entry.value) {
          return false;
        }
      }
      return true;
    }

    for (final type in expected) {
      if ((typeCounts[type.id] ?? 0) == 0) {
        return false;
      }
    }

    return true;
  }
}
