import '../db/database_helper.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';
import '../smart_quiz/smart_quiz_models.dart';
import 'file_text_extraction_service.dart';
import 'local_ai_quiz_service.dart';
import 'operational_event_service.dart';
import 'quiz_generation_feedback_service.dart';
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
    this.sourceFileNameOverride,
    this.sourceFileTypeOverride,
    this.difficulty = 'medium',
    this.exactMode = false,
    this.aiOnlyMode = false,
    this.quizTypes = const <QuizType>{},
    this.questionCountByType = const <QuizType, int>{},
    this.preparedPreview,
    this.replaceExistingSourceQuestions = false,
  });

  final String title;
  final String? rawNoteText;
  final String? filePath;
  final String? sourceFileNameOverride;
  final String? sourceFileTypeOverride;
  final String difficulty;
  final bool exactMode;
  final bool aiOnlyMode;
  final Set<QuizType> quizTypes;
  final Map<QuizType, int> questionCountByType;
  final SmartQuizPreview? preparedPreview;
  final bool replaceExistingSourceQuestions;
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

class _FallbackDefinitionEntry {
  const _FallbackDefinitionEntry({
    required this.term,
    required this.definition,
    required this.sourceRaw,
    required this.sourceIndex,
  });

  final String term;
  final String definition;
  final String sourceRaw;
  final int sourceIndex;
}

