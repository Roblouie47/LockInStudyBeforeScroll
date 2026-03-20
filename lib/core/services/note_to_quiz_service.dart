import '../db/database_helper.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';
import '../smart_quiz/smart_quiz_models.dart';
import 'file_text_extraction_service.dart';
import 'local_ai_quiz_service.dart';
import 'operational_event_service.dart';
import 'quiz_generation_mode_service.dart';
import 'quiz_generator_service.dart';

class NoteToQuizResult {
  const NoteToQuizResult({
    required this.noteId,
    required this.questionCount,
    required this.extractedText,
    required this.reportCard,
    required this.evidence,
    required this.execution,
    required this.preview,
  });

  final int noteId;
  final int questionCount;
  final String extractedText;
  final QuizGenerationReportCard reportCard;
  final List<QuizQuestionEvidence> evidence;
  final QuizGenerationExecution execution;
  final SmartQuizPreview preview;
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
    this.preparedPreview,
  });

  final String title;
  final String? rawNoteText;
  final String? filePath;
  final String difficulty;
  final bool exactMode;
  final bool aiOnlyMode;
  final Set<QuizType> quizTypes;
  final Map<QuizType, int> questionCountByType;
  final SmartQuizPreview? preparedPreview;
}

class QuizGenerationExecution {
  const QuizGenerationExecution({
    required this.mode,
    required this.deviceOnline,
    required this.aiAvailable,
    required this.statusLabel,
    required this.statusMessage,
  });

  final QuizGenerationMode mode;
  final bool deviceOnline;
  final bool aiAvailable;
  final String statusLabel;
  final String statusMessage;

  bool get usesOfflineExtraction =>
      mode == QuizGenerationMode.offlineExtraction;
}

class _SafeTopUpBlank {
  const _SafeTopUpBlank({
    required this.answer,
    required this.maskedLine,
    required this.confidence,
  });

  final String answer;
  final String maskedLine;
  final double confidence;
}

class _StructuredDefinitionParts {
  const _StructuredDefinitionParts({
    required this.term,
    required this.definition,
    required this.confidence,
  });

  final String term;
  final String definition;
  final double confidence;
}

class NoteToQuizService {
  static const int _minimumQuestionCount = 10;
  static const double _relevanceHardFailThreshold = 0.22;
  static const int _minimumWordCount = 70;
  static const int _minimumDistinctTerms = 20;
  static const int _maxTopicKeywords = 40;

  NoteToQuizService({
    DatabaseHelper? db,
    QuizGeneratorService? generator,
    LocalAiQuizService? localAi,
  }) : _db = db ?? DatabaseHelper.instance,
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
    final preparedPreview = config.preparedPreview;

    final inputText = (rawNoteText ?? '').trim();

    String content = inputText;
    if (content.isEmpty && filePath != null && filePath.trim().isNotEmpty) {
      content = await FileTextExtractionService.extractTextFromFile(
        filePath.trim(),
      );
    }

