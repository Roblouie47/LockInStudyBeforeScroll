import 'dart:math' as math;

import '../config/app_feature_config.dart';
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

class _StructuredFallbackEntry {
  const _StructuredFallbackEntry({
    required this.id,
    required this.term,
    required this.definition,
    required this.sourceRaw,
    required this.sourceIndex,
    required this.confidence,
    required this.metadata,
  });

  final String id;
  final String term;
  final String definition;
  final String sourceRaw;
  final int sourceIndex;
  final double confidence;
  final Map<String, Object?> metadata;
}

class _TopicDescriptor {
  _TopicDescriptor({required this.id, required this.label});

  final String id;
  String label;
  final Set<String> keywords = <String>{};
  int weight = 0;
  int? minSourceIndex;
  int? maxSourceIndex;
}

class _TopicCoverageContext {
  const _TopicCoverageContext({
    required this.topicsById,
    required this.aliasToTopicId,
    required this.keywordUniverse,
  });

  final Map<String, _TopicDescriptor> topicsById;
  final Map<String, String> aliasToTopicId;
  final Set<String> keywordUniverse;

  List<String> get topicIds => topicsById.keys.toList(growable: false)..sort();

  int get detectedTopicCount => topicsById.length;

  double weightFor(String topicId) {
    final topic = topicsById[topicId];
    if (topic == null) {
      return 1.0;
    }
    return 1.0 + math.min(2.0, topic.weight / 4.0);
  }
}

class _QuestionTopicBinding {
  const _QuestionTopicBinding({
    required this.question,
    required this.identityKey,
    required this.semanticMeaningKey,
    required this.quizType,
    required this.trueFalseAnswerLabel,
    required this.topicIds,
    required this.topicOverlap,
    required this.qualityScore,
  });

  final QuestionModel question;
  final String identityKey;
  final String semanticMeaningKey;
  final QuizType quizType;
  final String? trueFalseAnswerLabel;
  final Set<String> topicIds;
  final int topicOverlap;
  final double qualityScore;
}

class _CoverageFillResult {
  const _CoverageFillResult({
    required this.selectedQuestions,
    required this.availableQuestions,
    required this.beforeTracking,
    required this.afterTracking,
    required this.secondPassAttempted,
    required this.secondPassImproved,
  });

  final List<QuestionModel> selectedQuestions;
  final List<QuestionModel> availableQuestions;
  final _TopicCoverageTracking beforeTracking;
  final _TopicCoverageTracking afterTracking;
  final bool secondPassAttempted;
  final bool secondPassImproved;
}

class _QuizTypeTopicCoverage {
  const _QuizTypeTopicCoverage({
    required this.quizTypeId,
    required this.availableTopicIds,
    required this.questionCountByTopic,
  });

  final String quizTypeId;
  final Set<String> availableTopicIds;
  final Map<String, int> questionCountByTopic;

  MapEntry<String, int>? get _dominantTopicEntry {
    MapEntry<String, int>? best;
    for (final entry in questionCountByTopic.entries) {
      if (entry.value <= 0) {
        continue;
      }
      if (best == null || entry.value > best.value) {
        best = entry;
      }
    }
    return best;
  }

  Set<String> get usedTopicIds => questionCountByTopic.entries
      .where((entry) => entry.value > 0)
      .map((entry) => entry.key)
      .toSet();

  Set<String> get uncoveredTopicIds =>
      availableTopicIds.difference(usedTopicIds);

  double get coveragePercent {
    if (availableTopicIds.isEmpty) {
      return 0.0;
    }
    return ((usedTopicIds.length / availableTopicIds.length) * 100).clamp(
      0.0,
      100.0,
    );
  }

  int get usedTopicCount => usedTopicIds.length;

  String? get dominantTopicId => _dominantTopicEntry?.key;

  double get dominantTopicShare {
    final totalQuestions = questionCountByTopic.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    final dominant = _dominantTopicEntry;
    if (dominant == null || totalQuestions <= 0) {
      return 0.0;
    }
    return (dominant.value / totalQuestions).clamp(0.0, 1.0);
  }

  Map<String, Object?> toMap() {
    return {
      'quiz_type_id': quizTypeId,
      'available_topic_ids': availableTopicIds.toList(growable: false)..sort(),
      'used_topic_ids': usedTopicIds.toList(growable: false)..sort(),
      'uncovered_topic_ids': uncoveredTopicIds.toList(growable: false)..sort(),
      'question_count_by_topic': {
        for (final entry in questionCountByTopic.entries)
          entry.key: entry.value,
      },
      'coverage_percent': coveragePercent,
      'used_topic_count': usedTopicCount,
      'dominant_topic_id': dominantTopicId,
      'dominant_topic_share': dominantTopicShare,
    };
  }
}

class _TopicCoverageTracking {
  const _TopicCoverageTracking({
    required this.detectedTopicIds,
    required this.detectedTopicLabels,
    required this.questionCountByTopic,
    required this.quizTypesCoveredPerTopic,
    required this.coverageByQuizType,
  });

  final List<String> detectedTopicIds;
  final Map<String, String> detectedTopicLabels;
  final Map<String, int> questionCountByTopic;
  final Map<String, List<String>> quizTypesCoveredPerTopic;
  final Map<String, _QuizTypeTopicCoverage> coverageByQuizType;

  MapEntry<String, int>? get _dominantTopicEntry {
    MapEntry<String, int>? best;
    for (final entry in questionCountByTopic.entries) {
      if (entry.value <= 0) {
        continue;
      }
      if (best == null || entry.value > best.value) {
        best = entry;
      }
    }
    return best;
  }

  Set<String> get usedTopicIds => questionCountByTopic.entries
      .where((entry) => entry.value > 0)
      .map((entry) => entry.key)
      .toSet();

  Set<String> get uncoveredTopicIds =>
      detectedTopicIds.toSet().difference(usedTopicIds);

  int get detectedTopicCount => detectedTopicIds.length;

  int get usedTopicCount => usedTopicIds.length;

  int get uncoveredTopicCount => uncoveredTopicIds.length;

  String? get dominantTopicId => _dominantTopicEntry?.key;

  double get dominantTopicShare {
    final totalQuestions = questionCountByTopic.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    final dominant = _dominantTopicEntry;
    if (dominant == null || totalQuestions <= 0) {
      return 0.0;
    }
    return (dominant.value / totalQuestions).clamp(0.0, 1.0);
  }

  double get coveragePercent {
    if (detectedTopicCount == 0) {
      return 0.0;
    }
    return ((usedTopicCount / detectedTopicCount) * 100).clamp(0.0, 100.0);
  }

  Map<String, Object?> coverageByTypeSummary() {
    return {
      for (final entry in coverageByQuizType.entries)
        entry.key: <String, Object?>{
          'coverage_percent': entry.value.coveragePercent,
          'used_topic_count': entry.value.usedTopicCount,
          'available_topic_count': entry.value.availableTopicIds.length,
          'missing_cross_type_topic_count':
              crossTypeMissingTopicsByType[entry.key]?.length ?? 0,
        },
    };
  }

  Map<String, Set<String>> get crossTypeMissingTopicsByType {
    final allUsedTopicIds = <String>{};
    for (final coverage in coverageByQuizType.values) {
      allUsedTopicIds.addAll(coverage.usedTopicIds);
    }

    final missingByType = <String, Set<String>>{};
    for (final entry in coverageByQuizType.entries) {
      final typeCoverage = entry.value;
      final missing = allUsedTopicIds
          .intersection(typeCoverage.availableTopicIds)
          .difference(typeCoverage.usedTopicIds);
      missingByType[entry.key] = missing;
    }
    return missingByType;
  }

  int get crossTypeMissingTopicCount {
    final missingByType = crossTypeMissingTopicsByType;
    return missingByType.values.fold<int>(
      0,
      (sum, value) => sum + value.length,
    );
  }

  double get typeCoverageAlignmentScore {
    final values = coverageByQuizType.values.toList(growable: false);
    if (values.length < 2) {
      return 1.0;
    }

    var pairCount = 0;
    var scoreTotal = 0.0;
    for (var leftIndex = 0; leftIndex < values.length; leftIndex++) {
      for (
        var rightIndex = leftIndex + 1;
        rightIndex < values.length;
        rightIndex++
      ) {
        final left = values[leftIndex];
        final right = values[rightIndex];
        final sharedAvailable = left.availableTopicIds.intersection(
          right.availableTopicIds,
        );
        if (sharedAvailable.isEmpty) {
          continue;
        }

        final leftUsed = left.usedTopicIds.intersection(sharedAvailable);
        final rightUsed = right.usedTopicIds.intersection(sharedAvailable);
        final union = leftUsed.union(rightUsed);
        final intersection = leftUsed.intersection(rightUsed);
        final pairScore = union.isEmpty
            ? 1.0
            : (intersection.length / union.length).clamp(0.0, 1.0);
        scoreTotal += pairScore;
        pairCount += 1;
      }
    }

    if (pairCount <= 0) {
      return 1.0;
    }
    return (scoreTotal / pairCount).clamp(0.0, 1.0);
  }

  Map<String, Object?> toMap() {
    return {
      'detected_topic_count': detectedTopicCount,
      'detected_topic_ids': detectedTopicIds,
      'detected_topic_labels': detectedTopicLabels,
      'used_topic_count': usedTopicCount,
      'used_topic_ids': usedTopicIds.toList(growable: false)..sort(),
      'uncovered_topic_count': uncoveredTopicCount,
      'uncovered_topic_ids': uncoveredTopicIds.toList(growable: false)..sort(),
      'question_count_by_topic': {
        for (final entry in questionCountByTopic.entries)
          entry.key: entry.value,
      },
      'quiz_types_covered_per_topic': {
        for (final entry in quizTypesCoveredPerTopic.entries)
          entry.key: entry.value.toList(growable: false)..sort(),
      },
      'coverage_percent': coveragePercent,
      'dominant_topic_id': dominantTopicId,
      'dominant_topic_share': dominantTopicShare,
      'type_coverage_alignment_score': typeCoverageAlignmentScore,
      'cross_type_missing_topic_count': crossTypeMissingTopicCount,
      'cross_type_missing_topics_by_type': {
        for (final entry in crossTypeMissingTopicsByType.entries)
          entry.key: entry.value.toList(growable: false)..sort(),
      },
      'coverage_by_quiz_type': {
        for (final entry in coverageByQuizType.entries)
          entry.key: entry.value.toMap(),
      },
    };
  }
}

class NoteToQuizService {
  static const int _minimumQuestionCount = 10;
  static const int _maximumQuestionCount =
      AppFeatureConfig.maxQuizQuestionGenerationCount;
  static const int _maxSourceContentChars =
      AppFeatureConfig.maxQuizSourceTextChars;
  static const double _relevanceHardFailThreshold = 0.22;
  static const int _minimumWordCount = 70;
  static const int _minimumDistinctTerms = 20;
  static const int _maxTopicKeywords = 40;
  static const Set<String> _topicStopwords = <String>{
    'about',
    'after',
    'also',
    'among',
    'another',
    'because',
    'before',
    'being',
    'between',
    'during',
    'each',
    'from',
    'have',
    'into',
    'itself',
    'just',
    'many',
    'might',
    'more',
    'most',
    'other',
    'over',
    'same',
    'should',
    'some',
    'such',
    'than',
    'that',
    'their',
    'there',
    'these',
    'they',
    'this',
    'those',
    'through',
    'under',
    'very',
    'when',
    'where',
    'which',
    'while',
    'with',
    'within',
    'without',
    'would',
  };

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
    final sourceContentWasTruncated =
        content.trim().length > _maxSourceContentChars;
    content = _normalizeSourceContent(content);