class NoteToQuizService {
  static const int _minimumQuestionCount = 10;
  static const double _relevanceHardFailThreshold = 0.22;
  static const int _minimumWordCount = 70;
  static const int _minimumDistinctTerms = 20;
  static const int _maxTopicKeywords = 40;
  static const List<String> _fallbackTermDistractors = <String>[
    'Context',
    'Channel',
    'Message',
    'Feedback',
    'Noise',
    'Encoding',
    'Decoding',
  ];
  static const List<String> _fallbackDefinitionDistractors = <String>[
    'a process that organizes information for clear understanding',
    'a barrier that limits accurate message delivery',
    'a response that clarifies understanding between participants',
    'the pathway used to transfer information between people',
  ];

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
    String? sourceFileNameOverride,
    String? sourceFileTypeOverride,
    String difficulty = 'medium',
    bool exactMode = false,
    bool aiOnlyMode = false,
    Set<QuizType> quizTypes = const {},
    Map<QuizType, int> questionCountByType = const {},
    bool replaceExistingSourceQuestions = false,
  }) {
    return createQuestionsAndSaveWithConfig(
      config: QuizGenerationConfig(
        title: title,
        rawNoteText: rawNoteText,
        filePath: filePath,
        sourceFileNameOverride: sourceFileNameOverride,
        sourceFileTypeOverride: sourceFileTypeOverride,
        difficulty: difficulty,
        exactMode: exactMode,
        aiOnlyMode: aiOnlyMode,
        quizTypes: quizTypes,
        questionCountByType: questionCountByType,
        replaceExistingSourceQuestions: replaceExistingSourceQuestions,
      ),
    );
  }

  Future<NoteToQuizResult> createQuestionsAndSaveWithConfig({
    required QuizGenerationConfig config,
  }) async {
    final title = config.title;
    final rawNoteText = config.rawNoteText;
    final filePath = config.filePath;
    final sourceFileNameOverride = config.sourceFileNameOverride;
    final sourceFileTypeOverride = config.sourceFileTypeOverride;
    final difficulty = config.difficulty;
    final exactMode = config.exactMode;
    final aiOnlyMode = config.aiOnlyMode;
    final quizTypes = config.quizTypes;
    final questionCountByType = config.questionCountByType;
    final preparedPreview = config.preparedPreview;
    final replaceExistingSourceQuestions =
        config.replaceExistingSourceQuestions;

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
      throw StateError(QuizGenerationFeedbackService.unreadableContentMessage);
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

    final sourceType = _resolveSourceType(
      filePath: filePath,
      hasRawText: inputText.isNotEmpty,
      sourceFileTypeOverride: sourceFileTypeOverride,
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
    final targetQuestionCount = requestedTotal > 0
        ? requestedTotal
        : _minimumQuestionCount;
    final sourceFileName = _resolveSourceFileName(
      filePath: filePath,
      sourceFileNameOverride: sourceFileNameOverride,
    );
    final smartPreview =
        preparedPreview ??
        await _generator.buildPreview(
          noteText: content,
          targetCount: targetQuestionCount + 2,
          quizTypes: normalizedQuizTypes,
          difficulty: normalizedDifficulty,
          preserveSourceWording: true,
        );
    final minimumAcceptedQuestionCount = aiOnlyMode
        ? targetQuestionCount
        : QuizGenerationFeedbackService.minimumAcceptedQuestionCount(
            smartPreview,
            requestedCount: targetQuestionCount,
          );
    final previewLooksReady = QuizGenerationFeedbackService.previewLooksReady(
      smartPreview,
    );

    try {
      _assertSourceQuality(
        content,
        preview: smartPreview,
        allowStructuredOfflineFallback: true,
      );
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

    await OperationalEventService.logEvent(
      'quiz_generation_started',
      fields: {
        'difficulty': normalizedDifficulty,
        'ai_only_mode': aiOnlyMode,
        'target_count': targetQuestionCount,
        'minimum_accepted_count': minimumAcceptedQuestionCount,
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
    if (!aiOnlyMode &&
        !previewLooksReady &&
        minimumAcceptedQuestionCount <= 0) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'weak_preview_content',
          'enabled_item_count': smartPreview.enabledItems.length,
          'estimated_question_count': smartPreview.estimatedQuestionCount,
          'average_confidence': smartPreview.averageConfidence.toStringAsFixed(
            4,
          ),
          'minimum_accepted_count': minimumAcceptedQuestionCount,
          'difficulty': normalizedDifficulty,
        },
      );
      throw StateError(QuizGenerationFeedbackService.weakContentMessage);
    }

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
        targetCount: targetQuestionCount + 2,
        difficulty: normalizedDifficulty,
        quizTypes: normalizedQuizTypes,
        questionCountByType: normalizedQuestionCountByType,
        sourceFile: sourceFileName,
      );

      aiValid = _isAiGenerationValid(
        generated: localAiGenerated,
        requiredQuestionCount: targetQuestionCount,
        expectedDifficulty: normalizedDifficulty,
        selectedTypes: normalizedQuizTypes,
        requestedCounts: normalizedQuestionCountByType,
      );

      if (aiOnlyMode && !aiValid) {
        await OperationalEventService.logEvent(
          'quiz_generation_failed',
          fields: {
            'reason': 'ai_only_validation_failed',
            'required_question_count': targetQuestionCount,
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
        targetCount: targetQuestionCount + 2,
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

    final hasRequestedTypeShortfall =
        normalizedQuestionCountByType.isNotEmpty &&
        _questionTypeShortfalls(
          questions,
          normalizedQuestionCountByType,
        ).isNotEmpty;
    final needsStructuredTopup = normalizedQuestionCountByType.isEmpty
        ? questions.length < targetQuestionCount
        : hasRequestedTypeShortfall;

    if (!aiOnlyMode && needsStructuredTopup) {
      final topupQuizTypes = normalizedQuestionCountByType.isEmpty
          ? normalizedQuizTypes
          : normalizedQuestionCountByType.keys.toSet();
      final topupTargetCount = normalizedQuestionCountByType.isEmpty
          ? targetQuestionCount
          : normalizedQuestionCountByType.values.fold<int>(
              0,
              (sum, value) => sum + value,
            );
      final topup = _expandStructuredQuestionPool(
        noteId: noteId,
        noteText: content,
        preview: smartPreview,
        existing: questions,
        targetCount: topupTargetCount,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        quizTypes: topupQuizTypes,
      );
      questions = _sortQuestionsByQuality(
        _filterDuplicateQuestions([...questions, ...topup]),
      );
    }

    final topicKeywords = _extractTopicKeywords(content);
    final preTopicSelectionQuestions = List<QuestionModel>.from(questions);
    final beforeTopicFilterCount = preTopicSelectionQuestions.length;
    final topicFilteredQuestions = _filterTopicRelevantQuestions(
      preTopicSelectionQuestions,
      topicKeywords,
      minOverlap: 1,
    );
    final rejectedOffTopicCount =
        (beforeTopicFilterCount - topicFilteredQuestions.length).clamp(
          0,
          beforeTopicFilterCount,
        );
    if (normalizedQuestionCountByType.isNotEmpty) {
      questions = _selectQuestionsByTypeTargets(
        preferred: topicFilteredQuestions,
        fallbackPool: preTopicSelectionQuestions,
        targetCounts: normalizedQuestionCountByType,
        topicKeywords: topicKeywords,
      );
    } else {
      questions = _selectCoverageBalancedQuestions(
        topicFilteredQuestions,
        targetCount: targetQuestionCount,
        topicKeywords: topicKeywords,
      );
    }

    var typeShortfalls = normalizedQuestionCountByType.isEmpty
        ? const <QuizType, int>{}
        : _questionTypeShortfalls(questions, normalizedQuestionCountByType);
    if (typeShortfalls.isNotEmpty) {
      final syntheticTopup = _buildRequestedTypeFallbackQuestions(
        content: content,
        noteId: noteId,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        shortfalls: typeShortfalls,
        existing: preTopicSelectionQuestions,
      );
      if (syntheticTopup.isNotEmpty) {
        final topupPool = _sortQuestionsByQuality(
          _filterDuplicateQuestions([
            ...preTopicSelectionQuestions,
            ...syntheticTopup,
          ]),
        );
        final topupPreferred = _filterTopicRelevantQuestions(
          topupPool,
          topicKeywords,
          minOverlap: 1,
        );
        questions = _selectQuestionsByTypeTargets(
          preferred: topupPreferred,
          fallbackPool: topupPool,
          targetCounts: normalizedQuestionCountByType,
          topicKeywords: topicKeywords,
        );
        typeShortfalls = _questionTypeShortfalls(
          questions,
          normalizedQuestionCountByType,
        );
      }
    }
    if (typeShortfalls.isNotEmpty) {
      final availableCounts = _countQuestionsByType(questions);
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'insufficient_questions_for_requested_types',
          'required_question_count': targetQuestionCount,
          'available_question_count': questions.length,
          'difficulty': normalizedDifficulty,
          'requested_type_counts': {
            for (final entry in normalizedQuestionCountByType.entries)
              entry.key.id: entry.value,
          },
          'available_type_counts': {
            for (final entry in availableCounts.entries)
              entry.key.id: entry.value,
          },
        },
      );
      throw StateError(
        QuizGenerationFeedbackService.insufficientQuestionsForTypesMessage(
          requested: normalizedQuestionCountByType,
          available: availableCounts,
        ),
      );
    }

    final relevanceScore = _averageTopicRelevance(questions, topicKeywords);
    final structuredCoverageStrong =
        previewLooksReady ||
        (smartPreview.records.length >= 4 &&
            smartPreview.coverage.coverageRatio >= 0.5 &&
            smartPreview.averageConfidence >= 0.55);
    if (normalizedQuestionCountByType.isEmpty &&
        relevanceScore < _relevanceHardFailThreshold &&
        !structuredCoverageStrong) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'relevance_hard_fail',
          'relevance_score': relevanceScore.toStringAsFixed(4),
          'threshold': _relevanceHardFailThreshold,
          'difficulty': normalizedDifficulty,
        },
      );
      throw StateError(QuizGenerationFeedbackService.weakContentMessage);
    }

    if (questions.length < minimumAcceptedQuestionCount) {
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'insufficient_questions_after_filtering',
          'required_question_count': targetQuestionCount,
          'minimum_accepted_count': minimumAcceptedQuestionCount,
          'available_question_count': questions.length,
          'difficulty': normalizedDifficulty,
        },
      );
      throw StateError(
        QuizGenerationFeedbackService.insufficientQuestionsMessage,
      );
    }

    final finalQuestions = normalizedQuestionCountByType.isNotEmpty
        ? questions.toList(growable: false)
        : questions
              .take(
                questions.length < targetQuestionCount
                    ? questions.length
                    : targetQuestionCount,
              )
              .toList(growable: false);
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

    if (replaceExistingSourceQuestions &&
        sourceFileName != null &&
        sourceFileName.trim().isNotEmpty) {
      await _db.deleteQuestionsBySourceFile(sourceFileName);
    }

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
    required SmartQuizPreview preview,
    required bool allowStructuredOfflineFallback,
  }) {
    final lines = content
        .split(RegExp(r'\r?\n+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    final words = content
        .split(RegExp(r'\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final distinctTerms = words
        .map((w) => w.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), ''))
        .where((w) => w.length >= 4)
        .toSet();

    final meaningfulLines = lines.where((line) => line.length >= 6).length;
    final structuredLineCount = lines
        .where(_looksLikeStructuredDefinitionLineSafe)
        .length;

    if (allowStructuredOfflineFallback &&
        (_previewHasStructuredSignals(preview) ||
            structuredLineCount >= 2 ||
            (structuredLineCount >= 1 && meaningfulLines >= 2) ||
            _hasAdjacentStructuredPair(lines) ||
            _hasGroupedListStructure(lines) ||
            _hasReliableSentenceSignals(lines))) {
      return;
    }

    if (words.length < _minimumWordCount ||
        distinctTerms.length < _minimumDistinctTerms) {
      throw StateError(QuizGenerationFeedbackService.weakContentMessage);
    }
  }

  bool _previewHasStructuredSignals(SmartQuizPreview preview) {
    return QuizGenerationFeedbackService.previewHasUsableContent(preview);
  }

  bool _hasAdjacentStructuredPair(List<String> lines) {
    for (var index = 0; index < lines.length - 1; index++) {
      final current = lines[index];
      final next = lines[index + 1];
      if (_looksLikeConceptLead(current) &&
          _looksLikeDefinitionFollowUp(next)) {
        return true;
      }
      if (_looksLikeQuestionLead(current) && _looksLikeAnswerFollowUp(next)) {
        return true;
      }
    }
    return false;
  }

  bool _hasGroupedListStructure(List<String> lines) {
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (!_looksLikeListHeading(line)) {
        continue;
      }
      var members = 0;
      for (
        var lookAhead = index + 1;
        lookAhead < lines.length && lookAhead <= index + 4;
        lookAhead++
      ) {
        if (_looksLikeStructuredListMember(lines[lookAhead])) {
          members++;
          continue;
        }
        break;
      }
      if (members >= 2) {
        return true;
      }
    }
    return false;
  }

  bool _hasReliableSentenceSignals(List<String> lines) {
    var signalCount = 0;
    for (final line in lines) {
      final stripped = _stripListLeader(line).trim();
      if (stripped.length < 10) {
        continue;
      }
      if (_looksLikeDefinitionFollowUp(stripped) ||
          _looksLikeFactPattern(stripped) ||
          _looksLikeExamplePattern(stripped) ||
          _looksLikeFunctionPattern(stripped) ||
          _looksLikeCauseEffectPattern(stripped)) {
        signalCount++;
      }
      if (signalCount >= 2) {
        return true;
      }
    }
    return false;
  }

  bool _looksLikeConceptLead(String line) {
    final stripped = _stripListLeader(line).trim();
    if (stripped.length < 2 || stripped.length > 64) {
      return false;
    }
    if (stripped.endsWith('.') || stripped.endsWith('?')) {
      return false;
    }
    final words = stripped
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    return words >= 1 && words <= 6;
  }

  bool _looksLikeDefinitionFollowUp(String line) {
    final stripped = _stripListLeader(line).trim();
    if (stripped.length < 8) {
      return false;
    }
    if (_looksLikeStructuredDefinitionLineSafe(stripped)) {
      return true;
    }
    return _looksLikeDefinitionBodyLite(stripped) ||
        RegExp(
          r'^(?:it\s+)?(?:is|are|means|refers to|defined as|known as|called|used for|is used for|responsible for|is responsible for|characterized by|is characterized by|helps|allows|enables|the function of|the purpose of|the role of)\b',
          caseSensitive: false,
        ).hasMatch(stripped) ||
        (RegExp(r'^[a-z]').hasMatch(stripped) &&
            stripped
                    .split(RegExp(r'\s+'))
                    .where((value) => value.trim().isNotEmpty)
                    .length >=
                3);
  }

  bool _looksLikeQuestionLead(String line) {
    final trimmed = line.trim();
    return trimmed.endsWith('?') ||
        RegExp(r'^(?:q|question)\s*:', caseSensitive: false).hasMatch(trimmed);
  }

  bool _looksLikeAnswerFollowUp(String line) {
    final trimmed = line.trim();
    return RegExp(
          r'^(?:a|answer)\s*:',
          caseSensitive: false,
        ).hasMatch(trimmed) ||
        _looksLikeDefinitionFollowUp(trimmed);
  }

  bool _looksLikeFactPattern(String line) {
    return RegExp(
      r'^[A-Za-z][^?]{4,}\b(?:is|are|has|have|includes|contains|consists of|causes|affects|results in|leads to|improves|prevents|connects|stores|carries|transmits|supports|organizes|represents|describes|explains|means|refers to|is defined as|can be defined as|can be described as|is known as|is called|stands for|is the process of|is the act of|is a type of|is a kind of|is an example of|the function of|the purpose of|the role of)\b.{4,}$',
      caseSensitive: false,
    ).hasMatch(line);
  }

  bool _looksLikeExamplePattern(String line) {
    return RegExp(
          r'^(?:example of|examples of|for example|such as|including|like)\b',
          caseSensitive: false,
        ).hasMatch(line) ||
        RegExp(r'\bis an example of\b', caseSensitive: false).hasMatch(line);
  }

  bool _looksLikeFunctionPattern(String line) {
    return RegExp(
      r'^[A-Za-z][^?]{4,}\b(?:is used for|used for|responsible for|is responsible for|functions as|serves as|helps|allows|enables|connects|stores|carries|transmits|supports|organizes|the function of|the purpose of|the role of)\b.{4,}$',
      caseSensitive: false,
    ).hasMatch(line);
  }

  bool _looksLikeCauseEffectPattern(String line) {
    return RegExp(
      r'\b(?:because|due to|results in|leads to|causes|affects|influences|contributes to|produces|creates)\b',
      caseSensitive: false,
    ).hasMatch(line);
  }

  bool _looksLikeListHeading(String line) {
    final stripped = _stripListLeader(line).trim();
    if (stripped.isEmpty) {
      return false;
    }
    final words = stripped
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    if (words < 2 || words > 8) {
      return false;
    }
    return stripped.endsWith(':') ||
        RegExp(
          r'^(?:types|kinds|elements|parts|components|characteristics|features|uses|functions|steps|stages|examples)\b',
          caseSensitive: false,
        ).hasMatch(stripped);
  }

  bool _looksLikeStructuredListMember(String line) {
    return RegExp(
      r'^\s*(?:[-*\u2022\u25E6\u25AA\u25B8\u25BA]|\(?\d+[\.\)]|[A-Za-z][\.\)])\s+\S+',
    ).hasMatch(line);
  }

  String _stripListLeader(String line) {
    return line
        .replaceFirst(
          RegExp(
            r'^\s*(?:[-*\u2022\u25E6\u25AA\u25B8\u25BA]|\(?\d+[\.\)]|[A-Za-z][\.\)])\s*',
          ),
          '',
        )
        .trim();
  }

  List<QuestionModel> _filterDuplicateQuestions(List<QuestionModel> input) {
    final seen = <String>{};
    final out = <QuestionModel>[];

    for (final q in input) {
      final key = _questionIdentityKey(q);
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

  List<QuestionModel> _selectQuestionsByTypeTargets({
    required List<QuestionModel> preferred,
    required List<QuestionModel> fallbackPool,
    required Map<QuizType, int> targetCounts,
    required Set<String> topicKeywords,
  }) {
    if (targetCounts.isEmpty) {
      return preferred;
    }

    final selected = <QuestionModel>[];
    final usedKeys = <String>{};

    void addRanked(QuizType type, Iterable<QuestionModel> source) {
      final ranked =
          source
              .where((question) => _selectionQuizType(question) == type)
              .toList(growable: false)
            ..sort((a, b) {
              final aOverlap = _questionTopicOverlap(a, topicKeywords);
              final bOverlap = _questionTopicOverlap(b, topicKeywords);
              if (bOverlap != aOverlap) {
                return bOverlap.compareTo(aOverlap);
              }
              final aScore = _questionQualityScore(a);
              final bScore = _questionQualityScore(b);
              if (bScore != aScore) {
                return bScore.compareTo(aScore);
              }
              final aConfidence = a.traceability?.confidenceScore ?? 0.0;
              final bConfidence = b.traceability?.confidenceScore ?? 0.0;
              if (bConfidence != aConfidence) {
                return bConfidence.compareTo(aConfidence);
              }
              final aSource = a.traceability?.sourceIndex ?? 0;
              final bSource = b.traceability?.sourceIndex ?? 0;
              return aSource.compareTo(bSource);
            });
      final target = targetCounts[type] ?? 0;
      for (final question in ranked) {
        if (_countQuestionsOfType(selected, type) >= target) {
          break;
        }
        final key = _questionIdentityKey(question);
        if (!usedKeys.add(key)) {
          continue;
        }
        selected.add(question);
      }
    }

    for (final type in QuizType.values.where(targetCounts.containsKey)) {
      addRanked(type, preferred);
      if (_countQuestionsOfType(selected, type) < (targetCounts[type] ?? 0)) {
        addRanked(type, fallbackPool);
      }
    }

    return selected;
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

  int _countQuestionsOfType(List<QuestionModel> input, QuizType type) {
    return input
        .where((question) => _selectionQuizType(question) == type)
        .length;
  }

  Map<QuizType, int> _countQuestionsByType(List<QuestionModel> input) {
    final counts = <QuizType, int>{};
    for (final question in input) {
      final type = _selectionQuizType(question);
      counts[type] = (counts[type] ?? 0) + 1;
    }
    return counts;
  }

  QuizType _selectionQuizType(QuestionModel question) {
    final fallbackType = _fallbackRequestedType(question);
    if (fallbackType != null) {
      return fallbackType;
    }
    return inferQuizType(question);
  }

  QuizType? _fallbackRequestedType(QuestionModel question) {
    final traceMetadata = question.traceability?.metadata;
    if (traceMetadata == null || traceMetadata.isEmpty) {
      return null;
    }
    if (traceMetadata['exact_fallback'] != true) {
      return null;
    }
    final requestedTypeId = '${traceMetadata['fallback_requested_type'] ?? ''}'
        .trim();
    if (requestedTypeId.isEmpty) {
      return null;
    }
    final requestedType = QuizTypeX.fromId(requestedTypeId);
    if (requestedType == null) {
      return null;
    }
    final inferred = inferQuizType(question);
    if (inferred != QuizType.fillInTheBlanks &&
        inferred != QuizType.flashcard) {
      return null;
    }
    return requestedType;
  }

  Map<QuizType, int> _questionTypeShortfalls(
    List<QuestionModel> input,
    Map<QuizType, int> requested,
  ) {
    final counts = _countQuestionsByType(input);
    final shortfalls = <QuizType, int>{};
    for (final entry in requested.entries) {
      final available = counts[entry.key] ?? 0;
      if (available < entry.value) {
        shortfalls[entry.key] = entry.value - available;
      }
    }
    return shortfalls;
  }

  List<QuestionModel> _buildRequestedTypeFallbackQuestions({
    required String content,
    required int noteId,
    required String difficulty,
    required String? sourceFile,
    required Map<QuizType, int> shortfalls,
    required List<QuestionModel> existing,
  }) {
    final needsIdentification = (shortfalls[QuizType.identification] ?? 0) > 0;
    final needsMultipleChoice = (shortfalls[QuizType.multipleChoice] ?? 0) > 0;
    if (!needsIdentification && !needsMultipleChoice) {
      return const <QuestionModel>[];
    }

    final entries = _extractFallbackDefinitionEntries(content);
    if (entries.isEmpty) {
      return const <QuestionModel>[];
    }

    final out = <QuestionModel>[];
    final seenKeys = {
      ...existing
          .map(_questionIdentityKey)
          .where((key) => key.trim().isNotEmpty),
    };

    void tryAdd(QuestionModel question) {
      final key = _questionIdentityKey(question);
      if (key.trim().isEmpty || seenKeys.contains(key)) {
        return;
      }
      seenKeys.add(key);
      out.add(question);
    }

    final termPool = {
      for (final entry in entries) entry.term,
      ..._fallbackTermDistractors,
    };
    final definitionPool = {
      for (final entry in entries) entry.definition,
      ..._fallbackDefinitionDistractors,
    };

    final neededIdentification = shortfalls[QuizType.identification] ?? 0;
    var producedIdentification = 0;
    if (neededIdentification > 0) {
      for (final entry in entries) {
        if (producedIdentification >= neededIdentification) {
          break;
        }
        final options = _buildFallbackOptions(
          answer: entry.term,
          pool: termPool,
          sourceIndex: entry.sourceIndex,
        );
        if (options == null) {
          continue;
        }
        final answerIndex = options
            .map(_normalizeQuestion)
            .toList(growable: false)
            .indexOf(_normalizeQuestion(entry.term));
        if (answerIndex < 0) {
          continue;
        }
        final before = out.length;
        tryAdd(
          QuestionModel(
            noteId: noteId,
            question: 'Which term refers to: ${entry.definition}',
            options: options,
            correctIndex: answerIndex,
            difficulty: difficulty,
            sourceFile: sourceFile,
            questionTypeId: QuizType.identification.id,
            traceability: QuizSourceTraceModel(
              sourceRaw: entry.sourceRaw,
              parsedItemId: 'synthetic_fallback_line_${entry.sourceIndex + 1}',
              sourceIndex: entry.sourceIndex,
              parserType: 'synthetic_fallback',
              confidenceScore: 0.62,
              metadata: const <String, Object?>{
                'synthetic_fallback': true,
                'fallback_requested_type': 'identification',
                'exact_fallback': true,
              },
            ),
          ),
        );
        if (out.length > before) {
          producedIdentification++;
        }
      }
    }

    final neededMultipleChoice = shortfalls[QuizType.multipleChoice] ?? 0;
    var producedMultipleChoice = 0;
    if (neededMultipleChoice > 0) {
      for (final entry in entries) {
        if (producedMultipleChoice >= neededMultipleChoice) {
          break;
        }
        final options = _buildFallbackOptions(
          answer: entry.definition,
          pool: definitionPool,
          sourceIndex: entry.sourceIndex,
        );
        if (options == null) {
          continue;
        }
        final answerIndex = options
            .map(_normalizeQuestion)
            .toList(growable: false)
            .indexOf(_normalizeQuestion(entry.definition));
        if (answerIndex < 0) {
          continue;
        }
        final before = out.length;
        tryAdd(
          QuestionModel(
            noteId: noteId,
            question: 'Which statement best describes "${entry.term}"?',
            options: options,
            correctIndex: answerIndex,
            difficulty: difficulty,
            sourceFile: sourceFile,
            questionTypeId: QuizType.multipleChoice.id,
            traceability: QuizSourceTraceModel(
              sourceRaw: entry.sourceRaw,
              parsedItemId: 'synthetic_fallback_line_${entry.sourceIndex + 1}',
              sourceIndex: entry.sourceIndex,
              parserType: 'synthetic_fallback',
              confidenceScore: 0.62,
              metadata: const <String, Object?>{
                'synthetic_fallback': true,
                'fallback_requested_type': 'multiple_choice',
                'exact_fallback': true,
              },
            ),
          ),
        );
        if (out.length > before) {
          producedMultipleChoice++;
        }
      }
    }

    return out;
  }

  List<_FallbackDefinitionEntry> _extractFallbackDefinitionEntries(
    String content,
  ) {
    final lines = content
        .split(RegExp(r'\r?\n+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    final out = <_FallbackDefinitionEntry>[];
    final seen = <String>{};

    for (var index = 0; index < lines.length; index++) {
      final raw = lines[index];
      final stripped = _stripListLeader(raw).trim();
      if (stripped.isEmpty) {
        continue;
      }

      final structured = _extractStructuredDefinitionParts(stripped);
      if (structured != null) {
        final key =
            '${_normalizeQuestion(structured.term)}|${_normalizeQuestion(structured.definition)}';
        if (seen.add(key)) {
          out.add(
            _FallbackDefinitionEntry(
              term: structured.term,
              definition: structured.definition,
              sourceRaw: raw,
              sourceIndex: index,
            ),
          );
        }
        continue;
      }

      final factualMatch = RegExp(
        r'^(.{2,80}?)\s+((?:is|are|has|have|improves|improve|helps|help|allows|allow|enables|enable|supports|support|causes|cause|disrupts|disrupt|prevents|prevent|includes|include|contains|contain|means|refers to|describes|explains))\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(stripped);
      if (factualMatch == null) {
        continue;
      }

      final term = factualMatch.group(1)?.trim() ?? '';
      final verb = factualMatch.group(2)?.trim() ?? '';
      final remainder = factualMatch.group(3)?.trim() ?? '';
      final definition = '$verb $remainder'.trim();
      if (!_isSafeStructuredTerm(term) ||
          !_looksLikeDefinitionBodyLite(definition)) {
        continue;
      }
      final key =
          '${_normalizeQuestion(term)}|${_normalizeQuestion(definition)}';
      if (seen.add(key)) {
        out.add(
          _FallbackDefinitionEntry(
            term: term,
            definition: definition,
            sourceRaw: raw,
            sourceIndex: index,
          ),
        );
      }
    }

    return out;
  }

  List<String>? _buildFallbackOptions({
    required String answer,
    required Iterable<String> pool,
    required int sourceIndex,
  }) {
    final normalizedAnswer = _normalizeQuestion(answer);
    if (normalizedAnswer.isEmpty) {
      return null;
    }

    final distractors = <String>[];
    final seen = <String>{normalizedAnswer};
    for (final candidate in pool) {
      final trimmed = candidate.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final normalized = _normalizeQuestion(trimmed);
      if (normalized.isEmpty || seen.contains(normalized)) {
        continue;
      }
      seen.add(normalized);
      distractors.add(trimmed);
      if (distractors.length >= 3) {
        break;
      }
    }

    if (distractors.length < 3) {
      return null;
    }

    final options = <String>[answer.trim(), ...distractors.take(3)];
    final rotation = sourceIndex % options.length;
    return <String>[...options.skip(rotation), ...options.take(rotation)];
  }

  String _questionIdentityKey(QuestionModel question) {
    final typeId = inferQuizType(question).id;
    final correct =
        question.correctIndex >= 0 &&
            question.correctIndex < question.options.length
        ? question.options[question.correctIndex]
        : '';
    final base =
        '$typeId|${_normalizeQuestion(question.question)}|${_normalizeQuestion(correct)}';
    final type = inferQuizType(question);
    switch (type) {
      case QuizType.matching:
        final pairs = question.matchingPairs
            .map(
              (pair) =>
                  '${pair['left'] ?? ''}=>${pair['right'] ?? ''}'.toLowerCase(),
            )
            .join('|');
        return '$base|$pairs';
      case QuizType.multipleResponse:
        final indices = question.correctIndices.join(',');
        return '$base|${question.options.join('|').toLowerCase()}|$indices';
      case QuizType.flashcard:
        return '$base|${question.flashcardFront?.toLowerCase() ?? ''}|${question.flashcardBack?.toLowerCase() ?? ''}';
      case QuizType.fillInTheBlanks:
        final blankSource =
            (question.answerPayload?['blank_source'] as String?)?.trim() ?? '';
        return '$base|${blankSource.toLowerCase()}';
      case QuizType.identification:
      case QuizType.evaluation:
      case QuizType.trueFalse:
      case QuizType.multipleChoice:
        return base;
    }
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

  List<QuestionModel> _expandStructuredQuestionPool({
    required int noteId,
    required String noteText,
    required SmartQuizPreview preview,
    required List<QuestionModel> existing,
    required int targetCount,
    required String difficulty,
    required String? sourceFile,
    required Set<QuizType> quizTypes,
  }) {
    final result = _generator.generateAvailabilityFromPreview(
      noteText: noteText,
      preview: preview,
      quizTypes: quizTypes,
      difficulty: difficulty,
      sourceFile: sourceFile,
      preserveSourceWording: true,
      perTypeCap: targetCount < 12 ? 12 : targetCount,
    );
    final expanded = _generator.toQuestionModels(
      result: result,
      noteId: noteId,
      difficulty: difficulty,
      sourceFile: sourceFile,
    );
    final existingKeys = existing
        .map(_questionIdentityKey)
        .where((key) => key.trim().isNotEmpty)
        .toSet();
    return expanded
        .where((question) {
          final key = _questionIdentityKey(question);
          return key.trim().isNotEmpty && !existingKeys.contains(key);
        })
        .toList(growable: false);
  }

  String _resolveSourceType({
    required String? filePath,
    required bool hasRawText,
    required String? sourceFileTypeOverride,
  }) {
    final override = sourceFileTypeOverride?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }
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

  String? _resolveSourceFileName({
    required String? filePath,
    required String? sourceFileNameOverride,
  }) {
    final override = sourceFileNameOverride?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }
    return _extractFileName(filePath);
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
        .replaceFirst(
          RegExp(
            r'^\s*(?:[-*\u2022\u25E6\u25AA\u25B8\u25BA]|\(?\d+[\.\)]|[A-Za-z][\.\)])\s*',
          ),
          '',
        )
        .trim();
    if (stripped.isEmpty) {
      return null;
    }

    final patterns = <({RegExp regex, double confidence, String kind})>[
      (
        regex: RegExp(
          r'^(.{2,80}?)\s+(?:means|refers to|is defined as|can be defined as|can be described as|can be understood as|is known as|is called|known as|called|stands for|pertains to|involves|belongs to)\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.72,
        kind: 'trigger',
      ),
      (
        regex: RegExp(
          r'^(?:the\s+)?(?:function|purpose|role)\s+of\s+(.{2,80}?)\s+is\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.72,
        kind: 'function_of',
      ),
      (
        regex: RegExp(
          r'^(.{2,80}?)\s+is\s+(the process of .+|the act of .+|the study of .+|the movement of .+|the response to .+|the use of .+|the ability to .+|the state of .+|the condition of .+|the purpose of .+|the role of .+|the function of .+|a type of .+|an example of .+|a kind of .+)$',
          caseSensitive: false,
        ),
        confidence: 0.7,
        kind: 'is_phrase',
      ),
      (
        regex: RegExp(
          r'^(.{2,80}?)\s+(?:is|are)\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.68,
        kind: 'generic_is',
      ),
      (
        regex: RegExp(
          r'^(.{2,80}?)\s+(?:has|have|includes|contains|consists of|features|uses|functions as|serves as|is used for|used for|is responsible for|responsible for|helps|allows|enables)\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.67,
        kind: 'generic_phrase',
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
        regex: RegExp(
          r'^definition of\s+(.{2,80}?)\s+is\s+(.+)$',
          caseSensitive: false,
        ),
        confidence: 0.66,
        kind: 'definition_of',
      ),
      (
        regex: RegExp(
          r'^(.{2,80}?)\s*(?:=|\||~|->|=>|\u2192|-|\u2013|\u2014|:)\s+(.+)$',
        ),
        confidence: 0.64,
        kind: 'separator',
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
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|can be described as|known as|called|consists of|includes|contains|uses|stands for|functions as|serves as|the process of|the act of|the study of|the movement of|the response to|the use of|the function of|the purpose of|the role of|an example of|a type of|a kind of|helps|allows|enables|used for|is used for|responsible for|is responsible for|characterized by|is characterized by)\b',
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