    if (content.trim().isEmpty) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {'reason': 'empty_source_content', 'ai_only_mode': aiOnlyMode},
      );
      throw StateError('No text content found to generate questions.');
    }

    final availability = await QuizGenerationModeService.resolve(
      localAi: _localAi,
    );
    final execution = QuizGenerationExecution(
      mode: aiOnlyMode ? QuizGenerationMode.aiAssisted : availability.mode,
      deviceOnline: availability.isOnline,
      aiAvailable: availability.aiAvailable,
      statusLabel: aiOnlyMode ? 'AI-only mode' : availability.statusLabel,
      statusMessage: aiOnlyMode
          ? 'AI-only mode needs GPT4All to be available.'
          : availability.statusMessage,
    );

    try {
      _assertSourceQuality(content, allowStructuredOfflineFallback: true);
    } on StateError catch (e) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'source_quality_gate',
          'message': e.message,
          'ai_only_mode': aiOnlyMode,
          'mode': availability.mode.name,
        },
      );
      rethrow;
    }

    final sourceType = _resolveSourceType(
      filePath: filePath,
      hasRawText: inputText.isNotEmpty,
    );
    final normalizedDifficulty = exactMode ? 'exact' : difficulty.toLowerCase();
    final normalizedQuizTypes = quizTypes.isEmpty ? allQuizTypes() : quizTypes;
    final normalizedQuestionCountByType = {
      for (final entry in questionCountByType.entries)
        if (normalizedQuizTypes.contains(entry.key) && entry.value > 0)
          entry.key: entry.value.clamp(1, 100),
    };
    final requestedTotal = normalizedQuestionCountByType.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    final requiredQuestionCount = requestedTotal > 0
        ? requestedTotal
        : _minimumQuestionCount;
    final sourceFileName = _extractFileName(filePath);

    await OperationalEventService.logEvent(
      'quiz_generation_started',
      fields: {
        'difficulty': normalizedDifficulty,
        'ai_only_mode': aiOnlyMode,
        'target_count': requiredQuestionCount,
        'quiz_type_count': normalizedQuizTypes.length,
        'has_source_file': sourceFileName != null,
        'generation_mode': execution.mode.name,
        'device_online': execution.deviceOnline,
        'ai_available': execution.aiAvailable,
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
    var aiValid = false;
    final shouldAttemptAi = aiOnlyMode;
    final smartPreview =
        preparedPreview ??
        _generator.buildPreviewSync(
          noteText: content,
          targetCount: requiredQuestionCount + 2,
          quizTypes: normalizedQuizTypes,
          difficulty: normalizedDifficulty,
          preserveSourceWording: true,
        );

    if (aiOnlyMode && !availability.aiAvailable) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'ai_only_unavailable',
          'difficulty': normalizedDifficulty,
          'device_online': availability.isOnline,
        },
      );
      throw StateError(
        'AI-only mode is on, but GPT4All is unavailable. Turn it off or reconnect GPT4All and try again.',
      );
    }

    if (shouldAttemptAi) {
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

      aiValid = _isAiGenerationValid(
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
          'AI-only mode is on, but GPT4All did not return a valid quiz. Check GPT4All and try again.',
        );
      }

      if (localAiGenerated.isNotEmpty) {
        questions = localAiGenerated;
      }
    }

    if (!aiOnlyMode) {
      final smartResult = _generator.generateFromPreview(
        noteId: noteId,
        noteText: content,
        preview: smartPreview,
        targetCount: requiredQuestionCount + 2,
        quizTypes: normalizedQuizTypes,
        perTypeTargetCounts: normalizedQuestionCountByType,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        preserveSourceWording: true,
      );
      final fallback = _generator.toQuestionModels(
        result: smartResult,
        noteId: noteId,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
      );
      questions = _filterDuplicateQuestions([...questions, ...fallback]);
    }

    final totalBeforeDedup = questions.length;
    questions = _filterDuplicateQuestions(questions);
    final totalAfterDedup = questions.length;
    final rejectedDuplicateSameTypeCount = (totalBeforeDedup - totalAfterDedup)
        .clamp(0, totalBeforeDedup);
    questions = _sortQuestionsByQuality(questions);

    if (!aiOnlyMode && questions.length < requiredQuestionCount) {
      final topup = _buildTopUpQuestions(
        noteId: noteId,
        noteText: content,
        existing: questions,
        targetCount: requiredQuestionCount,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
      );
      questions = _sortQuestionsByQuality(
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
    final rejectedOffTopicCount = (beforeTopicFilterCount - questions.length)
        .clamp(0, beforeTopicFilterCount);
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
        'Generation stopped because the source is unclear. Add cleaner or more detailed text and try again.',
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
    final coveragePercent = _topicCoveragePercent(
      finalQuestions,
      topicKeywords,
    );
    final coverageScore = (coveragePercent / 100.0).clamp(0.0, 1.0);
    final duplicateRemovedPercent = totalBeforeDedup == 0
        ? 0.0
        : ((totalBeforeDedup - totalAfterDedup) / totalBeforeDedup) * 100;
    final evidence = _buildQuestionEvidence(
      finalQuestions,
      content,
      sourceFileName,
    );

    // Duplicate-question filtering before DB insert.
    await _db.insertQuestions(finalQuestions);

    await OperationalEventService.logEvent(
      'quiz_generation_succeeded',
      fields: {
        'difficulty': normalizedDifficulty,
        'ai_only_mode': aiOnlyMode,
        'generation_mode': execution.mode.name,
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
      execution: execution,
      preview: smartPreview,
    );
  }

  void _assertSourceQuality(
    String content, {
    required bool allowStructuredOfflineFallback,
  }) {
    final words = content
        .split(RegExp(r'\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final distinctTerms = words
        .map((w) => w.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), ''))
        .where((w) => w.length >= 4)
        .toSet();

    final meaningfulLines = content
        .split(RegExp(r'\r?\n+'))
        .map((line) => line.trim())
        .where((line) => line.length >= 6)
        .length;
    final structuredLineCount = content
        .split(RegExp(r'\r?\n+'))
        .map((line) => line.trim())
        .where(_looksLikeStructuredDefinitionLineSafe)
        .length;

    if (allowStructuredOfflineFallback &&
        (structuredLineCount >= 4 || meaningfulLines >= 6)) {
      return;
    }

    if (words.length < _minimumWordCount ||
        distinctTerms.length < _minimumDistinctTerms) {
      throw StateError(
        'Source text is too short or repetitive. Add more detail and try again.',
      );
    }
  }

  List<QuestionModel> _filterDuplicateQuestions(List<QuestionModel> input) {
    final seen = <String>{};
    final out = <QuestionModel>[];

    for (final q in input) {
      final typeId = inferQuizType(q).id;
      final correct = q.correctIndex >= 0 && q.correctIndex < q.options.length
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

  List<QuestionModel> _sortQuestionsByQuality(List<QuestionModel> input) {
    final ranked =
        input.map((q) => MapEntry(q, _questionQualityScore(q))).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    return ranked.map((entry) => entry.key).toList(growable: false);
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
    final sa = a
        .split(RegExp(r'[^a-z0-9]+'))
        .where((e) => e.isNotEmpty)
        .toSet();
    final sb = b
        .split(RegExp(r'[^a-z0-9]+'))
        .where((e) => e.isNotEmpty)
        .toSet();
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

    return sorted.take(_maxTopicKeywords).map((e) => e.key).toSet();
  }

  int _questionTopicOverlap(QuestionModel q, Set<String> topicKeywords) {
    if (topicKeywords.isEmpty) {
      return 0;
    }
    final correct = q.correctIndex >= 0 && q.correctIndex < q.options.length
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
        final aTokens = _tokenizeContent(
          '${a.question} ${a.options.join(' ')}',
        );
        final bTokens = _tokenizeContent(
          '${b.question} ${b.options.join(' ')}',
        );

        final aGain = aTokens
            .intersection(topicKeywords.difference(covered))
            .length;
        final bGain = bTokens
            .intersection(topicKeywords.difference(covered))
            .length;
        if (bGain != aGain) {
          return bGain.compareTo(aGain);
        }

        final aScore =
            _questionQualityScore(a) +
            (_questionTopicOverlap(a, topicKeywords) * 0.03);
        final bScore =
            _questionQualityScore(b) +
            (_questionTopicOverlap(b, topicKeywords) * 0.03);
        return bScore.compareTo(aScore);
      });

      final best = remaining.removeAt(0);
      selected.add(best);
      covered.addAll(
        _tokenizeContent(
          '${best.question} ${best.options.join(' ')}',
        ).intersection(topicKeywords),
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
        _tokenizeContent(
          '${q.question} ${q.options.join(' ')}',
        ).intersection(topicKeywords),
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
        .split(RegExp(r'(?<=[\.!?])\s+|\r?\n+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 6)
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
      final trace = q.traceability;
      if (trace != null && trace.sourceRaw.trim().isNotEmpty) {
        final raw = trace.sourceRaw.trim();
        final snippet = raw.length > 260 ? '${raw.substring(0, 260)}...' : raw;
        evidence.add(
          QuizQuestionEvidence(
            question: q.question,
            correctAnswer: correct,
            evidenceSnippet: snippet,
            sourceLink: 'source://$fileLabel#line-${trace.sourceIndex + 1}',
          ),
        );
        continue;
      }
      final queryTokens = {
        ..._tokenizeContent(q.question),
        ..._tokenizeContent(correct),
      };

      var bestSentence = sentences.first;
      var bestScore = -1;
      var bestIndex = 0;
      for (var i = 0; i < sentences.length; i++) {
        final s = sentences[i];
        final score =
            _tokenizeContent(s).intersection(queryTokens).length +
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
    final existingKeys = existing
        .map((q) => _normalizeQuestion(q.question))
        .toSet();
    final out = <QuestionModel>[];
    final lines = noteText
        .split(RegExp(r'\r?\n+'))
        .map((line) => line.trim())
        .where((line) => line.length >= 10)
        .take(260)
        .toList(growable: false);

    for (
      var index = 0;
      index < lines.length && existing.length + out.length < targetCount;
      index++
    ) {
      final line = lines[index];
      final exactBlank = _safeTopUpBlankForLine(line);
      if (exactBlank == null) {
        continue;
      }
      final questionText = 'Fill in the blank: ${exactBlank.maskedLine}';
      final key = _normalizeQuestion(questionText);
      if (existingKeys.contains(key) ||
          out.any((q) => _normalizeQuestion(q.question) == key)) {
        continue;
      }

      out.add(
        QuestionModel(
          noteId: noteId,
          question: questionText,
          options: [exactBlank.answer],
          correctIndex: 0,
          difficulty: difficulty,
          sourceFile: sourceFile,
          questionTypeId: QuizType.fillInTheBlanks.id,
          answerPayload: {
            'response_mode': 'typed_blank',
            'acceptable_answers': [exactBlank.answer],
            'blank_source': exactBlank.maskedLine,
          },
          traceability: QuizSourceTraceModel(
            sourceRaw: line,
            parsedItemId: 'topup-$index',
            sourceIndex: index,
            parserType: 'topup_exact_fill',
            confidenceScore: exactBlank.confidence,
            metadata: const {'strategy': 'topup_exact_fill'},
          ),
        ),
      );
    }

    return out;
  }

  _SafeTopUpBlank? _safeTopUpBlankForLine(String line) {
    final structured = _extractStructuredDefinitionParts(line);
    if (structured == null) {
      return null;
    }
    final answer = structured.term;
    final masked = line.replaceFirst(
      RegExp('\\b${RegExp.escape(answer)}\\b', caseSensitive: false),
      '_____',
    );
    if (masked == line) {
      return null;
    }
    return _SafeTopUpBlank(
      answer: answer,
      maskedLine: masked,
      confidence: structured.confidence,
    );
  }

  String _resolveSourceType({
    required String? filePath,
    required bool hasRawText,
  }) {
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

  bool _looksLikeStructuredDefinitionLineSafe(String line) {
    if (line.length < 6) {
      return false;
    }
    return _extractStructuredDefinitionParts(line.trim()) != null;
  }

  _StructuredDefinitionParts? _extractStructuredDefinitionParts(String line) {
    final stripped = line
        .replaceFirst(RegExp(r'^\s*(?:[-*\u2022]|\d+[\.\)])\s*'), '')
        .trim();
    if (stripped.isEmpty) {
      return null;
    }

    final patterns = <({RegExp regex, double confidence, String kind})>[
      (
        regex: RegExp(r'^(.{2,80}?)\s*(?:=|-|\u2013|\u2014|:)\s+(.+)$'),
        confidence: 0.68,
        kind: 'separator',
      ),
      (
        regex: RegExp(
          r'^(.{2,80}?)\s+(?:means|refers to|is defined as|is known as|is called|known as|called|consists of|includes|contains|uses)\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.66,
        kind: 'trigger',
      ),
      (
        regex: RegExp(
          r'^(.{2,80}?)\s+is\s+(the process of .+|the act of .+|the study of .+|the movement of .+|the response to .+|the use of .+|the ability to .+|the state of .+|the condition of .+|a type of .+|an example of .+)$',
          caseSensitive: false,
        ),
        confidence: 0.64,
        kind: 'is_phrase',
      ),
      (
        regex: RegExp(
          r'^meaning of\s+(.{2,80}?)\s+is\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.66,
        kind: 'meaning_of',
      ),
      (
        regex: RegExp(r'^(.{2,80}?)\s*\(([^()]{3,160})\)\s*$'),
        confidence: 0.58,
        kind: 'parenthetical',
      ),
    ];

    for (final pattern in patterns) {
      final match = pattern.regex.firstMatch(stripped);
      if (match == null) {
        continue;
      }
      final term = match.group(1)?.trim() ?? '';
      final definition = match.group(2)?.trim() ?? '';
      if (!_isSafeStructuredTerm(term) ||
          !_looksLikeDefinitionBodyLite(definition)) {
        continue;
      }
      return _StructuredDefinitionParts(
        term: term,
        definition: definition,
        confidence: pattern.confidence,
      );
    }

    return null;
  }

  bool _isSafeStructuredTerm(String term) {
    final termWords = term
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    return term.isNotEmpty &&
        termWords <= 8 &&
        !term.endsWith('.') &&
        !term.endsWith('?') &&
        !RegExp(
          r'\b(is|are|was|were|means|refers to|contains|includes|uses|defined as)\b',
          caseSensitive: false,
        ).hasMatch(term);
  }

  bool _looksLikeDefinitionBodyLite(String definition) {
    if (definition.length < 3) {
      return false;
    }
    final words = definition
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    return RegExp(
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|known as|called|consists of|includes|contains|uses|the process of|the act of|the study of|the movement of|the response to|the use of|an example of|a type of)\b',
          caseSensitive: false,
        ).hasMatch(definition) ||
        RegExp(r'^[a-z]').hasMatch(definition) ||
        words >= 4;
  }

  // ignore: unused_element
  bool _looksLikeStructuredDefinitionLine(String line) {
    if (line.length < 6) {
      return false;
    }
    return RegExp(
      r'^(?:[-*•]\s*)?[^-*•:\n]{2,80}\s*(?:-|–|—|:|•|\*)\s+.+$',
    ).hasMatch(line);
  }
}