    if (content.isEmpty) {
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
    final requestedQuestionCountByType = {
      for (final entry in questionCountByType.entries)
        if (normalizedQuizTypes.contains(entry.key) && entry.value > 0)
          entry.key: entry.value.clamp(1, _maximumQuestionCount).toInt(),
    };
    final normalizedQuestionCountByType = _enforceQuestionCountBudget(
      requestedQuestionCountByType,
    );
    final requestedTotalBeforeCap = requestedQuestionCountByType.values
        .fold<int>(0, (sum, value) => sum + value);
    final requestedTotal = normalizedQuestionCountByType.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    final targetQuestionCount = requestedTotal > 0
        ? requestedTotal.clamp(1, _maximumQuestionCount).toInt()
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

    if (sourceContentWasTruncated || requestedTotalBeforeCap > requestedTotal) {
      await OperationalEventService.logEvent(
        'quiz_generation_input_clamped',
        fields: {
          'source_content_truncated': sourceContentWasTruncated,
          'source_content_char_count': content.length,
          'requested_total_before_cap': requestedTotalBeforeCap,
          'requested_total_after_cap': requestedTotal,
          'target_count': targetQuestionCount,
        },
      );
    }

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
      final policyReason = _localAi.policyBlockReason();
      await OperationalEventService.logEvent(
        'quiz_generation_failed',
        fields: {
          'reason': 'ai_only_unavailable',
          'difficulty': normalizedDifficulty,
          'device_online': availability.isOnline,
          'policy_block_reason': policyReason,
        },
      );
      throw StateError(
        policyReason == null
            ? 'AI-only mode is on, but GPT4All is unavailable. Turn it off or reconnect GPT4All and try again.'
            : 'AI-only mode is blocked by security policy: $policyReason Turn AI-only off or update the trusted local AI configuration.',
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

    final generationPoolTargetCounts = _expandedGenerationPoolTargets(
      selectedQuizTypes: normalizedQuizTypes,
      requestedCounts: normalizedQuestionCountByType,
      targetQuestionCount: targetQuestionCount,
    );
    final generationPoolTargetCount = generationPoolTargetCounts.isEmpty
        ? math.min(
            _maximumQuestionCount,
            targetQuestionCount + math.max(8, normalizedQuizTypes.length * 4),
          ).toInt()
        : generationPoolTargetCounts.values.fold<int>(
            0,
            (sum, value) => sum + value,
          );

    if (!aiOnlyMode) {
      final smartResult = _generator.generateFromPreview(
        noteId: noteId,
        noteText: content,
        preview: smartPreview,
        targetCount: generationPoolTargetCount,
        quizTypes: normalizedQuizTypes,
        perTypeTargetCounts: generationPoolTargetCounts,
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

    final topicContext = _buildTopicCoverageContext(
      content: content,
      preview: smartPreview,
    );
    final topicKeywords = topicContext.keywordUniverse.isEmpty
        ? _extractTopicKeywords(content)
        : topicContext.keywordUniverse;
    var preTopicSelectionQuestions = List<QuestionModel>.from(questions);
    var beforeTopicFilterCount = preTopicSelectionQuestions.length;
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
        topicContext: topicContext,
      );
    } else {
      questions = _selectCoverageBalancedQuestions(
        topicFilteredQuestions,
        targetCount: targetQuestionCount,
        topicKeywords: topicKeywords,
        topicContext: topicContext,
      );
    }

    var coverageFillResult = _CoverageFillResult(
      selectedQuestions: questions,
      availableQuestions: preTopicSelectionQuestions,
      beforeTracking: _buildTopicCoverageTracking(
        selectedQuestions: questions,
        availableQuestions: preTopicSelectionQuestions,
        topicContext: topicContext,
        topicKeywords: topicKeywords,
        selectedQuizTypes: normalizedQuizTypes,
      ),
      afterTracking: _buildTopicCoverageTracking(
        selectedQuestions: questions,
        availableQuestions: preTopicSelectionQuestions,
        topicContext: topicContext,
        topicKeywords: topicKeywords,
        selectedQuizTypes: normalizedQuizTypes,
      ),
      secondPassAttempted: false,
      secondPassImproved: false,
    );

    var typeShortfalls = normalizedQuestionCountByType.isEmpty
        ? const <QuizType, int>{}
        : _questionTypeShortfalls(questions, normalizedQuestionCountByType);
    if (typeShortfalls.isNotEmpty) {
      final syntheticTopup = _buildRequestedTypeFallbackQuestions(
        content: content,
        preview: smartPreview,
        noteId: noteId,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        shortfalls: typeShortfalls,
        existing: preTopicSelectionQuestions,
        topicContext: topicContext,
        topicKeywords: topicKeywords,
      );
      if (syntheticTopup.isNotEmpty) {
        final topupPool = _sortQuestionsByQuality(
          _filterDuplicateQuestions(syntheticTopup),
        );
        final topupPreferred = _filterTopicRelevantQuestions(
          topupPool,
          topicKeywords,
          minOverlap: 1,
        );
        final fillTargets = _questionTypeShortfalls(
          questions,
          normalizedQuestionCountByType,
        );
        final additions = fillTargets.isEmpty
            ? const <QuestionModel>[]
            : _selectQuestionsByTypeTargets(
                preferred: topupPreferred,
                fallbackPool: topupPool,
                targetCounts: fillTargets,
                topicKeywords: topicKeywords,
                topicContext: topicContext,
              );
        if (additions.isNotEmpty) {
          questions = _sortQuestionsByQuality(
            _filterDuplicateQuestions([...questions, ...additions]),
          );
        }
        preTopicSelectionQuestions = _sortQuestionsByQuality(
          _filterDuplicateQuestions([
            ...preTopicSelectionQuestions,
            ...syntheticTopup,
          ]),
        );
        beforeTopicFilterCount = preTopicSelectionQuestions.length;
        typeShortfalls = _questionTypeShortfalls(
          questions,
          normalizedQuestionCountByType,
        );
      }
    }

    if (!aiOnlyMode) {
      coverageFillResult = await _runSecondPassCoverageFill(
        noteId: noteId,
        noteText: content,
        preview: smartPreview,
        selectedQuestions: questions,
        availableQuestions: preTopicSelectionQuestions,
        selectedQuizTypes: normalizedQuizTypes,
        requestedTypeCounts: normalizedQuestionCountByType,
        targetQuestionCount: targetQuestionCount,
        difficulty: normalizedDifficulty,
        sourceFile: sourceFileName,
        topicContext: topicContext,
        topicKeywords: topicKeywords,
      );
      questions = coverageFillResult.selectedQuestions;
      preTopicSelectionQuestions = coverageFillResult.availableQuestions;
      if (normalizedQuestionCountByType.isNotEmpty) {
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
    final topicTracking = _buildTopicCoverageTracking(
      selectedQuestions: finalQuestions,
      availableQuestions: preTopicSelectionQuestions,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
      selectedQuizTypes: normalizedQuizTypes,
    );
    final lexicalCoveragePercent = _topicCoveragePercent(
      finalQuestions,
      topicKeywords,
    );
    final coveragePercent = topicTracking.detectedTopicCount > 0
        ? ((topicTracking.coveragePercent * 0.7) +
                  (lexicalCoveragePercent * 0.3))
              .clamp(0.0, 100.0)
        : lexicalCoveragePercent;
    final coverageScore = (coveragePercent / 100.0).clamp(0.0, 1.0);
    final duplicateRemovedPercent = totalBeforeDedup == 0
        ? 0.0
        : ((totalBeforeDedup - totalAfterDedup) / totalBeforeDedup) * 100;
    final evidence = _buildQuestionEvidence(
      finalQuestions,
      content,
      sourceFileName,
    );
    final generationCoverageDiagnostics = _buildGenerationCoverageDiagnostics(
      preview: smartPreview,
      selectedQuestions: finalQuestions,
      selectedQuizTypes: normalizedQuizTypes,
      requestedTypeCounts: normalizedQuestionCountByType,
      topicTracking: topicTracking,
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
        'detected_topic_count': topicTracking.detectedTopicCount,
        'used_topic_count': topicTracking.usedTopicCount,
        'uncovered_topic_count': topicTracking.uncoveredTopicCount,
        'dominant_topic_id': topicTracking.dominantTopicId,
        'dominant_topic_share': topicTracking.dominantTopicShare,
        'type_coverage_alignment_score':
          topicTracking.typeCoverageAlignmentScore,
        'cross_type_missing_topic_count':
          topicTracking.crossTypeMissingTopicCount,
        'topic_coverage_by_type': topicTracking.coverageByTypeSummary(),
        'cross_type_missing_topics_by_type': {
          for (final entry
            in topicTracking.crossTypeMissingTopicsByType.entries)
          entry.key: entry.value.toList(growable: false)..sort(),
        },
        'second_pass_coverage_attempted': coverageFillResult.secondPassAttempted,
        'second_pass_coverage_improved': coverageFillResult.secondPassImproved,
        'second_pass_before_used_topic_count':
          coverageFillResult.beforeTracking.usedTopicCount,
        'second_pass_after_used_topic_count':
          coverageFillResult.afterTracking.usedTopicCount,
        'second_pass_before_uncovered_topic_count':
          coverageFillResult.beforeTracking.uncoveredTopicCount,
        'second_pass_after_uncovered_topic_count':
          coverageFillResult.afterTracking.uncoveredTopicCount,
        'second_pass_before_type_coverage_alignment_score':
          coverageFillResult.beforeTracking.typeCoverageAlignmentScore,
        'second_pass_after_type_coverage_alignment_score':
          coverageFillResult.afterTracking.typeCoverageAlignmentScore,
        'second_pass_before_cross_type_missing_topic_count':
          coverageFillResult.beforeTracking.crossTypeMissingTopicCount,
        'second_pass_after_cross_type_missing_topic_count':
          coverageFillResult.afterTracking.crossTypeMissingTopicCount,
        'total_enabled_structured_record_count':
          generationCoverageDiagnostics['total_enabled_structured_record_count'],
        'used_structured_record_count':
          generationCoverageDiagnostics['used_structured_record_count'],
        'uncovered_valid_record_count':
          generationCoverageDiagnostics['uncovered_valid_record_count'],
        'max_generated_count_across_enabled_types':
          generationCoverageDiagnostics['max_generated_count_across_enabled_types'],
        'underfilled_enabled_type_ids':
          generationCoverageDiagnostics['underfilled_enabled_type_ids'],
        'generated_count_per_quiz_type':
          generationCoverageDiagnostics['generated_count_per_quiz_type'],
        'uncovered_topics_by_type': {
          for (final entry in topicTracking.coverageByQuizType.entries)
            entry.key: entry.value.uncoveredTopicIds.toList(growable: false)
              ..sort(),
        },
        'dominant_share_by_type': {
          for (final entry in topicTracking.coverageByQuizType.entries)
            entry.key: entry.value.dominantTopicShare,
        },
      },
    );

    final previewWithTracking = smartPreview.copyWith(
      metadata: {
        ...smartPreview.metadata,
        'topic_coverage_tracking': topicTracking.toMap(),
        'generation_coverage_diagnostics': generationCoverageDiagnostics,
        'topic_coverage_second_pass': {
          'attempted': coverageFillResult.secondPassAttempted,
          'improved': coverageFillResult.secondPassImproved,
          'before_used_topic_count':
            coverageFillResult.beforeTracking.usedTopicCount,
          'after_used_topic_count':
            coverageFillResult.afterTracking.usedTopicCount,
          'before_uncovered_topic_count':
            coverageFillResult.beforeTracking.uncoveredTopicCount,
          'after_uncovered_topic_count':
            coverageFillResult.afterTracking.uncoveredTopicCount,
          'before_type_coverage_alignment_score':
            coverageFillResult.beforeTracking.typeCoverageAlignmentScore,
          'after_type_coverage_alignment_score':
            coverageFillResult.afterTracking.typeCoverageAlignmentScore,
          'before_cross_type_missing_topic_count':
            coverageFillResult.beforeTracking.crossTypeMissingTopicCount,
          'after_cross_type_missing_topic_count':
            coverageFillResult.afterTracking.crossTypeMissingTopicCount,
          'before': coverageFillResult.beforeTracking.toMap(),
          'after': coverageFillResult.afterTracking.toMap(),
        },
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
      preview: previewWithTracking,
    );
  }

  String _normalizeSourceContent(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    if (trimmed.length <= _maxSourceContentChars) {
      return trimmed;
    }
    return trimmed.substring(0, _maxSourceContentChars);
  }

  Map<QuizType, int> _enforceQuestionCountBudget(
    Map<QuizType, int> requested,
  ) {
    if (requested.isEmpty) {
      return const <QuizType, int>{};
    }

    final adjusted = Map<QuizType, int>.from(requested);
    var total = adjusted.values.fold<int>(0, (sum, value) => sum + value);
    if (total <= _maximumQuestionCount) {
      return adjusted;
    }

    final rankedTypes = adjusted.keys.toList(growable: true)
      ..sort((left, right) {
        final rightValue = adjusted[right] ?? 0;
        final leftValue = adjusted[left] ?? 0;
        return rightValue.compareTo(leftValue);
      });

    var index = 0;
    while (total > _maximumQuestionCount && rankedTypes.isNotEmpty) {
      if (index >= rankedTypes.length) {
        index = 0;
      }

      final type = rankedTypes[index];
      final currentValue = adjusted[type];
      if (currentValue == null) {
        rankedTypes.removeAt(index);
        continue;
      }

      if (currentValue > 1) {
        adjusted[type] = currentValue - 1;
        total -= 1;
        index += 1;
        continue;
      }

      if (adjusted.length == 1) {
        break;
      }

      adjusted.remove(type);
      rankedTypes.removeAt(index);
      total -= 1;
    }

    return adjusted;
  }

  Map<QuizType, int> _expandedGenerationPoolTargets({
    required Set<QuizType> selectedQuizTypes,
    required Map<QuizType, int> requestedCounts,
    required int targetQuestionCount,
  }) {
    if (selectedQuizTypes.isEmpty) {
      return const <QuizType, int>{};
    }

    final requested = requestedCounts.isEmpty
        ? <QuizType, int>{
            for (final type in selectedQuizTypes)
              type: math.max(
                1,
                (targetQuestionCount / math.max(1, selectedQuizTypes.length))
                    .ceil(),
              ),
          }
        : requestedCounts;

    final expanded = <QuizType, int>{};
    for (final type in selectedQuizTypes) {
      final base = requested[type] ?? 1;
      final widened = math.max(base + 8, (base * 1.6).ceil());
      expanded[type] = widened.clamp(1, 100);
    }
    return _enforceQuestionCountBudget(expanded);
  }

  bool _coverageNeedsSecondPass(
    _TopicCoverageTracking tracking, {
    required Map<QuizType, int> requestedTypeCounts,
    required int targetQuestionCount,
  }) {
    if (tracking.detectedTopicCount <= 1) {
      return false;
    }
    if (tracking.uncoveredTopicCount > 0) {
      return true;
    }
    if (requestedTypeCounts.length >= 2 &&
        tracking.crossTypeMissingTopicCount > 0) {
      return true;
    }
    if (requestedTypeCounts.length >= 2 &&
        tracking.typeCoverageAlignmentScore < 0.52) {
      return true;
    }
    if (tracking.dominantTopicShare >= 0.65 && tracking.detectedTopicCount >= 3) {
      return true;
    }
    for (final entry in tracking.coverageByQuizType.entries) {
      final type = QuizTypeX.fromId(entry.key);
      if (type == null) {
        continue;
      }
      final requestedCount = requestedTypeCounts[type] ?? targetQuestionCount;
      final typeCoverage = entry.value;
      if (requestedCount > 1 &&
          typeCoverage.availableTopicIds.length >= 2 &&
          typeCoverage.uncoveredTopicIds.isNotEmpty) {
        return true;
      }
      if (requestedCount >= 4 && typeCoverage.dominantTopicShare >= 0.7) {
        return true;
      }
    }
    return false;
  }

  double _coverageTrackingScore(_TopicCoverageTracking tracking) {
    var score = 0.0;
    score += tracking.usedTopicCount * 3.4;
    score -= tracking.uncoveredTopicCount * 2.6;
    score -= tracking.dominantTopicShare * 2.0;
    score += tracking.typeCoverageAlignmentScore * 4.1;
    score -= tracking.crossTypeMissingTopicCount * 0.85;

    for (final entry in tracking.coverageByQuizType.values) {
      score += entry.usedTopicCount * 1.6;
      score -= entry.uncoveredTopicIds.length * 1.2;
      score -= entry.dominantTopicShare * 1.1;
    }
    return score;
  }

  bool _isCoverageTrackingImproved({
    required _TopicCoverageTracking before,
    required _TopicCoverageTracking after,
  }) {
    if (after.usedTopicCount > before.usedTopicCount) {
      return true;
    }
    if (after.uncoveredTopicCount < before.uncoveredTopicCount) {
      return true;
    }
    if (after.crossTypeMissingTopicCount < before.crossTypeMissingTopicCount) {
      return true;
    }
    if (after.typeCoverageAlignmentScore >
        (before.typeCoverageAlignmentScore + 0.05)) {
      return true;
    }

    var beforePerTypeUsed = 0;
    var afterPerTypeUsed = 0;
    for (final entry in before.coverageByQuizType.entries) {
      beforePerTypeUsed += entry.value.usedTopicCount;
    }
    for (final entry in after.coverageByQuizType.entries) {
      afterPerTypeUsed += entry.value.usedTopicCount;
    }
    if (afterPerTypeUsed > beforePerTypeUsed) {
      return true;
    }

    if (after.dominantTopicShare + 0.04 < before.dominantTopicShare &&
        after.usedTopicCount >= before.usedTopicCount) {
      return true;
    }

    return (_coverageTrackingScore(after) - _coverageTrackingScore(before)) >=
        0.45;
  }

  Future<_CoverageFillResult> _runSecondPassCoverageFill({
    required int noteId,
    required String noteText,
    required SmartQuizPreview preview,
    required List<QuestionModel> selectedQuestions,
    required List<QuestionModel> availableQuestions,
    required Set<QuizType> selectedQuizTypes,
    required Map<QuizType, int> requestedTypeCounts,
    required int targetQuestionCount,
    required String difficulty,
    required String? sourceFile,
    required _TopicCoverageContext topicContext,
    required Set<String> topicKeywords,
  }) async {
    final normalizedSelected = _sortQuestionsByQuality(
      _filterDuplicateQuestions(selectedQuestions),
    );
    final normalizedAvailable = _sortQuestionsByQuality(
      _filterDuplicateQuestions(availableQuestions),
    );

    final beforeTracking = _buildTopicCoverageTracking(
      selectedQuestions: normalizedSelected,
      availableQuestions: normalizedAvailable,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
      selectedQuizTypes: selectedQuizTypes,
    );

    if (!_coverageNeedsSecondPass(
      beforeTracking,
      requestedTypeCounts: requestedTypeCounts,
      targetQuestionCount: targetQuestionCount,
    )) {
      return _CoverageFillResult(
        selectedQuestions: normalizedSelected,
        availableQuestions: normalizedAvailable,
        beforeTracking: beforeTracking,
        afterTracking: beforeTracking,
        secondPassAttempted: false,
        secondPassImproved: false,
      );
    }

    final perTypeCap = requestedTypeCounts.isEmpty
        ? math.min(
            100,
            math.max(
              18,
              (targetQuestionCount / math.max(1, selectedQuizTypes.length))
                      .ceil() +
                  10,
            ),
          )
        : math.min(
            100,
            requestedTypeCounts.values.fold<int>(
                  0,
                  (best, value) => value > best ? value : best,
                ) +
                10,
          );

    final expandedResult = _generator.generateAvailabilityFromPreview(
      noteText: noteText,
      preview: preview,
      quizTypes: selectedQuizTypes,
      difficulty: difficulty,
      sourceFile: sourceFile,
      preserveSourceWording: true,
      perTypeCap: perTypeCap,
    );
    final expandedQuestions = _generator.toQuestionModels(
      result: expandedResult,
      noteId: noteId,
      difficulty: difficulty,
      sourceFile: sourceFile,
    );

    final mergedPool = _sortQuestionsByQuality(
      _filterDuplicateQuestions([
        ...normalizedAvailable,
        ...expandedQuestions,
      ]),
    );
    final preferredMerged = _filterTopicRelevantQuestions(
      mergedPool,
      topicKeywords,
      minOverlap: 1,
    );

    final reselection = requestedTypeCounts.isNotEmpty
        ? _selectQuestionsByTypeTargets(
            preferred: preferredMerged,
            fallbackPool: mergedPool,
            targetCounts: requestedTypeCounts,
            topicKeywords: topicKeywords,
            topicContext: topicContext,
          )
        : _selectCoverageBalancedQuestions(
            preferredMerged,
            targetCount: targetQuestionCount,
            topicKeywords: topicKeywords,
            topicContext: topicContext,
          );

    final normalizedReselection = _sortQuestionsByQuality(
      _filterDuplicateQuestions(reselection),
    );
    final afterTracking = _buildTopicCoverageTracking(
      selectedQuestions: normalizedReselection,
      availableQuestions: mergedPool,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
      selectedQuizTypes: selectedQuizTypes,
    );

    final beforeCountShortfall = requestedTypeCounts.isEmpty
        ? math.max(0, targetQuestionCount - normalizedSelected.length)
        : _totalTypeShortfall(
            _questionTypeShortfalls(normalizedSelected, requestedTypeCounts),
          );
    final afterCountShortfall = requestedTypeCounts.isEmpty
        ? math.max(0, targetQuestionCount - normalizedReselection.length)
        : _totalTypeShortfall(
            _questionTypeShortfalls(
              normalizedReselection,
              requestedTypeCounts,
            ),
          );

    final improved =
        afterCountShortfall < beforeCountShortfall ||
        _isCoverageTrackingImproved(
          before: beforeTracking,
          after: afterTracking,
        );
    return _CoverageFillResult(
      selectedQuestions: improved ? normalizedReselection : normalizedSelected,
      availableQuestions: improved ? mergedPool : normalizedAvailable,
      beforeTracking: beforeTracking,
      afterTracking: improved ? afterTracking : beforeTracking,
      secondPassAttempted: true,
      secondPassImproved: improved,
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
    final exactUnique = <QuestionModel>[];

    for (final q in input) {
      final key = _questionIdentityKey(q);
      if (key.isEmpty || seen.contains(key)) {
        continue;
      }
      seen.add(key);
      exactUnique.add(q);
    }

    final semanticOut = <QuestionModel>[];
    final semanticCounts = <String, int>{};
    final semanticTypeCounts = <QuizType, Map<String, int>>{};
    final representedTypes = exactUnique.map(_selectionQuizType).toSet();
    final semanticGlobalCap = math.max(
      3,
      math.min(8, representedTypes.length),
    );

    for (final question in exactUnique) {
      final semanticKey = _questionSemanticMeaningKey(question);
      if (semanticKey.isEmpty) {
        semanticOut.add(question);
        continue;
      }

      final type = _selectionQuizType(question);
      final typeCounts = semanticTypeCounts.putIfAbsent(
        type,
        () => <String, int>{},
      );
      final typeCount = typeCounts[semanticKey] ?? 0;
      final globalCount = semanticCounts[semanticKey] ?? 0;

      if (typeCount >= 1) {
        final existingIndex = semanticOut.indexWhere(
          (candidate) =>
              _selectionQuizType(candidate) == type &&
              _questionSemanticMeaningKey(candidate) == semanticKey,
        );
        if (existingIndex >= 0 &&
            _semanticRepresentativeScore(question) >
                _semanticRepresentativeScore(semanticOut[existingIndex])) {
          semanticOut[existingIndex] = question;
        }
        continue;
      }

      // Keep one semantic instance per type and allow one per represented type
      // globally (minimum three) so cross-type coverage is not starved.
      if (globalCount >= semanticGlobalCap) {
        continue;
      }

      semanticOut.add(question);
      typeCounts[semanticKey] = typeCount + 1;
      semanticCounts[semanticKey] = globalCount + 1;
    }

    return semanticOut;
  }

  double _semanticRepresentativeScore(QuestionModel question) {
    var score = _questionQualityScore(question);

    final stem = _normalizeQuestion(question.question);
    final traceLead = question.traceability?.sourceRaw.trim() ?? '';
    if (traceLead.isNotEmpty) {
      final leadTokens = _tokenizeContent(traceLead)
          .take(2)
          .toList(growable: false);
      if (leadTokens.length >= 2) {
        final lead = _normalizeQuestion(leadTokens.join(' '));
        if (lead.isNotEmpty && stem.contains(lead)) {
          score += 0.2;
        }
      }
    }

    if (question.traceability?.metadata['manual_preview_item'] == true) {
      score += 0.05;
    }

    return score;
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
    for (final token in _extractTopicTerms(content, maxTerms: 256)) {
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

  Set<String> _extractTopicTerms(String text, {required int maxTerms}) {
    final frequencies = <String, int>{};
    final tokens = text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((e) => e.trim())
        .where(_isTopicKeywordCandidate);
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

    return sorted.take(maxTerms).map((e) => e.key).toSet();
  }

  bool _isTopicKeywordCandidate(String token) {
    return token.length >= 4 &&
        !_topicStopwords.contains(token) &&
        !RegExp(r'^\d+$').hasMatch(token);
  }

  _TopicCoverageContext _buildTopicCoverageContext({
    required String content,
    required SmartQuizPreview preview,
  }) {
    final topicsById = <String, _TopicDescriptor>{};
    final aliasToTopicId = <String, String>{};

    void registerTopic({
      required String rawId,
      required String label,
      required Iterable<String> keywordHints,
      required int weight,
      int? sourceIndex,
      int? sourceEndIndex,
      Iterable<String> aliases = const <String>[],
    }) {
      final normalizedId = _normalizeTopicIdentifier(
        rawId,
        fallbackLabel: label,
      );
      if (normalizedId.isEmpty) {
        return;
      }

      final descriptor = topicsById.putIfAbsent(
        normalizedId,
        () => _TopicDescriptor(
          id: normalizedId,
          label: label.trim().isEmpty ? rawId.trim() : label.trim(),
        ),
      );

      final nextLabel = label.trim();
      if (nextLabel.isNotEmpty && nextLabel.length > descriptor.label.length) {
        descriptor.label = nextLabel;
      }

      descriptor.weight += math.max(1, weight);
      if (sourceIndex != null) {
        descriptor.minSourceIndex = descriptor.minSourceIndex == null
            ? sourceIndex
            : math.min(descriptor.minSourceIndex!, sourceIndex);
        final resolvedEnd = sourceEndIndex ?? sourceIndex;
        descriptor.maxSourceIndex = descriptor.maxSourceIndex == null
            ? resolvedEnd
            : math.max(descriptor.maxSourceIndex!, resolvedEnd);
      }

      final topicTerms = _extractTopicTerms(
        [label, ...keywordHints].join(' '),
        maxTerms: 12,
      );
      descriptor.keywords.addAll(topicTerms);
      for (final topicTerm in topicTerms) {
        for (final normalizedTermAlias in _topicAliasVariants(topicTerm)) {
          aliasToTopicId.putIfAbsent(normalizedTermAlias, () => descriptor.id);
        }
      }

      final aliasCandidates = <String>{
        rawId,
        label,
        ...keywordHints,
        ...aliases,
      };
      for (final alias in aliasCandidates) {
        for (final normalizedAlias in _topicAliasVariants(alias)) {
          aliasToTopicId.putIfAbsent(normalizedAlias, () => descriptor.id);
        }
      }
    }

    int parseInt(Object? value) {
      if (value is num) {
        return value.toInt();
      }
      return int.tryParse('${value ?? ''}') ?? 0;
    }

    final coverageLabelById = <String, String>{
      for (final topic in preview.coverage.topics)
        if (topic.id.trim().isNotEmpty) topic.id.trim(): topic.label,
    };

    final diagnosticsTopicCoverage =
        preview.diagnostics.metadata['topic_coverage_summary'] is Map
        ? Map<String, Object?>.from(
            preview.diagnostics.metadata['topic_coverage_summary'] as Map,
          )
        : const <String, Object?>{};
    for (final entry in diagnosticsTopicCoverage.entries) {
      final payload = entry.value is Map
          ? Map<String, Object?>.from(entry.value as Map)
          : const <String, Object?>{};
      final label = '${payload['label'] ?? entry.key}'.trim();
      final parsedLines = parseInt(payload['parsed_lines']);
      final groupedLines = parseInt(payload['grouped_lines']);
      final skippedLines = parseInt(payload['skipped_lines']);
      final lowConfidenceLines = parseInt(payload['low_confidence_lines']);
      final totalLines = parseInt(payload['total_lines']);
      registerTopic(
        rawId: 'diagnostic:${entry.key}',
        label: label.isEmpty ? entry.key : label,
        keywordHints: <String>[label, entry.key],
        weight: math.max(
          1,
          totalLines > 0
              ? totalLines
              : parsedLines + groupedLines + skippedLines + lowConfidenceLines,
        ),
        aliases: <String>[entry.key, label],
      );
    }

    for (final topic in preview.coverage.topics) {
      final rawId = topic.id.trim().isNotEmpty
          ? topic.id.trim()
          : topic.label.trim();
      final label = topic.label.trim().isNotEmpty ? topic.label.trim() : rawId;
      registerTopic(
        rawId: 'coverage:$rawId',
        label: label,
        keywordHints: <String>[label],
        weight: topic.totalLines <= 0 ? 1 : topic.totalLines,
      );
    }

    for (final entry in preview.coverage.entries) {
      final topicId = (entry.topicId ?? '').trim();
      final sectionId = (entry.sectionId ?? '').trim();
      if (topicId.isEmpty && sectionId.isEmpty) {
        continue;
      }
      final rawId = topicId.isNotEmpty
          ? 'entry_topic:$topicId'
          : 'entry_section:$sectionId';
      final label = topicId.isNotEmpty
          ? (coverageLabelById[topicId] ?? topicId)
          : sectionId;
      registerTopic(
        rawId: rawId,
        label: label,
        keywordHints: <String>[entry.text, label],
        weight: 1,
        sourceIndex: entry.lineIndex,
        sourceEndIndex: entry.lineIndex,
        aliases: <String>[topicId, sectionId],
      );
    }

    for (final group in preview.groups) {
      registerTopic(
        rawId: 'group:${group.id}',
        label: group.title.trim().isEmpty ? group.id : group.title,
        keywordHints: <String>[group.title, ...group.keywords],
        weight: group.itemIds.isEmpty ? 1 : group.itemIds.length,
        aliases: <String>[group.id, group.title],
      );
    }

    for (final record in preview.records.where((record) => record.isEnabled)) {
      final heading = '${record.metadata['heading'] ?? ''}'.trim();
      final parentHeading =
        '${record.metadata['parent_heading'] ?? record.sourceTrace?.metadata['parent_heading'] ?? ''}'
          .trim();
      final topicId = (record.topicId ?? record.sourceTrace?.topicId ?? '')
          .trim();
      final sectionId =
          (record.sectionId ?? record.sourceTrace?.sectionId ?? '').trim();
      final groupId = (record.groupId ?? record.sourceTrace?.groupId ?? '')
          .trim();
      final sourceEnd = record.sourceEndIndex ?? record.sourceIndex;

      if (topicId.isNotEmpty) {
        registerTopic(
          rawId: 'record_topic:$topicId',
          label: heading.isNotEmpty ? heading : record.title,
          keywordHints: <String>[record.title, record.content],
          weight: 2,
          sourceIndex: record.sourceIndex,
          sourceEndIndex: sourceEnd,
          aliases: <String>[topicId],
        );
      }
      if (sectionId.isNotEmpty) {
        registerTopic(
          rawId: 'record_section:$sectionId',
          label: sectionId,
          keywordHints: <String>[record.title, record.content, heading],
          weight: 1,
          sourceIndex: record.sourceIndex,
          sourceEndIndex: sourceEnd,
          aliases: <String>[sectionId],
        );
      }
      if (groupId.isNotEmpty) {
        registerTopic(
          rawId: 'record_group:$groupId',
          label: groupId,
          keywordHints: <String>[record.title, record.content],
          weight: 1,
          sourceIndex: record.sourceIndex,
          sourceEndIndex: sourceEnd,
          aliases: <String>[groupId],
        );
      }
      if (parentHeading.isNotEmpty &&
          heading.isNotEmpty &&
          parentHeading.toLowerCase() != heading.toLowerCase()) {
        registerTopic(
          rawId: 'record_subtopic:$parentHeading>$heading',
          label: '$parentHeading > $heading',
          keywordHints: <String>[
            parentHeading,
            heading,
            record.title,
            record.content,
          ],
          weight: 2,
          sourceIndex: record.sourceIndex,
          sourceEndIndex: sourceEnd,
          aliases: <String>[
            parentHeading,
            heading,
            '$parentHeading > $heading',
          ],
        );
      }
      if (topicId.isEmpty && sectionId.isEmpty && heading.isNotEmpty) {
        registerTopic(
          rawId: 'heading:$heading',
          label: heading,
          keywordHints: <String>[record.title, record.content],
          weight: 1,
          sourceIndex: record.sourceIndex,
          sourceEndIndex: sourceEnd,
          aliases: <String>[heading],
        );
      }
      if (topicId.isEmpty &&
          sectionId.isEmpty &&
          heading.isEmpty &&
          parentHeading.isNotEmpty) {
        registerTopic(
          rawId: 'parent_heading:$parentHeading',
          label: parentHeading,
          keywordHints: <String>[record.title, record.content],
          weight: 1,
          sourceIndex: record.sourceIndex,
          sourceEndIndex: sourceEnd,
          aliases: <String>[parentHeading],
        );
      }
    }

    final allLines = content.split(RegExp(r'\r?\n'));
    final blocks = <({List<String> lines, int start, int end})>[];
    var currentBlock = <String>[];
    var currentStart = 0;
    for (var index = 0; index < allLines.length; index++) {
      final trimmed = allLines[index].trim();
      if (trimmed.isEmpty) {
        if (currentBlock.isNotEmpty) {
          blocks.add((
            lines: List<String>.from(currentBlock),
            start: currentStart,
            end: index - 1,
          ));
          currentBlock = <String>[];
        }
        continue;
      }
      if (currentBlock.isEmpty) {
        currentStart = index;
      }
      currentBlock.add(trimmed);
    }
    if (currentBlock.isNotEmpty) {
      blocks.add((
        lines: List<String>.from(currentBlock),
        start: currentStart,
        end: allLines.length - 1,
      ));
    }

    for (var blockIndex = 0; blockIndex < blocks.length; blockIndex++) {
      final block = blocks[blockIndex];
      final blockText = block.lines.join(' ');
      final blockTerms = _extractTopicTerms(blockText, maxTerms: 8);
      if (blockTerms.length < 2 && blockText.length < 40) {
        continue;
      }
      final label = _topicLabelFromContentBlock(block.lines);
      registerTopic(
        rawId: 'block_${blockIndex + 1}_$label',
        label: label,
        keywordHints: <String>[...block.lines.take(3)],
        weight: block.lines.length <= 2 ? 1 : 2,
        sourceIndex: block.start,
        sourceEndIndex: block.end,
        aliases: <String>[label],
      );
    }

    final keywordUniverse = <String>{};
    for (final topic in topicsById.values) {
      keywordUniverse.addAll(topic.keywords);
    }
    keywordUniverse.addAll(_extractTopicKeywords(content));

    return _TopicCoverageContext(
      topicsById: topicsById,
      aliasToTopicId: aliasToTopicId,
      keywordUniverse: keywordUniverse,
    );
  }

  String _normalizeTopicIdentifier(String rawValue, {String? fallbackLabel}) {
    final resolved = rawValue.trim().isNotEmpty
        ? rawValue.trim()
        : (fallbackLabel ?? '').trim();
    if (resolved.isEmpty) {
      return '';
    }
    return resolved
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
  }

  String _normalizeTopicAlias(String rawValue) {
    return rawValue
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Set<String> _topicAliasVariants(String rawValue) {
    final normalized = _normalizeTopicAlias(rawValue);
    if (normalized.isEmpty) {
      return const <String>{};
    }
    final variants = <String>{normalized};
    final noSpaces = normalized.replaceAll(' ', '');
    if (noSpaces.length >= 6) {
      variants.add(noSpaces);
    }
    final withoutLeadArticle = normalized.replaceFirst(
      RegExp(r'^(?:a|an|the)\s+'),
      '',
    );
    if (withoutLeadArticle.isNotEmpty && withoutLeadArticle != normalized) {
      variants.add(withoutLeadArticle);
    }
    if (normalized.endsWith('ies') && normalized.length > 4) {
      variants.add('${normalized.substring(0, normalized.length - 3)}y');
    } else if (normalized.endsWith('s') &&
        !normalized.endsWith('ss') &&
        normalized.length > 4) {
      variants.add(normalized.substring(0, normalized.length - 1));
    }
    return variants;
  }

  String _topicLabelFromContentBlock(List<String> lines) {
    if (lines.isEmpty) {
      return 'content_block';
    }
    final first = lines.first.trim();
    final words = first.split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
    final shortLabel = words.take(8).join(' ').trim();
    return shortLabel.isEmpty ? 'content_block' : shortLabel;
  }

  Set<String> _topicIdsForQuestion(
    QuestionModel question, {
    required _TopicCoverageContext topicContext,
  }) {
    final topicIds = <String>{};
    final metadata =
        question.traceability?.metadata ?? const <String, Object?>{};

    void addTopicByAlias(Object? rawValue) {
      final normalizedAlias = _normalizeTopicAlias('${rawValue ?? ''}');
      if (normalizedAlias.isEmpty) {
        return;
      }
      final topicId = topicContext.aliasToTopicId[normalizedAlias];
      if (topicId != null && topicId.isNotEmpty) {
        topicIds.add(topicId);
      }
    }

    addTopicByAlias(metadata['record_topic_id']);
    addTopicByAlias(metadata['topic_id']);
    addTopicByAlias(metadata['source_topic_id']);
    addTopicByAlias(metadata['record_section_id']);
    addTopicByAlias(metadata['section_id']);
    addTopicByAlias(metadata['record_group_id']);
    addTopicByAlias(metadata['group_id']);
    addTopicByAlias(metadata['heading']);
    addTopicByAlias(metadata['heading_title']);
    addTopicByAlias(metadata['parent_heading']);

    final sourceIndex = question.traceability?.sourceIndex;
    if (sourceIndex != null) {
      for (final topic in topicContext.topicsById.values) {
        final minIndex = topic.minSourceIndex;
        final maxIndex = topic.maxSourceIndex;
        if (minIndex == null || maxIndex == null) {
          continue;
        }
        if (sourceIndex >= minIndex && sourceIndex <= maxIndex) {
          topicIds.add(topic.id);
        }
      }
    }

    if (topicIds.isNotEmpty) {
      return topicIds;
    }

    final questionTokens = _tokenizeContent(
      '${question.question} ${question.options.join(' ')}',
    );
    final scoredTopics = <MapEntry<String, double>>[];
    for (final topic in topicContext.topicsById.values) {
      if (topic.keywords.isEmpty) {
        continue;
      }
      final overlap = questionTokens.intersection(topic.keywords).length;
      if (overlap <= 0) {
        continue;
      }
      final sourceWindowBoost =
          sourceIndex != null &&
              topic.minSourceIndex != null &&
              topic.maxSourceIndex != null &&
              sourceIndex >= topic.minSourceIndex! &&
              sourceIndex <= topic.maxSourceIndex!
          ? 0.8
          : 0.0;
      final score =
          overlap.toDouble() * (1.0 + math.min(1.0, topic.weight / 8.0)) +
          sourceWindowBoost;
      scoredTopics.add(MapEntry(topic.id, score));
    }
    scoredTopics.sort((left, right) {
      final byOverlap = right.value.compareTo(left.value);
      if (byOverlap != 0) {
        return byOverlap;
      }
      final leftWeight = topicContext.weightFor(left.key);
      final rightWeight = topicContext.weightFor(right.key);
      return rightWeight.compareTo(leftWeight);
    });

    if (scoredTopics.isNotEmpty) {
      final bestScore = scoredTopics.first.value;
      topicIds.addAll(
        scoredTopics
            .where((entry) => entry.value >= math.max(1.2, bestScore * 0.65))
            .take(3)
            .map((entry) => entry.key),
      );
    }

    if (topicIds.isEmpty) {
      final traceTokens = _tokenizeContent(
        question.traceability?.sourceRaw ?? question.question,
      );
      if (traceTokens.isNotEmpty) {
        final traceMatches = <MapEntry<String, int>>[];
        for (final topic in topicContext.topicsById.values) {
          final overlap = traceTokens.intersection(topic.keywords).length;
          if (overlap > 0) {
            traceMatches.add(MapEntry(topic.id, overlap));
          }
        }
        traceMatches.sort((left, right) => right.value.compareTo(left.value));
        topicIds.addAll(traceMatches.take(2).map((entry) => entry.key));
      }
    }
    return topicIds;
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

  List<_QuestionTopicBinding> _buildQuestionTopicBindings(
    Iterable<QuestionModel> questions, {
    required _TopicCoverageContext topicContext,
    required Set<String> topicKeywords,
  }) {
    return questions
        .map((question) {
          final overlap = _questionTopicOverlap(question, topicKeywords);
          final confidence = question.traceability?.confidenceScore ?? 0.0;
          return _QuestionTopicBinding(
            question: question,
            identityKey: _questionIdentityKey(question),
            semanticMeaningKey: _questionSemanticMeaningKey(question),
            quizType: _selectionQuizType(question),
            trueFalseAnswerLabel: _trueFalseAnswerLabelForQuestion(question),
            topicIds: _topicIdsForQuestion(
              question,
              topicContext: topicContext,
            ),
            topicOverlap: overlap,
            qualityScore:
                _questionQualityScore(question) +
                (overlap * 0.04) +
                (confidence * 0.08),
          );
        })
        .where((binding) => binding.identityKey.trim().isNotEmpty)
        .toList(growable: false);
  }

  String? _trueFalseAnswerLabelForQuestion(QuestionModel question) {
    if (_selectionQuizType(question) != QuizType.trueFalse) {
      return null;
    }
    if (question.correctIndex < 0 ||
        question.correctIndex >= question.options.length) {
      return null;
    }
    final answer = question.options[question.correctIndex].trim().toLowerCase();
    if (answer == 'true' || answer == 'false') {
      return answer;
    }
    return null;
  }

  int _topicSoftCap({required int target, required int availableTopicCount}) {
    if (target <= 0) {
      return 0;
    }
    if (availableTopicCount <= 1) {
      return target;
    }
    final expectedPerTopic = (target / availableTopicCount).ceil();
    final dynamicSlack = availableTopicCount >= 4 ? 1 : 0;
    return math.max(1, expectedPerTopic + dynamicSlack);
  }

  bool _isSemanticSelectionAllowed({
    required _QuestionTopicBinding candidate,
    required Map<String, int> semanticCounts,
    required Map<QuizType, Map<String, int>> semanticCountsByType,
    required int semanticPerTypeCap,
    required int semanticGlobalCap,
  }) {
    final semanticKey = candidate.semanticMeaningKey.trim();
    if (semanticKey.isEmpty) {
      return true;
    }

    final globalCount = semanticCounts[semanticKey] ?? 0;
    if (semanticGlobalCap > 0 && globalCount >= semanticGlobalCap) {
      return false;
    }

    final perType = semanticCountsByType[candidate.quizType];
    final typeCount = perType == null ? 0 : (perType[semanticKey] ?? 0);
    if (semanticPerTypeCap > 0 && typeCount >= semanticPerTypeCap) {
      return false;
    }
    return true;
  }

  void _recordSemanticSelection({
    required _QuestionTopicBinding candidate,
    required Map<String, int> semanticCounts,
    required Map<QuizType, Map<String, int>> semanticCountsByType,
  }) {
    final semanticKey = candidate.semanticMeaningKey.trim();
    if (semanticKey.isEmpty) {
      return;
    }
    semanticCounts[semanticKey] = (semanticCounts[semanticKey] ?? 0) + 1;
    final perType = semanticCountsByType.putIfAbsent(
      candidate.quizType,
      () => <String, int>{},
    );
    perType[semanticKey] = (perType[semanticKey] ?? 0) + 1;
  }

  _QuestionTopicBinding? _pickCoverageSeedCandidateForType({
    required List<_QuestionTopicBinding> candidates,
    required Set<String> uncoveredTopicIds,
    required Map<String, int> globalTopicCounts,
    required Map<String, int> trueFalseLabelCounts,
    required int trueFalseLabelSoftCap,
    required Map<String, int> semanticCounts,
    required Map<QuizType, Map<String, int>> semanticCountsByType,
    required int semanticPerTypeCap,
    required int semanticGlobalCap,
    required _TopicCoverageContext topicContext,
  }) {
    _QuestionTopicBinding? best;
    double? bestScore;
    for (final candidate in candidates) {
      final metadata =
          candidate.question.traceability?.metadata ?? const <String, Object?>{};
      final subjectDomain = '${metadata['subject_domain'] ?? ''}'
          .trim()
          .toLowerCase();
      final stem =
          '${candidate.question.question} ${candidate.question.options.join(' ')}'
              .toLowerCase();
      if (subjectDomain == 'math_science' &&
          (stem.contains('formula') || stem.contains('equation') || stem.contains('=')) &&
          candidate.qualityScore < 0.35) {
        continue;
      }
      if (!_isSemanticSelectionAllowed(
        candidate: candidate,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
      )) {
        continue;
      }

      final uncoveredWeight = candidate.topicIds.fold<double>(
        0.0,
        (sum, topicId) =>
            sum + (uncoveredTopicIds.contains(topicId)
                ? topicContext.weightFor(topicId)
                : 0.0),
      );
      if (uncoveredWeight <= 0) {
        continue;
      }
      if (candidate.quizType == QuizType.trueFalse &&
          candidate.trueFalseAnswerLabel != null &&
          trueFalseLabelSoftCap > 0) {
        final label = candidate.trueFalseAnswerLabel!;
        final sameCount = trueFalseLabelCounts[label] ?? 0;
        final oppositeLabel = label == 'true' ? 'false' : 'true';
        final oppositeCount = trueFalseLabelCounts[oppositeLabel] ?? 0;
        final oppositeAvailable = candidates.any(
          (entry) => entry.trueFalseAnswerLabel == oppositeLabel,
        );
        if (sameCount >= trueFalseLabelSoftCap &&
            oppositeAvailable &&
            oppositeCount < trueFalseLabelSoftCap) {
          continue;
        }
      }

      var score =
          (candidate.qualityScore * 1.7) +
          (candidate.topicOverlap * 0.04) +
          (uncoveredWeight * 2.4);
      for (final topicId in candidate.topicIds) {
        final globalCount = globalTopicCounts[topicId] ?? 0;
        if (uncoveredTopicIds.contains(topicId) && globalCount > 0) {
          score += topicContext.weightFor(topicId) * 0.68;
        }
        score -= globalCount * 0.08;
        if (!uncoveredTopicIds.contains(topicId)) {
          score -= 0.22;
        }
      }
      if (best == null || score > (bestScore ?? -999999)) {
        best = candidate;
        bestScore = score;
      }
    }
    return best;
  }

  _QuestionTopicBinding? _pickCoverageSeedCandidateGlobally({
    required List<_QuestionTopicBinding> candidates,
    required Set<String> uncoveredTopicIds,
    required Map<String, int> globalTopicCounts,
    required Map<QuizType, int> selectedTypeCounts,
    required Map<String, int> trueFalseLabelCounts,
    required int typeSoftCap,
    required int trueFalseLabelSoftCap,
    required Map<String, int> semanticCounts,
    required Map<QuizType, Map<String, int>> semanticCountsByType,
    required int semanticPerTypeCap,
    required int semanticGlobalCap,
    required _TopicCoverageContext topicContext,
  }) {
    _QuestionTopicBinding? best;
    double? bestScore;
    for (final candidate in candidates) {
      final metadata =
          candidate.question.traceability?.metadata ?? const <String, Object?>{};
      final subjectDomain = '${metadata['subject_domain'] ?? ''}'
          .trim()
          .toLowerCase();
      final stem =
          '${candidate.question.question} ${candidate.question.options.join(' ')}'
              .toLowerCase();
      if (subjectDomain == 'math_science' &&
          (stem.contains('formula') || stem.contains('equation') || stem.contains('=')) &&
          candidate.qualityScore < 0.35) {
        continue;
      }
      if (!_isSemanticSelectionAllowed(
        candidate: candidate,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
      )) {
        continue;
      }

      final uncoveredWeight = candidate.topicIds.fold<double>(
        0.0,
        (sum, topicId) =>
            sum + (uncoveredTopicIds.contains(topicId)
                ? topicContext.weightFor(topicId)
                : 0.0),
      );
      if (uncoveredWeight <= 0) {
        continue;
      }
      if (candidate.quizType == QuizType.trueFalse &&
          candidate.trueFalseAnswerLabel != null &&
          trueFalseLabelSoftCap > 0) {
        final label = candidate.trueFalseAnswerLabel!;
        final sameCount = trueFalseLabelCounts[label] ?? 0;
        final oppositeLabel = label == 'true' ? 'false' : 'true';
        final oppositeCount = trueFalseLabelCounts[oppositeLabel] ?? 0;
        final oppositeAvailable = candidates.any(
          (entry) => entry.trueFalseAnswerLabel == oppositeLabel,
        );
        if (sameCount >= trueFalseLabelSoftCap &&
            oppositeAvailable &&
            oppositeCount < trueFalseLabelSoftCap) {
          continue;
        }
      }

      final typeCount = selectedTypeCounts[candidate.quizType] ?? 0;
      var typePenalty = 0.0;
      if (typeSoftCap > 0 && typeCount > typeSoftCap) {
        typePenalty = (typeCount - typeSoftCap) * 0.24;
      }
      var score =
          (candidate.qualityScore * 1.6) +
          (candidate.topicOverlap * 0.04) +
          (uncoveredWeight * 2.5) -
          typePenalty;
      for (final topicId in candidate.topicIds) {
        score -= (globalTopicCounts[topicId] ?? 0) * 0.18;
        if (!uncoveredTopicIds.contains(topicId)) {
          score -= 0.24;
        }
      }
      if (best == null || score > (bestScore ?? -999999)) {
        best = candidate;
        bestScore = score;
      }
    }
    return best;
  }

  double _topicBalancedScoreForType(
    _QuestionTopicBinding binding, {
    required Map<String, int> typeTopicCounts,
    required Map<String, int> globalTopicCounts,
    required Map<String, int> trueFalseLabelCounts,
    required int topicSoftCap,
    required int trueFalseLabelSoftCap,
    required _TopicCoverageContext topicContext,
  }) {
    var typeNewWeight = 0.0;
    var globalNewWeight = 0.0;
    var crossTypeBridgeWeight = 0.0;
    var dominancePenalty = 0.0;
    var repetitionPenalty = 0.0;
    var trueFalseBonus = 0.0;
    var trueFalsePenalty = 0.0;

    for (final topicId in binding.topicIds) {
      final typeCount = typeTopicCounts[topicId] ?? 0;
      final globalCount = globalTopicCounts[topicId] ?? 0;
      final weight = topicContext.weightFor(topicId);
      if (typeCount == 0) {
        typeNewWeight += weight;
      }
      if (globalCount == 0) {
        globalNewWeight += weight;
      }
      if (typeCount == 0 && globalCount > 0) {
        crossTypeBridgeWeight += weight;
      }
      if (topicSoftCap > 0) {
        dominancePenalty += (typeCount / topicSoftCap) * 0.65;
        if (typeCount >= topicSoftCap) {
          dominancePenalty += (typeCount - topicSoftCap + 1) * 0.95;
        }
      }
      repetitionPenalty += globalCount * 0.04;
    }

    if (binding.quizType == QuizType.trueFalse &&
        binding.trueFalseAnswerLabel != null) {
      final label = binding.trueFalseAnswerLabel!;
      final sameCount = trueFalseLabelCounts[label] ?? 0;
      final oppositeLabel = label == 'true' ? 'false' : 'true';
      final oppositeCount = trueFalseLabelCounts[oppositeLabel] ?? 0;
      if (sameCount == 0) {
        trueFalseBonus += 0.55;
      }
      if (oppositeCount == 0 && sameCount > 0) {
        trueFalsePenalty += 0.35;
      }
      if (trueFalseLabelSoftCap > 0) {
        trueFalsePenalty += (sameCount / trueFalseLabelSoftCap) * 0.9;
      }
    }

    var score =
        (binding.qualityScore * 2.0) +
        (binding.topicOverlap * 0.06) +
        (typeNewWeight * 1.7) +
        (globalNewWeight * 1.1) -
        (crossTypeBridgeWeight * -1.2) -
        dominancePenalty -
        repetitionPenalty +
        trueFalseBonus -
        trueFalsePenalty;
    if (binding.topicIds.isEmpty) {
      score -= 0.2;
    }
    return score;
  }

  double _topicBalancedScoreGlobal(
    _QuestionTopicBinding binding, {
    required Map<String, int> globalTopicCounts,
    required Map<QuizType, int> selectedTypeCounts,
    required Map<String, int> trueFalseLabelCounts,
    required int topicSoftCap,
    required int typeSoftCap,
    required int trueFalseLabelSoftCap,
    required _TopicCoverageContext topicContext,
  }) {
    var globalNewWeight = 0.0;
    var dominancePenalty = 0.0;
    var repetitionPenalty = 0.0;
    var trueFalseBonus = 0.0;
    var trueFalsePenalty = 0.0;

    for (final topicId in binding.topicIds) {
      final count = globalTopicCounts[topicId] ?? 0;
      final weight = topicContext.weightFor(topicId);
      if (count == 0) {
        globalNewWeight += weight;
      }
      if (topicSoftCap > 0) {
        dominancePenalty += (count / topicSoftCap) * 0.75;
        if (count >= topicSoftCap) {
          dominancePenalty += (count - topicSoftCap + 1) * 1.05;
        }
      }
      repetitionPenalty += count * 0.1;
    }

    if (binding.quizType == QuizType.trueFalse &&
        binding.trueFalseAnswerLabel != null) {
      final label = binding.trueFalseAnswerLabel!;
      final sameCount = trueFalseLabelCounts[label] ?? 0;
      final oppositeLabel = label == 'true' ? 'false' : 'true';
      final oppositeCount = trueFalseLabelCounts[oppositeLabel] ?? 0;
      if (sameCount == 0) {
        trueFalseBonus += 0.52;
      }
      if (oppositeCount == 0 && sameCount > 0) {
        trueFalsePenalty += 0.32;
      }
      if (trueFalseLabelSoftCap > 0) {
        trueFalsePenalty += (sameCount / trueFalseLabelSoftCap) * 0.95;
      }
    }

    final typeCount = selectedTypeCounts[binding.quizType] ?? 0;
    final typePenalty = typeSoftCap > 0 && typeCount > typeSoftCap
        ? (typeCount - typeSoftCap) * 0.3
        : 0.0;

    var score =
        (binding.qualityScore * 1.9) +
        (binding.topicOverlap * 0.06) +
        (globalNewWeight * 1.8) -
        dominancePenalty -
        repetitionPenalty -
        typePenalty +
        trueFalseBonus -
        trueFalsePenalty;
    if (binding.topicIds.isEmpty) {
      score -= 0.24;
    }
    return score;
  }

  _QuestionTopicBinding? _pickBestCandidateForType({
    required List<_QuestionTopicBinding> candidates,
    required Map<String, int> typeTopicCounts,
    required Map<String, int> globalTopicCounts,
    required Map<String, int> trueFalseLabelCounts,
    required int topicSoftCap,
    required int trueFalseLabelSoftCap,
    required Map<String, int> semanticCounts,
    required Map<QuizType, Map<String, int>> semanticCountsByType,
    required int semanticPerTypeCap,
    required int semanticGlobalCap,
    required bool enforceTopicCap,
    required _TopicCoverageContext topicContext,
  }) {
    _QuestionTopicBinding? best;
    double? bestScore;
    for (final candidate in candidates) {
      if (enforceTopicCap &&
          candidate.topicIds.isNotEmpty &&
          topicSoftCap > 0) {
        final allAtCap = candidate.topicIds.every(
          (topicId) => (typeTopicCounts[topicId] ?? 0) >= topicSoftCap,
        );
        if (allAtCap) {
          continue;
        }
      }
      if (enforceTopicCap &&
          candidate.quizType == QuizType.trueFalse &&
          candidate.trueFalseAnswerLabel != null &&
          trueFalseLabelSoftCap > 0) {
        final label = candidate.trueFalseAnswerLabel!;
        final sameCount = trueFalseLabelCounts[label] ?? 0;
        final oppositeLabel = label == 'true' ? 'false' : 'true';
        final oppositeCount = trueFalseLabelCounts[oppositeLabel] ?? 0;
        final oppositeAvailable = candidates.any(
          (entry) => entry.trueFalseAnswerLabel == oppositeLabel,
        );
        if (sameCount >= trueFalseLabelSoftCap &&
            oppositeAvailable &&
            oppositeCount < trueFalseLabelSoftCap) {
          continue;
        }
      }
      if (!_isSemanticSelectionAllowed(
        candidate: candidate,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
      )) {
        continue;
      }
      final score = _topicBalancedScoreForType(
        candidate,
        typeTopicCounts: typeTopicCounts,
        globalTopicCounts: globalTopicCounts,
        trueFalseLabelCounts: trueFalseLabelCounts,
        topicSoftCap: topicSoftCap,
        trueFalseLabelSoftCap: trueFalseLabelSoftCap,
        topicContext: topicContext,
      );
      if (best == null || score > (bestScore ?? -999999)) {
        best = candidate;
        bestScore = score;
      }
    }
    return best;
  }

  _QuestionTopicBinding? _pickBestCandidateGlobally({
    required List<_QuestionTopicBinding> candidates,
    required Map<String, int> globalTopicCounts,
    required Map<QuizType, int> selectedTypeCounts,
    required Map<String, int> trueFalseLabelCounts,
    required int topicSoftCap,
    required int typeSoftCap,
    required int trueFalseLabelSoftCap,
    required Map<String, int> semanticCounts,
    required Map<QuizType, Map<String, int>> semanticCountsByType,
    required int semanticPerTypeCap,
    required int semanticGlobalCap,
    required bool enforceTopicCap,
    required _TopicCoverageContext topicContext,
  }) {
    _QuestionTopicBinding? best;
    double? bestScore;
    for (final candidate in candidates) {
      if (enforceTopicCap &&
          candidate.topicIds.isNotEmpty &&
          topicSoftCap > 0) {
        final allAtCap = candidate.topicIds.every(
          (topicId) => (globalTopicCounts[topicId] ?? 0) >= topicSoftCap,
        );
        if (allAtCap) {
          continue;
        }
      }
      if (enforceTopicCap &&
          candidate.quizType == QuizType.trueFalse &&
          candidate.trueFalseAnswerLabel != null &&
          trueFalseLabelSoftCap > 0) {
        final label = candidate.trueFalseAnswerLabel!;
        final sameCount = trueFalseLabelCounts[label] ?? 0;
        final oppositeLabel = label == 'true' ? 'false' : 'true';
        final oppositeCount = trueFalseLabelCounts[oppositeLabel] ?? 0;
        final oppositeAvailable = candidates.any(
          (entry) => entry.trueFalseAnswerLabel == oppositeLabel,
        );
        if (sameCount >= trueFalseLabelSoftCap &&
            oppositeAvailable &&
            oppositeCount < trueFalseLabelSoftCap) {
          continue;
        }
      }
      if (!_isSemanticSelectionAllowed(
        candidate: candidate,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
      )) {
        continue;
      }
      final score = _topicBalancedScoreGlobal(
        candidate,
        globalTopicCounts: globalTopicCounts,
        selectedTypeCounts: selectedTypeCounts,
        trueFalseLabelCounts: trueFalseLabelCounts,
        topicSoftCap: topicSoftCap,
        typeSoftCap: typeSoftCap,
        trueFalseLabelSoftCap: trueFalseLabelSoftCap,
        topicContext: topicContext,
      );
      if (best == null || score > (bestScore ?? -999999)) {
        best = candidate;
        bestScore = score;
      }
    }
    return best;
  }

  List<QuestionModel> _selectQuestionsByTypeTargets({
    required List<QuestionModel> preferred,
    required List<QuestionModel> fallbackPool,
    required Map<QuizType, int> targetCounts,
    required Set<String> topicKeywords,
    required _TopicCoverageContext topicContext,
  }) {
    if (targetCounts.isEmpty) {
      return preferred;
    }

    final preferredBindings = _buildQuestionTopicBindings(
      preferred,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
    );
    final fallbackBindings = _buildQuestionTopicBindings(
      fallbackPool,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
    );

    final selected = <QuestionModel>[];
    final usedQuestionKeys = <String>{};
    final globalTopicCounts = <String, int>{};
    final semanticCounts = <String, int>{};
    final semanticCountsByType = <QuizType, Map<String, int>>{};
    const semanticPerTypeCap = 1;
    final semanticGlobalCap = math.max(
      2,
      math.min(8, targetCounts.length),
    );

    for (final type in QuizType.values.where(targetCounts.containsKey)) {
      final target = targetCounts[type] ?? 0;
      if (target <= 0) {
        continue;
      }

      final typeCandidates = <_QuestionTopicBinding>[];
      void collectCandidates(List<_QuestionTopicBinding> source) {
        for (final binding in source) {
          if (binding.quizType != type) {
            continue;
          }
          if (usedQuestionKeys.contains(binding.identityKey)) {
            continue;
          }
          if (typeCandidates.any(
            (candidate) => candidate.identityKey == binding.identityKey,
          )) {
            continue;
          }
          typeCandidates.add(binding);
        }
      }

      collectCandidates(preferredBindings);
      collectCandidates(fallbackBindings);

      if (typeCandidates.isEmpty) {
        continue;
      }

      final availableTopicIds = typeCandidates
          .expand((candidate) => candidate.topicIds)
          .toSet();
      final typeTopicCounts = <String, int>{};
      final trueFalseLabelCounts = <String, int>{};
      final topicSoftCap = _topicSoftCap(
        target: target,
        availableTopicCount: availableTopicIds.length,
      );
      final trueFalseLabelSoftCap = type == QuizType.trueFalse
          ? math.max(1, (target / 2).ceil())
          : 0;

      while (_countQuestionsOfType(selected, type) < target &&
          typeCandidates.isNotEmpty) {
        final uncoveredTopicIds = availableTopicIds
            .where((topicId) => (typeTopicCounts[topicId] ?? 0) <= 0)
            .toSet();
        if (uncoveredTopicIds.isEmpty) {
          break;
        }
        final seed = _pickCoverageSeedCandidateForType(
          candidates: typeCandidates,
          uncoveredTopicIds: uncoveredTopicIds,
          globalTopicCounts: globalTopicCounts,
          trueFalseLabelCounts: trueFalseLabelCounts,
          trueFalseLabelSoftCap: trueFalseLabelSoftCap,
          semanticCounts: semanticCounts,
          semanticCountsByType: semanticCountsByType,
          semanticPerTypeCap: semanticPerTypeCap,
          semanticGlobalCap: semanticGlobalCap,
          topicContext: topicContext,
        );
        if (seed == null) {
          break;
        }
        typeCandidates.removeWhere(
          (candidate) => candidate.identityKey == seed.identityKey,
        );
        if (!usedQuestionKeys.add(seed.identityKey)) {
          continue;
        }
        if (!_isSemanticSelectionAllowed(
          candidate: seed,
          semanticCounts: semanticCounts,
          semanticCountsByType: semanticCountsByType,
          semanticPerTypeCap: semanticPerTypeCap,
          semanticGlobalCap: semanticGlobalCap,
        )) {
          continue;
        }
        selected.add(seed.question);
        _recordSemanticSelection(
          candidate: seed,
          semanticCounts: semanticCounts,
          semanticCountsByType: semanticCountsByType,
        );
        final label = seed.trueFalseAnswerLabel;
        if (label != null) {
          trueFalseLabelCounts[label] = (trueFalseLabelCounts[label] ?? 0) + 1;
        }
        for (final topicId in seed.topicIds) {
          typeTopicCounts[topicId] = (typeTopicCounts[topicId] ?? 0) + 1;
          globalTopicCounts[topicId] = (globalTopicCounts[topicId] ?? 0) + 1;
        }
      }

      while (_countQuestionsOfType(selected, type) < target &&
          typeCandidates.isNotEmpty) {
        final best =
            _pickBestCandidateForType(
              candidates: typeCandidates,
              typeTopicCounts: typeTopicCounts,
              globalTopicCounts: globalTopicCounts,
              trueFalseLabelCounts: trueFalseLabelCounts,
              topicSoftCap: topicSoftCap,
              trueFalseLabelSoftCap: trueFalseLabelSoftCap,
              semanticCounts: semanticCounts,
              semanticCountsByType: semanticCountsByType,
              semanticPerTypeCap: semanticPerTypeCap,
              semanticGlobalCap: semanticGlobalCap,
              enforceTopicCap: true,
              topicContext: topicContext,
            ) ??
            _pickBestCandidateForType(
              candidates: typeCandidates,
              typeTopicCounts: typeTopicCounts,
              globalTopicCounts: globalTopicCounts,
              trueFalseLabelCounts: trueFalseLabelCounts,
              topicSoftCap: topicSoftCap,
              trueFalseLabelSoftCap: trueFalseLabelSoftCap,
              semanticCounts: semanticCounts,
              semanticCountsByType: semanticCountsByType,
              semanticPerTypeCap: semanticPerTypeCap,
              semanticGlobalCap: semanticGlobalCap,
              enforceTopicCap: false,
              topicContext: topicContext,
            );
        if (best == null) {
          break;
        }

        typeCandidates.removeWhere(
          (candidate) => candidate.identityKey == best.identityKey,
        );
        if (!usedQuestionKeys.add(best.identityKey)) {
          continue;
        }
        if (!_isSemanticSelectionAllowed(
          candidate: best,
          semanticCounts: semanticCounts,
          semanticCountsByType: semanticCountsByType,
          semanticPerTypeCap: semanticPerTypeCap,
          semanticGlobalCap: semanticGlobalCap,
        )) {
          continue;
        }

        selected.add(best.question);
        _recordSemanticSelection(
          candidate: best,
          semanticCounts: semanticCounts,
          semanticCountsByType: semanticCountsByType,
        );
        final label = best.trueFalseAnswerLabel;
        if (label != null) {
          trueFalseLabelCounts[label] = (trueFalseLabelCounts[label] ?? 0) + 1;
        }
        for (final topicId in best.topicIds) {
          typeTopicCounts[topicId] = (typeTopicCounts[topicId] ?? 0) + 1;
          globalTopicCounts[topicId] = (globalTopicCounts[topicId] ?? 0) + 1;
        }
      }
    }

    return selected;
  }

  List<QuestionModel> _selectCoverageBalancedQuestions(
    List<QuestionModel> input, {
    required int targetCount,
    required Set<String> topicKeywords,
    required _TopicCoverageContext topicContext,
  }) {
    if (input.length <= targetCount) {
      return input;
    }

    final bindings = _buildQuestionTopicBindings(
      input,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
    ).toList(growable: true);
    if (bindings.isEmpty) {
      return input.take(targetCount).toList(growable: false);
    }

    final selected = <QuestionModel>[];
    final usedQuestionKeys = <String>{};
    final globalTopicCounts = <String, int>{};
    final selectedTypeCounts = <QuizType, int>{};
    final trueFalseLabelCounts = <String, int>{};
    final semanticCounts = <String, int>{};
    final semanticCountsByType = <QuizType, Map<String, int>>{};
    final availableTypes = bindings.map((binding) => binding.quizType).toSet();
    const semanticPerTypeCap = 1;
    final semanticGlobalCap = math.max(
      2,
      math.min(8, availableTypes.length),
    );
    final availableTopicIds = bindings
        .expand((binding) => binding.topicIds)
        .toSet();
    final topicSoftCap = _topicSoftCap(
      target: targetCount,
      availableTopicCount: availableTopicIds.length,
    );
    final typeSoftCap = availableTypes.isEmpty
        ? targetCount
        : (targetCount / availableTypes.length).ceil() + 1;
    final trueFalseLabelSoftCap = math.max(1, (targetCount / 2).ceil());

    while (selected.length < targetCount && bindings.isNotEmpty) {
      final uncoveredTopicIds = availableTopicIds
          .where((topicId) => (globalTopicCounts[topicId] ?? 0) <= 0)
          .toSet();
      if (uncoveredTopicIds.isEmpty) {
        break;
      }
      final seed = _pickCoverageSeedCandidateGlobally(
        candidates: bindings,
        uncoveredTopicIds: uncoveredTopicIds,
        globalTopicCounts: globalTopicCounts,
        selectedTypeCounts: selectedTypeCounts,
        trueFalseLabelCounts: trueFalseLabelCounts,
        typeSoftCap: typeSoftCap,
        trueFalseLabelSoftCap: trueFalseLabelSoftCap,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
        topicContext: topicContext,
      );
      if (seed == null) {
        break;
      }

      bindings.removeWhere(
        (candidate) => candidate.identityKey == seed.identityKey,
      );
      if (!usedQuestionKeys.add(seed.identityKey)) {
        continue;
      }
      if (!_isSemanticSelectionAllowed(
        candidate: seed,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
      )) {
        continue;
      }

      selected.add(seed.question);
      _recordSemanticSelection(
        candidate: seed,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
      );
      selectedTypeCounts[seed.quizType] =
          (selectedTypeCounts[seed.quizType] ?? 0) + 1;
      final label = seed.trueFalseAnswerLabel;
      if (label != null) {
        trueFalseLabelCounts[label] = (trueFalseLabelCounts[label] ?? 0) + 1;
      }
      for (final topicId in seed.topicIds) {
        globalTopicCounts[topicId] = (globalTopicCounts[topicId] ?? 0) + 1;
      }
    }

    while (selected.length < targetCount && bindings.isNotEmpty) {
      final best =
          _pickBestCandidateGlobally(
            candidates: bindings,
            globalTopicCounts: globalTopicCounts,
            selectedTypeCounts: selectedTypeCounts,
            trueFalseLabelCounts: trueFalseLabelCounts,
            topicSoftCap: topicSoftCap,
            typeSoftCap: typeSoftCap,
            trueFalseLabelSoftCap: trueFalseLabelSoftCap,
            semanticCounts: semanticCounts,
            semanticCountsByType: semanticCountsByType,
            semanticPerTypeCap: semanticPerTypeCap,
            semanticGlobalCap: semanticGlobalCap,
            enforceTopicCap: true,
            topicContext: topicContext,
          ) ??
          _pickBestCandidateGlobally(
            candidates: bindings,
            globalTopicCounts: globalTopicCounts,
            selectedTypeCounts: selectedTypeCounts,
            trueFalseLabelCounts: trueFalseLabelCounts,
            topicSoftCap: topicSoftCap,
            typeSoftCap: typeSoftCap,
            trueFalseLabelSoftCap: trueFalseLabelSoftCap,
            semanticCounts: semanticCounts,
            semanticCountsByType: semanticCountsByType,
            semanticPerTypeCap: semanticPerTypeCap,
            semanticGlobalCap: semanticGlobalCap,
            enforceTopicCap: false,
            topicContext: topicContext,
          );

      if (best == null) {
        break;
      }

      bindings.removeWhere(
        (candidate) => candidate.identityKey == best.identityKey,
      );
      if (!usedQuestionKeys.add(best.identityKey)) {
        continue;
      }
      if (!_isSemanticSelectionAllowed(
        candidate: best,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
        semanticPerTypeCap: semanticPerTypeCap,
        semanticGlobalCap: semanticGlobalCap,
      )) {
        continue;
      }

      selected.add(best.question);
      _recordSemanticSelection(
        candidate: best,
        semanticCounts: semanticCounts,
        semanticCountsByType: semanticCountsByType,
      );
      selectedTypeCounts[best.quizType] =
          (selectedTypeCounts[best.quizType] ?? 0) + 1;
      final label = best.trueFalseAnswerLabel;
      if (label != null) {
        trueFalseLabelCounts[label] = (trueFalseLabelCounts[label] ?? 0) + 1;
      }
      for (final topicId in best.topicIds) {
        globalTopicCounts[topicId] = (globalTopicCounts[topicId] ?? 0) + 1;
      }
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

  int _totalTypeShortfall(Map<QuizType, int> shortfalls) {
    return shortfalls.values.fold<int>(0, (sum, value) => sum + value);
  }

  List<QuestionModel> _buildRequestedTypeFallbackQuestions({
    required String content,
    required SmartQuizPreview preview,
    required int noteId,
    required String difficulty,
    required String? sourceFile,
    required Map<QuizType, int> shortfalls,
    required List<QuestionModel> existing,
    required _TopicCoverageContext topicContext,
    required Set<String> topicKeywords,
  }) {
    final neededTypes = {
      for (final entry in shortfalls.entries)
        if (entry.value > 0) entry.key,
    };
    if (neededTypes.isEmpty) {
      return const <QuestionModel>[];
    }

    final requiredCount = shortfalls.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    if (requiredCount <= 0) {
      return const <QuestionModel>[];
    }

    final previewForAvailability = preview.metadata.containsKey(
          QuizGeneratorService.previewCandidateOverrideKey,
        )
        ? preview.copyWith(
            metadata: Map<String, Object?>.from(preview.metadata)
              ..remove(QuizGeneratorService.previewCandidateOverrideKey),
          )
        : preview;

    final highestShortfall = shortfalls.values.fold<int>(
      0,
      (best, value) => value > best ? value : best,
    );
    final perTypeCap = math.min(100, math.max(18, highestShortfall + 12));
    final availability = _generator.generateAvailabilityFromPreview(
      noteText: content,
      preview: previewForAvailability,
      quizTypes: neededTypes,
      difficulty: difficulty,
      sourceFile: sourceFile,
      preserveSourceWording: true,
      perTypeCap: perTypeCap,
    );
    final generated = _generator.toQuestionModels(
      result: availability,
      noteId: noteId,
      difficulty: difficulty,
      sourceFile: sourceFile,
    );
    final existingKeys = <String>{
      ...existing
          .map(_questionIdentityKey)
          .where((key) => key.trim().isNotEmpty),
    };
    final generatedFiltered = generated.where((question) {
      final type = _selectionQuizType(question);
      if (!neededTypes.contains(type)) {
        return false;
      }
      final key = _questionIdentityKey(question);
      return key.trim().isNotEmpty && !existingKeys.contains(key);
    }).toList(growable: false);

    var pool = _sortQuestionsByQuality(
      _filterDuplicateQuestions(generatedFiltered),
    );
    var preferred = _filterTopicRelevantQuestions(
      pool,
      topicKeywords,
      minOverlap: 1,
    );
    var selected = pool.isEmpty
        ? const <QuestionModel>[]
        : _selectQuestionsByTypeTargets(
            preferred: preferred,
            fallbackPool: pool,
            targetCounts: shortfalls,
            topicKeywords: topicKeywords,
            topicContext: topicContext,
          );

    final remaining = _questionTypeShortfalls(selected, shortfalls);
    if (remaining.isEmpty) {
      return selected;
    }

    final structuredFallback = _buildStructuredPreviewFallbackQuestions(
      preview: previewForAvailability,
      noteId: noteId,
      difficulty: difficulty,
      sourceFile: sourceFile,
      shortfalls: remaining,
      existingKeys: {
        ...existingKeys,
        ...selected
            .map(_questionIdentityKey)
            .where((key) => key.trim().isNotEmpty),
      },
    );
    if (structuredFallback.isEmpty) {
      return selected;
    }

    pool = _sortQuestionsByQuality(
      _filterDuplicateQuestions([...pool, ...structuredFallback]),
    );
    preferred = _filterTopicRelevantQuestions(pool, topicKeywords, minOverlap: 1);
    selected = _selectQuestionsByTypeTargets(
      preferred: preferred,
      fallbackPool: pool,
      targetCounts: shortfalls,
      topicKeywords: topicKeywords,
      topicContext: topicContext,
    );
    return selected;
  }

  List<QuestionModel> _buildStructuredPreviewFallbackQuestions({
    required SmartQuizPreview preview,
    required int noteId,
    required String difficulty,
    required String? sourceFile,
    required Map<QuizType, int> shortfalls,
    required Set<String> existingKeys,
  }) {
    final entries = _collectStructuredFallbackEntries(preview);
    if (entries.isEmpty) {
      return const <QuestionModel>[];
    }

    final typeOrder = <QuizType>[
      QuizType.identification,
      QuizType.multipleChoice,
      QuizType.fillInTheBlanks,
      QuizType.flashcard,
    ];
    final out = <QuestionModel>[];
    final seenKeys = <String>{...existingKeys};
    final termPool = entries.map((entry) => entry.term).toList(growable: false);
    final definitionPool = entries
        .map((entry) => entry.definition)
        .toList(growable: false);

    bool tryAdd(QuestionModel question) {
      final key = _questionIdentityKey(question);
      if (key.trim().isEmpty || seenKeys.contains(key)) {
        return false;
      }
      seenKeys.add(key);
      out.add(question);
      return true;
    }

    for (final type in typeOrder) {
      final needed = shortfalls[type] ?? 0;
      if (needed <= 0) {
        continue;
      }
      var produced = 0;

      for (final entry in entries) {
        if (produced >= needed) {
          break;
        }

        switch (type) {
          case QuizType.identification:
            final options = _buildStructuredFallbackOptions(
              answer: entry.term,
              pool: termPool,
              seed: entry.sourceIndex,
            );
            if (options.length < 2) {
              continue;
            }
            final answerIndex = options
                .map(_normalizeQuestion)
                .toList(growable: false)
                .indexOf(_normalizeQuestion(entry.term));
            if (answerIndex < 0) {
              continue;
            }
            if (tryAdd(
              QuestionModel(
                noteId: noteId,
                question: 'Which term refers to: ${entry.definition}',
                options: options,
                correctIndex: answerIndex,
                difficulty: difficulty,
                sourceFile: sourceFile,
                questionTypeId: type.id,
                traceability: _structuredFallbackTrace(entry: entry, type: type),
              ),
            )) {
              produced += 1;
            }
            break;
          case QuizType.multipleChoice:
            final options = _buildStructuredFallbackOptions(
              answer: entry.definition,
              pool: definitionPool,
              seed: entry.sourceIndex,
            );
            if (options.length < 2) {
              continue;
            }
            final answerIndex = options
                .map(_normalizeQuestion)
                .toList(growable: false)
                .indexOf(_normalizeQuestion(entry.definition));
            if (answerIndex < 0) {
              continue;
            }
            if (tryAdd(
              QuestionModel(
                noteId: noteId,
                question:
                    'Which statement best describes "${entry.term}"?',
                options: options,
                correctIndex: answerIndex,
                difficulty: difficulty,
                sourceFile: sourceFile,
                questionTypeId: type.id,
                traceability: _structuredFallbackTrace(entry: entry, type: type),
              ),
            )) {
              produced += 1;
            }
            break;
          case QuizType.fillInTheBlanks:
            final blankSource = _buildStructuredFallbackBlankSource(entry);
            if (blankSource == null) {
              continue;
            }
            if (tryAdd(
              QuestionModel(
                noteId: noteId,
                question: 'Fill in the blank: $blankSource',
                options: [entry.term],
                correctIndex: 0,
                difficulty: difficulty,
                sourceFile: sourceFile,
                questionTypeId: type.id,
                traceability: _structuredFallbackTrace(entry: entry, type: type),
                answerPayload: {
                  'response_mode': 'typed_blank',
                  'acceptable_answers': [entry.term],
                  'blank_source': blankSource,
                },
              ),
            )) {
              produced += 1;
            }
            break;
          case QuizType.flashcard:
            if (tryAdd(
              QuestionModel(
                noteId: noteId,
                question: 'Flashcard: ${entry.term}',
                options: [entry.definition],
                correctIndex: 0,
                difficulty: difficulty,
                sourceFile: sourceFile,
                questionTypeId: type.id,
                traceability: _structuredFallbackTrace(entry: entry, type: type),
                answerPayload: {
                  'flashcard_front': entry.term,
                  'flashcard_back': entry.definition,
                  'flashcard_mode': 'term_definition',
                },
              ),
            )) {
              produced += 1;
            }
            break;
          case QuizType.trueFalse:
          case QuizType.multipleResponse:
          case QuizType.matching:
          case QuizType.evaluation:
            break;
        }
      }
    }

    return out;
  }

  List<_StructuredFallbackEntry> _collectStructuredFallbackEntries(
    SmartQuizPreview preview,
  ) {
    final out = <_StructuredFallbackEntry>[];
    final seen = <String>{};

    void addEntry(_StructuredFallbackEntry entry) {
      final term = entry.term.trim();
      final definition = entry.definition.trim();
      if (!_isSafeStructuredTerm(term) ||
          !_looksLikeDefinitionBodyLite(definition)) {
        return;
      }
      final key =
          '${_normalizeQuestion(term)}|${_normalizeQuestion(definition)}';
      if (!seen.add(key)) {
        return;
      }
      out.add(
        _StructuredFallbackEntry(
          id: entry.id,
          term: term,
          definition: definition,
          sourceRaw: entry.sourceRaw,
          sourceIndex: entry.sourceIndex,
          confidence: entry.confidence,
          metadata: entry.metadata,
        ),
      );
    }

    for (final record in preview.enabledRecords) {
      final term = _firstNonEmptyText([
        record.fields['primary_term'],
        record.fields['term'],
        record.fields['concept'],
        record.fields['variable_symbol'],
        record.fields['acronym'],
        record.title,
      ]);
      final definition = _firstNonEmptyText([
        record.fields['definition'],
        record.fields['meaning'],
        record.fields['description'],
        record.fields['formula_expression'],
        record.fields['formula'],
        record.content,
      ]);
      if (term.isEmpty || definition.isEmpty) {
        continue;
      }
      addEntry(
        _StructuredFallbackEntry(
          id: record.id.trim().isEmpty
              ? 'record_${record.sourceIndex}'
              : record.id,
          term: term,
          definition: definition,
          sourceRaw: record.sourceRaw.trim().isEmpty
              ? '$term - $definition'
              : record.sourceRaw,
          sourceIndex: record.sourceIndex,
          confidence: record.confidence.clamp(0.0, 1.0),
          metadata: {
            ...record.metadata,
            'record_id': record.id,
            'record_type': record.type.id,
            if (record.topicId != null && record.topicId!.trim().isNotEmpty)
              'record_topic_id': record.topicId,
            if (record.sectionId != null && record.sectionId!.trim().isNotEmpty)
              'record_section_id': record.sectionId,
            if (record.groupId != null && record.groupId!.trim().isNotEmpty)
              'record_group_id': record.groupId,
          },
        ),
      );
    }

    for (final item in preview.enabledItems) {
      if (item.type == ParsedContentType.groupedHeading ||
          item.type == ParsedContentType.unknown) {
        continue;
      }
      final term = _firstNonEmptyText([
        item.metadata['term'],
        item.metadata['primary_term'],
        item.title,
      ]);
      final definition = _firstNonEmptyText([
        item.metadata['definition'],
        item.metadata['meaning'],
        item.content,
      ]);
      if (term.isEmpty || definition.isEmpty) {
        continue;
      }
      addEntry(
        _StructuredFallbackEntry(
          id: item.id.trim().isEmpty
              ? 'item_${item.sourceIndex}'
              : item.id,
          term: term,
          definition: definition,
          sourceRaw: item.raw.trim().isEmpty ? '$term - $definition' : item.raw,
          sourceIndex: item.sourceIndex,
          confidence: item.confidence.clamp(0.0, 1.0),
          metadata: {
            ...item.metadata,
            'source_item_id': item.id,
            'record_type': '${item.metadata['record_type'] ?? item.type.id}',
          },
        ),
      );
    }

    out.sort((left, right) {
      final bySource = left.sourceIndex.compareTo(right.sourceIndex);
      if (bySource != 0) {
        return bySource;
      }
      return left.term.toLowerCase().compareTo(right.term.toLowerCase());
    });
    return out;
  }

  String _firstNonEmptyText(Iterable<Object?> values) {
    for (final value in values) {
      if (value == null) {
        continue;
      }
      final text = '$value'.trim();
      if (text.isNotEmpty && text.toLowerCase() != 'null') {
        return text;
      }
    }
    return '';
  }

  List<String> _buildStructuredFallbackOptions({
    required String answer,
    required Iterable<String> pool,
    required int seed,
    int maxOptions = 4,
  }) {
    final normalizedAnswer = _normalizeQuestion(answer);
    if (normalizedAnswer.isEmpty) {
      return const <String>[];
    }

    final options = <String>[answer.trim()];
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
      options.add(trimmed);
      if (options.length >= maxOptions) {
        break;
      }
    }

    if (options.length < 2) {
      return const <String>[];
    }
    final rotation = seed.abs() % options.length;
    return <String>[...options.skip(rotation), ...options.take(rotation)];
  }

  String? _buildStructuredFallbackBlankSource(_StructuredFallbackEntry entry) {
    final term = entry.term.trim();
    final definition = entry.definition.trim();
    if (term.isEmpty || definition.isEmpty) {
      return null;
    }
    final source = '$term - $definition';
    final pattern = RegExp(RegExp.escape(term), caseSensitive: false);
    if (!pattern.hasMatch(source)) {
      return null;
    }
    return source.replaceFirst(pattern, '_____');
  }

  QuizSourceTraceModel _structuredFallbackTrace({
    required _StructuredFallbackEntry entry,
    required QuizType type,
  }) {
    return QuizSourceTraceModel(
      sourceRaw: entry.sourceRaw,
      parsedItemId: entry.id,
      sourceIndex: entry.sourceIndex,
      parserType: 'structured_preview_fallback',
      confidenceScore: entry.confidence.clamp(0.0, 1.0),
      metadata: {
        ...entry.metadata,
        'structured_preview_fallback': true,
        'fallback_requested_type': type.id,
        'exact_fallback': true,
      },
    );
  }

  String _normalizeTopicAnchorValue(Object? rawValue) {
    return '${rawValue ?? ''}'
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
  }

  String _questionTopicAnchor(QuestionModel question) {
    final metadata = question.traceability?.metadata;
    if (metadata == null || metadata.isEmpty) {
      return '';
    }
    final anchors = <String>{
      _normalizeTopicAnchorValue(metadata['record_topic_id']),
      _normalizeTopicAnchorValue(metadata['topic_id']),
      _normalizeTopicAnchorValue(metadata['source_topic_id']),
      _normalizeTopicAnchorValue(metadata['record_section_id']),
      _normalizeTopicAnchorValue(metadata['section_id']),
      _normalizeTopicAnchorValue(metadata['record_group_id']),
      _normalizeTopicAnchorValue(metadata['group_id']),
      _normalizeTopicAnchorValue(metadata['heading_title']),
      _normalizeTopicAnchorValue(metadata['heading']),
      _normalizeTopicAnchorValue(metadata['parent_heading']),
    }..removeWhere((value) => value.trim().isEmpty);
    if (anchors.isNotEmpty) {
      final ordered = anchors.toList(growable: false)..sort();
      return ordered.take(2).join('+');
    }
    final sourceIndex = question.traceability?.sourceIndex;
    if (sourceIndex == null || sourceIndex < 0) {
      return '';
    }
    return 'source_window_${sourceIndex ~/ 4}';
  }

  String _questionSemanticMeaningKey(QuestionModel question) {
    String normalizeText(String value) {
      return value
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    }

    final trace = question.traceability;
    final metadata = trace?.metadata ?? const <String, Object?>{};
    final anchor = _questionTopicAnchor(question);
    final traceIds = <String>{
      '${metadata['record_id'] ?? ''}',
      '${metadata['source_record_id'] ?? ''}',
      '${metadata['parsed_item_id'] ?? ''}',
      '${metadata['source_item_id'] ?? ''}',
      '${trace?.parsedItemId ?? ''}',
    }
      ..removeWhere((value) => normalizeText(value).isEmpty);
    if (traceIds.isNotEmpty) {
      final ordered = traceIds.map(normalizeText).toList(growable: false)
        ..sort();
      return 'trace|${ordered.first}${anchor.isEmpty ? '' : '|$anchor'}';
    }

    final quizType = inferQuizType(question);
    final correctAnswer =
        question.correctIndex >= 0 && question.correctIndex < question.options.length
        ? question.options[question.correctIndex]
        : '';
    var normalizedStem = normalizeText(question.question);
    if (quizType == QuizType.trueFalse) {
      normalizedStem = normalizeText(
        normalizedStem.replaceFirst(
          RegExp(r'^true\s*or\s*false\s*:\s*', caseSensitive: false),
          '',
        ),
      );
    }
    final semanticTokens = _tokenizeContent('$normalizedStem $correctAnswer')
        .toList(growable: false)
      ..sort();
    if (semanticTokens.isEmpty) {
      return '';
    }
    final keyCore = semanticTokens.take(12).join('_');
    return '${anchor.isEmpty ? 'text' : 'text|$anchor'}|$keyCore';
  }

  String _questionIdentityKey(QuestionModel question) {
    final typeId = inferQuizType(question).id;
    final correct =
        question.correctIndex >= 0 &&
            question.correctIndex < question.options.length
        ? question.options[question.correctIndex]
        : '';
    final topicAnchor = _questionTopicAnchor(question);
    final base =
        '$typeId|${_normalizeQuestion(question.question)}|${_normalizeQuestion(correct)}${topicAnchor.isEmpty ? '' : '|topic:$topicAnchor'}';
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

  _TopicCoverageTracking _buildTopicCoverageTracking({
    required List<QuestionModel> selectedQuestions,
    required List<QuestionModel> availableQuestions,
    required _TopicCoverageContext topicContext,
    required Set<String> topicKeywords,
    required Set<QuizType> selectedQuizTypes,
  }) {
    final detectedTopicIds = topicContext.topicIds;
    final detectedTopicLabels = <String, String>{
      for (final topicId in detectedTopicIds)
        if (topicContext.topicsById.containsKey(topicId))
          topicId: topicContext.topicsById[topicId]!.label,
    };

    final selectedBindings = _buildQuestionTopicBindings(
      selectedQuestions,
      topicContext: topicContext,
      topicKeywords: topicKeywords,
    );
    final availableBindings = _buildQuestionTopicBindings(
      [...availableQuestions, ...selectedQuestions],
      topicContext: topicContext,
      topicKeywords: topicKeywords,
    );

    final questionCountByTopic = <String, int>{
      for (final topicId in detectedTopicIds) topicId: 0,
    };
    final quizTypesCoveredPerTopic = <String, Set<String>>{
      for (final topicId in detectedTopicIds) topicId: <String>{},
    };
    for (final binding in selectedBindings) {
      for (final topicId in binding.topicIds) {
        questionCountByTopic[topicId] =
            (questionCountByTopic[topicId] ?? 0) + 1;
        quizTypesCoveredPerTopic
            .putIfAbsent(topicId, () => <String>{})
            .add(binding.quizType.id);
      }
    }

    final coverageTypes =
        <QuizType>{
            ...selectedQuizTypes,
            ...availableBindings.map((binding) => binding.quizType),
            ...selectedBindings.map((binding) => binding.quizType),
          }.toList(growable: false)
          ..sort((left, right) => left.id.compareTo(right.id));

    final coverageByQuizType = <String, _QuizTypeTopicCoverage>{};
    for (final quizType in coverageTypes) {
      final availableTopicIds = <String>{};
      for (final binding in availableBindings) {
        if (binding.quizType != quizType) {
          continue;
        }
        availableTopicIds.addAll(binding.topicIds);
      }

      final questionCountByTopicForType = <String, int>{};
      for (final binding in selectedBindings) {
        if (binding.quizType != quizType) {
          continue;
        }
        availableTopicIds.addAll(binding.topicIds);
        for (final topicId in binding.topicIds) {
          questionCountByTopicForType[topicId] =
              (questionCountByTopicForType[topicId] ?? 0) + 1;
        }
      }

      coverageByQuizType[quizType.id] = _QuizTypeTopicCoverage(
        quizTypeId: quizType.id,
        availableTopicIds: availableTopicIds,
        questionCountByTopic: questionCountByTopicForType,
      );
    }

    return _TopicCoverageTracking(
      detectedTopicIds: detectedTopicIds,
      detectedTopicLabels: detectedTopicLabels,
      questionCountByTopic: questionCountByTopic,
      quizTypesCoveredPerTopic: {
        for (final entry in quizTypesCoveredPerTopic.entries)
          entry.key: entry.value.toList(growable: false)..sort(),
      },
      coverageByQuizType: coverageByQuizType,
    );
  }

  Map<String, Object?> _buildGenerationCoverageDiagnostics({
    required SmartQuizPreview preview,
    required List<QuestionModel> selectedQuestions,
    required Set<QuizType> selectedQuizTypes,
    required Map<QuizType, int> requestedTypeCounts,
    required _TopicCoverageTracking topicTracking,
  }) {
    final orderedTypes = selectedQuizTypes.toList(growable: false)
      ..sort((left, right) => left.id.compareTo(right.id));

    final generatedCountByQuizType = <String, int>{
      for (final type in orderedTypes) type.id: 0,
    };
    final requestedCountByQuizType = <String, int>{
      for (final type in orderedTypes)
        type.id: requestedTypeCounts[type] ?? 0,
    };

    for (final entry in requestedTypeCounts.entries) {
      requestedCountByQuizType[entry.key.id] = entry.value;
      generatedCountByQuizType.putIfAbsent(entry.key.id, () => 0);
    }

    final generatedCounts = _countQuestionsByType(selectedQuestions);
    for (final entry in generatedCounts.entries) {
      generatedCountByQuizType[entry.key.id] = entry.value;
      requestedCountByQuizType.putIfAbsent(entry.key.id, () => 0);
    }

    final enabledRecords = preview.enabledRecords;
    final enabledRecordIds = enabledRecords
        .map((record) => record.id.trim())
        .where((recordId) => recordId.isNotEmpty)
        .toSet();

    final usedRecordIds = <String>{};
    final usedRecordIdsByType = <String, Set<String>>{};
    final usedSourceUnitsByType = <String, Set<String>>{};

    for (final question in selectedQuestions) {
      final typeId = _selectionQuizType(question).id;
      final recordId = _recordIdForQuestion(question);
      final sourceUnitId = _recordOrSourceIdForQuestion(question);

      if (recordId.isNotEmpty) {
        usedRecordIds.add(recordId);
        usedRecordIdsByType.putIfAbsent(typeId, () => <String>{}).add(recordId);
      }
      if (sourceUnitId.isNotEmpty) {
        usedSourceUnitsByType
            .putIfAbsent(typeId, () => <String>{})
            .add(sourceUnitId);
      }
    }

    final usedEnabledRecordIds = usedRecordIds.intersection(enabledRecordIds);
    final uncoveredRecords = enabledRecords
        .where((record) => !usedEnabledRecordIds.contains(record.id.trim()))
        .toList(growable: false);

    final majorDefinitionRecordIds = enabledRecords
        .where((record) => _isMajorDefinitionRecordType(record.type))
        .map((record) => record.id.trim())
        .where((recordId) => recordId.isNotEmpty)
        .toSet();
    final usedMajorDefinitionRecordIds = usedEnabledRecordIds.intersection(
      majorDefinitionRecordIds,
    );

    final rejectedOrSkippedReasonCounts = <String, int>{};
    void mergeReasonCounts(Map<String, int> source) {
      for (final entry in source.entries) {
        rejectedOrSkippedReasonCounts[entry.key] =
            (rejectedOrSkippedReasonCounts[entry.key] ?? 0) + entry.value;
      }
    }

    mergeReasonCounts(preview.coverage.skipReasons);
    mergeReasonCounts(preview.diagnostics.skippedReasonCounts);
    if (preview.diagnostics.rejectedRecordCount > 0) {
      rejectedOrSkippedReasonCounts['rejected_record_count'] =
          preview.diagnostics.rejectedRecordCount;
    }
    if (preview.diagnostics.unresolvedConflictCount > 0) {
      rejectedOrSkippedReasonCounts['unresolved_conflict_count'] =
          preview.diagnostics.unresolvedConflictCount;
    }

    final maxGeneratedCount = generatedCountByQuizType.values.fold<int>(
      0,
      (best, value) => value > best ? value : best,
    );

    final countGapByQuizType = <String, int>{};
    final underfilledTypeIds = <String>[];
    for (final entry in generatedCountByQuizType.entries) {
      final requestedCount = requestedCountByQuizType[entry.key] ?? 0;
      final comparisonTarget = requestedCount > 0
          ? requestedCount
          : maxGeneratedCount;
      final gap = math.max(0, comparisonTarget - entry.value);
      countGapByQuizType[entry.key] = gap;
      if (gap > 0) {
        underfilledTypeIds.add(entry.key);
      }
    }
    underfilledTypeIds.sort();

    final uncoveredTopicIds = topicTracking.uncoveredTopicIds.toList(
      growable: false,
    )..sort();
    final uncoveredTopics = uncoveredTopicIds
        .map(
          (topicId) => <String, Object?>{
            'id': topicId,
            'label': topicTracking.detectedTopicLabels[topicId] ?? topicId,
          },
        )
        .toList(growable: false);

    final uncoveredValidRecordDetails = uncoveredRecords
        .take(80)
        .map(
          (record) => <String, Object?>{
            'id': record.id,
            'type': record.type.id,
            'title': record.title,
            'topic_id': record.topicId,
            'section_id': record.sectionId,
            'source_index': record.sourceIndex,
          },
        )
        .toList(growable: false);

    final orderedTypeIds = generatedCountByQuizType.keys.toList(growable: false)
      ..sort();

    return {
      'total_detected_topics': topicTracking.detectedTopicCount,
      'detected_topic_ids': topicTracking.detectedTopicIds,
      'detected_topic_labels': topicTracking.detectedTopicLabels,
      'total_structured_record_count': preview.records.length,
      'total_enabled_structured_record_count': enabledRecords.length,
      'major_definition_record_count': majorDefinitionRecordIds.length,
      'used_structured_record_count': usedEnabledRecordIds.length,
      'used_major_definition_record_count': usedMajorDefinitionRecordIds.length,
      'requested_count_per_quiz_type': requestedCountByQuizType,
      'generated_count_per_quiz_type': generatedCountByQuizType,
      'records_used_per_quiz_type': {
        for (final typeId in orderedTypeIds)
          typeId: (usedRecordIdsByType[typeId] ?? const <String>{})
              .where(enabledRecordIds.contains)
              .toSet()
              .length,
      },
      'source_units_used_per_quiz_type': {
        for (final typeId in orderedTypeIds)
          typeId: (usedSourceUnitsByType[typeId] ?? const <String>{}).length,
      },
      'max_generated_count_across_enabled_types': maxGeneratedCount,
      'count_gap_by_quiz_type': countGapByQuizType,
      'underfilled_enabled_type_ids': underfilledTypeIds,
      'uncovered_topic_count': uncoveredTopics.length,
      'uncovered_topics': uncoveredTopics,
      'uncovered_valid_record_count': uncoveredRecords.length,
      'uncovered_valid_record_ids': uncoveredRecords
          .map((record) => record.id.trim())
          .where((recordId) => recordId.isNotEmpty)
          .toList(growable: false),
      'uncovered_valid_record_details': uncoveredValidRecordDetails,
      'uncovered_valid_record_details_truncated':
          uncoveredRecords.length > uncoveredValidRecordDetails.length,
      'rejected_or_skipped_reason_counts': rejectedOrSkippedReasonCounts,
    };
  }

  String _recordIdForQuestion(QuestionModel question) {
    final metadata =
        question.traceability?.metadata ?? const <String, Object?>{};
    return _firstNonEmptyText([
      metadata['record_id'],
      metadata['source_record_id'],
      metadata['record_source_id'],
      metadata['record_trace_id'],
    ]);
  }

  String _recordOrSourceIdForQuestion(QuestionModel question) {
    final trace = question.traceability;
    final metadata = trace?.metadata ?? const <String, Object?>{};
    return _firstNonEmptyText([
      _recordIdForQuestion(question),
      metadata['parsed_item_id'],
      metadata['source_item_id'],
      metadata['source_record_id'],
      trace?.parsedItemId,
    ]);
  }

  bool _isMajorDefinitionRecordType(StructuredRecordType type) {
    switch (type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.conceptExplanation:
      case StructuredRecordType.formulaExplanation:
      case StructuredRecordType.variableMeaning:
      case StructuredRecordType.theoremRuleStatement:
      case StructuredRecordType.statementFact:
      case StructuredRecordType.functionPurpose:
      case StructuredRecordType.acronymMeaning:
        return true;
      case StructuredRecordType.questionAnswer:
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
      case StructuredRecordType.compareContrast:
      case StructuredRecordType.causeEffect:
      case StructuredRecordType.exampleConcept:
      case StructuredRecordType.truthStatement:
      case StructuredRecordType.promptKeyPoints:
      case StructuredRecordType.matchingPairs:
        return false;
    }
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
        words >= 3;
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
