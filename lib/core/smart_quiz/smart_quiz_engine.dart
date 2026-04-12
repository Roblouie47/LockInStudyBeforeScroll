import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import '../models/quiz_type.dart';
import 'smart_quiz_models.dart';
import 'smart_quiz_preview_cache_service.dart';

String _canonicalFormulaExpressionValue(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  return (_extractEmbeddedFormulaExpression(trimmed) ?? trimmed).trim();
}

String? _extractEmbeddedFormulaExpression(String text) {
  final cleaned = text.trim();
  if (cleaned.isEmpty) {
    return null;
  }
  final patterns = <RegExp>[
    RegExp(
      r'^(?:the\s+)?formula\s+for\s+.{2,80}?\s+(?:is|can be written as|is given by)\s+(.+)$',
      caseSensitive: false,
    ),
    RegExp(
      r'^.{2,80}?\s+(?:formula|equation|expression)\s*[:\-]\s*(.+)$',
      caseSensitive: false,
    ),
    RegExp(
      r'^.{2,80}?\s+(?:is calculated by|can be calculated by|is calculated using|is given by|can be found using)\s+(.+)$',
      caseSensitive: false,
    ),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(cleaned);
    if (match == null) {
      continue;
    }
    final candidate = (match.group(1) ?? '').trim();
    if (_looksLikeCanonicalFormulaShape(candidate)) {
      return candidate;
    }
  }
  return null;
}

bool _looksLikeCanonicalFormulaShape(String text) {
  final cleaned = text.trim();
  if (cleaned.length < 3 || cleaned.endsWith('?')) {
    return false;
  }
  final hasEquals = cleaned.contains('=');
  final hasFunction = RegExp(
    r'\b(?:sin|cos|tan|log|ln|sqrt)\b',
    caseSensitive: false,
  ).hasMatch(cleaned);
  final hasMathOperator =
      RegExp(r'[+*/^()]').hasMatch(cleaned) ||
      RegExp('[\\u00B1\\u221A]').hasMatch(cleaned);
  if (!(hasEquals || hasFunction || hasMathOperator)) {
    return false;
  }
  return RegExp(r'[A-Za-z]').hasMatch(cleaned) &&
      (RegExp(r'\d').hasMatch(cleaned) || hasEquals || hasFunction);
}

bool _looksLikeExplanatoryTextShape(String text) {
  final cleaned = text.trim();
  if (cleaned.length < 6) {
    return false;
  }
  final words = cleaned
      .split(RegExp(r'\s+'))
      .where((value) => value.trim().isNotEmpty)
      .toList(growable: false);
  if (words.length < 3) {
    return false;
  }
  if (RegExp(
    r'^(?:process of|act of|study of|movement of|response to|use of|function of|purpose of|role of|type of|kind of|ability to|way of|method of|series of|group of|set of|means to|used to)\b',
    caseSensitive: false,
  ).hasMatch(cleaned)) {
    return true;
  }
  final functionWordCount = RegExp(
    r'\b(?:the|a|an|to|of|for|with|by|in|on|at|from|into|through|between|during|because|when|where|which|that|who|as|and|or)\b',
    caseSensitive: false,
  ).allMatches(cleaned).length;
  final verbLikeCount = RegExp(
    r'\b(?:is|are|was|were|be|being|means|refers|contains|includes|helps|allows|enables|causes|results|leads|uses|functions|serves|consists|creates|turns|carries|stores|produces|moves|surrounds|affects|disrupts|connects|forwards|gets|shares|interprets|responds|communicated|carried|surrounding|turning|sharing|using|called|known|defined)\b',
    caseSensitive: false,
  ).allMatches(cleaned).length;
  final participleCount = RegExp(
    r'\b[A-Za-z]{4,}(?:ing|ed)\b',
    caseSensitive: false,
  ).allMatches(cleaned).length;
  final clauseSignalCount = RegExp(
    r'[,:;.]|\b(?:because|therefore|thus|for example|such as|including|whereas|unlike)\b',
    caseSensitive: false,
  ).allMatches(cleaned).length;
  return (functionWordCount >= 2 &&
          (verbLikeCount >= 1 || participleCount >= 1)) ||
      (functionWordCount >= 1 && clauseSignalCount >= 1 && words.length >= 4) ||
      (participleCount >= 1 && words.length >= 3);
}

String _specializedParserRoleForItem(ParsedContentItem item) {
  final relationshipKind =
      ((item.metadata['relationship_kind'] as String?) ?? '').trim();
  final definitionPattern =
      ((item.metadata['definition_pattern'] as String?) ?? '').trim();
  final groupKind = ((item.metadata['group_kind'] as String?) ?? '').trim();
  if (item.metadata['variable_meaning'] == true ||
      ((item.metadata['variable_symbol'] as String?) ?? '').trim().isNotEmpty) {
    return 'variable_meaning_parser';
  }
  if (((item.metadata['formula_expression'] as String?) ?? '')
          .trim()
          .isNotEmpty ||
      relationshipKind == 'formula_explanation') {
    return 'formula_explanation_parser';
  }
  if (item.type == ParsedContentType.questionAnswer) {
    return 'question_answer_parser';
  }
  if (item.type == ParsedContentType.exampleBased) {
    return 'example_concept_parser';
  }
  if (item.type == ParsedContentType.compareContrast ||
      relationshipKind == 'compare_contrast') {
    return 'compare_contrast_parser';
  }
  if (relationshipKind == 'cause_effect') {
    return 'cause_effect_parser';
  }
  if (relationshipKind == 'function_purpose') {
    return 'function_purpose_parser';
  }
  if (groupKind == 'process_sequence' ||
      item.metadata['sequence_signal'] == true) {
    return 'process_steps_parser';
  }
  if (groupKind.isNotEmpty) {
    return 'category_items_parser';
  }
  if (definitionPattern.contains('acronym')) {
    return 'acronym_parser';
  }
  if (definitionPattern.isNotEmpty ||
      item.isStructuredDefinition ||
      item.type == ParsedContentType.bulletTermDefinition) {
    return 'term_definition_parser';
  }
  return switch (item.type) {
    ParsedContentType.factualStatement => 'statement_fact_parser',
    ParsedContentType.groupedHeading ||
    ParsedContentType.groupedItem ||
    ParsedContentType.enumerationItem => 'category_items_parser',
    ParsedContentType.unknown => 'unknown_parser',
    _ => '${item.type.id}_parser',
  };
}

String _specializedParserRoleForRecord(StructuredQuizRecord record) {
  return switch (record.type) {
    StructuredRecordType.termDefinition => 'term_definition_parser',
    StructuredRecordType.conceptExplanation => 'concept_explanation_parser',
    StructuredRecordType.formulaExplanation => 'formula_explanation_parser',
    StructuredRecordType.variableMeaning => 'variable_meaning_parser',
    StructuredRecordType.theoremRuleStatement => 'theorem_rule_parser',
    StructuredRecordType.questionAnswer => 'question_answer_parser',
    StructuredRecordType.statementFact => 'statement_fact_parser',
    StructuredRecordType.categoryItems => 'category_items_parser',
    StructuredRecordType.processSteps => 'process_steps_parser',
    StructuredRecordType.functionPurpose => 'function_purpose_parser',
    StructuredRecordType.compareContrast => 'compare_contrast_parser',
    StructuredRecordType.causeEffect => 'cause_effect_parser',
    StructuredRecordType.acronymMeaning => 'acronym_parser',
    StructuredRecordType.exampleConcept => 'example_concept_parser',
    StructuredRecordType.truthStatement => 'truth_statement_parser',
    StructuredRecordType.promptKeyPoints => 'prompt_keypoints_parser',
    StructuredRecordType.matchingPairs => 'matching_pairs_parser',
  };
}

bool _isMeaningBearingRecordType(StructuredRecordType type) {
  return switch (type) {
    StructuredRecordType.termDefinition ||
    StructuredRecordType.conceptExplanation ||
    StructuredRecordType.formulaExplanation ||
    StructuredRecordType.variableMeaning ||
    StructuredRecordType.theoremRuleStatement ||
    StructuredRecordType.questionAnswer ||
    StructuredRecordType.functionPurpose ||
    StructuredRecordType.acronymMeaning ||
    StructuredRecordType.exampleConcept => true,
    _ => false,
  };
}

bool _isSubjectSensitiveRecordType(StructuredRecordType type) {
  return switch (type) {
    StructuredRecordType.formulaExplanation ||
    StructuredRecordType.variableMeaning ||
    StructuredRecordType.theoremRuleStatement ||
    StructuredRecordType.processSteps => true,
    _ => false,
  };
}

bool _isConflictShadowAuxiliaryRecordType(StructuredRecordType type) {
  return switch (type) {
    StructuredRecordType.truthStatement ||
    StructuredRecordType.promptKeyPoints => true,
    _ => false,
  };
}

String _recordSemanticAnchor(StructuredQuizRecord record) {
  String normalize(String value) {
    var cleaned = value.trim();
    if (cleaned.isEmpty) {
      return '';
    }
    cleaned = cleaned
        .replaceFirst(RegExp(r'^explain\s+', caseSensitive: false), '')
        .replaceFirst(
          RegExp(r'^(?:what is|define)\s+', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'["“”]'), '')
        .replaceAll(RegExp(r'[:?]+$'), '')
        .trim();
    return cleaned.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  final prompt = '${record.fields['prompt'] ?? ''}'.trim();
  final promptQuotedMatch = RegExp(r'"([^"]+)"').firstMatch(prompt);
  final titleQuotedMatch = RegExp(r'"([^"]+)"').firstMatch(record.title);
  final candidates = <String>[
    '${record.fields['primary_term'] ?? ''}',
    '${record.fields['term'] ?? ''}',
    '${record.fields['concept'] ?? ''}',
    '${record.fields['variable_symbol'] ?? ''}',
    '${record.fields['variable'] ?? ''}',
    '${record.fields['acronym'] ?? ''}',
    '${record.fields['theorem'] ?? ''}',
    promptQuotedMatch?.group(1) ?? '',
    titleQuotedMatch?.group(1) ?? '',
    record.title,
  ];
  for (final candidate in candidates) {
    final normalized = normalize(candidate);
    if (normalized.isNotEmpty) {
      return normalized;
    }
  }
  return '';
}

String _candidateRecordTypeId(SmartQuizCandidate candidate) {
  return '${candidate.traceability.metadata['record_type'] ?? candidate.metadata['record_type'] ?? ''}'
      .trim();
}

String _candidateRecordId(SmartQuizCandidate candidate) {
  return '${candidate.traceability.metadata['record_id'] ?? candidate.metadata['record_id'] ?? ''}'
      .trim();
}

bool _looksLikeWeakKeywordBag(String text) {
  final cleaned = text.trim();
  if (cleaned.length < 6 || cleaned.contains('\n')) {
    return false;
  }
  if (_looksLikeExplanatoryTextShape(cleaned)) {
    return false;
  }
  final words = cleaned
      .split(RegExp(r'\s+'))
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .toList(growable: false);
  if (words.length < 3 || words.length > 10) {
    return false;
  }
  final lexicalOnly = words.every(
    (word) =>
        RegExp(r'^[A-Za-z]{3,}$').hasMatch(word) &&
        !RegExp(
          r'^(?:the|a|an|of|for|with|by|in|on|to|from|that|which|because|therefore|thus|when|where|while|during|between|through|into)$',
          caseSensitive: false,
        ).hasMatch(word),
  );
  final punctuationCount = RegExp(r'[,:;=()]').allMatches(cleaned).length;
  return lexicalOnly && punctuationCount == 0;
}

double _safeNumericValue(Object? raw, {double fallback = 0.0}) {
  if (raw is num) {
    return raw.toDouble();
  }
  return double.tryParse('$raw') ?? fallback;
}

double _recordSentenceLogicScore(StructuredQuizRecord record) {
  if (record.type == StructuredRecordType.categoryItems ||
      record.type == StructuredRecordType.processSteps ||
      record.type == StructuredRecordType.matchingPairs) {
    return 0.88;
  }
  if (record.type == StructuredRecordType.truthStatement) {
    return 0.76;
  }
  if (record.type == StructuredRecordType.promptKeyPoints) {
    return 0.72;
  }
  var score = 0.34;
  final relationshipKind =
      '${record.fields['relationship_kind'] ?? record.metadata['relationship_kind'] ?? record.sourceTrace?.metadata['relationship_kind'] ?? ''}'
          .trim();
  final definitionPattern =
      '${record.fields['definition_pattern'] ?? record.metadata['definition_pattern'] ?? record.sourceTrace?.metadata['definition_pattern'] ?? ''}'
          .trim();
  final parserType =
      '${record.metadata['record_builder_parser_id'] ?? record.sourceTrace?.metadata['record_builder_parser_id'] ?? record.sourceTrace?.parserType ?? ''}'
          .trim();
  if (definitionPattern.isNotEmpty) {
    score += 0.24;
  }
  if (relationshipKind.isNotEmpty && relationshipKind != 'general_fact') {
    score += 0.18;
  }
  if (parserType.contains('formula') ||
      parserType.contains('variable') ||
      parserType.contains('question_answer') ||
      parserType.contains('compare_contrast') ||
      parserType.contains('cause_effect') ||
      parserType.contains('function_purpose') ||
      parserType.contains('acronym') ||
      parserType.contains('theorem_rule')) {
    score += 0.12;
  }
  if (_looksLikeExplanatoryTextShape(record.content)) {
    score += 0.12;
  }
  if (record.type == StructuredRecordType.formulaExplanation &&
      _looksLikeCanonicalFormulaShape(
        _canonicalFormulaExpressionValue(
          '${record.fields['formula_expression'] ?? record.fields['formula'] ?? record.content}',
        ),
      )) {
    score += 0.16;
  }
  if (record.type == StructuredRecordType.theoremRuleStatement &&
      RegExp(
        r'\b(?:theorem|law|principle|property|rule)\b',
        caseSensitive: false,
      ).hasMatch('${record.title} ${record.content}')) {
    score += 0.14;
  }
  if (record.type == StructuredRecordType.variableMeaning &&
      '${record.fields['meaning'] ?? record.content}'.trim().isNotEmpty) {
    score += 0.12;
  }
  if (_looksLikeWeakKeywordBag(record.content)) {
    score -= 0.34;
  }
  return score.clamp(0.0, 1.0);
}

double _recordStructuralRelationshipScore(StructuredQuizRecord record) {
  if (record.type == StructuredRecordType.categoryItems ||
      record.type == StructuredRecordType.processSteps ||
      record.type == StructuredRecordType.matchingPairs) {
    final itemValues = record.fields['items'] is List
        ? (record.fields['items'] as List)
              .map((value) => '$value'.trim())
              .where((value) => value.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final stepValues = record.fields['steps'] is List
        ? (record.fields['steps'] as List)
              .map((value) => '$value'.trim())
              .where((value) => value.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final memberCount = record.type == StructuredRecordType.matchingPairs
        ? (record.fields['pairs'] is List
              ? (record.fields['pairs'] as List).length
              : 0)
        : itemValues.isNotEmpty
        ? itemValues.length
        : stepValues.length;
    return memberCount >= 3
        ? 0.94
        : memberCount >= 2
        ? 0.82
        : 0.48;
  }
  final sourceTrace = record.sourceTrace;
  var score = 0.24;
  if (sourceTrace != null) {
    score += 0.16;
    if (sourceTrace.startLineIndex <= sourceTrace.endLineIndex) {
      score += 0.08;
    }
    if ((sourceTrace.endLineIndex - sourceTrace.startLineIndex) >= 1) {
      score += 0.1;
    }
    if (sourceTrace.blockIndex != null) {
      score += 0.08;
    }
    if (sourceTrace.sourceItemIds.isNotEmpty) {
      score += 0.1;
    }
  }
  if ((record.topicId ?? '').trim().isNotEmpty) {
    score += 0.12;
  }
  if ((record.sectionId ?? '').trim().isNotEmpty) {
    score += 0.12;
  }
  if ((record.groupId ?? '').trim().isNotEmpty) {
    score += 0.06;
  }
  if (record.coverageTags.contains('multi_line') ||
      record.metadata['multi_line'] == true ||
      sourceTrace?.metadata['multi_line'] == true) {
    score += 0.08;
  }
  final headingStrength = _safeNumericValue(
    record.metadata['heading_strength'] ??
        sourceTrace?.metadata['heading_strength'],
  );
  final ownerScore = _safeNumericValue(
    record.metadata['heading_owner_score'] ??
        record.metadata['section_continuity_score'] ??
        sourceTrace?.metadata['heading_owner_score'],
  );
  score += math.min(0.1, headingStrength * 0.12);
  score += math.min(0.1, ownerScore * 0.14);
  return score.clamp(0.0, 1.0);
}

double _recordSourceTraceabilityScore(StructuredQuizRecord record) {
  final sourceTrace = record.sourceTrace;
  if (sourceTrace == null) {
    return 0.0;
  }
  var score = 0.18;
  if (sourceTrace.sourceRaw.trim().isNotEmpty) {
    score += 0.24;
  }
  if (sourceTrace.parserType.trim().isNotEmpty) {
    score += 0.2;
  }
  if (sourceTrace.sourceItemIds.isNotEmpty) {
    score += 0.16;
  }
  if (sourceTrace.startLineIndex <= sourceTrace.endLineIndex) {
    score += 0.08;
  }
  if (record.sourceIndex >= sourceTrace.startLineIndex &&
      record.sourceIndex <= sourceTrace.endLineIndex) {
    score += 0.06;
  }
  if (sourceTrace.blockIndex != null) {
    score += 0.08;
  }
  if ((sourceTrace.topicId ?? '').trim().isNotEmpty ||
      (record.topicId ?? '').trim().isNotEmpty) {
    score += 0.08;
  }
  if ((sourceTrace.sectionId ?? '').trim().isNotEmpty ||
      (record.sectionId ?? '').trim().isNotEmpty) {
    score += 0.08;
  }
  return score.clamp(0.0, 1.0);
}

bool _recordNeedsDefinitionEvidence(StructuredQuizRecord record) {
  return switch (record.type) {
    StructuredRecordType.termDefinition ||
    StructuredRecordType.conceptExplanation ||
    StructuredRecordType.functionPurpose ||
    StructuredRecordType.acronymMeaning => true,
    _ => false,
  };
}

double _recordDefinitionEvidenceScore(StructuredQuizRecord record) {
  final sentenceLogic = _safeNumericValue(
    record.metadata['sentence_logic_score'],
    fallback: _recordSentenceLogicScore(record),
  );
  final structural = _safeNumericValue(
    record.metadata['structural_relationship_score'],
    fallback: _recordStructuralRelationshipScore(record),
  );
  final traceability = _safeNumericValue(
    record.metadata['source_traceability_score'],
    fallback: _recordSourceTraceabilityScore(record),
  );
  var score =
      (sentenceLogic * 0.46) +
      (structural * 0.32) +
      (traceability * 0.14) +
      (((record.topicId ?? '').trim().isNotEmpty &&
              (record.sectionId ?? '').trim().isNotEmpty)
          ? 0.08
          : 0.0);
  final relationshipKind =
      '${record.fields['relationship_kind'] ?? record.metadata['relationship_kind'] ?? ''}'
          .trim();
  final definitionPattern =
      '${record.fields['definition_pattern'] ?? record.metadata['definition_pattern'] ?? ''}'
          .trim();
  if (definitionPattern.isNotEmpty) {
    score += 0.08;
  }
  if (relationshipKind == 'function_purpose' ||
      relationshipKind == 'compare_contrast' ||
      relationshipKind == 'cause_effect') {
    score += 0.04;
  }
  if (_looksLikeWeakKeywordBag(record.content)) {
    score -= 0.24;
  }
  if (_looksLikeCanonicalFormulaShape(
        _canonicalFormulaExpressionValue(record.content),
      ) &&
      record.type != StructuredRecordType.formulaExplanation &&
      record.type != StructuredRecordType.variableMeaning) {
    score -= 0.18;
  }
  return score.clamp(0.0, 1.0);
}

double _recordAmbiguityPenalty(StructuredQuizRecord record) {
  var penalty = 0.0;
  final competingCount = _safeNumericValue(
    record.metadata['competing_record_count'],
  );
  if (competingCount > 1) {
    penalty += math.min(0.12, (competingCount - 1) * 0.03);
  }
  if (_looksLikeWeakKeywordBag(record.content)) {
    penalty += 0.18;
  }
  if (record.title.trim().isEmpty || record.content.trim().isEmpty) {
    penalty += 0.2;
  }
  return penalty.clamp(0.0, 1.0);
}

double _minimumTraceabilityScoreForRecord(StructuredQuizRecord record) {
  if (record.type == StructuredRecordType.categoryItems ||
      record.type == StructuredRecordType.processSteps ||
      record.type == StructuredRecordType.matchingPairs) {
    return 0.58;
  }
  if (_isSubjectSensitiveRecordType(record.type)) {
    return 0.7;
  }
  return 0.64;
}

String _recordQualityBucket(double score) {
  if (score >= 0.88) {
    return 'high';
  }
  if (score >= 0.68) {
    return 'medium';
  }
  return 'low';
}

Map<String, Object?> _recordEvidenceMetadata(StructuredQuizRecord record) {
  final sentenceLogic = _recordSentenceLogicScore(record);
  final structural = _recordStructuralRelationshipScore(record);
  final traceability = _recordSourceTraceabilityScore(record);
  final definitionEvidence = _recordDefinitionEvidenceScore(record);
  final ambiguityPenalty = _recordAmbiguityPenalty(record);
  final trace = record.sourceTrace;
  final sourceLineCount = trace == null
      ? 1
      : (trace.endLineIndex - trace.startLineIndex + 1).clamp(1, 9999);
  final effectiveScore = _recordNeedsDefinitionEvidence(record)
      ? ((definitionEvidence * 0.56) +
                (traceability * 0.22) +
                (structural * 0.14) +
                (sentenceLogic * 0.08)) -
            (ambiguityPenalty * 0.2)
      : ((sentenceLogic * 0.28) +
                (structural * 0.24) +
                (traceability * 0.24) +
                (record.confidence * 0.24)) -
            (ambiguityPenalty * 0.15);
  final normalizedScore = effectiveScore.clamp(0.0, 1.0);
  return <String, Object?>{
    'sentence_logic_score': sentenceLogic,
    'structural_relationship_score': structural,
    'source_traceability_score': traceability,
    'definition_evidence_score': definitionEvidence,
    'ambiguity_penalty': ambiguityPenalty,
    'record_effective_evidence_score': normalizedScore,
    'record_quality_bucket': _recordQualityBucket(normalizedScore),
    'traceable_source_ready':
        traceability >= _minimumTraceabilityScoreForRecord(record),
    'source_line_count': sourceLineCount,
    if (trace?.blockIndex != null) 'source_block_index': trace!.blockIndex,
  };
}

class SmartQuizGenerationConfig {
  const SmartQuizGenerationConfig({
    required this.noteId,
    required this.sourceText,
    required this.targetCount,
    required this.quizTypes,
    required this.perTypeTargetCounts,
    required this.difficulty,
    required this.sourceFile,
    this.preserveSourceWording = false,
  });

  final int noteId;
  final String sourceText;
  final int targetCount;
  final Set<QuizType> quizTypes;
  final Map<QuizType, int> perTypeTargetCounts;
  final String difficulty;
  final String? sourceFile;
  final bool preserveSourceWording;
}

class SmartQuizEngine {
  static const String _fingerprintVersion = 'smart-quiz-v6';

  SmartQuizEngine()
    : _normalizer = const _TextNormalizer(),
      _parser = const _ContentParser(),
      _ownershipResolver = const _SectionOwnershipResolver(),
      _secondaryPass = const _SecondaryContentPass(),
      _grouper = const _ContextGrouper(),
      _recordBuilder = const _StructuredRecordBuilder(),
      _subjectModeDetector = const _SubjectModeDetector(),
      _recordRepairPass = const _RecordRepairPass(),
      _conflictResolver = const _ConflictResolver(),
      _recordSafetyRanker = const _RecordSafetyRanker(),
      _coverageAnalyzer = const _CoverageAnalyzer(),
      _phraseVariation = const _PhraseVariationLayer(),
      _validator = const _QuizValidator();

  final _TextNormalizer _normalizer;
  final _ContentParser _parser;
  final _SectionOwnershipResolver _ownershipResolver;
  final _SecondaryContentPass _secondaryPass;
  final _ContextGrouper _grouper;
  final _StructuredRecordBuilder _recordBuilder;
  final _SubjectModeDetector _subjectModeDetector;
  final _RecordRepairPass _recordRepairPass;
  final _ConflictResolver _conflictResolver;
  final _RecordSafetyRanker _recordSafetyRanker;
  final _CoverageAnalyzer _coverageAnalyzer;
  final _PhraseVariationLayer _phraseVariation;
  final _QuizValidator _validator;

  Future<SmartQuizPreview> buildPreview({
    required String sourceText,
    required Set<QuizType> quizTypes,
    required int targetCount,
    required String difficulty,
    bool preserveSourceWording = false,
    bool forceRefresh = false,
  }) async {
    final fingerprint = _fingerprint(
      sourceText,
      preserveSourceWording: preserveSourceWording,
    );
    if (!forceRefresh) {
      final cached = await SmartQuizPreviewCacheService.read(fingerprint);
      if (cached != null && cached.records.isNotEmpty) {
        return cached.copyWith(
          estimatedQuestionCount: _estimateQuestionCountFromRecords(
            records: cached.records,
            quizTypes: quizTypes,
            targetCount: targetCount,
            difficulty: difficulty,
          ),
          averageConfidence: _averageRecordConfidence(cached.records),
          metadata: {
            ...cached.metadata,
            'difficulty': difficulty,
            'quiz_type_ids': quizTypes.map((type) => type.id).toList(),
          },
        );
      }
    }

    SmartQuizPreview preview;
    try {
      final rawPreview =
          await compute<Map<String, Object?>, Map<String, Object?>>(
            _buildPreviewOnWorker,
            <String, Object?>{
              'source_text': sourceText,
              'quiz_type_ids': quizTypes
                  .map((type) => type.id)
                  .toList(growable: false),
              'target_count': targetCount,
              'difficulty': difficulty,
              'preserve_source_wording': preserveSourceWording,
            },
          );
      preview = SmartQuizPreview.fromMap(rawPreview);
    } catch (_) {
      preview = buildPreviewSync(
        sourceText: sourceText,
        quizTypes: quizTypes,
        targetCount: targetCount,
        difficulty: difficulty,
        preserveSourceWording: preserveSourceWording,
      );
    }
    await SmartQuizPreviewCacheService.write(preview);
    return preview;
  }

  SmartQuizPreview buildPreviewSync({
    required String sourceText,
    required Set<QuizType> quizTypes,
    required int targetCount,
    required String difficulty,
    bool preserveSourceWording = false,
  }) {
    final fingerprint = _fingerprint(
      sourceText,
      preserveSourceWording: preserveSourceWording,
    );
    final pipeline = _runPreviewPipeline(
      sourceText: sourceText,
      preserveSourceWording: preserveSourceWording,
    );
    final preview = SmartQuizPreview(
      fingerprint: fingerprint,
      rawText: sourceText,
      normalizedText: pipeline.normalized.normalizedText,
      items: pipeline.items,
      groups: pipeline.groups,
      records: pipeline.records,
      coverage: pipeline.coverage,
      diagnostics: pipeline.diagnostics,
      estimatedQuestionCount: _estimateQuestionCountFromRecords(
        records: pipeline.records,
        quizTypes: quizTypes,
        targetCount: targetCount,
        difficulty: difficulty,
      ),
      averageConfidence: _averageRecordConfidence(pipeline.records),
      metadata: {
        'difficulty': difficulty,
        'quiz_type_ids': quizTypes.map((type) => type.id).toList(),
        'preserve_source_wording': preserveSourceWording,
        'line_count': pipeline.normalized.lines.length,
        'record_count': pipeline.records.length,
        'coverage_ratio': pipeline.coverage.coverageRatio,
        'parsed_line_count': pipeline.coverage.parsedLineCount,
        'grouped_line_count': pipeline.coverage.groupedLineCount,
        'skipped_line_count': pipeline.coverage.skippedLineCount,
        'low_confidence_line_count': pipeline.coverage.lowConfidenceLineCount,
        'record_type_counts': pipeline.coverage.recordTypeCounts,
        'uncovered_useful_candidate_count':
            pipeline.coverage.uncoveredUsefulCandidateCount,
        'subject_mode': pipeline.subjectMode.id,
        'diagnostics': pipeline.diagnostics.toMap(),
      },
    );
    return preview;
  }

  SmartQuizGenerationResult generate({
    required SmartQuizPreview preview,
    required SmartQuizGenerationConfig config,
  }) {
    final subjectMode =
        preview.diagnostics.subjectMode != SmartQuizSubjectMode.generalStudy
        ? preview.diagnostics.subjectMode
        : SmartQuizSubjectModeX.fromId(
            (preview.metadata['subject_mode'] as String?) ?? '',
          );
    final records = preview.records.isNotEmpty
        ? preview.records
        : _runStructuredRecordRefinement(
            records: _recordBuilder.build(
              items: preview.items,
              groups: preview.groups,
            ),
            subjectMode: subjectMode,
          ).records;
    final activeRecords = _prioritizeRecordsForGeneration(
      records.where((record) => record.isEnabled).toList(growable: false),
      subjectMode: subjectMode,
    );
    final structured = _recordBuilder.materialize(activeRecords);
    final activeGroups = structured.groups;
    final activeItems = structured.items;

    final profile = _buildProfile(
      items: activeItems,
      groups: activeGroups,
      difficulty: config.difficulty,
      preserveSourceWording: config.preserveSourceWording,
      subjectMode: subjectMode,
    );
    final distractorBuilder = _DistractorBuilder(
      items: activeItems,
      fingerprint: preview.fingerprint,
    );
    final typeTargets = _resolveTargets(config);
    final candidates = <SmartQuizCandidate>[];
    final warnings = <String>[];
    var discardedCount = 0;
    var usedFallbackCount = 0;

    void addCandidate(
      SmartQuizCandidate? candidate, {
      required ParsedContentItem source,
      required String context,
      required QuizType requestedType,
    }) {
      final validation = candidate == null
          ? const SmartQuizValidationResult(
              isValid: false,
              errors: <String>['Candidate generation returned no safe output.'],
            )
          : _validator.validate(
              candidate,
              existing: candidates,
              profile: profile,
            );
      if (validation.isValid) {
        candidates.add(candidate!);
        return;
      }

      final fallback = _buildFallbackCandidate(
        item: source,
        requestedType: requestedType,
        config: config,
        profile: profile,
      );
      final fallbackValidation = fallback == null
          ? const SmartQuizValidationResult(
              isValid: false,
              errors: <String>['Candidate generation returned no safe output.'],
            )
          : _validator.validate(
              fallback,
              existing: candidates,
              profile: profile,
            );
      final fallbackMatchesRequestedType =
          fallback?.questionTypeId == requestedType.id;
      final allowCrossTypeFallback = config.perTypeTargetCounts.isEmpty;
      final allowSafeAlternateFallback =
          fallback != null &&
          !fallbackMatchesRequestedType &&
          fallback.metadata['exact_fallback'] == true &&
          (requestedType == QuizType.identification ||
              requestedType == QuizType.multipleChoice);
      if (fallback != null &&
          (fallbackMatchesRequestedType ||
              allowCrossTypeFallback ||
              allowSafeAlternateFallback) &&
          fallbackValidation.isValid) {
        candidates.add(fallback);
        usedFallbackCount += 1;
        warnings.add(
          allowSafeAlternateFallback
              ? '$context switched to a safe exact-mode ${fallback.questionTypeId} item for source line ${source.sourceIndex + 1}.'
              : '$context fell back to exact recall for source line ${source.sourceIndex + 1}.',
        );
        return;
      }
      discardedCount += 1;
      warnings.addAll(validation.errors);
    }

    final orderedItems = _prioritizeItemsForGeneration(activeItems);

    for (final type in _questionTypeOrder(typeTargets.keys.toList())) {
      final target = typeTargets[type] ?? 0;
      if (target <= 0) {
        continue;
      }
      if (type == QuizType.matching) {
        final matching = _buildMatchingCandidates(
          groups: activeGroups,
          items: orderedItems,
          config: config,
        );
        for (final candidate in matching) {
          final source = orderedItems.firstWhere(
            (item) => item.id == candidate.traceability.parsedItemId,
            orElse: () => orderedItems.first,
          );
          addCandidate(
            candidate,
            source: source,
            context: 'Matching generation',
            requestedType: type,
          );
          if (_countByType(candidates, type.id) >= target) {
            break;
          }
        }
        continue;
      }
      if (type == QuizType.multipleResponse) {
        final multipleResponse = _buildMultipleResponseCandidates(
          groups: activeGroups,
          items: orderedItems,
          config: config,
        );
        for (final candidate in multipleResponse) {
          final source = orderedItems.firstWhere(
            (item) => item.id == candidate.traceability.parsedItemId,
            orElse: () => orderedItems.first,
          );
          addCandidate(
            candidate,
            source: source,
            context: 'Multiple response generation',
            requestedType: type,
          );
          if (_countByType(candidates, type.id) >= target) {
            break;
          }
        }
        continue;
      }
      if (type == QuizType.trueFalse) {
        final trueFalse = _buildTrueFalseCandidates(
          items: orderedItems,
          groups: activeGroups,
          config: config,
          targetCount: target,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
        for (final candidate in trueFalse) {
          final source = orderedItems.firstWhere(
            (item) => item.id == candidate.traceability.parsedItemId,
            orElse: () => orderedItems.first,
          );
          addCandidate(
            candidate,
            source: source,
            context: 'True/False generation',
            requestedType: type,
          );
          if (_countByType(candidates, type.id) >= target) {
            break;
          }
        }
        continue;
      }

      for (final item in orderedItems) {
        if (_countByType(candidates, type.id) >= target) {
          break;
        }
        final group = item.groupId == null
            ? null
            : activeGroups.firstWhereOrNull(
                (candidate) => candidate.id == item.groupId,
              );
        if (!_supportsQuizTypeForSource(
          item: item,
          group: group,
          requestedType: type,
        )) {
          continue;
        }
        final candidate = _buildCandidateForItem(
          item: item,
          group: group,
          questionType: type,
          config: config,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
        addCandidate(
          candidate,
          source: item,
          context: '${type.label} generation',
          requestedType: type,
        );
      }
    }

    final ranked = candidates.toList()
      ..sort((left, right) {
        final selectionScore = _candidateSelectionScore(
          right,
          subjectMode: subjectMode,
        ).compareTo(_candidateSelectionScore(left, subjectMode: subjectMode));
        if (selectionScore != 0) {
          return selectionScore;
        }
        final priority = _candidateRankingPriority(
          right,
          subjectMode: subjectMode,
        ).compareTo(_candidateRankingPriority(left, subjectMode: subjectMode));
        if (priority != 0) {
          return priority;
        }
        final confidence = right.confidence.compareTo(left.confidence);
        if (confidence != 0) {
          return confidence;
        }
        return left.traceability.sourceIndex.compareTo(
          right.traceability.sourceIndex,
        );
      });
    final finalCandidates = config.perTypeTargetCounts.isEmpty
        ? _selectTopCandidatesWithTrueFalseBalance(
            ranked,
            targetCount: config.targetCount,
            quizTypes: config.quizTypes,
            subjectMode: subjectMode,
          )
        : _selectCandidatesForRequestedCounts(
            ranked,
            targets: typeTargets,
            subjectMode: subjectMode,
          );

    return SmartQuizGenerationResult(
      preview: preview.copyWith(
        records: records,
        estimatedQuestionCount: _estimateQuestionCountFromRecords(
          records: activeRecords,
          quizTypes: config.quizTypes,
          targetCount: config.targetCount,
          difficulty: config.difficulty,
        ),
        averageConfidence: _averageRecordConfidence(activeRecords),
      ),
      candidates: finalCandidates,
      discardedCount: discardedCount,
      validationWarnings: warnings,
      usedFallbackCount: usedFallbackCount,
    );
  }

  List<QuestionModel> toQuestionModels({
    required SmartQuizGenerationResult result,
    required int noteId,
    required String difficulty,
    required String? sourceFile,
  }) {
    return result.candidates
        .map(
          (candidate) => QuestionModel(
            noteId: noteId,
            question: candidate.question,
            options: candidate.options,
            correctIndex: candidate.correctIndex,
            difficulty: difficulty,
            sourceFile: sourceFile,
            traceability: candidate.traceability,
            questionTypeId: candidate.questionTypeId,
            answerPayload: candidate.answerPayload.isEmpty
                ? null
                : candidate.answerPayload,
          ),
        )
        .toList(growable: false);
  }

  SmartQuizCandidate? _buildCandidateForItem({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    if (item.confidence < 0.32) {
      return null;
    }
    if (item.confidence < 0.54 &&
        !profile.exactMode &&
        questionType != QuizType.fillInTheBlanks &&
        questionType != QuizType.identification) {
      return null;
    }

    switch (item.type) {
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
      case ParsedContentType.questionAnswer:
        return _buildDefinitionCandidate(
          item: item,
          group: group,
          questionType: questionType,
          config: config,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
      case ParsedContentType.groupedItem:
      case ParsedContentType.enumerationItem:
        return _buildGroupedItemCandidate(
          item: item,
          group: group,
          questionType: questionType,
          config: config,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
      case ParsedContentType.factualStatement:
        return _buildFactualCandidate(
          item: item,
          group: group,
          questionType: questionType,
          config: config,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
      case ParsedContentType.compareContrast:
        return _buildCompareCandidate(
          item: item,
          group: group,
          questionType: questionType,
          config: config,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
      case ParsedContentType.exampleBased:
        return _buildExampleCandidate(
          item: item,
          group: group,
          questionType: questionType,
          config: config,
          profile: profile,
          distractorBuilder: distractorBuilder,
        );
      case ParsedContentType.groupedHeading:
      case ParsedContentType.unknown:
        return null;
    }
  }

  SmartQuizCandidate? _buildDefinitionCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    final term = ((item.metadata['term'] as String?) ?? item.title).trim();
    final definition =
        ((item.metadata['definition'] as String?) ?? item.content).trim();
    if (term.isEmpty || definition.isEmpty) {
      return null;
    }
    if (_isFormulaRecordItem(item)) {
      return _buildFormulaCandidate(
        item: item,
        group: group,
        questionType: questionType,
        config: config,
        distractorBuilder: distractorBuilder,
      );
    }
    if (_isVariableMeaningRecordItem(item)) {
      return _buildVariableMeaningCandidate(
        item: item,
        group: group,
        questionType: questionType,
        config: config,
        distractorBuilder: distractorBuilder,
      );
    }
    final allowPhraseVariation =
        profile.allowPhraseVariation && !_isSubjectSensitiveItem(item);

    switch (questionType) {
      case QuizType.fillInTheBlanks:
        final masked = _maskFirstOccurrence(
          profile.exactMode ? item.raw : '$term - $definition',
          term,
        );
        if (masked == null) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Fill in the blank: $masked',
          options: <String>[term],
          answer: term,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [term],
            blankSource: masked,
          ),
          metadata: {'strategy': 'definition_fill_blank'},
        );
      case QuizType.identification:
        final options = distractorBuilder.buildTermOptions(
          answer: term,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        final prompt = config.difficulty == 'hard'
            ? 'Identify the term described by this meaning: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: allowPhraseVariation)}'
            : config.difficulty == 'medium'
            ? 'Which term refers to: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: allowPhraseVariation)}'
            : 'Which term means: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: allowPhraseVariation)}';
        return _candidate(
          item: item,
          question: prompt,
          options: options,
          answer: term,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'definition_recall'},
        );
      case QuizType.multipleChoice:
        final options = distractorBuilder.buildTermOptions(
          answer: term,
          source: item,
          group: group,
          difficulty: config.difficulty,
          includeFallback: true,
        );
        if (options.length < 4) {
          return null;
        }
        final prompt = config.difficulty == 'hard'
            ? 'Which concept matches this meaning: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: allowPhraseVariation)}'
            : config.difficulty == 'medium'
            ? 'Which term refers to: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: allowPhraseVariation)}'
            : 'Which term means: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: allowPhraseVariation)}';
        return _candidate(
          item: item,
          question: prompt,
          options: options,
          answer: term,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'definition_term_mcq'},
        );
      case QuizType.evaluation:
        if (item.confidence < 0.68 ||
            definition.split(RegExp(r'\s+')).length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Explain the meaning of "$term" in your own words.',
          options: <String>[definition],
          answer: definition,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _evaluationPayload(
            referenceAnswer: definition,
            keywords: _keywordList('$term $definition'),
          ),
          metadata: {'strategy': 'definition_evaluation'},
        );
      case QuizType.flashcard:
        final flashcardBack = _buildFlashcardBack(
          front: term,
          detail: definition,
        );
        return _candidate(
          item: item,
          question: 'Flashcard: $term',
          options: _flashcardSupportOptions(
            answer: flashcardBack,
            front: term,
            seed: '${item.id}:definition_flashcard',
          ),
          answer: flashcardBack,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: {
            'flashcard_front': term,
            'flashcard_back': flashcardBack,
            'flashcard_mode': 'term_definition',
          },
          metadata: {'strategy': 'definition_flashcard'},
        );
      case QuizType.trueFalse:
        if (!profile.allowTrueFalse) {
          return null;
        }
        final trueStatement = '$term means $definition';
        final falseVariant = distractorBuilder.safeFalseDefinitionVariant(
          source: item,
          group: group,
        );
        var statement = trueStatement;
        var answer = 'True';
        final trueFalseMetadata = <String, Object?>{
          'strategy': 'definition_true_false',
          'true_false_polarity': 'true',
        };
        final canUseFalse =
            falseVariant != null && _seedFrom('${item.id}:tf').isOdd;
        if (canUseFalse) {
          final falseStatement = '$term means ${falseVariant.statement}';
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: trueStatement,
            falseStatement: falseStatement,
            subjectSafe: falseVariant.subjectSafe,
          );
          if (assessment.isValid) {
            statement = falseStatement;
            answer = 'False';
            trueFalseMetadata.addAll(<String, Object?>{
              'true_false_polarity': 'false',
              'false_transformation': falseVariant.transformation,
              'false_quality_score': assessment.qualityScore,
              'false_source_overlap_score': assessment.overlapScore,
              'false_changed_token_count': assessment.changedTokenCount,
              'false_ambiguous': assessment.isAmbiguous,
              'false_natural': assessment.isNatural,
              'false_subject_safe': assessment.subjectSafe,
            });
          }
        }
        return _candidate(
          item: item,
          question: 'True or False: $statement',
          options: const ['True', 'False'],
          answer: answer,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: trueFalseMetadata,
        );
      case QuizType.multipleResponse:
      case QuizType.matching:
        return null;
    }
  }

  SmartQuizCandidate? _buildFormulaCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _DistractorBuilder distractorBuilder,
  }) {
    final concept = ((item.metadata['term'] as String?) ?? item.title).trim();
    final formula = _canonicalFormulaExpressionValue(
      ((item.metadata['formula_expression'] as String?) ??
              (item.metadata['definition'] as String?) ??
              item.content)
          .trim(),
    );
    if (concept.isEmpty || formula.isEmpty) {
      return null;
    }

    switch (questionType) {
      case QuizType.fillInTheBlanks:
        final blankSource = 'The formula for "$concept" is _____.';
        return _candidate(
          item: item,
          question: 'Fill in the blank: $blankSource',
          options: <String>[formula],
          answer: formula,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: _formulaAnswerVariants(formula),
            blankSource: blankSource,
          ),
          metadata: {'strategy': 'formula_fill_blank', 'exact_mode': true},
        );
      case QuizType.identification:
        final options = distractorBuilder.buildTermOptions(
          answer: concept,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Which concept matches this formula: $formula',
          options: options,
          answer: concept,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'formula_identification', 'exact_mode': true},
        );
      case QuizType.multipleChoice:
        final options = distractorBuilder.buildTermOptions(
          answer: concept,
          source: item,
          group: group,
          difficulty: config.difficulty,
          includeFallback: true,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Which concept matches this formula: $formula',
          options: options,
          answer: concept,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'formula_concept_mcq', 'exact_mode': true},
        );
      case QuizType.flashcard:
      case QuizType.evaluation:
      case QuizType.trueFalse:
      case QuizType.multipleResponse:
      case QuizType.matching:
        return null;
    }
  }

  SmartQuizCandidate? _buildVariableMeaningCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _DistractorBuilder distractorBuilder,
  }) {
    final symbol =
        ((item.metadata['variable_symbol'] as String?) ??
                (item.metadata['term'] as String?) ??
                item.title)
            .trim();
    final meaning =
        ((item.metadata['definition'] as String?) ??
                (item.metadata['meaning'] as String?) ??
                item.content)
            .trim();
    final formulaContext =
        ((item.metadata['formula_context'] as String?) ??
                (item.metadata['heading'] as String?) ??
                '')
            .trim();
    if (symbol.isEmpty || meaning.isEmpty) {
      return null;
    }

    switch (questionType) {
      case QuizType.fillInTheBlanks:
        final blankSource = formulaContext.isEmpty
            ? '$symbol represents _____.'
            : 'In "$formulaContext", $symbol represents _____.';
        return _candidate(
          item: item,
          question: 'Fill in the blank: $blankSource',
          options: <String>[meaning],
          answer: meaning,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [meaning],
            blankSource: blankSource,
          ),
          metadata: {
            'strategy': 'variable_meaning_fill_blank',
            'formula_context': formulaContext,
            'exact_mode': true,
          },
        );
      case QuizType.identification:
        final options = distractorBuilder.buildDefinitionOptions(
          answer: meaning,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: formulaContext.isEmpty
              ? 'What does "$symbol" represent?'
              : 'In "$formulaContext", what does "$symbol" represent?',
          options: options,
          answer: meaning,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {
            'strategy': 'variable_meaning_identification',
            'formula_context': formulaContext,
            'exact_mode': true,
          },
        );
      case QuizType.matching:
      case QuizType.multipleChoice:
      case QuizType.flashcard:
      case QuizType.evaluation:
      case QuizType.trueFalse:
      case QuizType.multipleResponse:
        return null;
    }
  }

  bool _isFormulaRecordItem(ParsedContentItem item) =>
      item.metadata['record_type'] ==
          StructuredRecordType.formulaExplanation.id ||
      (item.metadata['formula_expression'] as String?)?.trim().isNotEmpty ==
          true;

  bool _isVariableMeaningRecordItem(ParsedContentItem item) =>
      item.metadata['record_type'] == StructuredRecordType.variableMeaning.id ||
      item.metadata['variable_meaning'] == true;

  bool _isSubjectSensitiveItem(ParsedContentItem item) =>
      item.metadata['exact_mode_recommended'] == true ||
      ((item.metadata['subject_domain'] as String?) ?? '').trim() !=
          'general' ||
      ((item.metadata['units'] as String?) ?? '').trim().isNotEmpty;

  List<String> _formulaAnswerVariants(String formula) {
    final normalized = formula.trim();
    final compact = normalized.replaceAll(RegExp(r'\s+'), '');
    return <String>{normalized, compact}.toList(growable: false);
  }

  SmartQuizCandidate? _buildGroupedItemCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    final member = _multipleResponseLabelForItem(item);
    final groupTitle =
        (group?.title ?? item.metadata['heading'] as String? ?? '').trim();
    final groupKind =
        ((group?.metadata['group_kind'] as String?) ??
                (item.metadata['group_kind'] as String?) ??
                '')
            .trim();
    if (member.isEmpty || groupTitle.isEmpty) {
      return null;
    }

    switch (questionType) {
      case QuizType.multipleChoice:
      case QuizType.flashcard:
        final options = distractorBuilder.buildGroupMemberOptions(
          answer: member,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        if (questionType == QuizType.flashcard) {
          final flashcardBack = _buildFlashcardBack(
            front: member,
            detail: '$member is one item under "$groupTitle".',
          );
          return _candidate(
            item: item,
            question: 'Flashcard: $member',
            options: _flashcardSupportOptions(
              answer: flashcardBack,
              front: member,
              seed: '${item.id}:group_flashcard',
            ),
            answer: flashcardBack,
            difficulty: config.difficulty,
            questionTypeId: questionType.id,
            confidence: item.confidence.clamp(0.0, 1.0),
            answerPayload: {
              'flashcard_front': member,
              'flashcard_back': flashcardBack,
              'flashcard_mode': 'group_membership',
              'group_title': groupTitle,
            },
            metadata: {
              'strategy': 'group_flashcard',
              'group_title': groupTitle,
            },
          );
        }
        return _candidate(
          item: item,
          question: groupKind == 'process_sequence'
              ? 'Which of the following is a step in "$groupTitle"?'
              : 'Which of the following belongs to "$groupTitle"?',
          options: options,
          answer: member,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'group_membership', 'group_title': groupTitle},
        );
      case QuizType.fillInTheBlanks:
        final blankSentence = groupKind == 'examples'
            ? 'One example under "$groupTitle" is _____.'
            : groupKind == 'process_sequence'
            ? 'One step in "$groupTitle" is _____.'
            : 'One item under "$groupTitle" is _____.';
        return _candidate(
          item: item,
          question: 'Fill in the blank: $blankSentence',
          options: <String>[member],
          answer: member,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [member],
            blankSource: blankSentence,
          ),
          metadata: {'strategy': 'group_fill_blank', 'group_title': groupTitle},
        );
      case QuizType.identification:
        final options = distractorBuilder.buildGroupMemberOptions(
          answer: member,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: groupKind == 'process_sequence'
              ? 'Which item belongs in the sequence for "$groupTitle"?'
              : 'Give one example or type under "$groupTitle".',
          options: options,
          answer: member,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'group_recall', 'group_title': groupTitle},
        );
      case QuizType.evaluation:
        if (item.confidence < 0.7) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Explain how "$member" belongs under "$groupTitle".',
          options: <String>['$member belongs under $groupTitle.'],
          answer: '$member belongs under $groupTitle.',
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _evaluationPayload(
            referenceAnswer: '$member belongs under $groupTitle.',
            keywords: _keywordList('$member $groupTitle'),
          ),
          metadata: {'strategy': 'group_evaluation', 'group_title': groupTitle},
        );
      case QuizType.multipleResponse:
      case QuizType.trueFalse:
      case QuizType.matching:
        return null;
    }
  }

  SmartQuizCandidate? _buildFactualCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    final statement = item.displayContent;
    final keyword = _safeFactBlankAnswer(item, statement);
    final relationshipKind =
        ((item.metadata['relationship_kind'] as String?) ?? 'general_fact')
            .trim();
    final masked = _maskFirstOccurrence(statement, keyword);
    if (statement.length < 12 || keyword.isEmpty) {
      return null;
    }

    switch (questionType) {
      case QuizType.fillInTheBlanks:
        final masked = _maskFirstOccurrence(statement, keyword);
        if (masked == null) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Fill in the blank: $masked',
          options: <String>[keyword],
          answer: keyword,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [keyword],
            blankSource: masked,
          ),
          metadata: {'strategy': 'fact_typed_cloze'},
        );
      case QuizType.identification:
        final options = distractorBuilder.buildTermOptions(
          answer: keyword,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: masked == null
              ? relationshipKind == 'function_purpose'
                    ? 'Which key term is described by this function?'
                    : relationshipKind == 'cause_effect'
                    ? 'Which key term fits this cause or effect statement?'
                    : 'Which key term is described in this statement?'
              : 'Which key term completes this statement: $masked',
          options: options,
          answer: keyword,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'fact_cloze'},
        );
      case QuizType.multipleChoice:
        final options = distractorBuilder.buildTermOptions(
          answer: keyword,
          source: item,
          group: group,
          difficulty: config.difficulty,
          includeFallback: true,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: masked == null
              ? relationshipKind == 'function_purpose'
                    ? 'Which key term is described by this function?'
                    : relationshipKind == 'cause_effect'
                    ? 'Which key term is described by this cause or effect statement?'
                    : 'Which key term is described in this statement?'
              : 'Which key term completes this statement: $masked',
          options: options,
          answer: keyword,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'fact_term_mcq'},
        );
      case QuizType.evaluation:
        if (item.confidence < 0.72) {
          return null;
        }
        return _candidate(
          item: item,
          question: relationshipKind == 'compare_contrast'
              ? 'Explain what the lesson says when comparing $keyword.'
              : relationshipKind == 'cause_effect'
              ? 'Explain the cause or effect described for $keyword.'
              : relationshipKind == 'function_purpose'
              ? 'Explain the function or purpose described for $keyword.'
              : 'Explain what the lesson says about $keyword.',
          options: <String>[statement],
          answer: statement,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _evaluationPayload(
            referenceAnswer: statement,
            keywords: _keywordList('$keyword $statement'),
          ),
          metadata: {'strategy': 'fact_evaluation'},
        );
      case QuizType.trueFalse:
        if (!profile.allowTrueFalse) {
          return null;
        }
        final falseVariant = distractorBuilder.safeFalseStatementVariant(
          source: item,
          group: group,
        );
        var statementToAsk = statement;
        var answer = 'True';
        final trueFalseMetadata = <String, Object?>{
          'strategy': 'fact_true_false',
          'true_false_polarity': 'true',
        };
        final canUseFalse =
            falseVariant != null && _seedFrom('${item.id}:fact:tf').isOdd;
        if (canUseFalse) {
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: statement,
            falseStatement: falseVariant.statement,
            subjectSafe: falseVariant.subjectSafe,
          );
          if (assessment.isValid) {
            statementToAsk = falseVariant.statement;
            answer = 'False';
            trueFalseMetadata.addAll(<String, Object?>{
              'true_false_polarity': 'false',
              'false_transformation': falseVariant.transformation,
              'false_quality_score': assessment.qualityScore,
              'false_source_overlap_score': assessment.overlapScore,
              'false_changed_token_count': assessment.changedTokenCount,
              'false_ambiguous': assessment.isAmbiguous,
              'false_natural': assessment.isNatural,
              'false_subject_safe': assessment.subjectSafe,
            });
          }
        }
        return _candidate(
          item: item,
          question: 'True or False: $statementToAsk',
          options: const ['True', 'False'],
          answer: answer,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: trueFalseMetadata,
        );
      case QuizType.flashcard:
        final flashcardBack = _buildFlashcardBack(
          front: keyword,
          detail: statement,
        );
        return _candidate(
          item: item,
          question: 'Flashcard: $keyword',
          options: _flashcardSupportOptions(
            answer: flashcardBack,
            front: keyword,
            seed: '${item.id}:fact_flashcard',
          ),
          answer: flashcardBack,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: {
            'flashcard_front': keyword,
            'flashcard_back': flashcardBack,
            'flashcard_mode': 'fact',
          },
          metadata: {'strategy': 'fact_flashcard'},
        );
      case QuizType.multipleResponse:
      case QuizType.matching:
        return null;
    }
  }

  SmartQuizCandidate? _buildCompareCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    final left = (item.metadata['left'] as String?)?.trim() ?? '';
    final right = (item.metadata['right'] as String?)?.trim() ?? '';
    final statement = item.displayContent;
    final target = config.difficulty == 'hard' ? right : left;
    final masked = _maskFirstOccurrence(statement, target);
    if (left.isEmpty || right.isEmpty || statement.isEmpty) {
      return null;
    }

    switch (questionType) {
      case QuizType.multipleChoice:
        final options = distractorBuilder.buildTermOptions(
          answer: target,
          source: item,
          group: group,
          difficulty: config.difficulty,
          includeFallback: true,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: masked == null
              ? 'Which concept fits this comparison?'
              : 'Which concept completes this comparison: $masked',
          options: options,
          answer: target,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'compare_term_mcq'},
        );
      case QuizType.evaluation:
        if (item.confidence < 0.72) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Explain the difference between $left and $right.',
          options: <String>[statement],
          answer: statement,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _evaluationPayload(
            referenceAnswer: statement,
            keywords: _keywordList('$left $right $statement'),
          ),
          metadata: {'strategy': 'compare_evaluation'},
        );
      case QuizType.fillInTheBlanks:
        if (masked == null) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Fill in the blank: $masked',
          options: <String>[target],
          answer: target,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [target],
            blankSource: masked,
          ),
          metadata: {'strategy': 'compare_fill_blank'},
        );
      case QuizType.identification:
        final options = distractorBuilder.buildTermOptions(
          answer: target,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: masked == null
              ? 'Which concept fits this comparison?'
              : 'Which concept completes this comparison: $masked',
          options: options,
          answer: target,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'compare_cloze'},
        );
      case QuizType.trueFalse:
      case QuizType.flashcard:
      case QuizType.multipleResponse:
      case QuizType.matching:
        return null;
    }
  }

  SmartQuizCandidate? _buildExampleCandidate({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType questionType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    final concept = ((item.metadata['concept'] as String?) ?? item.title)
        .trim();
    final example = ((item.metadata['example'] as String?) ?? item.content)
        .trim();
    if (concept.isEmpty || example.isEmpty) {
      return null;
    }

    switch (questionType) {
      case QuizType.multipleChoice:
        final options = distractorBuilder.buildConceptOptions(
          answer: concept,
          source: item,
          group: group,
          difficulty: config.difficulty,
          includeFallback: true,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: '"$example" is an example of what?',
          options: options,
          answer: concept,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'example_concept_mcq'},
        );
      case QuizType.flashcard:
        final options = distractorBuilder.buildExampleOptions(
          answer: example,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Flashcard: $concept',
          options: _flashcardSupportOptions(
            answer: example,
            front: concept,
            seed: '${item.id}:example_flashcard',
          ),
          answer: example,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: {
            'flashcard_front': concept,
            'flashcard_back': example,
            'flashcard_mode': 'example',
          },
          metadata: {'strategy': 'example_flashcard'},
        );
      case QuizType.evaluation:
        if (item.confidence < 0.72) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Explain why "$example" is an example of "$concept".',
          options: <String>['$example is an example of $concept.'],
          answer: '$example is an example of $concept.',
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _evaluationPayload(
            referenceAnswer: '$example is an example of $concept.',
            keywords: _keywordList('$concept $example'),
          ),
          metadata: {'strategy': 'example_evaluation'},
        );
      case QuizType.fillInTheBlanks:
        final blankSentence = '"$example" is an example of _____.';
        return _candidate(
          item: item,
          question: 'Fill in the blank: $blankSentence',
          options: <String>[concept],
          answer: concept,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [concept],
            blankSource: blankSentence,
          ),
          metadata: {'strategy': 'example_fill_blank'},
        );
      case QuizType.identification:
        final options = distractorBuilder.buildConceptOptions(
          answer: concept,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: '"$example" is an example of what?',
          options: options,
          answer: concept,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'example_reverse'},
        );
      case QuizType.trueFalse:
      case QuizType.multipleResponse:
      case QuizType.matching:
        return null;
    }
  }

  List<SmartQuizCandidate> _buildTrueFalseCandidates({
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
    required SmartQuizGenerationConfig config,
    required int targetCount,
    required _EngineProfile profile,
    required _DistractorBuilder distractorBuilder,
  }) {
    if (!profile.allowTrueFalse) {
      return const <SmartQuizCandidate>[];
    }

    final groupMap = {for (final group in groups) group.id: group};
    final candidates = <SmartQuizCandidate>[];
    for (final item in items) {
      final group = item.groupId == null ? null : groupMap[item.groupId];
      if (!_supportsQuizTypeForSource(
        item: item,
        group: group,
        requestedType: QuizType.trueFalse,
      )) {
        continue;
      }
      candidates.addAll(
        _buildTrueFalseVariantsForItem(
          item: item,
          group: group,
          config: config,
          distractorBuilder: distractorBuilder,
        ),
      );
    }
    return _balanceTrueFalseCandidates(candidates, targetCount: targetCount);
  }

  List<SmartQuizCandidate> _buildTrueFalseVariantsForItem({
    required ParsedContentItem item,
    required TopicGroup? group,
    required SmartQuizGenerationConfig config,
    required _DistractorBuilder distractorBuilder,
  }) {
    if (item.confidence < 0.42) {
      return const <SmartQuizCandidate>[];
    }

    switch (item.type) {
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
        final term = ((item.metadata['term'] as String?) ?? item.title).trim();
        final definition =
            ((item.metadata['definition'] as String?) ?? item.content).trim();
        if (term.isEmpty || definition.isEmpty) {
          return const <SmartQuizCandidate>[];
        }
        final trueStatement = '$term means $definition';
        final falseVariant = distractorBuilder.safeFalseDefinitionVariant(
          source: item,
          group: group,
        );
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $trueStatement',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {
            'strategy': 'definition_true_false_exact',
            'true_false_polarity': 'true',
          },
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }

        if (falseVariant != null && falseVariant.statement.trim().isNotEmpty) {
          final falseStatement = '$term means ${falseVariant.statement}';
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: trueStatement,
            falseStatement: falseStatement,
            subjectSafe: falseVariant.subjectSafe,
          );
          if (assessment.isValid) {
            final falseCandidate = _candidate(
              item: item,
              question: 'True or False: $falseStatement',
              options: const ['True', 'False'],
              answer: 'False',
              difficulty: config.difficulty,
              questionTypeId: QuizType.trueFalse.id,
              confidence: (item.confidence - 0.03).clamp(0.0, 1.0),
              answerPayload: const {'response_mode': 'true_false'},
              metadata: {
                'strategy': 'definition_true_false_safe_false',
                'true_false_polarity': 'false',
                'false_transformation': falseVariant.transformation,
                'false_quality_score': assessment.qualityScore,
                'false_source_overlap_score': assessment.overlapScore,
                'false_changed_token_count': assessment.changedTokenCount,
                'false_ambiguous': assessment.isAmbiguous,
                'false_natural': assessment.isNatural,
                'false_subject_safe': assessment.subjectSafe,
              },
            );
            if (falseCandidate != null) {
              candidates.add(falseCandidate);
            }
          }
        }
        return candidates;
      case ParsedContentType.factualStatement:
      case ParsedContentType.questionAnswer:
        final statement = item.displayContent.trim();
        final truthValue = item.metadata['truth_value'] as bool? ?? true;
        if (statement.length < 10) {
          return const <SmartQuizCandidate>[];
        }
        final falseVariant = distractorBuilder.safeFalseStatementVariant(
          source: item,
          group: group,
        );
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $statement',
          options: const ['True', 'False'],
          answer: truthValue ? 'True' : 'False',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {
            'strategy': 'fact_true_false_exact',
            'true_false_polarity': truthValue ? 'true' : 'false',
            if (!truthValue) 'false_transformation': 'source_truth_metadata',
          },
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (truthValue &&
            falseVariant != null &&
            falseVariant.statement.trim().isNotEmpty) {
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: statement,
            falseStatement: falseVariant.statement,
            subjectSafe: falseVariant.subjectSafe,
          );
          if (assessment.isValid) {
            final falseCandidate = _candidate(
              item: item,
              question: 'True or False: ${falseVariant.statement}',
              options: const ['True', 'False'],
              answer: 'False',
              difficulty: config.difficulty,
              questionTypeId: QuizType.trueFalse.id,
              confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
              answerPayload: const {'response_mode': 'true_false'},
              metadata: {
                'strategy': 'fact_true_false_safe_false',
                'true_false_polarity': 'false',
                'false_transformation': falseVariant.transformation,
                'false_quality_score': assessment.qualityScore,
                'false_source_overlap_score': assessment.overlapScore,
                'false_changed_token_count': assessment.changedTokenCount,
                'false_ambiguous': assessment.isAmbiguous,
                'false_natural': assessment.isNatural,
                'false_subject_safe': assessment.subjectSafe,
              },
            );
            if (falseCandidate != null) {
              candidates.add(falseCandidate);
            }
          }
        }
        return candidates;
      case ParsedContentType.exampleBased:
        final concept = ((item.metadata['concept'] as String?) ?? item.title)
            .trim();
        final example = ((item.metadata['example'] as String?) ?? item.content)
            .trim();
        if (concept.isEmpty || example.isEmpty) {
          return const <SmartQuizCandidate>[];
        }
        final alternativeConcept = distractorBuilder.safeFalseConceptVariant(
          source: item,
          group: group,
        );
        final trueStatement = '$example is an example of $concept.';
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $trueStatement',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {
            'strategy': 'example_true_false_exact',
            'true_false_polarity': 'true',
          },
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (alternativeConcept != null &&
            alternativeConcept.statement.trim().isNotEmpty) {
          final falseStatement =
              '$example is an example of ${alternativeConcept.statement}.';
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: trueStatement,
            falseStatement: falseStatement,
            subjectSafe: alternativeConcept.subjectSafe,
          );
          if (assessment.isValid) {
            final falseCandidate = _candidate(
              item: item,
              question: 'True or False: $falseStatement',
              options: const ['True', 'False'],
              answer: 'False',
              difficulty: config.difficulty,
              questionTypeId: QuizType.trueFalse.id,
              confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
              answerPayload: const {'response_mode': 'true_false'},
              metadata: {
                'strategy': 'example_true_false_safe_false',
                'true_false_polarity': 'false',
                'false_transformation': alternativeConcept.transformation,
                'false_quality_score': assessment.qualityScore,
                'false_source_overlap_score': assessment.overlapScore,
                'false_changed_token_count': assessment.changedTokenCount,
                'false_ambiguous': assessment.isAmbiguous,
                'false_natural': assessment.isNatural,
                'false_subject_safe': assessment.subjectSafe,
              },
            );
            if (falseCandidate != null) {
              candidates.add(falseCandidate);
            }
          }
        }
        return candidates;
      case ParsedContentType.groupedItem:
      case ParsedContentType.enumerationItem:
        final member = _multipleResponseLabelForItem(item).trim();
        final groupTitle =
            (group?.title ?? item.metadata['heading'] as String? ?? '').trim();
        if (member.isEmpty || groupTitle.isEmpty) {
          return const <SmartQuizCandidate>[];
        }
        final falseGroupTitle = distractorBuilder.safeFalseGroupTitleVariant(
          source: item,
          group: group,
        );
        final trueStatement = '$member belongs to "$groupTitle".';
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $trueStatement',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {
            'strategy': 'group_true_false_exact',
            'true_false_polarity': 'true',
          },
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (falseGroupTitle != null &&
            falseGroupTitle.statement.trim().isNotEmpty) {
          final falseStatement =
              '$member belongs to "${falseGroupTitle.statement}".';
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: trueStatement,
            falseStatement: falseStatement,
            subjectSafe: falseGroupTitle.subjectSafe,
          );
          if (assessment.isValid) {
            final falseCandidate = _candidate(
              item: item,
              question: 'True or False: $falseStatement',
              options: const ['True', 'False'],
              answer: 'False',
              difficulty: config.difficulty,
              questionTypeId: QuizType.trueFalse.id,
              confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
              answerPayload: const {'response_mode': 'true_false'},
              metadata: {
                'strategy': 'group_true_false_safe_false',
                'true_false_polarity': 'false',
                'false_transformation': falseGroupTitle.transformation,
                'false_quality_score': assessment.qualityScore,
                'false_source_overlap_score': assessment.overlapScore,
                'false_changed_token_count': assessment.changedTokenCount,
                'false_ambiguous': assessment.isAmbiguous,
                'false_natural': assessment.isNatural,
                'false_subject_safe': assessment.subjectSafe,
              },
            );
            if (falseCandidate != null) {
              candidates.add(falseCandidate);
            }
          }
        }
        return candidates;
      case ParsedContentType.compareContrast:
        final statement = item.displayContent.trim();
        if (statement.isEmpty) {
          return const <SmartQuizCandidate>[];
        }
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $statement',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {
            'strategy': 'compare_true_false_exact',
            'true_false_polarity': 'true',
          },
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        final falseVariant = distractorBuilder.safeFalseStatementVariant(
          source: item,
          group: group,
        );
        if (falseVariant != null && falseVariant.statement.trim().isNotEmpty) {
          final assessment = _assessFalseStatementQuality(
            source: item,
            trueStatement: statement,
            falseStatement: falseVariant.statement,
            subjectSafe: falseVariant.subjectSafe,
          );
          if (assessment.isValid) {
            final falseCandidate = _candidate(
              item: item,
              question: 'True or False: ${falseVariant.statement}',
              options: const ['True', 'False'],
              answer: 'False',
              difficulty: config.difficulty,
              questionTypeId: QuizType.trueFalse.id,
              confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
              answerPayload: const {'response_mode': 'true_false'},
              metadata: {
                'strategy': 'compare_true_false_safe_false',
                'true_false_polarity': 'false',
                'false_transformation': falseVariant.transformation,
                'false_quality_score': assessment.qualityScore,
                'false_source_overlap_score': assessment.overlapScore,
                'false_changed_token_count': assessment.changedTokenCount,
                'false_ambiguous': assessment.isAmbiguous,
                'false_natural': assessment.isNatural,
                'false_subject_safe': assessment.subjectSafe,
              },
            );
            if (falseCandidate != null) {
              candidates.add(falseCandidate);
            }
          }
        }
        return candidates;
      case ParsedContentType.groupedHeading:
      case ParsedContentType.unknown:
        return const <SmartQuizCandidate>[];
    }
  }

  List<SmartQuizCandidate> _balanceTrueFalseCandidates(
    List<SmartQuizCandidate> input, {
    required int targetCount,
  }) {
    if (input.length < 2 || targetCount <= 1) {
      return input;
    }

    final indexed = input.asMap().entries.toList(growable: false);
    final trueEntries = indexed
        .where((entry) => _trueFalseAnswerLabel(entry.value) == 'true')
        .toList(growable: true);
    final falseEntries = indexed
        .where((entry) => _trueFalseAnswerLabel(entry.value) == 'false')
        .toList(growable: true);

    if (trueEntries.isEmpty || falseEntries.isEmpty) {
      return input;
    }

    final primaryCount = math.min(targetCount, input.length);
    final desiredFalse = _desiredFalseCountForTarget(
      targetCount: primaryCount,
      availableTrue: trueEntries.length,
      availableFalse: falseEntries.length,
      seed: 'tf-balance:${input.length}:$targetCount',
    );
    final desiredTrue = primaryCount - desiredFalse;

    var pickedFalse = 0;
    var pickedTrue = 0;
    final usedIndexes = <int>{};
    final prioritized = <SmartQuizCandidate>[];

    var pickFalseFirst = _seedFrom(
      'tf-start:${input.length}:$targetCount',
    ).isOdd;
    while (prioritized.length < primaryCount &&
        (trueEntries.isNotEmpty || falseEntries.isNotEmpty)) {
      final needFalse = desiredFalse - pickedFalse;
      final needTrue = desiredTrue - pickedTrue;

      var chooseFalse = pickFalseFirst;
      if (needFalse <= 0) {
        chooseFalse = false;
      } else if (needTrue <= 0) {
        chooseFalse = true;
      } else {
        chooseFalse =
            (pickedFalse / math.max(1, desiredFalse)) <=
            (pickedTrue / math.max(1, desiredTrue));
      }

      final pool = chooseFalse ? falseEntries : trueEntries;
      final fallback = chooseFalse ? trueEntries : falseEntries;
      if (pool.isEmpty && fallback.isEmpty) {
        break;
      }
      final next = pool.isNotEmpty ? pool.removeAt(0) : fallback.removeAt(0);
      if (!usedIndexes.add(next.key)) {
        continue;
      }
      final label = _trueFalseAnswerLabel(next.value);
      if (label == 'false') {
        pickedFalse += 1;
      } else if (label == 'true') {
        pickedTrue += 1;
      }
      prioritized.add(next.value);
      pickFalseFirst = !pickFalseFirst;
    }

    final output = <SmartQuizCandidate>[...prioritized];
    for (final entry in indexed) {
      if (usedIndexes.contains(entry.key)) {
        continue;
      }
      output.add(entry.value);
    }
    return output;
  }

  int _desiredFalseCountForTarget({
    required int targetCount,
    required int availableTrue,
    required int availableFalse,
    required String seed,
  }) {
    if (targetCount <= 0 || availableFalse <= 0) {
      return 0;
    }
    if (availableTrue <= 0) {
      return math.min(targetCount, availableFalse);
    }

    var desiredFalse = targetCount ~/ 2;
    if (targetCount.isOdd) {
      final useExtraFalse = _seedFrom(seed).isOdd;
      if (useExtraFalse) {
        desiredFalse += 1;
      }
    }
    desiredFalse = desiredFalse.clamp(1, targetCount);

    if (desiredFalse > availableFalse) {
      desiredFalse = availableFalse;
    }

    var desiredTrue = targetCount - desiredFalse;
    if (desiredTrue > availableTrue) {
      desiredTrue = availableTrue;
      desiredFalse = math.min(targetCount - desiredTrue, availableFalse);
    }

    if (targetCount > 1 && desiredFalse == 0 && availableFalse > 0) {
      desiredFalse = 1;
    }
    return desiredFalse.clamp(0, targetCount);
  }

  _FalseStatementAssessment _assessFalseStatementQuality({
    required ParsedContentItem source,
    required String trueStatement,
    required String falseStatement,
    required bool subjectSafe,
  }) {
    final normalizedTrue = _normalizeFalseAssessmentText(trueStatement);
    final normalizedFalse = _normalizeFalseAssessmentText(falseStatement);
    if (normalizedTrue.isEmpty || normalizedFalse.isEmpty) {
      return const _FalseStatementAssessment(
        isValid: false,
        qualityScore: 0.0,
        overlapScore: 0.0,
        changedTokenCount: 0,
        isNatural: false,
        isAmbiguous: true,
        subjectSafe: false,
        rejectionReason: 'empty_statement',
      );
    }
    if (normalizedTrue == normalizedFalse) {
      return const _FalseStatementAssessment(
        isValid: false,
        qualityScore: 0.0,
        overlapScore: 1.0,
        changedTokenCount: 0,
        isNatural: true,
        isAmbiguous: false,
        subjectSafe: false,
        rejectionReason: 'unchanged_statement',
      );
    }

    final trueTokens = _tokenizeFalseAssessment(normalizedTrue);
    final falseTokens = _tokenizeFalseAssessment(normalizedFalse);
    if (trueTokens.isEmpty || falseTokens.isEmpty) {
      return const _FalseStatementAssessment(
        isValid: false,
        qualityScore: 0.0,
        overlapScore: 0.0,
        changedTokenCount: 0,
        isNatural: false,
        isAmbiguous: true,
        subjectSafe: false,
        rejectionReason: 'insufficient_tokens',
      );
    }

    final sharedTokens = trueTokens.intersection(falseTokens);
    final unionTokens = trueTokens.union(falseTokens);
    final overlapScore = sharedTokens.length / math.max(1, trueTokens.length);
    final jaccard = sharedTokens.length / math.max(1, unionTokens.length);
    final changedTokenCount =
        trueTokens.difference(falseTokens).length +
        falseTokens.difference(trueTokens).length;

    final words = falseStatement
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    final hasAcademicVerbShape = RegExp(
      r'^.{2,120}\s+(?:is|are|means|refers to|is defined as|belongs to|causes|results in|leads to|helps|allows|produces|includes|contains|serves as|functions as)\b',
      caseSensitive: false,
    ).hasMatch(falseStatement.trim());
    final isNatural =
        words >= 4 &&
        words <= 40 &&
        (_looksLikeExplanatoryTextShape(falseStatement) ||
            hasAcademicVerbShape);
    final isAmbiguous = RegExp(
      r'\b(?:maybe|might|could|possibly|often|usually|sometimes|generally|approximately)\b',
      caseSensitive: false,
    ).hasMatch(falseStatement);

    final anchor =
        ((source.metadata['primary_term'] as String?) ??
                (source.metadata['term'] as String?) ??
                source.title)
            .trim()
            .toLowerCase();
    final anchorKept =
        anchor.isEmpty ||
        RegExp(
          '\\b${RegExp.escape(anchor)}\\b',
          caseSensitive: false,
        ).hasMatch(falseStatement);

    final subjectSensitive = _isSubjectSensitiveItem(source);
    final formulaSensitive =
        _looksLikeCanonicalFormulaShape(trueStatement) ||
        _looksLikeCanonicalFormulaShape(falseStatement);
    final subjectSafeResolved =
        subjectSafe && (!formulaSensitive || !subjectSensitive);

    var qualityScore =
        (overlapScore * 0.42) +
        ((1.0 - jaccard).clamp(0.0, 1.0) * 0.22) +
        ((math.min(8, changedTokenCount) / 8) * 0.18) +
        (isNatural ? 0.18 : 0.0) -
        (isAmbiguous ? 0.22 : 0.0);
    qualityScore = qualityScore.clamp(0.0, 1.0);

    final minimumOverlap = subjectSensitive ? 0.48 : 0.34;
    final minimumQuality = subjectSensitive ? 0.66 : 0.58;
    final valid =
        changedTokenCount >= 1 &&
        overlapScore >= minimumOverlap &&
        jaccard <= 0.92 &&
        isNatural &&
        !isAmbiguous &&
        anchorKept &&
        (!subjectSensitive || subjectSafeResolved) &&
        qualityScore >= minimumQuality;

    var reason = 'ok';
    if (!valid) {
      if (!anchorKept) {
        reason = 'lost_anchor_term';
      } else if (changedTokenCount < 1) {
        reason = 'no_meaningful_change';
      } else if (overlapScore < minimumOverlap) {
        reason = 'topic_drift';
      } else if (jaccard > 0.92) {
        reason = 'too_similar_to_true_statement';
      } else if (!isNatural) {
        reason = 'unnatural_false_statement';
      } else if (isAmbiguous) {
        reason = 'ambiguous_false_statement';
      } else if (subjectSensitive && !subjectSafeResolved) {
        reason = 'subject_safety_guard';
      } else if (qualityScore < minimumQuality) {
        reason = 'low_false_quality_score';
      }
    }

    return _FalseStatementAssessment(
      isValid: valid,
      qualityScore: qualityScore,
      overlapScore: overlapScore,
      changedTokenCount: changedTokenCount,
      isNatural: isNatural,
      isAmbiguous: isAmbiguous,
      subjectSafe: subjectSafeResolved,
      rejectionReason: reason,
    );
  }

  Set<String> _tokenizeFalseAssessment(String text) {
    return text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((value) => value.trim())
        .where((value) => value.length >= 3)
        .where((value) => !_falseAssessmentStopTokens.contains(value))
        .toSet();
  }

  String _normalizeFalseAssessmentText(String input) {
    return input
        .toLowerCase()
        .replaceAll('−', '-')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll('÷', '/')
        .replaceAll('×', 'x')
        .replaceAll(RegExp(r'[^a-z0-9=+\-*/^ ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static const Set<String> _falseAssessmentStopTokens = {
    'about',
    'after',
    'also',
    'because',
    'being',
    'between',
    'from',
    'into',
    'that',
    'their',
    'there',
    'these',
    'those',
    'under',
    'what',
    'when',
    'which',
    'with',
    'your',
  };

  String _trueFalseAnswerLabel(SmartQuizCandidate candidate) {
    if (candidate.correctIndex < 0 ||
        candidate.correctIndex >= candidate.options.length) {
      return '';
    }
    final answer = candidate.options[candidate.correctIndex]
        .trim()
        .toLowerCase();
    return answer == 'true' || answer == 'false' ? answer : '';
  }

  String _matchingPromptVariant({
    required String groupTitle,
    required bool reverseDirection,
    required int variantIndex,
  }) {
    final prompts = reverseDirection
        ? <String>[
            'Matching: Match each meaning with the correct concept from "$groupTitle".',
            'Matching: Pair each meaning with the concept it describes from "$groupTitle".',
            'Matching: Connect each meaning to the correct concept from "$groupTitle".',
          ]
        : <String>[
            'Matching: Match each concept with its meaning from "$groupTitle".',
            'Matching: Pair each concept with the correct meaning from "$groupTitle".',
            'Matching: Connect each concept to its correct meaning from "$groupTitle".',
          ];
    return prompts[variantIndex % prompts.length];
  }

  List<SmartQuizCandidate> _buildMatchingCandidates({
    required List<TopicGroup> groups,
    required List<ParsedContentItem> items,
    required SmartQuizGenerationConfig config,
  }) {
    final itemMap = {for (final item in items) item.id: item};
    final candidates = <SmartQuizCandidate>[];

    void appendPairCandidates({
      required List<Map<String, String>> selectedPairs,
      required String groupTitle,
      required ParsedContentItem sourceItem,
      required String strategyPrefix,
      double? confidenceOverride,
    }) {
      if (selectedPairs.length < 3) {
        return;
      }
      final windowSizes = <int>{
        3,
        if (selectedPairs.length >= 4) 4,
      }.where((size) => size <= selectedPairs.length).toList(growable: false);
      for (final windowSize in windowSizes) {
        final windows = _pairWindows(
          selectedPairs,
          windowSize: windowSize,
          maxWindows: 12,
        );
        for (var windowIndex = 0; windowIndex < windows.length; windowIndex++) {
          final pairWindow = windows[windowIndex];

          void addMatchingCandidate({
            required List<Map<String, String>> pairs,
            required String strategy,
            required bool reverseDirection,
          }) {
            final rightItems = pairs
                .map((pair) => pair['right']!)
                .toList(growable: false);
            final shuffleVariants = rightItems.length < 3
                ? 1
                : rightItems.length;
            for (
              var variantIndex = 0;
              variantIndex < shuffleVariants;
              variantIndex++
            ) {
              final shift = rightItems.isEmpty
                  ? 0
                  : (_seedFrom(
                          '$groupTitle:$strategyPrefix:$windowSize:$windowIndex:$variantIndex:$strategy',
                        ) %
                        rightItems.length);
              final shuffledRightItems = [
                for (var index = 0; index < rightItems.length; index++)
                  rightItems[(index + shift) % rightItems.length],
              ];
              final resolvedPrompt = _matchingPromptVariant(
                groupTitle: groupTitle,
                reverseDirection: reverseDirection,
                variantIndex: variantIndex + windowIndex,
              );
              final candidate = _candidate(
                item: sourceItem,
                question: resolvedPrompt,
                options: shuffledRightItems,
                answer: shuffledRightItems.first,
                difficulty: config.difficulty,
                questionTypeId: QuizType.matching.id,
                confidence: (confidenceOverride ?? sourceItem.confidence).clamp(
                  0.0,
                  1.0,
                ),
                answerPayload: {
                  'matching_mode': reverseDirection
                      ? 'reverse_pair_match'
                      : 'pair_match',
                  'group_title': groupTitle,
                  'matching_pairs': pairs,
                  'left_items': pairs
                      .map((pair) => pair['left'])
                      .toList(growable: false),
                  'right_items': shuffledRightItems,
                },
                metadata: {
                  'strategy': strategy,
                  'group_title': groupTitle,
                  'window_index': windowIndex,
                  'variant_index': variantIndex,
                  'window_size': windowSize,
                },
              );
              if (candidate != null) {
                candidates.add(candidate);
              }
            }
          }

          addMatchingCandidate(
            pairs: pairWindow,
            strategy: '${strategyPrefix}_pairs',
            reverseDirection: false,
          );

          final reversedWindow = pairWindow
              .map(
                (pair) => <String, String>{
                  'left': pair['right']!,
                  'right': pair['left']!,
                },
              )
              .toList(growable: false);
          addMatchingCandidate(
            pairs: reversedWindow,
            strategy: '${strategyPrefix}_pairs_reverse',
            reverseDirection: true,
          );
        }
      }
    }

    for (final group in groups.where(
      (group) => group.itemIds.length >= 3 && group.confidence >= 0.64,
    )) {
      if (!_groupSupportsQuizType(group, QuizType.matching)) {
        continue;
      }
      final groupItems = group.itemIds
          .map((id) => itemMap[id])
          .whereType<ParsedContentItem>()
          .where(
            (item) => item.isStructuredDefinition && item.confidence >= 0.62,
          )
          .toList(growable: false);
      var selectedPairs = groupItems
          .map((item) {
            final term = ((item.metadata['term'] as String?) ?? item.title)
                .trim();
            final definition =
                ((item.metadata['definition'] as String?) ?? item.content)
                    .trim();
            return <String, String>{'left': term, 'right': definition};
          })
          .where(
            (pair) => pair['left']!.isNotEmpty && pair['right']!.isNotEmpty,
          )
          .toList(growable: false);
      if (selectedPairs.length < 3) {
        selectedPairs = group.itemIds
            .map((id) => itemMap[id])
            .whereType<ParsedContentItem>()
            .where(
              (item) =>
                  item.type == ParsedContentType.exampleBased &&
                  item.confidence >= 0.68,
            )
            .map((item) {
              final concept =
                  ((item.metadata['concept'] as String?) ?? item.title).trim();
              final example =
                  ((item.metadata['example'] as String?) ?? item.content)
                      .trim();
              return <String, String>{'left': concept, 'right': example};
            })
            .where(
              (pair) => pair['left']!.isNotEmpty && pair['right']!.isNotEmpty,
            )
            .toList(growable: false);
      }
      if (selectedPairs.length < 3) {
        continue;
      }
      final sourceItem = groupItems.isNotEmpty ? groupItems.first : items.first;
      appendPairCandidates(
        selectedPairs: selectedPairs,
        groupTitle: group.title,
        sourceItem: sourceItem,
        strategyPrefix: 'matching_group_${group.id}',
        confidenceOverride: ((sourceItem.confidence + group.confidence) / 2),
      );
    }

    final globalDefinitionPairs = items
        .where((item) => item.isStructuredDefinition && item.confidence >= 0.58)
        .where(
          (item) => _supportsQuizTypeForSource(
            item: item,
            group: item.groupId == null
                ? null
                : groups.firstWhereOrNull((group) => group.id == item.groupId),
            requestedType: QuizType.matching,
          ),
        )
        .map((item) {
          final term = ((item.metadata['term'] as String?) ?? item.title)
              .trim();
          final definition =
              ((item.metadata['definition'] as String?) ?? item.content).trim();
          return <String, String>{'left': term, 'right': definition};
        })
        .where((pair) => pair['left']!.isNotEmpty && pair['right']!.isNotEmpty)
        .toList(growable: false);
    if (globalDefinitionPairs.length >= 3) {
      final sourceItem = items.firstWhere(
        (item) => item.isStructuredDefinition,
        orElse: () => items.first,
      );
      appendPairCandidates(
        selectedPairs: globalDefinitionPairs,
        groupTitle: 'your reviewed notes',
        sourceItem: sourceItem,
        strategyPrefix: 'matching_global_definition',
      );
    }
    return candidates;
  }

  List<SmartQuizCandidate> _buildMultipleResponseCandidates({
    required List<TopicGroup> groups,
    required List<ParsedContentItem> items,
    required SmartQuizGenerationConfig config,
  }) {
    final itemMap = {for (final item in items) item.id: item};
    final candidates = <SmartQuizCandidate>[];
    for (final group in groups.where(
      (group) => group.itemIds.length >= 3 && group.confidence >= 0.6,
    )) {
      if (!_groupSupportsQuizType(group, QuizType.multipleResponse)) {
        continue;
      }
      final members = group.itemIds
          .map((id) => itemMap[id])
          .whereType<ParsedContentItem>()
          .where(
            (item) =>
                item.confidence >= 0.58 &&
                (item.type == ParsedContentType.groupedItem ||
                    item.type == ParsedContentType.enumerationItem ||
                    item.isStructuredDefinition),
          )
          .toList(growable: false);
      if (members.length < 2) {
        continue;
      }
      final distractorPool = items
          .where((item) => item.groupId != group.id)
          .where((item) => item.confidence >= 0.56)
          .where(
            (item) =>
                item.type == ParsedContentType.groupedItem ||
                item.type == ParsedContentType.enumerationItem ||
                item.isStructuredDefinition,
          )
          .map(_multipleResponseLabelForItem)
          .where((value) => value.trim().isNotEmpty)
          .toSet()
          .toList(growable: false);
      final windowSizes = <int>[
        if (members.length >= 3) 3,
        2,
      ].where((size) => size <= members.length).toSet().toList(growable: false);
      for (final windowSize in windowSizes) {
        final windows = _itemWindows(
          members,
          windowSize: windowSize,
          maxWindows: 12,
        );
        for (var windowIndex = 0; windowIndex < windows.length; windowIndex++) {
          final correctMembers = windows[windowIndex];
          if (correctMembers.length < 2) {
            continue;
          }
          final neededDistractors = 4 - correctMembers.length;
          final distractors = distractorPool
              .where(
                (value) => !correctMembers.any(
                  (member) =>
                      _multipleResponseLabelForItem(member).toLowerCase() ==
                      value.toLowerCase(),
                ),
              )
              .take(neededDistractors)
              .toList(growable: false);
          if (distractors.length < neededDistractors) {
            continue;
          }

          final optionValues = <String>[
            ...correctMembers.map(_multipleResponseLabelForItem),
            ...distractors,
          ];
          final shift = optionValues.isEmpty
              ? 0
              : _seedFrom(
                      '${group.id}:multiple_response:$windowSize:$windowIndex',
                    ) %
                    optionValues.length;
          final seeded = [
            for (var index = 0; index < optionValues.length; index++)
              optionValues[(index + shift) % optionValues.length],
          ];
          final correctIndices = <int>[
            for (var index = 0; index < seeded.length; index++)
              if (correctMembers.any(
                (member) =>
                    _multipleResponseLabelForItem(member).toLowerCase() ==
                    seeded[index].toLowerCase(),
              ))
                index,
          ];
          if (correctIndices.length < 2) {
            continue;
          }

          final source = correctMembers.first;
          final candidate = _candidate(
            item: source,
            question: 'Select all that belong to "${group.title}".',
            options: seeded,
            answer: seeded[correctIndices.first],
            difficulty: config.difficulty,
            questionTypeId: QuizType.multipleResponse.id,
            confidence: ((source.confidence + group.confidence) / 2).clamp(
              0.0,
              1.0,
            ),
            answerPayload: {
              'correct_indices': correctIndices,
              'group_title': group.title,
              'selection_mode': 'select_all_that_apply',
            },
            metadata: {
              'strategy': 'multiple_response_group',
              'group_title': group.title,
              'window_index': windowIndex,
              'window_size': windowSize,
            },
          );
          if (candidate != null) {
            candidates.add(candidate);
          }
        }
      }
    }
    return candidates;
  }

  String _multipleResponseLabelForItem(ParsedContentItem item) {
    if (item.isStructuredDefinition) {
      final term = ((item.metadata['term'] as String?) ?? item.title).trim();
      if (term.isNotEmpty) {
        return term;
      }
    }
    if (item.type == ParsedContentType.groupedItem ||
        item.type == ParsedContentType.enumerationItem) {
      final content = item.displayContent.trim();
      if (content.isNotEmpty) {
        return content;
      }
    }
    final title = item.displayTitle.trim();
    if (title.isNotEmpty && title != item.type.label) {
      return title;
    }
    return item.displayContent.trim();
  }

  SmartQuizCandidate? _buildFallbackCandidate({
    required ParsedContentItem item,
    required QuizType requestedType,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
  }) {
    if (item.confidence < 0.42 && !item.isStructuredDefinition) {
      return null;
    }
    switch (requestedType) {
      case QuizType.fillInTheBlanks:
        return _buildExactFallbackCandidate(
          item: item,
          config: config,
          profile: profile,
        );
      case QuizType.flashcard:
        return _buildFlashcardFallbackCandidate(item: item, config: config);
      case QuizType.identification:
      case QuizType.multipleChoice:
        return _buildAlternateExactFallbackCandidate(
          item: item,
          config: config,
          profile: profile,
          requestedType: requestedType,
        );
      case QuizType.evaluation:
        return _buildEvaluationFallbackCandidate(item: item, config: config);
      case QuizType.trueFalse:
      case QuizType.matching:
      case QuizType.multipleResponse:
        return null;
    }
  }

  SmartQuizCandidate? _buildExactFallbackCandidate({
    required ParsedContentItem item,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
  }) {
    if (item.raw.trim().isEmpty) {
      return null;
    }
    final answer = _safeExactAnswerForItem(item);
    if (answer.isEmpty) {
      return null;
    }
    final masked = _maskFirstOccurrence(item.raw, answer);
    if (masked == null) {
      return null;
    }
    return _candidate(
      item: item,
      question: 'Fill in the blank: $masked',
      options: <String>[answer],
      answer: answer,
      difficulty: config.difficulty,
      questionTypeId: QuizType.fillInTheBlanks.id,
      confidence: (item.confidence - 0.08).clamp(0.0, 1.0),
      answerPayload: _typedBlankPayload(answers: [answer], blankSource: masked),
      metadata: {
        'strategy': 'exact_fallback',
        'messy_input': profile.messyInput,
      },
    );
  }

  SmartQuizCandidate? _buildFlashcardFallbackCandidate({
    required ParsedContentItem item,
    required SmartQuizGenerationConfig config,
  }) {
    final front = item.title.trim();
    final back = item.displayContent.trim().isNotEmpty
        ? item.displayContent.trim()
        : item.raw.trim();
    if (front.isEmpty || back.isEmpty) {
      return null;
    }
    final flashcardBack = _buildFlashcardBack(front: front, detail: back);
    return _candidate(
      item: item,
      question: 'Flashcard: $front',
      options: _flashcardSupportOptions(
        answer: flashcardBack,
        front: front,
        seed: '${item.id}:flashcard_fallback',
      ),
      answer: flashcardBack,
      difficulty: config.difficulty,
      questionTypeId: QuizType.flashcard.id,
      confidence: (item.confidence - 0.06).clamp(0.0, 1.0),
      answerPayload: {
        'flashcard_front': front,
        'flashcard_back': flashcardBack,
        'flashcard_mode': 'exact_fallback',
      },
      metadata: {'strategy': 'flashcard_fallback', 'exact_fallback': true},
    );
  }

  SmartQuizCandidate? _buildAlternateExactFallbackCandidate({
    required ParsedContentItem item,
    required SmartQuizGenerationConfig config,
    required _EngineProfile profile,
    required QuizType requestedType,
  }) {
    final exactFallback = _buildExactFallbackCandidate(
      item: item,
      config: config,
      profile: profile,
    );
    if (exactFallback != null) {
      return exactFallback.copyWith(
        metadata: <String, Object?>{
          ...exactFallback.metadata,
          'exact_fallback': true,
          'fallback_requested_type': requestedType.id,
        },
        traceability: exactFallback.traceability.copyWith(
          metadata: <String, Object?>{
            ...exactFallback.traceability.metadata,
            'exact_fallback': true,
            'fallback_requested_type': requestedType.id,
          },
        ),
      );
    }
    final flashcardFallback = _buildFlashcardFallbackCandidate(
      item: item,
      config: config,
    );
    if (flashcardFallback == null) {
      return null;
    }
    return flashcardFallback.copyWith(
      metadata: <String, Object?>{
        ...flashcardFallback.metadata,
        'fallback_requested_type': requestedType.id,
      },
      traceability: flashcardFallback.traceability.copyWith(
        metadata: <String, Object?>{
          ...flashcardFallback.traceability.metadata,
          'fallback_requested_type': requestedType.id,
        },
      ),
    );
  }

  SmartQuizCandidate? _buildEvaluationFallbackCandidate({
    required ParsedContentItem item,
    required SmartQuizGenerationConfig config,
  }) {
    final front = item.title.trim();
    final reference = item.displayContent.trim().isNotEmpty
        ? item.displayContent.trim()
        : item.raw.trim();
    if (reference.length < 16) {
      return null;
    }
    return _candidate(
      item: item,
      question: front.isEmpty
          ? 'Explain what this part of the lesson means in your own words.'
          : 'Explain what "$front" means in your own words.',
      options: <String>[reference],
      answer: reference,
      difficulty: config.difficulty,
      questionTypeId: QuizType.evaluation.id,
      confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
      answerPayload: _evaluationPayload(
        referenceAnswer: reference,
        keywords: _keywordList('$front $reference'),
      ),
      metadata: {'strategy': 'evaluation_fallback'},
    );
  }

  String _safeExactAnswerForItem(ParsedContentItem item) {
    return [
          (item.metadata['formula_expression'] as String?) ?? '',
          (item.metadata['formula'] as String?) ?? '',
          (item.metadata['term'] as String?) ?? '',
          (item.metadata['variable_symbol'] as String?) ?? '',
          (item.metadata['primary_term'] as String?) ?? '',
          item.title,
        ]
        .map((value) => value.trim())
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  }

  SmartQuizCandidate? _candidate({
    required ParsedContentItem item,
    required String question,
    required List<String> options,
    required String answer,
    required String difficulty,
    required String questionTypeId,
    required double confidence,
    Map<String, Object?> answerPayload = const <String, Object?>{},
    required Map<String, Object?> metadata,
  }) {
    final quizType = QuizTypeX.fromId(questionTypeId);
    final recordTraceMetadata = <String, Object?>{
      if (item.metadata['record_id'] != null)
        'record_id': item.metadata['record_id'],
      if (item.metadata['record_type'] != null)
        'record_type': item.metadata['record_type'],
      if (item.metadata['record_group_id'] != null)
        'record_group_id': item.metadata['record_group_id'],
      if (item.metadata['record_supported_quiz_type_ids'] != null)
        'record_supported_quiz_type_ids':
            item.metadata['record_supported_quiz_type_ids'],
      if (item.metadata['record_topic_id'] != null)
        'record_topic_id': item.metadata['record_topic_id'],
      if (item.metadata['record_section_id'] != null)
        'record_section_id': item.metadata['record_section_id'],
      if (item.metadata['record_source_start_line'] != null)
        'record_source_start_line': item.metadata['record_source_start_line'],
      if (item.metadata['record_source_end_line'] != null)
        'record_source_end_line': item.metadata['record_source_end_line'],
      if (item.metadata['record_source_block_index'] != null)
        'record_source_block_index': item.metadata['record_source_block_index'],
      if (item.metadata['source_block_index'] != null)
        'source_block_index': item.metadata['source_block_index'],
      if (item.metadata['source_line_span'] != null)
        'source_line_span': item.metadata['source_line_span'],
      if (item.metadata['source_line_count'] != null)
        'source_line_count': item.metadata['source_line_count'],
      if (item.metadata['record_source_trace_parser'] != null)
        'record_source_trace_parser':
            item.metadata['record_source_trace_parser'],
      if (item.metadata['record_builder_parser_id'] != null)
        'record_builder_parser_id': item.metadata['record_builder_parser_id'],
      if (item.metadata['subject_domain'] != null)
        'subject_domain': item.metadata['subject_domain'],
      if (item.metadata['subject_mode'] != null)
        'subject_mode': item.metadata['subject_mode'],
      if (item.metadata['generation_safety_score'] != null)
        'generation_safety_score': item.metadata['generation_safety_score'],
      if (item.metadata['generation_rank_score'] != null)
        'generation_rank_score': item.metadata['generation_rank_score'],
      if (item.metadata['exact_mode_recommended'] != null)
        'exact_mode_recommended': item.metadata['exact_mode_recommended'],
      if (item.metadata['sentence_logic_score'] != null)
        'sentence_logic_score': item.metadata['sentence_logic_score'],
      if (item.metadata['structural_relationship_score'] != null)
        'structural_relationship_score':
            item.metadata['structural_relationship_score'],
      if (item.metadata['source_traceability_score'] != null)
        'source_traceability_score': item.metadata['source_traceability_score'],
      if (item.metadata['definition_evidence_score'] != null)
        'definition_evidence_score': item.metadata['definition_evidence_score'],
      if (item.metadata['ambiguity_penalty'] != null)
        'ambiguity_penalty': item.metadata['ambiguity_penalty'],
      if (item.metadata['record_quality_bucket'] != null)
        'record_quality_bucket': item.metadata['record_quality_bucket'],
      if (item.metadata['topic_integrity_score'] != null)
        'topic_integrity_score': item.metadata['topic_integrity_score'],
      if (item.metadata['clarity_score'] != null)
        'clarity_score': item.metadata['clarity_score'],
      if (item.metadata['completeness_score'] != null)
        'completeness_score': item.metadata['completeness_score'],
      if (item.metadata['transformation_safety_score'] != null)
        'transformation_safety_score':
            item.metadata['transformation_safety_score'],
      if (item.metadata['heading'] != null) 'heading': item.metadata['heading'],
      if (item.metadata['parent_heading'] != null)
        'parent_heading': item.metadata['parent_heading'],
      if (item.metadata['heading_strength'] != null)
        'heading_strength': item.metadata['heading_strength'],
      if (item.metadata['heading_owner_score'] != null)
        'heading_owner_score': item.metadata['heading_owner_score'],
      if (item.metadata['section_continuity_score'] != null)
        'section_continuity_score': item.metadata['section_continuity_score'],
      if (item.metadata['multi_line'] != null)
        'multi_line': item.metadata['multi_line'],
      if (item.metadata['group_kind'] != null)
        'group_kind': item.metadata['group_kind'],
      if (item.metadata['items'] != null) 'items': item.metadata['items'],
      if (item.metadata['steps'] != null) 'steps': item.metadata['steps'],
      if (item.metadata['pairs'] != null) 'pairs': item.metadata['pairs'],
      if (item.metadata['question'] != null)
        'question': item.metadata['question'],
      if (item.metadata['answer'] != null) 'answer': item.metadata['answer'],
      if (item.metadata['key_points'] != null)
        'key_points': item.metadata['key_points'],
      if (item.metadata['left'] != null) 'left': item.metadata['left'],
      if (item.metadata['right'] != null) 'right': item.metadata['right'],
      if (item.metadata['variable_symbol'] != null)
        'variable_symbol': item.metadata['variable_symbol'],
      if (item.metadata['formula_context'] != null)
        'formula_context': item.metadata['formula_context'],
      'title': item.title,
      'content': item.content,
      if (item.metadata['term'] != null) 'term': item.metadata['term'],
      if (item.metadata['definition'] != null)
        'definition': item.metadata['definition'],
      if (item.metadata['meaning'] != null) 'meaning': item.metadata['meaning'],
      if (item.metadata['primary_term'] != null)
        'primary_term': item.metadata['primary_term'],
      if (item.metadata['formula_expression'] != null)
        'formula_expression': item.metadata['formula_expression'],
      if (item.metadata['formula'] != null) 'formula': item.metadata['formula'],
      if (item.metadata['example'] != null) 'example': item.metadata['example'],
      if (item.metadata['concept'] != null) 'concept': item.metadata['concept'],
      if (item.metadata['statement'] != null)
        'statement': item.metadata['statement'],
    };
    final mergedMetadata = <String, Object?>{
      ...recordTraceMetadata,
      ...metadata,
    };
    final finalOptions = options
        .map((option) => option.trim())
        .where((option) => option.isNotEmpty)
        .toList(growable: false);
    final minimumOptions = switch (quizType) {
      QuizType.flashcard => 1,
      QuizType.evaluation => 1,
      QuizType.fillInTheBlanks => 1,
      QuizType.trueFalse => 2,
      QuizType.matching => 3,
      QuizType.multipleChoice => 4,
      QuizType.identification => 4,
      QuizType.multipleResponse => 4,
      null => 4,
    };
    if (finalOptions.length < minimumOptions) {
      return null;
    }
    final correctIndex = finalOptions.indexOf(answer);
    if (correctIndex < 0) {
      return null;
    }
    return SmartQuizCandidate(
      id: '${item.id}::$questionTypeId',
      question: question.trim(),
      options: finalOptions,
      correctIndex: correctIndex,
      difficulty: difficulty,
      questionTypeId: questionTypeId,
      confidence: confidence.clamp(0.0, 1.0),
      answerPayload: answerPayload,
      traceability: QuizSourceTraceModel(
        sourceRaw: item.raw,
        parsedItemId: item.id,
        sourceIndex: item.sourceIndex,
        parserType:
            (item.metadata['record_source_trace_parser'] as String?)
                    ?.trim()
                    .isNotEmpty ==
                true
            ? (item.metadata['record_source_trace_parser'] as String).trim()
            : _specializedParserRoleForItem(item),
        confidenceScore: item.confidence,
        groupId: item.groupId,
        metadata: mergedMetadata,
      ),
      metadata: mergedMetadata,
    );
  }

  double _candidateConfidence(ParsedContentItem item, List<String> options) {
    var score = item.confidence;
    if (item.groupId != null) {
      score += 0.04;
    }
    if (options.toSet().length == options.length) {
      score += 0.03;
    }
    return score.clamp(0.0, 1.0);
  }

  Map<String, Object?> _typedBlankPayload({
    required List<String> answers,
    required String blankSource,
  }) {
    final normalizedAnswers = <String>{
      for (final answer in answers)
        ...{
          answer.trim(),
          _stripLeadingArticle(answer.trim()),
        }.where((value) => value.isNotEmpty),
    }.toList(growable: false);
    return {
      'response_mode': 'typed_blank',
      'acceptable_answers': normalizedAnswers,
      'blank_source': blankSource,
    };
  }

  Map<String, Object?> _evaluationPayload({
    required String referenceAnswer,
    required List<String> keywords,
  }) {
    return {
      'response_mode': 'long_text',
      'reference_answer': referenceAnswer,
      'expected_keywords': keywords,
    };
  }

  List<String> _keywordList(String input) {
    final stopwords = <String>{
      'about',
      'after',
      'again',
      'also',
      'and',
      'are',
      'because',
      'been',
      'being',
      'between',
      'does',
      'from',
      'have',
      'into',
      'that',
      'their',
      'there',
      'these',
      'this',
      'under',
      'what',
      'when',
      'which',
      'with',
      'your',
    };
    final keywords = input
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((value) => value.trim())
        .where((value) => value.length >= 4 && !stopwords.contains(value))
        .toSet()
        .take(6)
        .toList(growable: false);
    return keywords;
  }

  List<String> _flashcardSupportOptions({
    required String answer,
    required String front,
    required String seed,
  }) {
    final values = [
      answer.trim(),
      'Review "$front" again',
      'Mark "$front" as remembered',
      'Reveal the answer for "$front"',
    ].where((value) => value.trim().isNotEmpty).toList(growable: false);
    final shift = values.isEmpty ? 0 : _seedFrom(seed) % values.length;
    return [
      for (var index = 0; index < values.length; index++)
        values[(index + shift) % values.length],
    ];
  }

  String? _maskFirstOccurrence(String text, String answer) {
    final expression = RegExp(
      '\\b${RegExp.escape(answer)}\\b',
      caseSensitive: false,
    );
    if (!expression.hasMatch(text)) {
      return null;
    }
    return text.replaceFirst(expression, '_____');
  }

  String _firstMeaningfulToken(String input) {
    final tokens = input
        .split(RegExp(r'[^A-Za-z0-9+]'))
        .map((value) => value.trim())
        .where((value) => value.length >= 3)
        .where((value) => !_isNoiseToken(value))
        .toList(growable: false);
    return tokens.isEmpty ? '' : tokens.first;
  }

  String _stripLeadingArticle(String input) {
    return input
        .replaceFirst(RegExp(r'^(?:a|an|the)\s+', caseSensitive: false), '')
        .trim();
  }

  bool _isNoiseToken(String value) {
    const stopWords = <String>{
      'the',
      'and',
      'for',
      'with',
      'that',
      'this',
      'these',
      'those',
      'from',
      'into',
      'about',
      'because',
      'while',
      'when',
      'where',
      'what',
      'which',
      'who',
      'why',
      'how',
      'using',
      'used',
      'have',
      'has',
      'had',
      'are',
      'was',
      'were',
    };
    return stopWords.contains(value.toLowerCase());
  }

  String _buildFlashcardBack({required String front, required String detail}) {
    final normalizedFront = front.trim();
    final normalizedDetail = detail.trim();
    if (normalizedFront.isEmpty) {
      return normalizedDetail;
    }
    if (normalizedDetail.isEmpty) {
      return normalizedFront;
    }
    if (normalizedDetail.toLowerCase().contains(
      normalizedFront.toLowerCase(),
    )) {
      return normalizedDetail;
    }
    return '$normalizedFront: $normalizedDetail';
  }

  String _safeFactBlankAnswer(ParsedContentItem item, String statement) {
    final subject = ((item.metadata['primary_term'] as String?) ?? item.title)
        .trim();
    if (_isSafeBlankAnswer(subject)) {
      return _stripLeadingArticle(subject);
    }

    final leadingConcept = _leadingConceptPhrase(statement);
    if (_isSafeBlankAnswer(leadingConcept)) {
      return _stripLeadingArticle(leadingConcept);
    }

    return _firstMeaningfulToken(statement);
  }

  bool _isSafeBlankAnswer(String value) {
    final normalized = _stripLeadingArticle(value.trim());
    if (normalized.length < 3 || normalized.length > 64) {
      return false;
    }
    if (_looksLikeBrokenBlankAnswer(normalized)) {
      return false;
    }
    if (!RegExp(r'[A-Za-z]').hasMatch(normalized)) {
      return false;
    }
    return normalized
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .every((token) => !_isNoiseToken(token));
  }

  bool _looksLikeBrokenBlankAnswer(String value) {
    final cleaned = value.trim();
    if (cleaned.isEmpty) {
      return true;
    }
    final alphaMatches = RegExp(r'[A-Za-z]').allMatches(cleaned).length;
    if (alphaMatches == 0) {
      return true;
    }
    final symbolMatches = RegExp(
      r'[^A-Za-z0-9\s\-]',
    ).allMatches(cleaned).length;
    final alphaRatio = alphaMatches / cleaned.length;
    return alphaRatio < 0.45 ||
        symbolMatches > math.max(2, cleaned.length ~/ 4);
  }

  String _leadingConceptPhrase(String text) {
    final normalized = text.trim();
    final triggerMatch = RegExp(
      r'^(.{2,80}?)\s+(?:is|are|has|have|includes|contains|consists of|causes|affects|results in|leads to|is used for|is responsible for|functions as|serves as|helps|allows|prevents|improves)\b',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (triggerMatch != null) {
      return triggerMatch.group(1)?.trim() ?? '';
    }
    return '';
  }

  List<List<Map<String, String>>> _pairWindows(
    List<Map<String, String>> pairs, {
    required int windowSize,
    required int maxWindows,
  }) {
    if (pairs.length < windowSize || windowSize < 3) {
      return const <List<Map<String, String>>>[];
    }
    final out = <List<Map<String, String>>>[];
    final seen = <String>{};
    void addWindow(List<Map<String, String>> window) {
      if (window.length != windowSize || out.length >= maxWindows) {
        return;
      }
      final key = window
          .map((pair) => '${pair['left']}=>${pair['right']}')
          .join('|')
          .toLowerCase();
      if (seen.add(key)) {
        out.add(window);
      }
    }

    for (var start = 0; start + windowSize <= pairs.length; start++) {
      addWindow(
        pairs.sublist(start, start + windowSize).toList(growable: false),
      );
    }
    if (out.length < maxWindows && pairs.length > windowSize) {
      for (var start = 0; start < pairs.length; start++) {
        final window = <Map<String, String>>[];
        for (var index = 0; index < windowSize; index++) {
          window.add(pairs[(start + index) % pairs.length]);
        }
        addWindow(window.toList(growable: false));
        if (out.length >= maxWindows) {
          break;
        }
      }
    }
    if (out.length < maxWindows && pairs.length > windowSize) {
      void buildCombinations(int start, List<Map<String, String>> current) {
        if (out.length >= maxWindows) {
          return;
        }
        if (current.length == windowSize) {
          addWindow(List<Map<String, String>>.from(current, growable: false));
          return;
        }
        for (var index = start; index < pairs.length; index++) {
          current.add(pairs[index]);
          buildCombinations(index + 1, current);
          current.removeLast();
          if (out.length >= maxWindows) {
            return;
          }
        }
      }

      buildCombinations(0, <Map<String, String>>[]);
    }
    return out;
  }

  List<List<ParsedContentItem>> _itemWindows(
    List<ParsedContentItem> items, {
    required int windowSize,
    required int maxWindows,
  }) {
    if (items.length < windowSize || windowSize < 2) {
      return const <List<ParsedContentItem>>[];
    }
    final out = <List<ParsedContentItem>>[];
    final seen = <String>{};
    void addWindow(List<ParsedContentItem> window) {
      if (window.length != windowSize || out.length >= maxWindows) {
        return;
      }
      final key = window.map((item) => item.id).join('|');
      if (seen.add(key)) {
        out.add(window);
      }
    }

    for (var start = 0; start + windowSize <= items.length; start++) {
      addWindow(
        items.sublist(start, start + windowSize).toList(growable: false),
      );
    }
    if (out.length < maxWindows && items.length > windowSize) {
      for (var start = 0; start < items.length; start++) {
        final window = <ParsedContentItem>[];
        for (var index = 0; index < windowSize; index++) {
          window.add(items[(start + index) % items.length]);
        }
        addWindow(window.toList(growable: false));
        if (out.length >= maxWindows) {
          break;
        }
      }
    }
    if (out.length < maxWindows && items.length > windowSize) {
      void buildCombinations(int start, List<ParsedContentItem> current) {
        if (out.length >= maxWindows) {
          return;
        }
        if (current.length == windowSize) {
          addWindow(List<ParsedContentItem>.from(current, growable: false));
          return;
        }
        for (var index = start; index < items.length; index++) {
          current.add(items[index]);
          buildCombinations(index + 1, current);
          current.removeLast();
          if (out.length >= maxWindows) {
            return;
          }
        }
      }

      buildCombinations(0, <ParsedContentItem>[]);
    }
    return out;
  }

  _EngineProfile _buildProfile({
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
    required String difficulty,
    required bool preserveSourceWording,
    required SmartQuizSubjectMode subjectMode,
  }) {
    final structuredCount = items
        .where((item) => item.isStructuredDefinition)
        .length;
    final groupedCount = items.where((item) => item.groupId != null).length;
    final averageConfidence = _averageConfidence(items);
    final subjectSensitive =
        subjectMode == SmartQuizSubjectMode.mathAlgebra ||
        subjectMode == SmartQuizSubjectMode.science;
    return _EngineProfile(
      averageConfidence: averageConfidence,
      structuredRatio: items.isEmpty
          ? 0.0
          : structuredCount / items.length.toDouble(),
      groupedRatio: items.isEmpty
          ? 0.0
          : groupedCount / items.length.toDouble(),
      messyInput: averageConfidence < 0.68 || structuredCount < 2,
      allowMatching:
          structuredCount >= 4 &&
          groups.any(
            (group) => group.confidence >= 0.64 && group.itemIds.length >= 3,
          ),
      allowTrueFalse: items.any(
        (item) =>
            item.confidence >= 0.46 &&
            item.type != ParsedContentType.unknown &&
            item.displayContent.trim().length >= 8,
      ),
      exactMode:
          difficulty == 'exact' || preserveSourceWording || subjectSensitive,
      allowPhraseVariation:
          difficulty != 'exact' &&
          !preserveSourceWording &&
          !subjectSensitive &&
          averageConfidence >= 0.82,
      subjectMode: subjectMode,
      prefersExactFallback: subjectSensitive || preserveSourceWording,
    );
  }

  _PipelineProcessingResult _runPreviewPipeline({
    required String sourceText,
    required bool preserveSourceWording,
  }) {
    final normalized = _normalizer.normalize(
      sourceText,
      preserveSourceWording: preserveSourceWording,
    );
    final stageSummaries = <SmartQuizPipelineStageSummary>[
      SmartQuizPipelineStageSummary(
        id: 'pass_1_normalize',
        label: 'Pass 1: Normalize',
        inputCount: sourceText.split('\n').length,
        outputCount: normalized.lines.where((line) => !line.isBlank).length,
        notes: const <String>[
          'Normalized line breaks, punctuation, bullets, OCR-safe spacing, and duplicate fragments.',
        ],
      ),
    ];

    final parsed = _parser.parse(normalized.lines);
    stageSummaries.add(
      SmartQuizPipelineStageSummary(
        id: 'pass_2_segment_parse',
        label: 'Pass 2: Segment and Parse',
        inputCount: normalized.lines.where((line) => !line.isBlank).length,
        outputCount: parsed.length,
        notes: const <String>[
          'Detected headings, blocks, sentence logic, and specialized parser candidates.',
        ],
      ),
    );

    final ownershipResolved = _ownershipResolver.resolve(
      lines: normalized.lines,
      items: parsed,
    );
    final recovered = _secondaryPass.recover(
      lines: normalized.lines,
      items: ownershipResolved,
    );
    final preparedItems = _dedupeParsedItems(<ParsedContentItem>[
      ...ownershipResolved,
      ...recovered,
    ]);
    final grouped = _grouper.group(
      items: preparedItems,
      lines: normalized.lines,
    );
    stageSummaries.add(
      SmartQuizPipelineStageSummary(
        id: 'pass_3_relationships',
        label: 'Pass 3: Relationships',
        inputCount: parsed.length,
        outputCount: grouped.items.length + grouped.groups.length,
        notes: <String>[
          'Resolved heading ownership and multi-line relationships.',
          if (recovered.isNotEmpty)
            'Recovered ${recovered.length} additional content candidates from contextual repair.',
        ],
      ),
    );

    final subjectMode = _subjectModeDetector.detect(
      lines: normalized.lines,
      items: grouped.items,
      groups: grouped.groups,
    );
    final initialRecords = _recordBuilder.build(
      items: grouped.items,
      groups: grouped.groups,
    );
    final initialRefinement = _runStructuredRecordRefinement(
      records: initialRecords,
      subjectMode: subjectMode,
    );
    stageSummaries.add(
      SmartQuizPipelineStageSummary(
        id: 'pass_4_records',
        label: 'Pass 4: Structured Records',
        inputCount: grouped.items.length + grouped.groups.length,
        outputCount: initialRefinement.records.length,
        notes: <String>[
          'Built structured records only from source-backed parsed content.',
          if (initialRefinement.repairedCount > 0)
            'Safely repaired ${initialRefinement.repairedCount} medium-confidence record(s).',
          if (initialRefinement.conflictResolvedCount > 0)
            'Resolved ${initialRefinement.conflictResolvedCount} competing record conflict(s).',
          if (initialRefinement.unresolvedConflictCount > 0)
            'Rejected ${initialRefinement.unresolvedConflictCount} ambiguous competing record(s).',
        ],
      ),
    );

    var finalItems = grouped.items;
    var finalGroups = grouped.groups;
    var finalRecords = initialRefinement.records;
    var recoveryDiagnostics = const _SecondPassRecoveryResult();
    var coverage = _coverageAnalyzer.analyze(
      lines: normalized.lines,
      items: finalItems,
      groups: finalGroups,
      records: finalRecords,
    );
    recoveryDiagnostics = _runSecondPassRecovery(
      normalized: normalized,
      items: finalItems,
      groups: finalGroups,
      records: finalRecords,
      coverage: coverage,
      subjectMode: subjectMode,
    );
    if (recoveryDiagnostics.recoveredItemCount > 0 ||
        recoveryDiagnostics.recoveredRecordCount > 0) {
      finalItems = recoveryDiagnostics.items;
      finalGroups = recoveryDiagnostics.groups;
      finalRecords = recoveryDiagnostics.records;
      coverage = _coverageAnalyzer.analyze(
        lines: normalized.lines,
        items: finalItems,
        groups: finalGroups,
        records: finalRecords,
      );
    }
    stageSummaries.add(
      SmartQuizPipelineStageSummary(
        id: 'pass_5_validate_recover',
        label: 'Pass 5: Validate and Recover',
        inputCount: initialRefinement.records.length,
        outputCount: finalRecords.length,
        notes: <String>[
          'Applied repair-before-reject, conflict resolution, strict validation, and targeted safe recovery.',
          if (recoveryDiagnostics.recoveredItemCount > 0)
            'Recovered ${recoveryDiagnostics.recoveredItemCount} parsed item(s) in the second pass.',
          if (recoveryDiagnostics.recoveredRecordCount > 0)
            'Recovered ${recoveryDiagnostics.recoveredRecordCount} additional validated record(s) in the second pass.',
        ],
      ),
    );
    stageSummaries.add(
      SmartQuizPipelineStageSummary(
        id: 'pass_6_generation_gate',
        label: 'Pass 6: Generation Gate',
        inputCount: finalRecords.length,
        outputCount: finalRecords.where((record) => record.isEnabled).length,
        notes: const <String>[
          'Only validated, ranked, source-traceable records remain eligible for quiz generation.',
        ],
      ),
    );

    final parserCounts = _parserCountSummary(finalItems);
    final recordCounts = <String, int>{};
    for (final record in finalRecords) {
      recordCounts[record.type.id] = (recordCounts[record.type.id] ?? 0) + 1;
    }
    final recordParserCounts = _recordParserCountSummary(finalRecords);
    final sectionCoverage = _sectionCoverageSummary(coverage);
    final topicCoverageSummary = <String, Object?>{
      for (final topic in coverage.topics)
        topic.id: <String, Object?>{
          'label': topic.label,
          'parsed_lines': topic.parsedLines,
          'grouped_lines': topic.groupedLines,
          'skipped_lines': topic.skippedLines,
          'low_confidence_lines': topic.lowConfidenceLines,
          'total_lines': topic.totalLines,
          'coverage_ratio': topic.totalLines <= 0
              ? 0.0
              : (topic.parsedLines + topic.groupedLines) / topic.totalLines,
        },
    };
    final skippedTopicDiagnostics = <Map<String, Object?>>[];
    var fullyUncoveredTopicCount = 0;
    var heavilySkippedTopicCount = 0;
    for (final topic in coverage.topics) {
      final coveredLines = topic.parsedLines + topic.groupedLines;
      final uncoveredLines = topic.skippedLines + topic.lowConfidenceLines;
      final coverageRatio = topic.totalLines <= 0
          ? 0.0
          : coveredLines / topic.totalLines;
      if (uncoveredLines <= 0 && coverageRatio >= 0.96) {
        continue;
      }
      if (topic.totalLines > 0 && coveredLines <= 0) {
        fullyUncoveredTopicCount += 1;
      }
      if (topic.totalLines > 0 && coverageRatio < 0.45) {
        heavilySkippedTopicCount += 1;
      }
      skippedTopicDiagnostics.add(<String, Object?>{
        'topic_id': topic.id,
        'label': topic.label,
        'covered_lines': coveredLines,
        'parsed_lines': topic.parsedLines,
        'grouped_lines': topic.groupedLines,
        'skipped_lines': topic.skippedLines,
        'low_confidence_lines': topic.lowConfidenceLines,
        'uncovered_lines': uncoveredLines,
        'total_lines': topic.totalLines,
        'coverage_ratio': coverageRatio,
      });
    }
    skippedTopicDiagnostics.sort((left, right) {
      final rightUncovered = (right['uncovered_lines'] as num?)?.toInt() ?? 0;
      final leftUncovered = (left['uncovered_lines'] as num?)?.toInt() ?? 0;
      final byUncovered = rightUncovered.compareTo(leftUncovered);
      if (byUncovered != 0) {
        return byUncovered;
      }
      final rightCoverage =
          (right['coverage_ratio'] as num?)?.toDouble() ?? 0.0;
      final leftCoverage = (left['coverage_ratio'] as num?)?.toDouble() ?? 0.0;
      return leftCoverage.compareTo(rightCoverage);
    });
    final recordTopicCounts = <String, int>{};
    final recordTopicTypeCounts = <String, Map<String, int>>{};
    final qualityBucketCounts = <String, int>{};
    var traceableRecordCount = 0;
    var definitionReadyRecordCount = 0;
    for (final record in finalRecords) {
      final topicKey =
          ((record.topicId ?? record.sectionId ?? 'ungrouped').trim().isEmpty)
          ? 'ungrouped'
          : (record.topicId ?? record.sectionId ?? 'ungrouped').trim();
      recordTopicCounts[topicKey] = (recordTopicCounts[topicKey] ?? 0) + 1;
      final topicTypeCounts = recordTopicTypeCounts.putIfAbsent(
        topicKey,
        () => <String, int>{},
      );
      topicTypeCounts[record.type.id] =
          (topicTypeCounts[record.type.id] ?? 0) + 1;

      final bucket =
          '${record.metadata['record_quality_bucket'] ?? _recordQualityBucket(_safeNumericValue(record.metadata['generation_safety_score'], fallback: record.confidence))}'
              .trim();
      if (bucket.isNotEmpty) {
        qualityBucketCounts[bucket] = (qualityBucketCounts[bucket] ?? 0) + 1;
      }
      if (_safeNumericValue(
            record.metadata['source_traceability_score'],
            fallback: _recordSourceTraceabilityScore(record),
          ) >=
          _minimumTraceabilityScoreForRecord(record)) {
        traceableRecordCount += 1;
      }
      if (!_recordNeedsDefinitionEvidence(record) ||
          _safeNumericValue(
                record.metadata['definition_evidence_score'],
                fallback: _recordDefinitionEvidenceScore(record),
              ) >=
              0.72) {
        definitionReadyRecordCount += 1;
      }
    }

    var dominantTopicId = '';
    var dominantTopicCount = 0;
    for (final entry in recordTopicCounts.entries) {
      if (entry.value > dominantTopicCount) {
        dominantTopicCount = entry.value;
        dominantTopicId = entry.key;
      }
    }
    final dominantTopicShare = finalRecords.isEmpty
        ? 0.0
        : dominantTopicCount / finalRecords.length;

    final weakAreas = <String>{
      ...initialRefinement.weakAreas,
      ...recoveryDiagnostics.weakAreas,
      if (coverage.lowConfidenceLineCount > 0)
        'Some source lines remain low-confidence and are intentionally excluded from generation.',
      if (coverage.uncoveredUsefulCandidateCount > 0)
        'Some potentially useful lines remain uncovered after the safe recovery pass.',
      if (fullyUncoveredTopicCount > 0)
        'Some detected topics still have no covered lines and remain underrepresented in generated quiz content.',
      if (heavilySkippedTopicCount > 0)
        'Some topics are only partially covered; review skipped-topic diagnostics before final generation.',
      if (dominantTopicShare >= 0.68 && recordTopicCounts.length >= 2)
        'Validated records are concentrated in one topic; later sections may still be underrepresented.',
      if (finalRecords.isEmpty)
        'No validated records survived the deterministic safety gates for this source.',
    }.toList(growable: false);

    final diagnostics = SmartQuizDiagnostics(
      subjectMode: subjectMode,
      stageSummaries: stageSummaries,
      parserCounts: parserCounts,
      recordCounts: recordCounts,
      skippedReasonCounts: coverage.skipReasons,
      sectionCoverage: sectionCoverage,
      weakAreas: weakAreas,
      repairedRecordCount:
          initialRefinement.repairedCount + recoveryDiagnostics.repairedCount,
      rejectedRecordCount:
          initialRefinement.rejectedCount + recoveryDiagnostics.rejectedCount,
      conflictResolvedCount:
          initialRefinement.conflictResolvedCount +
          recoveryDiagnostics.conflictResolvedCount,
      unresolvedConflictCount:
          initialRefinement.unresolvedConflictCount +
          recoveryDiagnostics.unresolvedConflictCount,
      secondPassRecoveredItemCount: recoveryDiagnostics.recoveredItemCount,
      secondPassRecoveredRecordCount: recoveryDiagnostics.recoveredRecordCount,
      validatedRecordCount: finalRecords.length,
      rankedRecordCount: finalRecords.length,
      metadata: <String, Object?>{
        'preserve_source_wording': preserveSourceWording,
        'line_count': normalized.lines.length,
        'record_parser_counts': recordParserCounts,
        'quality_bucket_counts': qualityBucketCounts,
        'traceable_record_count': traceableRecordCount,
        'definition_ready_record_count': definitionReadyRecordCount,
        'topic_coverage_summary': topicCoverageSummary,
        'record_topic_distribution': {
          for (final entry in recordTopicCounts.entries) entry.key: entry.value,
        },
        'record_topic_distribution_by_type': {
          for (final entry in recordTopicTypeCounts.entries)
            entry.key: {
              for (final typeCount in entry.value.entries)
                typeCount.key: typeCount.value,
            },
        },
        'dominant_record_topic_id': dominantTopicId,
        'dominant_record_topic_share': dominantTopicShare,
        'skipped_topic_diagnostics': skippedTopicDiagnostics,
        'fully_uncovered_topic_count': fullyUncoveredTopicCount,
        'heavily_skipped_topic_count': heavilySkippedTopicCount,
        'coverage_totals': <String, Object?>{
          'total_lines': coverage.totalLineCount,
          'parsed_lines': coverage.parsedLineCount,
          'grouped_lines': coverage.groupedLineCount,
          'skipped_lines': coverage.skippedLineCount,
          'low_confidence_lines': coverage.lowConfidenceLineCount,
          'uncovered_useful_candidate_count':
              coverage.uncoveredUsefulCandidateCount,
        },
        'second_pass_recovery': <String, Object?>{
          'candidate_line_count': recoveryDiagnostics.candidateLineCount,
          'recovered_item_count': recoveryDiagnostics.recoveredItemCount,
          'recovered_record_count': recoveryDiagnostics.recoveredRecordCount,
          'reason_counts': {
            for (final entry
                in recoveryDiagnostics.recoveryReasonCounts.entries)
              entry.key: entry.value,
          },
          'candidate_topic_counts': {
            for (final entry
                in recoveryDiagnostics.recoveryCandidateTopicCounts.entries)
              entry.key: entry.value,
          },
        },
      },
    );

    return _PipelineProcessingResult(
      normalized: normalized,
      items: finalItems,
      groups: finalGroups,
      records: finalRecords,
      coverage: coverage,
      diagnostics: diagnostics,
      subjectMode: subjectMode,
    );
  }

  _RecordRefinementResult _runStructuredRecordRefinement({
    required List<StructuredQuizRecord> records,
    required SmartQuizSubjectMode subjectMode,
  }) {
    final repaired = _recordRepairPass.repair(
      records: records,
      subjectMode: subjectMode,
      builder: _recordBuilder,
    );
    final conflictResolved = _conflictResolver.resolve(
      records: repaired.records,
      subjectMode: subjectMode,
    );
    final ranked = _recordSafetyRanker.rank(
      conflictResolved.records,
      subjectMode: subjectMode,
    );
    final validated = ranked
        .where((record) => _recordPassesStrictValidation(record))
        .toList(growable: false);
    return _RecordRefinementResult(
      records: validated,
      repairedCount: repaired.repairedCount,
      rejectedCount:
          repaired.rejectedCount +
          (ranked.length - validated.length).clamp(0, ranked.length),
      conflictResolvedCount: conflictResolved.resolvedCount,
      unresolvedConflictCount: conflictResolved.unresolvedCount,
      weakAreas: <String>[...repaired.weakAreas, ...conflictResolved.weakAreas],
    );
  }

  _SecondPassRecoveryResult _runSecondPassRecovery({
    required _NormalizationResult normalized,
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
    required List<StructuredQuizRecord> records,
    required StructuredCoverageReport coverage,
    required SmartQuizSubjectMode subjectMode,
  }) {
    if (coverage.uncoveredUsefulCandidates.isEmpty) {
      return const _SecondPassRecoveryResult();
    }

    final candidateLineIndexes = <int>{};
    final recoveryReasonCounts = <String, int>{};
    final recoveryCandidateTopicCounts = <String, int>{};
    final linePositionByIndex = <int, int>{
      for (var index = 0; index < normalized.lines.length; index++)
        normalized.lines[index].index: index,
    };

    String normalizeTopicKey(String? topicId, String? sectionId) {
      final raw = (topicId ?? sectionId ?? 'ungrouped').trim();
      return raw.isEmpty ? 'ungrouped' : raw;
    }

    void includeRecoveryLine({
      required int lineIndex,
      required String recoveryReason,
      required String topicKey,
    }) {
      final wasNew = candidateLineIndexes.add(lineIndex);
      if (wasNew) {
        recoveryReasonCounts[recoveryReason] =
            (recoveryReasonCounts[recoveryReason] ?? 0) + 1;
        recoveryCandidateTopicCounts[topicKey] =
            (recoveryCandidateTopicCounts[topicKey] ?? 0) + 1;
      }

      final currentPosition = linePositionByIndex[lineIndex];
      if (currentPosition == null) {
        return;
      }

      for (var delta = -1; delta <= 1; delta++) {
        final nearbyPosition = currentPosition + delta;
        if (nearbyPosition < 0 || nearbyPosition >= normalized.lines.length) {
          continue;
        }
        final nearby = normalized.lines[nearbyPosition];
        if (!nearby.isBlank) {
          candidateLineIndexes.add(nearby.index);
        }
      }

      for (var lookBack = 1; lookBack <= 3; lookBack++) {
        final headingPosition = currentPosition - lookBack;
        if (headingPosition < 0) {
          break;
        }
        final headingCandidate = normalized.lines[headingPosition];
        if (headingCandidate.isBlank) {
          continue;
        }
        final nextMeaningful = _parser._nextMeaningfulLine(
          normalized.lines,
          headingPosition + 1,
        );
        if (_parser._isHeadingCandidate(
          headingCandidate.text,
          nextMeaningful,
        )) {
          candidateLineIndexes.add(headingCandidate.index);
          break;
        }
      }
    }

    for (final entry in coverage.uncoveredUsefulCandidates) {
      final recoveryReason = _recoveryReasonForLine(entry.text);
      if (recoveryReason == null) {
        continue;
      }

      includeRecoveryLine(
        lineIndex: entry.lineIndex,
        recoveryReason: recoveryReason,
        topicKey: normalizeTopicKey(entry.topicId, entry.sectionId),
      );
    }

    final uncoveredEntriesByTopic = <String, List<StructuredCoverageEntry>>{};
    for (final entry in coverage.entries) {
      if (entry.status != StructuredCoverageStatus.skipped &&
          entry.status != StructuredCoverageStatus.lowConfidence) {
        continue;
      }
      final topicKey = normalizeTopicKey(entry.topicId, entry.sectionId);
      uncoveredEntriesByTopic
          .putIfAbsent(topicKey, () => <StructuredCoverageEntry>[])
          .add(entry);
    }

    for (final topic in coverage.topics) {
      if (topic.totalLines <= 0) {
        continue;
      }
      final coveredLines = topic.parsedLines + topic.groupedLines;
      final uncoveredLines = topic.skippedLines + topic.lowConfidenceLines;
      final coverageRatio = coveredLines / topic.totalLines;
      if (uncoveredLines <= 0) {
        continue;
      }
      // Target weak topics even when lines do not match strict keyword triggers.
      if (coverageRatio >= 0.72 && uncoveredLines <= 2) {
        continue;
      }

      final weakEntries =
          uncoveredEntriesByTopic[normalizeTopicKey(topic.id, topic.id)] ??
          const <StructuredCoverageEntry>[];
      if (weakEntries.isEmpty) {
        continue;
      }

      final sortedWeakEntries = weakEntries.toList(growable: false)
        ..sort((left, right) => left.lineIndex.compareTo(right.lineIndex));
      var addedForTopic = 0;
      for (final entry in sortedWeakEntries) {
        String? reason = _recoveryReasonForLine(entry.text);
        if (reason == null) {
          final cleaned = entry.text.trim();
          if (cleaned.length >= 20 &&
              !_looksLikeWeakKeywordBag(cleaned) &&
              _looksLikeExplanatoryTextShape(cleaned)) {
            reason = 'topic_gap_explanatory';
          } else if (_looksLikeCanonicalFormulaShape(cleaned)) {
            reason = 'topic_gap_formula';
          }
        }
        if (reason == null) {
          continue;
        }
        includeRecoveryLine(
          lineIndex: entry.lineIndex,
          recoveryReason: reason,
          topicKey: normalizeTopicKey(entry.topicId, entry.sectionId),
        );
        addedForTopic += 1;
        if (addedForTopic >= 8) {
          break;
        }
      }
    }

    if (candidateLineIndexes.isEmpty) {
      return _SecondPassRecoveryResult(
        recoveryReasonCounts: recoveryReasonCounts,
        recoveryCandidateTopicCounts: recoveryCandidateTopicCounts,
        candidateLineCount: 0,
        weakAreas: const <String>[
          'Potentially useful uncovered lines were detected, but none met strict safe-recovery constraints.',
        ],
      );
    }

    final recoveryLines =
        normalized.lines
            .where((line) => candidateLineIndexes.contains(line.index))
            .toList(growable: false)
          ..sort((left, right) => left.index.compareTo(right.index));
    if (recoveryLines.isEmpty) {
      return _SecondPassRecoveryResult(
        recoveryReasonCounts: recoveryReasonCounts,
        recoveryCandidateTopicCounts: recoveryCandidateTopicCounts,
        candidateLineCount: 0,
      );
    }

    final reparsed = _parser.parse(recoveryLines);
    if (reparsed.isEmpty) {
      return _SecondPassRecoveryResult(
        recoveryReasonCounts: recoveryReasonCounts,
        recoveryCandidateTopicCounts: recoveryCandidateTopicCounts,
        candidateLineCount: recoveryLines.length,
        weakAreas: const <String>[
          'Recovery lines were reparsed, but no additional safe structures were extracted.',
        ],
      );
    }

    final resolved = _ownershipResolver.resolve(
      lines: normalized.lines,
      items: reparsed,
    );
    final recovered = _secondaryPass.recover(
      lines: normalized.lines,
      items: resolved,
    );
    final mergedItems = _dedupeParsedItems(<ParsedContentItem>[
      ...items,
      ...resolved,
      ...recovered,
    ]);
    if (mergedItems.length == items.length) {
      return _SecondPassRecoveryResult(
        recoveryReasonCounts: recoveryReasonCounts,
        recoveryCandidateTopicCounts: recoveryCandidateTopicCounts,
        candidateLineCount: recoveryLines.length,
        weakAreas: const <String>[
          'Recovery pass found additional candidates, but no new unique parsed items survived deduplication.',
        ],
      );
    }

    final regrouped = _grouper.group(
      items: mergedItems,
      lines: normalized.lines,
    );
    final rebuiltRecords = _runStructuredRecordRefinement(
      records: _recordBuilder.build(
        items: regrouped.items,
        groups: regrouped.groups,
      ),
      subjectMode: subjectMode,
    );
    return _SecondPassRecoveryResult(
      items: regrouped.items,
      groups: regrouped.groups,
      records: rebuiltRecords.records,
      recoveredItemCount: (regrouped.items.length - items.length).clamp(
        0,
        regrouped.items.length,
      ),
      recoveredRecordCount: (rebuiltRecords.records.length - records.length)
          .clamp(0, rebuiltRecords.records.length),
      repairedCount: rebuiltRecords.repairedCount,
      rejectedCount: rebuiltRecords.rejectedCount,
      conflictResolvedCount: rebuiltRecords.conflictResolvedCount,
      unresolvedConflictCount: rebuiltRecords.unresolvedConflictCount,
      weakAreas: rebuiltRecords.weakAreas,
      recoveryReasonCounts: recoveryReasonCounts,
      recoveryCandidateTopicCounts: recoveryCandidateTopicCounts,
      candidateLineCount: recoveryLines.length,
    );
  }

  Map<String, int> _parserCountSummary(List<ParsedContentItem> items) {
    final counts = <String, int>{};
    for (final item in items) {
      final role = _specializedParserRoleForItem(item);
      counts[role] = (counts[role] ?? 0) + 1;
    }
    return counts;
  }

  Map<String, int> _recordParserCountSummary(
    List<StructuredQuizRecord> records,
  ) {
    final counts = <String, int>{};
    for (final record in records) {
      final parserId =
          '${record.metadata['record_builder_parser_id'] ?? record.sourceTrace?.metadata['record_builder_parser_id'] ?? ''}'
              .trim();
      if (parserId.isEmpty) {
        continue;
      }
      counts[parserId] = (counts[parserId] ?? 0) + 1;
    }
    return counts;
  }

  Map<String, double> _sectionCoverageSummary(
    StructuredCoverageReport coverage,
  ) {
    final summary = <String, double>{};
    for (final topic in coverage.topics) {
      if (topic.totalLines <= 0) {
        continue;
      }
      summary[topic.label] =
          (topic.parsedLines + topic.groupedLines) / topic.totalLines;
    }
    return summary;
  }

  String? _recoveryReasonForLine(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) {
      return null;
    }
    if (RegExp(
      r'\b(?:formula for|equation|expression|where\s+[A-Za-z]\s+is|step\s*\d+|phase\s*\d+|stage\s*\d+)\b',
      caseSensitive: false,
    ).hasMatch(cleaned)) {
      return 'formula_or_variable_signal';
    }
    if (RegExp(
      r'\b(?:means|refers to|is defined as|is defined by|is called|is known as|is described as|is described in terms of|is explained as|can be explained as|is characterized by|can be identified by|is determined by|is based on|occurs when|happens when|involves|requires)\b',
      caseSensitive: false,
    ).hasMatch(cleaned)) {
      return 'definition_signal';
    }
    if (RegExp(
      r'\b(?:for example|for instance|such as|including|steps in|stages of|process of|first|second|next|then|finally|because|therefore|thus|as a result|used to|serves to|functions to|in order to|depends on|associated with|differs from|whereas|unlike)\b',
      caseSensitive: false,
    ).hasMatch(cleaned)) {
      return 'relationship_signal';
    }
    if (cleaned.length >= 18 &&
        !_looksLikeWeakKeywordBag(cleaned) &&
        (_looksLikeExplanatoryTextShape(cleaned) ||
            _looksLikeCanonicalFormulaShape(cleaned))) {
      return 'explanatory_sentence';
    }
    return null;
  }

  bool _recordPassesStrictValidation(StructuredQuizRecord record) {
    if (!_recordBuilder._isValidRecord(record)) {
      return false;
    }
    final sourceTrace = record.sourceTrace;
    if (sourceTrace == null ||
        sourceTrace.sourceRaw.trim().isEmpty ||
        sourceTrace.parserType.trim().isEmpty) {
      return false;
    }
    final builderParserId =
        '${record.metadata['record_builder_parser_id'] ?? sourceTrace.metadata['record_builder_parser_id'] ?? ''}'
            .trim();
    if (builderParserId.isEmpty) {
      return false;
    }
    if (sourceTrace.sourceItemIds.isEmpty ||
        sourceTrace.startLineIndex > sourceTrace.endLineIndex) {
      return false;
    }
    if ((record.topicId ?? '').trim().isEmpty &&
        (sourceTrace.topicId ?? '').trim().isNotEmpty) {
      return false;
    }
    if ((record.sectionId ?? '').trim().isEmpty &&
        (sourceTrace.sectionId ?? '').trim().isNotEmpty) {
      return false;
    }
    if ((record.topicId ?? '').trim().isNotEmpty &&
        (sourceTrace.topicId ?? '').trim().isNotEmpty &&
        record.topicId != sourceTrace.topicId) {
      return false;
    }
    if ((record.sectionId ?? '').trim().isNotEmpty &&
        (sourceTrace.sectionId ?? '').trim().isNotEmpty &&
        record.sectionId != sourceTrace.sectionId) {
      return false;
    }
    final traceabilityScore = _safeNumericValue(
      record.metadata['source_traceability_score'],
      fallback: _recordSourceTraceabilityScore(record),
    );
    final structuralScore = _safeNumericValue(
      record.metadata['structural_relationship_score'],
      fallback: _recordStructuralRelationshipScore(record),
    );
    final sentenceLogicScore = _safeNumericValue(
      record.metadata['sentence_logic_score'],
      fallback: _recordSentenceLogicScore(record),
    );
    final definitionEvidenceScore = _safeNumericValue(
      record.metadata['definition_evidence_score'],
      fallback: _recordDefinitionEvidenceScore(record),
    );
    final ambiguityPenalty = _safeNumericValue(
      record.metadata['ambiguity_penalty'],
      fallback: _recordAmbiguityPenalty(record),
    );
    if (traceabilityScore < _minimumTraceabilityScoreForRecord(record)) {
      return false;
    }
    if (_isMeaningBearingRecordType(record.type) &&
        structuralScore < 0.54 &&
        sentenceLogicScore < 0.6) {
      return false;
    }
    if (_recordNeedsDefinitionEvidence(record) &&
        definitionEvidenceScore < 0.72) {
      return false;
    }
    if (ambiguityPenalty > 0.24) {
      return false;
    }
    if (_isMeaningBearingRecordType(record.type)) {
      final title = record.title.trim();
      final content = record.content.trim();
      final relationshipKind =
          '${record.fields['relationship_kind'] ?? record.metadata['relationship_kind'] ?? ''}'
              .trim();
      final definitionPattern =
          '${record.fields['definition_pattern'] ?? record.metadata['definition_pattern'] ?? ''}'
              .trim();
      final explanationSupported =
          _looksLikeExplanatoryTextShape(content) ||
          relationshipKind == 'function_purpose' ||
          definitionPattern.isNotEmpty ||
          record.type == StructuredRecordType.formulaExplanation ||
          record.type == StructuredRecordType.variableMeaning ||
          record.type == StructuredRecordType.acronymMeaning ||
          record.type == StructuredRecordType.theoremRuleStatement;
      final explanationLike =
          explanationSupported && !_looksLikeWeakKeywordBag(content);
      if (title.isEmpty || content.isEmpty || !explanationLike) {
        return false;
      }
    }
    if (_isSubjectSensitiveRecordType(record.type) &&
        record.confidence < 0.52 &&
        record.metadata['exact_mode_recommended'] != true) {
      return false;
    }
    if (record.metadata['ambiguous_conflict_rejected'] == true) {
      return false;
    }
    return true;
  }

  List<StructuredQuizRecord> _prioritizeRecordsForGeneration(
    List<StructuredQuizRecord> records, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    final ranked =
        _recordSafetyRanker
            .rank(records, subjectMode: subjectMode)
            .toList(growable: false)
          ..sort((left, right) {
            final safety =
                _safeNumericValue(
                  right.metadata['generation_safety_score'],
                ).compareTo(
                  _safeNumericValue(left.metadata['generation_safety_score']),
                );
            if (safety != 0) {
              return safety;
            }
            final confidence = right.confidence.compareTo(left.confidence);
            if (confidence != 0) {
              return confidence;
            }
            return left.sourceIndex.compareTo(right.sourceIndex);
          });
    return ranked;
  }

  Map<QuizType, int> _resolveTargets(SmartQuizGenerationConfig config) {
    if (config.perTypeTargetCounts.isNotEmpty) {
      return {
        for (final entry in config.perTypeTargetCounts.entries)
          if (entry.value > 0) entry.key: entry.value,
      };
    }
    final selected = config.quizTypes.isEmpty
        ? allQuizTypes().toList()
        : config.quizTypes.toList();
    final countPerType = (config.targetCount / math.max(1, selected.length))
        .ceil();
    return {for (final type in selected) type: countPerType};
  }

  List<QuizType> _questionTypeOrder(List<QuizType> input) {
    const order = [
      QuizType.fillInTheBlanks,
      QuizType.identification,
      QuizType.matching,
      QuizType.multipleResponse,
      QuizType.multipleChoice,
      QuizType.evaluation,
      QuizType.trueFalse,
      QuizType.flashcard,
    ];
    return order.where(input.contains).toList(growable: false);
  }

  List<SmartQuizCandidate> _selectCandidatesForRequestedCounts(
    List<SmartQuizCandidate> ranked, {
    required Map<QuizType, int> targets,
    required SmartQuizSubjectMode subjectMode,
  }) {
    final selected = <SmartQuizCandidate>[];
    final usedKeys = <String>{};
    final totalTarget = targets.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    for (final type in _questionTypeOrder(targets.keys.toList())) {
      final target = targets[type] ?? 0;
      if (target <= 0) {
        continue;
      }
      final typeCandidates = _sortedCandidatesForSelection(
        ranked
            .where((candidate) => candidate.questionTypeId == type.id)
            .toList(growable: false),
        subjectMode: subjectMode,
      );
      if (type == QuizType.trueFalse) {
        selected.addAll(
          _selectTrueFalseCandidatesForTarget(
            typeCandidates,
            target: target,
            usedKeys: usedKeys,
          ),
        );
        continue;
      }
      final usedRecordIdsForType = <String>{};
      for (final candidate in typeCandidates) {
        if (_countByType(selected, type.id) >= target) {
          break;
        }
        final recordId = _candidateRecordId(candidate);
        if (recordId.isNotEmpty && usedRecordIdsForType.contains(recordId)) {
          continue;
        }
        final key = _smartQuizCandidateUniquenessKey(candidate);
        if (!usedKeys.add(key)) {
          continue;
        }
        selected.add(candidate);
        if (recordId.isNotEmpty) {
          usedRecordIdsForType.add(recordId);
        }
      }
      for (final candidate in typeCandidates) {
        if (_countByType(selected, type.id) >= target) {
          break;
        }
        final key = _smartQuizCandidateUniquenessKey(candidate);
        if (!usedKeys.add(key)) {
          continue;
        }
        selected.add(candidate);
      }
    }
    if (selected.length >= totalTarget) {
      return selected;
    }
    final fallbackCandidates = ranked.where(
      (candidate) => candidate.metadata['exact_fallback'] == true,
    );
    for (final candidate in fallbackCandidates) {
      if (selected.length >= totalTarget) {
        break;
      }
      final key = _smartQuizCandidateUniquenessKey(candidate);
      if (!usedKeys.add(key)) {
        continue;
      }
      selected.add(candidate);
    }
    return selected;
  }

  List<SmartQuizCandidate> _selectTopCandidatesWithTrueFalseBalance(
    List<SmartQuizCandidate> ranked, {
    required int targetCount,
    required Set<QuizType> quizTypes,
    required SmartQuizSubjectMode subjectMode,
  }) {
    final requested = quizTypes.isEmpty ? allQuizTypes() : quizTypes;
    if (!(requested.length == 1 && requested.contains(QuizType.trueFalse))) {
      return ranked.take(targetCount).toList(growable: false);
    }
    final typeCandidates = _sortedCandidatesForSelection(
      ranked
          .where(
            (candidate) => candidate.questionTypeId == QuizType.trueFalse.id,
          )
          .toList(growable: false),
      subjectMode: subjectMode,
    );
    return _selectTrueFalseCandidatesForTarget(
      typeCandidates,
      target: targetCount,
      usedKeys: <String>{},
    );
  }

  List<SmartQuizCandidate> _sortedCandidatesForSelection(
    List<SmartQuizCandidate> candidates, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    return candidates.toList(growable: false)..sort((left, right) {
      final selectionScore = _candidateSelectionScore(
        right,
        subjectMode: subjectMode,
      ).compareTo(_candidateSelectionScore(left, subjectMode: subjectMode));
      if (selectionScore != 0) {
        return selectionScore;
      }
      final priority = _candidateRankingPriority(
        right,
        subjectMode: subjectMode,
      ).compareTo(_candidateRankingPriority(left, subjectMode: subjectMode));
      if (priority != 0) {
        return priority;
      }
      return left.traceability.sourceIndex.compareTo(
        right.traceability.sourceIndex,
      );
    });
  }

  List<SmartQuizCandidate> _selectTrueFalseCandidatesForTarget(
    List<SmartQuizCandidate> typeCandidates, {
    required int target,
    required Set<String> usedKeys,
  }) {
    if (target <= 0 || typeCandidates.isEmpty) {
      return const <SmartQuizCandidate>[];
    }

    final truePool = typeCandidates
        .where((candidate) => _trueFalseAnswerLabel(candidate) == 'true')
        .toList(growable: true);
    final falsePool = typeCandidates
        .where((candidate) => _trueFalseAnswerLabel(candidate) == 'false')
        .toList(growable: true);

    final desiredFalse = _desiredFalseCountForTarget(
      targetCount: target,
      availableTrue: truePool.length,
      availableFalse: falsePool.length,
      seed: 'tf-target:$target:${typeCandidates.length}',
    );
    final desiredTrue = target - desiredFalse;

    final selected = <SmartQuizCandidate>[];
    final usedRecordIdsForType = <String>{};
    var selectedFalse = 0;
    var selectedTrue = 0;

    void pickFrom(
      List<SmartQuizCandidate> pool, {
      required bool allowRepeatedRecord,
      required bool isFalsePool,
      required int desiredCount,
    }) {
      if (desiredCount <= 0) {
        return;
      }
      var index = 0;
      while (index < pool.length && selected.length < target) {
        if (isFalsePool && selectedFalse >= desiredCount) {
          break;
        }
        if (!isFalsePool && selectedTrue >= desiredCount) {
          break;
        }
        final candidate = pool[index];
        final key = _smartQuizCandidateUniquenessKey(candidate);
        final recordId = _candidateRecordId(candidate);
        final canUseRecord =
            allowRepeatedRecord ||
            recordId.isEmpty ||
            !usedRecordIdsForType.contains(recordId);
        if (usedKeys.contains(key) || !canUseRecord) {
          index += 1;
          continue;
        }
        usedKeys.add(key);
        selected.add(candidate);
        if (recordId.isNotEmpty) {
          usedRecordIdsForType.add(recordId);
        }
        if (isFalsePool) {
          selectedFalse += 1;
        } else {
          selectedTrue += 1;
        }
        pool.removeAt(index);
      }
    }

    pickFrom(
      falsePool,
      allowRepeatedRecord: false,
      isFalsePool: true,
      desiredCount: desiredFalse,
    );
    pickFrom(
      truePool,
      allowRepeatedRecord: false,
      isFalsePool: false,
      desiredCount: desiredTrue,
    );
    pickFrom(
      falsePool,
      allowRepeatedRecord: true,
      isFalsePool: true,
      desiredCount: desiredFalse,
    );
    pickFrom(
      truePool,
      allowRepeatedRecord: true,
      isFalsePool: false,
      desiredCount: desiredTrue,
    );

    for (final candidate in typeCandidates) {
      if (selected.length >= target) {
        break;
      }
      final key = _smartQuizCandidateUniquenessKey(candidate);
      if (!usedKeys.add(key)) {
        continue;
      }
      selected.add(candidate);
    }

    return selected;
  }

  int _countByType(List<SmartQuizCandidate> candidates, String typeId) {
    return candidates
        .where((candidate) => candidate.questionTypeId == typeId)
        .length;
  }

  bool _supportsQuizTypeForSource({
    required ParsedContentItem item,
    required TopicGroup? group,
    required QuizType requestedType,
  }) {
    final itemSupported = _supportedQuizTypeIds(item.metadata);
    if (itemSupported != null && !itemSupported.contains(requestedType.id)) {
      return false;
    }
    if (group != null) {
      final groupSupported = _supportedQuizTypeIds(group.metadata);
      if (groupSupported != null &&
          !groupSupported.contains(requestedType.id)) {
        return false;
      }
    }
    return true;
  }

  bool _groupSupportsQuizType(TopicGroup group, QuizType requestedType) {
    final supported = _supportedQuizTypeIds(group.metadata);
    return supported == null || supported.contains(requestedType.id);
  }

  Set<String>? _supportedQuizTypeIds(Map<String, Object?> metadata) {
    final raw = metadata['record_supported_quiz_type_ids'];
    if (raw is! List) {
      return null;
    }
    final values = raw
        .map((value) => '$value'.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    return values.isEmpty ? null : values;
  }

  int _estimateQuestionCountFromRecords({
    required List<StructuredQuizRecord> records,
    required Set<QuizType> quizTypes,
    required int targetCount,
    required String difficulty,
  }) {
    final selected = quizTypes.isEmpty ? allQuizTypes() : quizTypes;
    final enabledRecords = records
        .where((record) => record.isEnabled)
        .toList(growable: false);
    final countsByType = <StructuredRecordType, int>{
      for (final type in StructuredRecordType.values)
        type: enabledRecords.where((record) => record.type == type).length,
    };
    final directSupportCount = {
      for (final type in selected)
        type: enabledRecords
            .where((record) => record.supportedQuizTypes.contains(type))
            .length,
    };
    final groupedItems =
        (countsByType[StructuredRecordType.categoryItems] ?? 0) +
        (countsByType[StructuredRecordType.processSteps] ?? 0);
    final matchingPairs = countsByType[StructuredRecordType.matchingPairs] ?? 0;
    var estimate = 0;
    for (final type in selected) {
      switch (type) {
        case QuizType.fillInTheBlanks:
          estimate += directSupportCount[type] ?? 0;
          break;
        case QuizType.identification:
          estimate += directSupportCount[type] ?? 0;
          break;
        case QuizType.multipleChoice:
          estimate += (directSupportCount[type] ?? 0) + groupedItems;
          break;
        case QuizType.evaluation:
          estimate += (directSupportCount[type] ?? 0) + groupedItems;
          break;
        case QuizType.flashcard:
          estimate += directSupportCount[type] ?? 0;
          break;
        case QuizType.matching:
          estimate += matchingPairs > 0
              ? math.max(1, matchingPairs * 2)
              : groupedItems > 0
              ? groupedItems
              : 0;
          break;
        case QuizType.trueFalse:
          estimate += difficulty == 'exact'
              ? (directSupportCount[type] ?? 0) * 2
              : math.min(
                  ((directSupportCount[type] ?? 0) * 2) +
                      (countsByType[StructuredRecordType.promptKeyPoints] ?? 0),
                  targetCount * 2,
                );
          break;
        case QuizType.multipleResponse:
          estimate += groupedItems > 0
              ? groupedItems * 3
              : matchingPairs >= 1
              ? 1
              : 0;
          break;
      }
    }
    final anySupport = directSupportCount.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    if (estimate == 0 && anySupport > 0) {
      estimate = math.min(anySupport, math.max(1, targetCount));
    }
    return estimate.clamp(0, targetCount * 2);
  }

  double _averageRecordConfidence(List<StructuredQuizRecord> records) {
    if (records.isEmpty) {
      return 0.0;
    }
    final total = records.fold<double>(
      0,
      (sum, record) => sum + record.confidence,
    );
    return total / records.length;
  }

  double _averageConfidence(List<ParsedContentItem> items) {
    if (items.isEmpty) {
      return 0.0;
    }
    final total = items.fold<double>(0, (sum, item) => sum + item.confidence);
    return total / items.length;
  }

  List<ParsedContentItem> _dedupeParsedItems(List<ParsedContentItem> items) {
    final byKey = <String, ParsedContentItem>{};
    for (final item in items) {
      final key = _parsedItemUniquenessKey(item);
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = item;
        continue;
      }
      final preferred = item.confidence >= existing.confidence
          ? item
          : existing;
      byKey[key] = preferred.copyWith(
        confidence: math.max(item.confidence, existing.confidence),
        metadata: <String, Object?>{...existing.metadata, ...item.metadata},
      );
    }
    return byKey.values.toList(growable: false)..sort((left, right) {
      final bySource = left.sourceIndex.compareTo(right.sourceIndex);
      if (bySource != 0) {
        return bySource;
      }
      final leftRank = left.type == ParsedContentType.groupedHeading ? -1 : 0;
      final rightRank = right.type == ParsedContentType.groupedHeading ? -1 : 0;
      final byRank = leftRank.compareTo(rightRank);
      if (byRank != 0) {
        return byRank;
      }
      final leftInlineIndex =
          (left.metadata['inline_member_index'] as num?)?.toInt() ??
          (left.metadata['sequence_index'] as num?)?.toInt() ??
          1 << 20;
      final rightInlineIndex =
          (right.metadata['inline_member_index'] as num?)?.toInt() ??
          (right.metadata['sequence_index'] as num?)?.toInt() ??
          1 << 20;
      final byInlineIndex = leftInlineIndex.compareTo(rightInlineIndex);
      if (byInlineIndex != 0) {
        return byInlineIndex;
      }
      final byType = left.type.id.compareTo(right.type.id);
      if (byType != 0) {
        return byType;
      }
      return left.displayTitle.compareTo(right.displayTitle);
    });
  }

  String _parsedItemUniquenessKey(ParsedContentItem item) {
    final normalizedTitle = item.displayTitle
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    final normalizedContent = item.displayContent
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9=+\-*/^ ]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final groupId = (item.groupId ?? '').trim().toLowerCase();
    final topicId =
        '${item.metadata['record_topic_id'] ?? item.metadata['topic_id'] ?? ''}'
            .trim()
            .toLowerCase();
    final sectionId =
        '${item.metadata['record_section_id'] ?? item.metadata['section_id'] ?? ''}'
            .trim()
            .toLowerCase();
    final parentHeading = '${item.metadata['parent_heading'] ?? ''}'
        .trim()
        .toLowerCase();
    final heading = '${item.metadata['heading'] ?? ''}'.trim().toLowerCase();
    return '${item.type.id}|${item.sourceIndex}|$groupId|$sectionId|$topicId|$parentHeading|$heading|$normalizedTitle|$normalizedContent';
  }

  List<ParsedContentItem> _prioritizeItemsForGeneration(
    List<ParsedContentItem> items,
  ) {
    final buckets = <String, List<ParsedContentItem>>{};
    final sectionOrder = <String, int>{};
    for (final item in items) {
      final sectionKey =
          '${item.metadata['record_section_id'] ?? item.metadata['heading'] ?? item.groupId ?? 'ungrouped'}'
              .trim();
      sectionOrder.putIfAbsent(sectionKey, () => item.sourceIndex);
      buckets.putIfAbsent(sectionKey, () => <ParsedContentItem>[]).add(item);
    }
    final orderedSections = buckets.keys.toList(growable: false)
      ..sort((left, right) {
        final leftScore = _sectionGenerationPriority(
          buckets[left] ?? const <ParsedContentItem>[],
        );
        final rightScore = _sectionGenerationPriority(
          buckets[right] ?? const <ParsedContentItem>[],
        );
        final byScore = rightScore.compareTo(leftScore);
        if (byScore != 0) {
          return byScore;
        }
        return (sectionOrder[left] ?? 0).compareTo(sectionOrder[right] ?? 0);
      });
    for (final bucket in buckets.values) {
      bucket.sort((left, right) {
        final byPriority = _generationPriorityForItem(
          right,
        ).compareTo(_generationPriorityForItem(left));
        if (byPriority != 0) {
          return byPriority;
        }
        final byConfidence = right.confidence.compareTo(left.confidence);
        if (byConfidence != 0) {
          return byConfidence;
        }
        return left.sourceIndex.compareTo(right.sourceIndex);
      });
    }
    final remaining = {
      for (final entry in buckets.entries)
        entry.key: entry.value.toList(growable: true),
    };
    final ordered = <ParsedContentItem>[];
    var added = true;
    while (added) {
      added = false;
      for (final sectionKey in orderedSections) {
        final bucket = remaining[sectionKey];
        if (bucket == null || bucket.isEmpty) {
          continue;
        }
        ordered.add(bucket.removeAt(0));
        added = true;
      }
    }
    return ordered;
  }

  double _sectionGenerationPriority(List<ParsedContentItem> items) {
    if (items.isEmpty) {
      return 0.0;
    }
    final total = items.fold<double>(
      0.0,
      (sum, item) =>
          sum +
          _generationPriorityForItem(item) +
          item.confidence +
          _safeNumericValue(item.metadata['generation_safety_score']),
    );
    return total / items.length;
  }

  int _generationPriorityForItem(ParsedContentItem item) {
    final recordType = '${item.metadata['record_type'] ?? ''}'.trim();
    final groupKind = '${item.metadata['group_kind'] ?? ''}'.trim();
    final safety = _safeNumericValue(item.metadata['generation_safety_score']);
    if (safety >= 0.92) {
      return 11;
    }
    if (recordType == StructuredRecordType.formulaExplanation.id) {
      return 10;
    }
    if (recordType == StructuredRecordType.variableMeaning.id) {
      return 9;
    }
    if (recordType == StructuredRecordType.processSteps.id ||
        groupKind == 'process_sequence' ||
        item.metadata['sequence_signal'] == true) {
      return 8;
    }
    if (item.isStructuredDefinition) {
      return 7;
    }
    switch (item.type) {
      case ParsedContentType.questionAnswer:
        return 6;
      case ParsedContentType.exampleBased:
        return 5;
      case ParsedContentType.compareContrast:
      case ParsedContentType.factualStatement:
        return 4;
      case ParsedContentType.groupedItem:
      case ParsedContentType.enumerationItem:
        return 3;
      case ParsedContentType.groupedHeading:
        return 2;
      case ParsedContentType.bulletTermDefinition:
      case ParsedContentType.termDefinition:
        return 7;
      case ParsedContentType.unknown:
        return 0;
    }
  }

  int _candidateRankingPriority(
    SmartQuizCandidate candidate, {
    SmartQuizSubjectMode? subjectMode,
  }) {
    final safety = _safeNumericValue(
      candidate.traceability.metadata['generation_safety_score'],
    );
    final mode =
        subjectMode ??
        SmartQuizSubjectModeX.fromId(
          '${candidate.traceability.metadata['subject_mode'] ?? candidate.metadata['subject_mode'] ?? ''}',
        );
    final recordType = _candidateRecordTypeId(candidate);
    final isExactFallback = candidate.metadata['exact_fallback'] == true;
    final isExactSubjectMode =
        mode == SmartQuizSubjectMode.mathAlgebra ||
        mode == SmartQuizSubjectMode.science;
    if (recordType == StructuredRecordType.formulaExplanation.id) {
      return isExactFallback ? 5 : (isExactSubjectMode ? 8 : 6);
    }
    if (recordType == StructuredRecordType.variableMeaning.id) {
      return isExactFallback ? 4 : (isExactSubjectMode ? 7 : 5);
    }
    if (recordType == StructuredRecordType.processSteps.id &&
        mode == SmartQuizSubjectMode.processHeavy) {
      return isExactFallback ? 3 : 6;
    }
    if (recordType == StructuredRecordType.termDefinition.id &&
        mode == SmartQuizSubjectMode.definitionHeavy) {
      return isExactFallback ? 3 : 5;
    }
    if (safety >= 0.92) {
      return 4;
    }
    final quizType = QuizTypeX.fromId(candidate.questionTypeId);
    switch (quizType) {
      case QuizType.matching:
        return 3;
      case QuizType.multipleResponse:
        return 2;
      case QuizType.fillInTheBlanks:
        return candidate.metadata['exact_fallback'] == true ? 0 : 1;
      case QuizType.flashcard:
        return candidate.metadata['exact_fallback'] == true ? 0 : 1;
      case QuizType.multipleChoice:
      case QuizType.identification:
      case QuizType.trueFalse:
      case QuizType.evaluation:
      case null:
        return 0;
    }
  }

  double _candidateSelectionScore(
    SmartQuizCandidate candidate, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    final safety = _safeNumericValue(
      candidate.traceability.metadata['generation_safety_score'],
      fallback: candidate.traceability.confidenceScore,
    );
    final priority = _candidateRankingPriority(
      candidate,
      subjectMode: subjectMode,
    );
    final recordType = _candidateRecordTypeId(candidate);
    final isExactFallback = candidate.metadata['exact_fallback'] == true;
    final traceability = _safeNumericValue(
      candidate.traceability.metadata['source_traceability_score'],
      fallback: candidate.traceability.confidenceScore,
    );
    final structural = _safeNumericValue(
      candidate.traceability.metadata['structural_relationship_score'],
      fallback: traceability,
    );
    final definitionEvidence = _safeNumericValue(
      candidate.traceability.metadata['definition_evidence_score'],
      fallback: structural,
    );
    final ambiguityPenalty = _safeNumericValue(
      candidate.traceability.metadata['ambiguity_penalty'],
    );
    var score =
        (priority * 0.18) +
        safety +
        candidate.confidence +
        (traceability * 0.28) +
        (structural * 0.22) +
        (definitionEvidence * 0.18) -
        (ambiguityPenalty * 0.4);
    if (isExactFallback) {
      score -= 0.22;
    }
    final quizType = QuizTypeX.fromId(candidate.questionTypeId);
    if ((quizType == QuizType.multipleChoice ||
            quizType == QuizType.matching ||
            quizType == QuizType.multipleResponse ||
            quizType == QuizType.identification) &&
        (definitionEvidence < 0.64 || traceability < 0.66)) {
      score -= 0.3;
    }
    switch (subjectMode) {
      case SmartQuizSubjectMode.mathAlgebra:
        if (recordType == StructuredRecordType.formulaExplanation.id) {
          score += 0.42;
        } else if (recordType == StructuredRecordType.variableMeaning.id) {
          score += 0.18;
        }
        break;
      case SmartQuizSubjectMode.science:
        if (recordType == StructuredRecordType.formulaExplanation.id ||
            recordType == StructuredRecordType.variableMeaning.id) {
          score += 0.24;
        } else if (recordType == StructuredRecordType.processSteps.id ||
            recordType == StructuredRecordType.causeEffect.id) {
          score += 0.14;
        }
        break;
      case SmartQuizSubjectMode.definitionHeavy:
        if (recordType == StructuredRecordType.termDefinition.id ||
            recordType == StructuredRecordType.acronymMeaning.id) {
          score += 0.16;
        }
        break;
      case SmartQuizSubjectMode.processHeavy:
        if (recordType == StructuredRecordType.processSteps.id) {
          score += 0.2;
        }
        break;
      case SmartQuizSubjectMode.generalStudy:
        break;
    }
    return score;
  }

  int _seedFrom(String input) {
    var hash = 17;
    for (final unit in input.codeUnits) {
      hash = ((hash * 31) + unit) & 0x7fffffff;
    }
    return hash;
  }

  String _fingerprint(
    String input, {
    required bool preserveSourceWording,
  }) => _seedFrom(
    '$_fingerprintVersion:${preserveSourceWording ? 'exact' : 'normalized'}:${input.trim()}',
  ).toRadixString(16).padLeft(8, '0');
}

Map<String, Object?> _buildPreviewOnWorker(Map<String, Object?> request) {
  final quizTypeIds = ((request['quiz_type_ids'] as List?) ?? const <Object?>[])
      .map((value) => QuizTypeX.fromId('$value'))
      .whereType<QuizType>()
      .toSet();
  final preview = SmartQuizEngine().buildPreviewSync(
    sourceText: (request['source_text'] as String?) ?? '',
    quizTypes: quizTypeIds.isEmpty ? allQuizTypes() : quizTypeIds,
    targetCount: (request['target_count'] as num?)?.toInt() ?? 12,
    difficulty: (request['difficulty'] as String?) ?? 'medium',
    preserveSourceWording:
        (request['preserve_source_wording'] as bool?) ?? false,
  );
  return preview.toMap();
}

class _EngineProfile {
  const _EngineProfile({
    required this.averageConfidence,
    required this.structuredRatio,
    required this.groupedRatio,
    required this.messyInput,
    required this.allowMatching,
    required this.allowTrueFalse,
    required this.exactMode,
    required this.allowPhraseVariation,
    required this.subjectMode,
    required this.prefersExactFallback,
  });

  final double averageConfidence;
  final double structuredRatio;
  final double groupedRatio;
  final bool messyInput;
  final bool allowMatching;
  final bool allowTrueFalse;
  final bool exactMode;
  final bool allowPhraseVariation;
  final SmartQuizSubjectMode subjectMode;
  final bool prefersExactFallback;
}

class _GroupingResult {
  const _GroupingResult({required this.items, required this.groups});

  final List<ParsedContentItem> items;
  final List<TopicGroup> groups;
}

class _StructuredMaterialization {
  const _StructuredMaterialization({required this.items, required this.groups});

  final List<ParsedContentItem> items;
  final List<TopicGroup> groups;
}

class _PipelineProcessingResult {
  const _PipelineProcessingResult({
    required this.normalized,
    required this.items,
    required this.groups,
    required this.records,
    required this.coverage,
    required this.diagnostics,
    required this.subjectMode,
  });

  final _NormalizationResult normalized;
  final List<ParsedContentItem> items;
  final List<TopicGroup> groups;
  final List<StructuredQuizRecord> records;
  final StructuredCoverageReport coverage;
  final SmartQuizDiagnostics diagnostics;
  final SmartQuizSubjectMode subjectMode;
}

class _RepairPassResult {
  const _RepairPassResult({
    this.records = const <StructuredQuizRecord>[],
    this.repairedCount = 0,
    this.rejectedCount = 0,
    this.weakAreas = const <String>[],
  });

  final List<StructuredQuizRecord> records;
  final int repairedCount;
  final int rejectedCount;
  final List<String> weakAreas;
}

class _ConflictResolutionResult {
  const _ConflictResolutionResult({
    this.records = const <StructuredQuizRecord>[],
    this.resolvedCount = 0,
    this.unresolvedCount = 0,
    this.weakAreas = const <String>[],
  });

  final List<StructuredQuizRecord> records;
  final int resolvedCount;
  final int unresolvedCount;
  final List<String> weakAreas;
}

class _RecordRefinementResult {
  const _RecordRefinementResult({
    this.records = const <StructuredQuizRecord>[],
    this.repairedCount = 0,
    this.rejectedCount = 0,
    this.conflictResolvedCount = 0,
    this.unresolvedConflictCount = 0,
    this.weakAreas = const <String>[],
  });

  final List<StructuredQuizRecord> records;
  final int repairedCount;
  final int rejectedCount;
  final int conflictResolvedCount;
  final int unresolvedConflictCount;
  final List<String> weakAreas;
}

class _SecondPassRecoveryResult {
  const _SecondPassRecoveryResult({
    this.items = const <ParsedContentItem>[],
    this.groups = const <TopicGroup>[],
    this.records = const <StructuredQuizRecord>[],
    this.recoveredItemCount = 0,
    this.recoveredRecordCount = 0,
    this.repairedCount = 0,
    this.rejectedCount = 0,
    this.conflictResolvedCount = 0,
    this.unresolvedConflictCount = 0,
    this.weakAreas = const <String>[],
    this.recoveryReasonCounts = const <String, int>{},
    this.recoveryCandidateTopicCounts = const <String, int>{},
    this.candidateLineCount = 0,
  });

  final List<ParsedContentItem> items;
  final List<TopicGroup> groups;
  final List<StructuredQuizRecord> records;
  final int recoveredItemCount;
  final int recoveredRecordCount;
  final int repairedCount;
  final int rejectedCount;
  final int conflictResolvedCount;
  final int unresolvedConflictCount;
  final List<String> weakAreas;
  final Map<String, int> recoveryReasonCounts;
  final Map<String, int> recoveryCandidateTopicCounts;
  final int candidateLineCount;
}

class _SubjectModeDetector {
  const _SubjectModeDetector();

  SmartQuizSubjectMode detect({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
  }) {
    final visibleLines = lines
        .where((line) => !line.isBlank)
        .toList(growable: false);
    final fullText = visibleLines
        .map((line) => line.text)
        .join(' ')
        .toLowerCase();
    final formulaOrVariableCount = items.where((item) {
      return ((item.metadata['formula_expression'] as String?) ?? '')
              .trim()
              .isNotEmpty ||
          item.metadata['variable_meaning'] == true ||
          ((item.metadata['variable_symbol'] as String?) ?? '')
              .trim()
              .isNotEmpty;
    }).length;
    final mathSignals =
        RegExp(
          r'\b(?:formula|equation|expression|solve|substitute|simplify|evaluate|derive|prove|theorem|law|principle|property|inequality|variable|constant|coefficient|exponent|graph|ratio|proportion)\b',
          caseSensitive: false,
        ).allMatches(fullText).length +
        items.where((item) {
              return ((item.metadata['formula_expression'] as String?) ?? '')
                      .trim()
                      .isNotEmpty ||
                  item.metadata['variable_meaning'] == true ||
                  ((item.metadata['subject_domain'] as String?) ?? '').trim() ==
                      'math_science';
            }).length *
            2;
    final scienceSignals =
        RegExp(
          r'\b(?:cell|atom|force|mass|velocity|acceleration|energy|reaction|element|compound|hypothesis|conclusion|photosynthesis|respiration|molecule|enzyme|organism|ecosystem|kg|m/s|newton|joule)\b',
          caseSensitive: false,
        ).allMatches(fullText).length +
        items.where((item) {
          final domain = ((item.metadata['subject_domain'] as String?) ?? '')
              .trim();
          final units = ((item.metadata['units'] as String?) ?? '').trim();
          return domain == 'math_science' || units.isNotEmpty;
        }).length;
    final processSignals =
        RegExp(
          r'\b(?:first|second|third|next|then|finally|steps in|stages of|process of|procedure|sequence)\b',
          caseSensitive: false,
        ).allMatches(fullText).length +
        groups.where((group) {
              final kind = ((group.metadata['group_kind'] as String?) ?? '')
                  .trim();
              return kind == 'process_sequence';
            }).length *
            2 +
        visibleLines.where((line) => line.isNumbered).length;
    final definitionSignals =
        items.where((item) => item.isStructuredDefinition).length * 2 +
        RegExp(
          r'\b(?:means|refers to|defined as|is called|is known as|definition of|meaning of)\b',
          caseSensitive: false,
        ).allMatches(fullText).length;

    final weighted = <SmartQuizSubjectMode, int>{
      SmartQuizSubjectMode.mathAlgebra: mathSignals,
      SmartQuizSubjectMode.science: scienceSignals,
      SmartQuizSubjectMode.processHeavy: processSignals,
      SmartQuizSubjectMode.definitionHeavy: definitionSignals,
      SmartQuizSubjectMode.generalStudy: 1,
    };
    final ordered = weighted.entries.toList(growable: false)
      ..sort((left, right) => right.value.compareTo(left.value));
    final best = ordered.first;
    if (best.key == SmartQuizSubjectMode.generalStudy || best.value < 3) {
      return SmartQuizSubjectMode.generalStudy;
    }
    if (formulaOrVariableCount >= 2 && mathSignals >= 4) {
      return SmartQuizSubjectMode.mathAlgebra;
    }
    if (best.key == SmartQuizSubjectMode.science &&
        mathSignals >= best.value &&
        mathSignals >= 4) {
      return SmartQuizSubjectMode.mathAlgebra;
    }
    return best.key;
  }
}

class _RecordRepairPass {
  const _RecordRepairPass();

  _RepairPassResult repair({
    required List<StructuredQuizRecord> records,
    required SmartQuizSubjectMode subjectMode,
    required _StructuredRecordBuilder builder,
  }) {
    final repaired = <StructuredQuizRecord>[];
    var repairedCount = 0;
    var rejectedCount = 0;
    final weakAreas = <String>[];

    for (final record in records) {
      final outcome = _repairRecord(
        record: record,
        subjectMode: subjectMode,
        builder: builder,
      );
      if (outcome == null) {
        rejectedCount += 1;
        weakAreas.add(
          'Rejected an unsupported or ambiguous ${record.type.label.toLowerCase()} during the repair pass.',
        );
        continue;
      }
      if (_recordSignature(outcome) != _recordSignature(record)) {
        repairedCount += 1;
      }
      repaired.add(outcome);
    }

    return _RepairPassResult(
      records: repaired,
      repairedCount: repairedCount,
      rejectedCount: rejectedCount,
      weakAreas: weakAreas,
    );
  }

  StructuredQuizRecord? _repairRecord({
    required StructuredQuizRecord record,
    required SmartQuizSubjectMode subjectMode,
    required _StructuredRecordBuilder builder,
  }) {
    var next = record;
    var fields = Map<String, Object?>.from(record.fields);
    var metadata = Map<String, Object?>.from(record.metadata);
    var type = record.type;
    var title = record.title.trim();
    var content = record.content.trim();

    final relationshipKind =
        '${fields['relationship_kind'] ?? metadata['relationship_kind'] ?? ''}'
            .trim();
    final sourceTrace = record.sourceTrace;
    final sourceSpan = sourceTrace == null
        ? 1
        : sourceTrace.endLineIndex - sourceTrace.startLineIndex + 1;
    final subjectSensitive =
        subjectMode == SmartQuizSubjectMode.mathAlgebra ||
        subjectMode == SmartQuizSubjectMode.science ||
        _isSubjectSensitiveRecordType(type);

    if (title.isEmpty && content.isEmpty) {
      return null;
    }
    if (_looksLikeWeakKeywordBag(content) &&
        type != StructuredRecordType.statementFact &&
        type != StructuredRecordType.truthStatement) {
      return null;
    }

    switch (type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.conceptExplanation:
      case StructuredRecordType.acronymMeaning:
      case StructuredRecordType.functionPurpose:
        final term = '${fields['term'] ?? title}'.trim();
        final definition =
            '${fields['definition'] ?? fields['meaning'] ?? fields['explanation'] ?? content}'
                .trim();
        if (term.isEmpty || definition.isEmpty) {
          return null;
        }
        title = term;
        content = definition;
        fields['term'] = term;
        fields['definition'] = definition;
        if (builder._looksLikeTheoremRuleText('$term $definition')) {
          type = StructuredRecordType.theoremRuleStatement;
          fields['theorem'] = term;
          fields['statement'] = definition;
        } else if ((_canonicalFormulaExpressionValue(definition)).isNotEmpty &&
            _looksLikeCanonicalFormulaShape(
              _canonicalFormulaExpressionValue(definition),
            )) {
          type = StructuredRecordType.formulaExplanation;
          final formula = _canonicalFormulaExpressionValue(definition);
          content = formula;
          fields['concept'] = term;
          fields['formula'] = formula;
          fields['formula_expression'] = formula;
          metadata['exact_mode_recommended'] = true;
        } else if (builder._isVariableSymbol(term) &&
            (fields['variable_symbol'] != null ||
                fields['formula_context'] != null ||
                metadata['variable_meaning'] == true) &&
            !_looksLikeCanonicalFormulaShape(definition)) {
          type = StructuredRecordType.variableMeaning;
          fields['variable'] = term;
          fields['variable_symbol'] = term;
          fields['meaning'] = definition;
          metadata['exact_mode_recommended'] = true;
        } else if ((relationshipKind == 'function_purpose' ||
                RegExp(
                  r'\b(?:function|purpose|role|used for|helps|allows|enables|responsible for|serves as|functions as)\b',
                  caseSensitive: false,
                ).hasMatch(definition)) &&
            type != StructuredRecordType.functionPurpose) {
          type = StructuredRecordType.functionPurpose;
          fields['statement'] = definition;
        } else if (type == StructuredRecordType.termDefinition &&
            sourceSpan > 1 &&
            definition.split(RegExp(r'\s+')).length >= 8 &&
            _looksLikeExplanatoryTextShape(definition)) {
          type = StructuredRecordType.conceptExplanation;
          fields['concept'] = term;
          fields['explanation'] = definition;
        }
        break;
      case StructuredRecordType.formulaExplanation:
        final concept = '${fields['concept'] ?? fields['term'] ?? title}'
            .trim();
        final formula = _canonicalFormulaExpressionValue(
          '${fields['formula_expression'] ?? fields['formula'] ?? content}'
              .trim(),
        );
        if (concept.isEmpty || formula.isEmpty) {
          return null;
        }
        title = concept;
        content = formula;
        fields['concept'] = concept;
        fields['term'] = concept;
        fields['formula'] = formula;
        fields['formula_expression'] = formula;
        metadata['exact_mode_recommended'] = true;
        break;
      case StructuredRecordType.variableMeaning:
        final symbol =
            '${fields['variable_symbol'] ?? fields['variable'] ?? title}'
                .trim();
        final meaning =
            '${fields['meaning'] ?? fields['definition'] ?? content}'.trim();
        if (!builder._isVariableSymbol(symbol) || meaning.isEmpty) {
          return null;
        }
        title = symbol;
        content = meaning;
        fields['variable'] = symbol;
        fields['variable_symbol'] = symbol;
        fields['meaning'] = meaning;
        final unitMatch = RegExp(
          r'^(.*?)\s*\(([^()]+)\)\s*$',
        ).firstMatch(meaning);
        if (unitMatch != null && '${fields['units'] ?? ''}'.trim().isEmpty) {
          fields['units'] = (unitMatch.group(2) ?? '').trim();
        }
        metadata['exact_mode_recommended'] = true;
        break;
      case StructuredRecordType.statementFact:
      case StructuredRecordType.compareContrast:
      case StructuredRecordType.causeEffect:
        final statement = '${fields['statement'] ?? content}'.trim();
        final primary = '${fields['primary_term'] ?? title}'.trim();
        if (statement.isEmpty || primary.isEmpty) {
          return null;
        }
        title = primary;
        content = statement;
        fields['statement'] = statement;
        fields['primary_term'] = primary;
        if ((relationshipKind == 'cause_effect' ||
                RegExp(
                  r'\b(?:because|therefore|thus|as a result|causes|results in|leads to|affects|influences)\b',
                  caseSensitive: false,
                ).hasMatch(statement)) &&
            type == StructuredRecordType.statementFact) {
          type = StructuredRecordType.causeEffect;
        } else if ((relationshipKind == 'compare_contrast' ||
                ('${fields['left'] ?? ''}'.trim().isNotEmpty &&
                    '${fields['right'] ?? ''}'.trim().isNotEmpty)) &&
            type == StructuredRecordType.statementFact) {
          type = StructuredRecordType.compareContrast;
        } else if ((relationshipKind == 'function_purpose') &&
            type == StructuredRecordType.statementFact) {
          type = StructuredRecordType.functionPurpose;
        }
        break;
      case StructuredRecordType.processSteps:
      case StructuredRecordType.categoryItems:
        final values = builder._stringListField(fields['items']).isNotEmpty
            ? builder._stringListField(fields['items'])
            : builder._stringListField(fields['steps']);
        final normalizedValues = <String>{
          for (final value in values)
            if (value.trim().isNotEmpty &&
                value.trim().toLowerCase() != title.toLowerCase())
              value.trim(),
        }.toList(growable: false);
        if (normalizedValues.length < 2) {
          return null;
        }
        fields['items'] = normalizedValues;
        if (type == StructuredRecordType.processSteps) {
          fields['steps'] = normalizedValues;
          fields['group_kind'] = 'process_sequence';
        } else {
          fields['group_kind'] = fields['group_kind'] ?? 'category_items';
        }
        content = normalizedValues.join('\n');
        break;
      case StructuredRecordType.questionAnswer:
      case StructuredRecordType.exampleConcept:
      case StructuredRecordType.theoremRuleStatement:
      case StructuredRecordType.truthStatement:
      case StructuredRecordType.promptKeyPoints:
      case StructuredRecordType.matchingPairs:
        break;
    }

    metadata['subject_mode'] = subjectMode.id;
    metadata['specialized_parser'] = _specializedParserRoleForRecord(
      record.copyWith(type: type),
    );
    if (subjectSensitive || record.confidence < 0.64) {
      metadata['exact_mode_recommended'] = true;
    }

    next = record.copyWith(
      type: type,
      title: title,
      content: content,
      fields: fields,
      metadata: metadata,
    );
    return next;
  }

  String _recordSignature(StructuredQuizRecord record) {
    return '${record.type.id}|${record.title}|${record.content}|${record.fields}|${record.metadata}';
  }
}

class _ConflictResolver {
  const _ConflictResolver();

  _ConflictResolutionResult resolve({
    required List<StructuredQuizRecord> records,
    required SmartQuizSubjectMode subjectMode,
  }) {
    final resolved = <StructuredQuizRecord>[];
    var resolvedCount = 0;
    var unresolvedCount = 0;
    final weakAreas = <String>[];
    final meaningBuckets = <String, List<StructuredQuizRecord>>{};
    final auxiliaryBuckets = <String, List<StructuredQuizRecord>>{};
    final resolvedMeaningWinners = <String, StructuredQuizRecord>{};
    final unresolvedMeaningKeys = <String>{};

    for (final record in records) {
      final bucketKey = _bucketKeyForRecord(record);
      if (bucketKey.isEmpty) {
        resolved.add(record);
        continue;
      }
      if (_isMeaningBearingRecordType(record.type)) {
        meaningBuckets
            .putIfAbsent(bucketKey, () => <StructuredQuizRecord>[])
            .add(record);
        continue;
      }
      auxiliaryBuckets
          .putIfAbsent(bucketKey, () => <StructuredQuizRecord>[])
          .add(record);
    }

    for (final entry in meaningBuckets.entries) {
      final bucket = entry.value;
      if (bucket.length == 1) {
        resolved.add(bucket.first);
        resolvedMeaningWinners[entry.key] = bucket.first;
        continue;
      }
      bucket.sort((left, right) {
        final byScore = _conflictScore(
          right,
          subjectMode: subjectMode,
        ).compareTo(_conflictScore(left, subjectMode: subjectMode));
        if (byScore != 0) {
          return byScore;
        }
        return left.sourceIndex.compareTo(right.sourceIndex);
      });
      final top = bucket.first;
      final second = bucket[1];
      final normalizedContents = bucket
          .map((record) => _normalizeConflictKey(record.content))
          .toSet();
      final topScore = _conflictScore(top, subjectMode: subjectMode);
      final secondScore = _conflictScore(second, subjectMode: subjectMode);
      if (normalizedContents.length == 1 || (topScore - secondScore) >= 0.05) {
        final winner = top.copyWith(
          metadata: <String, Object?>{
            ...top.metadata,
            'conflict_resolved': true,
            'competing_record_count': bucket.length,
          },
        );
        resolved.add(winner);
        resolvedMeaningWinners[entry.key] = winner;
        resolvedCount += bucket.length - 1;
        continue;
      }
      unresolvedMeaningKeys.add(entry.key);
      unresolvedCount += bucket.length;
      weakAreas.add(
        'Rejected ambiguous competing meanings for "${top.title}".',
      );
    }

    for (final entry in auxiliaryBuckets.entries) {
      final winner = resolvedMeaningWinners[entry.key];
      final isAmbiguous = unresolvedMeaningKeys.contains(entry.key);
      for (final record in entry.value) {
        if (isAmbiguous && _shouldDropAuxiliaryForAmbiguousConflict(record)) {
          continue;
        }
        if (winner != null &&
            _shouldSuppressAuxiliaryRecord(record, winner: winner)) {
          continue;
        }
        resolved.add(record);
      }
    }

    return _ConflictResolutionResult(
      records: resolved,
      resolvedCount: resolvedCount,
      unresolvedCount: unresolvedCount,
      weakAreas: weakAreas,
    );
  }

  double _conflictScore(
    StructuredQuizRecord record, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    var score = record.confidence;
    final sourceTrace = record.sourceTrace;
    if (_isSubjectSensitiveRecordType(record.type)) {
      score += 0.08;
    }
    if (record.type == StructuredRecordType.conceptExplanation) {
      score += 0.05;
    }
    if ((sourceTrace?.parserType ?? '').trim().isNotEmpty &&
        sourceTrace!.parserType != 'unknown_parser') {
      score += 0.05;
    }
    if ((record.sectionId ?? '').trim().isNotEmpty) {
      score += 0.04;
    }
    if ((record.topicId ?? '').trim().isNotEmpty) {
      score += 0.03;
    }
    if (((record.fields['definition_pattern'] ??
                    record.metadata['definition_pattern'])
                as String?)
            ?.trim()
            .isNotEmpty ??
        false) {
      score += 0.03;
    }
    if ((sourceTrace?.endLineIndex ?? record.sourceIndex) >
        (sourceTrace?.startLineIndex ?? record.sourceIndex)) {
      score += 0.02;
    }
    if (record.content
            .split(RegExp(r'\s+'))
            .where((value) => value.trim().isNotEmpty)
            .length >=
        8) {
      score += 0.03;
    }
    final subjectModeId = (record.metadata['subject_mode'] as String?) ?? '';
    if (subjectModeId == subjectMode.id) {
      score += 0.02;
    }
    return score;
  }

  String _bucketKeyForRecord(StructuredQuizRecord record) {
    final anchor = _recordSemanticAnchor(record);
    if (anchor.isEmpty) {
      return '';
    }
    return [record.topicId ?? '', record.sectionId ?? '', anchor].join('|');
  }

  bool _shouldDropAuxiliaryForAmbiguousConflict(StructuredQuizRecord record) {
    return _isConflictShadowAuxiliaryRecordType(record.type) ||
        record.metadata['supplemental_variant'] == true;
  }

  bool _shouldSuppressAuxiliaryRecord(
    StructuredQuizRecord record, {
    required StructuredQuizRecord winner,
  }) {
    if (record.type == StructuredRecordType.promptKeyPoints) {
      return winner.supportedQuizTypes.contains(QuizType.evaluation);
    }
    return record.metadata['supplemental_variant'] == true &&
        _normalizeConflictKey(record.content) ==
            _normalizeConflictKey(winner.content);
  }

  String _normalizeConflictKey(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }
}

class _RecordSafetyRanker {
  const _RecordSafetyRanker();

  List<StructuredQuizRecord> rank(
    List<StructuredQuizRecord> records, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    final ranked =
        records
            .map((record) => _rankRecord(record, subjectMode: subjectMode))
            .toList(growable: false)
          ..sort((left, right) {
            final bySafety =
                _safeNumericValue(
                  right.metadata['generation_safety_score'],
                ).compareTo(
                  _safeNumericValue(left.metadata['generation_safety_score']),
                );
            if (bySafety != 0) {
              return bySafety;
            }
            final byConfidence = right.confidence.compareTo(left.confidence);
            if (byConfidence != 0) {
              return byConfidence;
            }
            return left.sourceIndex.compareTo(right.sourceIndex);
          });
    return ranked;
  }

  StructuredQuizRecord _rankRecord(
    StructuredQuizRecord record, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    final clarity = _clarityScore(record);
    final topicIntegrity = _topicIntegrityScore(record);
    final completeness = _completenessScore(record);
    final sentenceLogic = _safeNumericValue(
      record.metadata['sentence_logic_score'],
      fallback: _recordSentenceLogicScore(record),
    );
    final structural = _safeNumericValue(
      record.metadata['structural_relationship_score'],
      fallback: _recordStructuralRelationshipScore(record),
    );
    final traceability = _safeNumericValue(
      record.metadata['source_traceability_score'],
      fallback: _recordSourceTraceabilityScore(record),
    );
    final definitionEvidence = _safeNumericValue(
      record.metadata['definition_evidence_score'],
      fallback: _recordDefinitionEvidenceScore(record),
    );
    final ambiguityPenalty = _safeNumericValue(
      record.metadata['ambiguity_penalty'],
      fallback: _recordAmbiguityPenalty(record),
    );
    final transformationSafety = _transformationSafetyScore(
      record,
      subjectMode: subjectMode,
    );
    final finalScore =
        (record.confidence * 0.24) +
        (clarity * 0.1) +
        (topicIntegrity * 0.1) +
        (completeness * 0.08) +
        (transformationSafety * 0.12) +
        (sentenceLogic * 0.1) +
        (structural * 0.1) +
        (traceability * 0.08) +
        (definitionEvidence * 0.08) -
        (ambiguityPenalty * 0.08);
    final normalizedScore = finalScore.clamp(0.0, 1.0);
    return record.copyWith(
      metadata: <String, Object?>{
        ...record.metadata,
        'subject_mode': subjectMode.id,
        'specialized_parser': _specializedParserRoleForRecord(record),
        'generation_safety_score': normalizedScore,
        'generation_rank_score': normalizedScore,
        'clarity_score': clarity,
        'topic_integrity_score': topicIntegrity,
        'completeness_score': completeness,
        'sentence_logic_score': sentenceLogic,
        'structural_relationship_score': structural,
        'source_traceability_score': traceability,
        'definition_evidence_score': definitionEvidence,
        'ambiguity_penalty': ambiguityPenalty,
        'record_quality_bucket': _recordQualityBucket(normalizedScore),
        'transformation_safety_score': transformationSafety,
        if (_isSubjectSensitiveRecordType(record.type) ||
            subjectMode == SmartQuizSubjectMode.mathAlgebra ||
            subjectMode == SmartQuizSubjectMode.science ||
            record.confidence < 0.64)
          'exact_mode_recommended': true,
      },
    );
  }

  double _clarityScore(StructuredQuizRecord record) {
    final words = record.content
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    if (words < 2) {
      return 0.2;
    }
    if (words <= 18) {
      return 0.92;
    }
    if (words <= 32) {
      return 0.78;
    }
    return 0.62;
  }

  double _topicIntegrityScore(StructuredQuizRecord record) {
    final sourceTrace = record.sourceTrace;
    var score = 0.45;
    if ((record.topicId ?? '').trim().isNotEmpty) {
      score += 0.2;
    }
    if ((record.sectionId ?? '').trim().isNotEmpty) {
      score += 0.2;
    }
    if (sourceTrace != null &&
        (sourceTrace.topicId == record.topicId ||
            sourceTrace.sectionId == record.sectionId)) {
      score += 0.15;
    }
    return score.clamp(0.0, 1.0);
  }

  double _completenessScore(StructuredQuizRecord record) {
    switch (record.type) {
      case StructuredRecordType.formulaExplanation:
        return '${record.fields['formula_expression'] ?? record.fields['formula'] ?? ''}'
                .trim()
                .isNotEmpty
            ? 1.0
            : 0.4;
      case StructuredRecordType.variableMeaning:
        return '${record.fields['meaning'] ?? ''}'.trim().isNotEmpty
            ? 0.96
            : 0.42;
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final items = record.fields['items'] is List
            ? (record.fields['items'] as List).length
            : 0;
        return items >= 3
            ? 0.94
            : items >= 2
            ? 0.82
            : 0.38;
      case StructuredRecordType.matchingPairs:
        final pairs = record.fields['pairs'] is List
            ? (record.fields['pairs'] as List).length
            : 0;
        return pairs >= 3
            ? 0.94
            : pairs >= 2
            ? 0.82
            : 0.38;
      default:
        return record.title.trim().isNotEmpty &&
                record.content.trim().isNotEmpty
            ? 0.9
            : 0.45;
    }
  }

  double _transformationSafetyScore(
    StructuredQuizRecord record, {
    required SmartQuizSubjectMode subjectMode,
  }) {
    if (_isSubjectSensitiveRecordType(record.type) ||
        subjectMode == SmartQuizSubjectMode.mathAlgebra ||
        subjectMode == SmartQuizSubjectMode.science) {
      return 0.96;
    }
    return switch (record.type) {
      StructuredRecordType.termDefinition ||
      StructuredRecordType.acronymMeaning ||
      StructuredRecordType.variableMeaning => 0.92,
      StructuredRecordType.conceptExplanation ||
      StructuredRecordType.functionPurpose => 0.84,
      StructuredRecordType.questionAnswer ||
      StructuredRecordType.statementFact => 0.82,
      StructuredRecordType.processSteps ||
      StructuredRecordType.categoryItems ||
      StructuredRecordType.matchingPairs => 0.8,
      StructuredRecordType.compareContrast ||
      StructuredRecordType.causeEffect ||
      StructuredRecordType.promptKeyPoints => 0.72,
      StructuredRecordType.truthStatement => 0.76,
      StructuredRecordType.exampleConcept => 0.78,
      StructuredRecordType.theoremRuleStatement => 0.9,
      StructuredRecordType.formulaExplanation => 0.96,
    };
  }
}

typedef _StructuredItemRecordSupports =
    bool Function(_StructuredRecordBuilder builder, ParsedContentItem item);
typedef _StructuredItemRecordBuild =
    StructuredQuizRecord? Function(
      _StructuredRecordBuilder builder,
      ParsedContentItem item,
    );

class _StructuredItemRecordParser {
  const _StructuredItemRecordParser({
    required this.id,
    required this.supports,
    required this.build,
  });

  final String id;
  final _StructuredItemRecordSupports supports;
  final _StructuredItemRecordBuild build;

  StructuredQuizRecord? parse(
    _StructuredRecordBuilder builder,
    ParsedContentItem item,
  ) {
    if (!supports(builder, item)) {
      return null;
    }
    return builder._annotateRecordParser(build(builder, item), parserId: id);
  }
}

typedef _StructuredGroupRecordSupports =
    bool Function(
      _StructuredRecordBuilder builder,
      TopicGroup group,
      Map<String, ParsedContentItem> itemMap,
    );
typedef _StructuredGroupRecordBuild =
    StructuredQuizRecord? Function(
      _StructuredRecordBuilder builder,
      TopicGroup group,
      Map<String, ParsedContentItem> itemMap,
    );

class _StructuredGroupRecordParser {
  const _StructuredGroupRecordParser({
    required this.id,
    required this.supports,
    required this.build,
  });

  final String id;
  final _StructuredGroupRecordSupports supports;
  final _StructuredGroupRecordBuild build;

  StructuredQuizRecord? parse(
    _StructuredRecordBuilder builder,
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) {
    if (!supports(builder, group, itemMap)) {
      return null;
    }
    return builder._annotateRecordParser(
      build(builder, group, itemMap),
      parserId: id,
    );
  }
}

class _StructuredRecordBuilder {
  const _StructuredRecordBuilder();

  static final List<_StructuredItemRecordParser>
  _baseItemParsers = <_StructuredItemRecordParser>[
    _StructuredItemRecordParser(
      id: 'formula_explanation_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.termDefinition ||
              item.type == ParsedContentType.bulletTermDefinition
          ? builder._recordTypeForDefinitionItem(
                  item: item,
                  term: ((item.metadata['term'] as String?) ?? item.title)
                      .trim(),
                  definition:
                      ((item.metadata['definition'] as String?) ?? item.content)
                          .trim(),
                ) ==
                StructuredRecordType.formulaExplanation
          : false,
      build: (builder, item) => builder._formulaExplanationRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'variable_meaning_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.termDefinition ||
              item.type == ParsedContentType.bulletTermDefinition
          ? builder._recordTypeForDefinitionItem(
                  item: item,
                  term: ((item.metadata['term'] as String?) ?? item.title)
                      .trim(),
                  definition:
                      ((item.metadata['definition'] as String?) ?? item.content)
                          .trim(),
                ) ==
                StructuredRecordType.variableMeaning
          : false,
      build: (builder, item) => builder._variableMeaningRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'question_answer_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.questionAnswer,
      build: (builder, item) => builder._questionAnswerRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'example_concept_record_parser',
      supports: (builder, item) => item.type == ParsedContentType.exampleBased,
      build: (builder, item) => builder._exampleConceptRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'compare_contrast_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.compareContrast,
      build: (builder, item) => builder._compareContrastRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'cause_effect_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.factualStatement &&
          '${item.metadata['relationship_kind'] ?? ''}'.trim() ==
              'cause_effect',
      build: (builder, item) => builder._causeEffectRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'function_purpose_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.factualStatement
          ? '${item.metadata['relationship_kind'] ?? ''}'.trim() ==
                'function_purpose'
          : item.type == ParsedContentType.termDefinition ||
                item.type == ParsedContentType.bulletTermDefinition
          ? builder._recordTypeForDefinitionItem(
                  item: item,
                  term: ((item.metadata['term'] as String?) ?? item.title)
                      .trim(),
                  definition:
                      ((item.metadata['definition'] as String?) ?? item.content)
                          .trim(),
                ) ==
                StructuredRecordType.functionPurpose
          : false,
      build: (builder, item) => builder._functionPurposeRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'theorem_rule_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.factualStatement
          ? (item.metadata['theorem_rule_statement'] == true ||
                builder._looksLikeTheoremRuleText(
                  '${item.title} ${item.content}',
                ))
          : item.type == ParsedContentType.termDefinition ||
                item.type == ParsedContentType.bulletTermDefinition
          ? builder._recordTypeForDefinitionItem(
                  item: item,
                  term: ((item.metadata['term'] as String?) ?? item.title)
                      .trim(),
                  definition:
                      ((item.metadata['definition'] as String?) ?? item.content)
                          .trim(),
                ) ==
                StructuredRecordType.theoremRuleStatement
          : false,
      build: (builder, item) => builder._theoremRuleRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'acronym_meaning_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.termDefinition ||
              item.type == ParsedContentType.bulletTermDefinition
          ? builder._recordTypeForDefinitionItem(
                  item: item,
                  term: ((item.metadata['term'] as String?) ?? item.title)
                      .trim(),
                  definition:
                      ((item.metadata['definition'] as String?) ?? item.content)
                          .trim(),
                ) ==
                StructuredRecordType.acronymMeaning
          : false,
      build: (builder, item) => builder._acronymMeaningRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'concept_explanation_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.termDefinition ||
              item.type == ParsedContentType.bulletTermDefinition
          ? builder._recordTypeForDefinitionItem(
                  item: item,
                  term: ((item.metadata['term'] as String?) ?? item.title)
                      .trim(),
                  definition:
                      ((item.metadata['definition'] as String?) ?? item.content)
                          .trim(),
                ) ==
                StructuredRecordType.conceptExplanation
          : false,
      build: (builder, item) => builder._conceptExplanationRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'term_definition_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.termDefinition ||
          item.type == ParsedContentType.bulletTermDefinition,
      build: (builder, item) => builder._termDefinitionRecordFromItem(item),
    ),
    _StructuredItemRecordParser(
      id: 'statement_fact_record_parser',
      supports: (builder, item) =>
          item.type == ParsedContentType.factualStatement,
      build: (builder, item) => builder._statementFactRecordFromItem(item),
    ),
  ];

  static final List<_StructuredGroupRecordParser>
  _groupParsers = <_StructuredGroupRecordParser>[
    _StructuredGroupRecordParser(
      id: 'process_steps_record_parser',
      supports: (builder, group, itemMap) =>
          '${group.metadata['group_kind'] ?? ''}'.trim() == 'process_sequence',
      build: (builder, group, itemMap) =>
          builder._processStepsRecordFromGroup(group, itemMap),
    ),
    _StructuredGroupRecordParser(
      id: 'category_items_record_parser',
      supports: (builder, group, itemMap) =>
          '${group.metadata['group_kind'] ?? ''}'.trim() != 'process_sequence',
      build: (builder, group, itemMap) =>
          builder._categoryItemsRecordFromGroup(group, itemMap),
    ),
    _StructuredGroupRecordParser(
      id: 'matching_pairs_record_parser',
      supports: (builder, group, itemMap) => true,
      build: (builder, group, itemMap) =>
          builder._matchingPairsRecordFromGroup(group, itemMap),
    ),
  ];

  List<StructuredQuizRecord> build({
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
  }) {
    final itemMap = {for (final item in items) item.id: item};
    final records = <StructuredQuizRecord>[];

    for (final item in items.where((candidate) => candidate.isEnabled)) {
      records.addAll(_recordsFromItem(item));
    }

    for (final group in groups.where((candidate) => candidate.isConfirmed)) {
      records.addAll(_recordsFromGroup(group, itemMap));
    }

    return _dedupeAndValidate(records);
  }

  _StructuredMaterialization materialize(List<StructuredQuizRecord> records) {
    final items = <ParsedContentItem>[];
    final groups = <TopicGroup>[];

    for (final record in records.where((candidate) => candidate.isEnabled)) {
      switch (record.type) {
        case StructuredRecordType.termDefinition:
        case StructuredRecordType.acronymMeaning:
        case StructuredRecordType.formulaExplanation:
        case StructuredRecordType.variableMeaning:
          items.add(_materializeDefinitionRecord(record));
          break;
        case StructuredRecordType.conceptExplanation:
          items.add(
            _recordContainsExample(record)
                ? _materializeConceptExampleRecord(record)
                : _materializeDefinitionRecord(record),
          );
          break;
        case StructuredRecordType.exampleConcept:
          items.add(_materializeConceptExampleRecord(record));
          break;
        case StructuredRecordType.theoremRuleStatement:
          items.add(_materializeStatementRecord(record));
          break;
        case StructuredRecordType.functionPurpose:
          items.add(
            _recordHasStatement(record)
                ? _materializeStatementRecord(record)
                : _materializeDefinitionRecord(record),
          );
          break;
        case StructuredRecordType.statementFact:
        case StructuredRecordType.truthStatement:
        case StructuredRecordType.causeEffect:
          items.add(_materializeStatementRecord(record));
          break;
        case StructuredRecordType.questionAnswer:
          items.add(_materializeQuestionAnswerRecord(record));
          break;
        case StructuredRecordType.compareContrast:
          items.add(_materializeStatementRecord(record));
          break;
        case StructuredRecordType.promptKeyPoints:
          items.add(_materializePromptRecord(record));
          break;
        case StructuredRecordType.categoryItems:
        case StructuredRecordType.processSteps:
          final group = _materializeCategoryGroup(record);
          groups.add(group);
          items.addAll(_materializeCategoryItems(record, group.id));
          break;
        case StructuredRecordType.matchingPairs:
          final group = _materializeMatchingGroup(record);
          groups.add(group);
          items.addAll(_materializeMatchingItems(record, group.id));
          break;
      }
    }

    return _StructuredMaterialization(
      items: items
        ..sort((left, right) => left.sourceIndex.compareTo(right.sourceIndex)),
      groups: groups,
    );
  }

  List<StructuredQuizRecord> _recordsFromItem(ParsedContentItem item) {
    final records = <StructuredQuizRecord>[];
    StructuredQuizRecord? baseRecord;
    for (final parser in _baseItemParsers) {
      baseRecord = parser.parse(this, item);
      if (baseRecord != null) {
        break;
      }
    }
    if (baseRecord != null) {
      records.add(baseRecord);
    }
    final promptRecord = _annotateRecordParser(
      _promptRecordFromItem(item),
      parserId: 'prompt_keypoints_record_parser',
    );
    if (promptRecord != null) {
      records.add(promptRecord);
    }
    final supplemental = _annotateRecordParser(
      _supplementalRecordFromItem(item: item, baseRecord: baseRecord),
      parserId: 'truth_statement_record_parser',
    );
    if (supplemental != null) {
      records.add(supplemental);
    }
    return records;
  }

  List<StructuredQuizRecord> _recordsFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) {
    final records = <StructuredQuizRecord>[];
    for (final parser in _groupParsers) {
      final record = parser.parse(this, group, itemMap);
      if (record != null) {
        records.add(record);
      }
    }
    return records;
  }

  StructuredQuizRecord? _annotateRecordParser(
    StructuredQuizRecord? record, {
    required String parserId,
  }) {
    if (record == null) {
      return null;
    }
    final annotated = record.copyWith(
      metadata: <String, Object?>{
        ...record.metadata,
        'record_builder_parser_id': parserId,
      },
      sourceTrace: record.sourceTrace?.copyWith(
        metadata: <String, Object?>{
          ...?record.sourceTrace?.metadata,
          'record_builder_parser_id': parserId,
        },
      ),
    );
    final evidenceMetadata = _recordEvidenceMetadata(annotated);
    final sourceTrace = annotated.sourceTrace;
    return annotated.copyWith(
      metadata: <String, Object?>{...annotated.metadata, ...evidenceMetadata},
      sourceTrace: sourceTrace?.copyWith(
        metadata: <String, Object?>{
          ...sourceTrace.metadata,
          ...evidenceMetadata,
          'source_line_span':
              '${sourceTrace.startLineIndex}-${sourceTrace.endLineIndex}',
          'source_line_count':
              (sourceTrace.endLineIndex - sourceTrace.startLineIndex + 1).clamp(
                1,
                9999,
              ),
          if (sourceTrace.blockIndex != null)
            'source_block_index': sourceTrace.blockIndex,
          if ((annotated.topicId ?? '').trim().isNotEmpty)
            'record_topic_id': annotated.topicId,
          if ((annotated.sectionId ?? '').trim().isNotEmpty)
            'record_section_id': annotated.sectionId,
        },
      ),
    );
  }

  StructuredQuizRecord? _typedRecordFromItem(
    ParsedContentItem item,
    StructuredRecordType expectedType,
  ) {
    final record = _recordFromItem(item);
    if (record == null || record.type != expectedType) {
      return null;
    }
    return record;
  }

  StructuredQuizRecord? _typedRecordFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
    StructuredRecordType expectedType,
  ) {
    final record = _recordFromGroup(group, itemMap);
    if (record == null || record.type != expectedType) {
      return null;
    }
    return record;
  }

  StructuredQuizRecord? _formulaExplanationRecordFromItem(
    ParsedContentItem item,
  ) => _typedRecordFromItem(item, StructuredRecordType.formulaExplanation);

  StructuredQuizRecord? _variableMeaningRecordFromItem(
    ParsedContentItem item,
  ) => _typedRecordFromItem(item, StructuredRecordType.variableMeaning);

  StructuredQuizRecord? _questionAnswerRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.questionAnswer);

  StructuredQuizRecord? _exampleConceptRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.exampleConcept);

  StructuredQuizRecord? _compareContrastRecordFromItem(
    ParsedContentItem item,
  ) => _typedRecordFromItem(item, StructuredRecordType.compareContrast);

  StructuredQuizRecord? _causeEffectRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.causeEffect);

  StructuredQuizRecord? _functionPurposeRecordFromItem(
    ParsedContentItem item,
  ) => _typedRecordFromItem(item, StructuredRecordType.functionPurpose);

  StructuredQuizRecord? _theoremRuleRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.theoremRuleStatement);

  StructuredQuizRecord? _acronymMeaningRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.acronymMeaning);

  StructuredQuizRecord? _conceptExplanationRecordFromItem(
    ParsedContentItem item,
  ) => _typedRecordFromItem(item, StructuredRecordType.conceptExplanation);

  StructuredQuizRecord? _termDefinitionRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.termDefinition);

  StructuredQuizRecord? _statementFactRecordFromItem(ParsedContentItem item) =>
      _typedRecordFromItem(item, StructuredRecordType.statementFact);

  StructuredQuizRecord? _processStepsRecordFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) => _typedRecordFromGroup(group, itemMap, StructuredRecordType.processSteps);

  StructuredQuizRecord? _categoryItemsRecordFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) =>
      _typedRecordFromGroup(group, itemMap, StructuredRecordType.categoryItems);

  StructuredQuizRecord? _matchingPairsRecordFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) {
    final record = _matchingRecordFromGroup(group, itemMap);
    if (record == null || record.type != StructuredRecordType.matchingPairs) {
      return null;
    }
    return record;
  }

  StructuredRecordType _recordTypeForDefinitionItem({
    required ParsedContentItem item,
    required String term,
    required String definition,
  }) {
    final definitionPattern =
        ((item.metadata['definition_pattern'] as String?) ?? '').trim();
    final relationshipKind =
        ((item.metadata['relationship_kind'] as String?) ?? 'general_fact')
            .trim();
    final theoremFlag = item.metadata['theorem_rule_statement'] == true;
    if (_isVariableMeaningItem(item)) {
      return StructuredRecordType.variableMeaning;
    }
    if (_isFormulaItem(item)) {
      return StructuredRecordType.formulaExplanation;
    }
    if (theoremFlag || _looksLikeTheoremRuleText('$term $definition')) {
      return StructuredRecordType.theoremRuleStatement;
    }
    if (_looksLikeAcronymToken(term) ||
        definitionPattern.contains('acronym') ||
        (_looksLikeAcronymToken(definition) &&
            !_looksLikeExplanationBody(term))) {
      return StructuredRecordType.acronymMeaning;
    }
    if (relationshipKind == 'function_purpose') {
      return StructuredRecordType.functionPurpose;
    }
    if (((item.metadata['multi_line'] as bool?) ?? false) &&
        definition.split(RegExp(r'\s+')).length >= 9) {
      return StructuredRecordType.conceptExplanation;
    }
    final definitionWordCount = definition
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    if ((item.raw.contains('\n') ||
            item.metadata['heading_definition_relation'] == true) &&
        definitionWordCount >= 8 &&
        _looksLikeExplanatoryDefinition(definition)) {
      return StructuredRecordType.conceptExplanation;
    }
    return StructuredRecordType.termDefinition;
  }

  bool _isFormulaItem(ParsedContentItem item) {
    final expression = ((item.metadata['formula_expression'] as String?) ?? '')
        .trim();
    final relationshipKind =
        ((item.metadata['relationship_kind'] as String?) ?? '').trim();
    return expression.isNotEmpty || relationshipKind == 'formula_explanation';
  }

  bool _isVariableMeaningItem(ParsedContentItem item) {
    return item.metadata['variable_meaning'] == true ||
        ((item.metadata['variable_symbol'] as String?) ?? '').trim().isNotEmpty;
  }

  bool _looksLikeTheoremRuleText(String text) {
    return RegExp(
      r'\b(?:theorem|law|principle|property|rule)\b',
      caseSensitive: false,
    ).hasMatch(text);
  }

  bool _looksLikeFormulaExpression(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 3) {
      return false;
    }
    if (_looksLikeUnitAnnotatedMeaning(cleaned)) {
      return false;
    }
    final hasEquals = cleaned.contains('=');
    final hasFunction = RegExp(
      r'\b(?:sin|cos|tan|log|ln|sqrt)\b',
      caseSensitive: false,
    ).hasMatch(cleaned);
    final hasMathOperator =
        RegExp(r'[+*/^()]').hasMatch(cleaned) ||
        RegExp('[\\u00B1\\u221A]').hasMatch(cleaned);
    final hasMinusExpression = RegExp(
      r'\b(?:\d+|[A-Za-z])\s*-\s*(?:\d+|[A-Za-z])\b',
    ).hasMatch(cleaned);
    if (!(hasEquals || hasFunction || hasMathOperator || hasMinusExpression)) {
      return false;
    }
    final operatorCount =
        RegExp(r'[=+*/^()]').allMatches(cleaned).length +
        RegExp('[\\u00B1\\u221A]').allMatches(cleaned).length +
        (hasMinusExpression ? 1 : 0);
    final variableLikeCount =
        RegExp(r'[A-Za-z]').allMatches(cleaned).length +
        RegExp(r'\d').allMatches(cleaned).length;
    final variableTokenCount = RegExp(
      r'\b[A-Za-z](?:_[A-Za-z0-9]+)?\b',
    ).allMatches(cleaned).length;
    final wordCount = cleaned
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    final longWordCount = RegExp(
      r'\b[A-Za-z]{4,}\b',
    ).allMatches(cleaned).length;
    if (!hasEquals && !hasFunction && !hasMathOperator && longWordCount > 0) {
      return false;
    }
    return operatorCount >= 1 &&
        variableLikeCount >= 3 &&
        (hasEquals || hasFunction || variableTokenCount >= 2) &&
        wordCount <= 20;
  }

  bool _looksLikeUnitAnnotatedMeaning(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty || cleaned.contains('=')) {
      return false;
    }
    final match = RegExp(r'^(.*?)\s*\(([^()]+)\)\s*$').firstMatch(cleaned);
    if (match == null) {
      return false;
    }
    final prefix = (match.group(1) ?? '').trim();
    final units = (match.group(2) ?? '')
        .replaceAll('\u00B7', '/')
        .replaceAll('*', '/')
        .trim();
    if (!RegExp(r'\b[A-Za-z]{4,}\b').hasMatch(prefix)) {
      return false;
    }
    if (RegExp(r'[=+^]').hasMatch(prefix)) {
      return false;
    }
    return RegExp(
      r'^[A-Za-z%][A-Za-z0-9%]*(?:\s*/\s*[A-Za-z%][A-Za-z0-9%]*)*(?:\s*\^\s*-?\d+)?(?:\s*/\s*[A-Za-z%][A-Za-z0-9%]*(?:\s*\^\s*-?\d+)?)*$',
    ).hasMatch(units);
  }

  bool _isVariableSymbol(String value) {
    return RegExp(r'^[A-Za-z][A-Za-z0-9_^]{0,10}$').hasMatch(value.trim());
  }

  StructuredQuizRecord? _recordFromItem(ParsedContentItem item) {
    final commonMetadata = _itemCommonMetadata(item);
    final sourceEndIndex = _itemSourceEndIndex(item);
    final topicId = _topicIdForItem(item);
    final sectionId = _sectionIdForItem(item);
    final coverageTags = _coverageTagsForItem(item);
    final sourceTrace = _sourceTraceForItem(
      item: item,
      topicId: topicId,
      sectionId: sectionId,
      sourceEndIndex: sourceEndIndex,
    );

    switch (item.type) {
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
        final term = ((item.metadata['term'] as String?) ?? item.title).trim();
        final definition =
            ((item.metadata['definition'] as String?) ?? item.content).trim();
        final relationshipKind =
            ((item.metadata['relationship_kind'] as String?) ?? 'general_fact')
                .trim();
        final definitionPattern =
            ((item.metadata['definition_pattern'] as String?) ?? '').trim();
        final formulaExpression =
            ((item.metadata['formula_expression'] as String?) ?? '').trim();
        final canonicalFormulaExpression = _canonicalFormulaExpressionValue(
          formulaExpression.isEmpty ? definition : formulaExpression,
        );
        final subjectDomain =
            ((item.metadata['subject_domain'] as String?) ?? '').trim();
        final theoremTitle =
            ((item.metadata['academic_title'] as String?) ?? '').trim();
        final formulaContext =
            ((item.metadata['formula_context'] as String?) ?? '').trim();
        final variableSymbol =
            ((item.metadata['variable_symbol'] as String?) ?? term).trim();
        if (term.isEmpty || definition.isEmpty) {
          return null;
        }
        final recordType = _recordTypeForDefinitionItem(
          item: item,
          term: term,
          definition: definition,
        );
        final baseFields = <String, Object?>{
          'term': term,
          'definition': definition,
          if (relationshipKind.isNotEmpty)
            'relationship_kind': relationshipKind,
          if (definitionPattern.isNotEmpty)
            'definition_pattern': definitionPattern,
          if (subjectDomain.isNotEmpty) 'subject_domain': subjectDomain,
        };
        return StructuredQuizRecord(
          id: 'record-${item.id}',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: recordType,
          title: term,
          content: definition,
          confidence: item.confidence,
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            ...baseFields,
            if (recordType == StructuredRecordType.acronymMeaning) ...{
              'acronym': term,
              'meaning': definition,
            },
            if (recordType == StructuredRecordType.conceptExplanation) ...{
              'concept': term,
              'explanation': definition,
            },
            if (recordType == StructuredRecordType.formulaExplanation) ...{
              'concept': term,
              'formula': canonicalFormulaExpression,
              'formula_expression': canonicalFormulaExpression,
              'explanation':
                  ((item.metadata['formula_explanation'] as String?) ?? '')
                      .trim(),
            },
            if (recordType == StructuredRecordType.variableMeaning) ...{
              'variable': variableSymbol,
              'variable_symbol': variableSymbol,
              'meaning': definition,
              'formula_context': formulaContext,
              if (item.metadata['units'] != null)
                'units': item.metadata['units'],
            },
            if (recordType == StructuredRecordType.theoremRuleStatement) ...{
              'theorem': theoremTitle.isEmpty ? term : theoremTitle,
              'statement': definition,
              'academic_title': theoremTitle.isEmpty ? term : theoremTitle,
            },
          },
          metadata: commonMetadata,
        );
      case ParsedContentType.questionAnswer:
        final question = ((item.metadata['question'] as String?) ?? item.title)
            .trim();
        final answer = ((item.metadata['answer'] as String?) ?? item.content)
            .trim();
        if (question.isEmpty || answer.isEmpty) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: StructuredRecordType.questionAnswer,
          title: question,
          content: answer,
          confidence: item.confidence,
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{'question': question, 'answer': answer},
          metadata: commonMetadata,
        );
      case ParsedContentType.exampleBased:
        final concept = ((item.metadata['concept'] as String?) ?? item.title)
            .trim();
        final example = ((item.metadata['example'] as String?) ?? item.content)
            .trim();
        if (concept.isEmpty || example.isEmpty) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: StructuredRecordType.exampleConcept,
          title: concept,
          content: example,
          confidence: item.confidence,
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'concept': concept,
            'example': example,
            'definition': example,
          },
          metadata: commonMetadata,
        );
      case ParsedContentType.factualStatement:
      case ParsedContentType.compareContrast:
        final statement = item.displayContent.trim();
        final relationshipKind =
            ((item.metadata['relationship_kind'] as String?) ?? 'general_fact')
                .trim();
        if (statement.isEmpty) {
          return null;
        }
        final recordType = item.type == ParsedContentType.compareContrast
            ? StructuredRecordType.compareContrast
            : (item.metadata['theorem_rule_statement'] as bool? ?? false)
            ? StructuredRecordType.theoremRuleStatement
            : relationshipKind == 'cause_effect'
            ? StructuredRecordType.causeEffect
            : relationshipKind == 'function_purpose'
            ? StructuredRecordType.functionPurpose
            : StructuredRecordType.statementFact;
        return StructuredQuizRecord(
          id: 'record-${item.id}',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: recordType,
          title: ((item.metadata['primary_term'] as String?) ?? item.title)
              .trim(),
          content: statement,
          confidence: item.confidence,
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'statement': statement,
            'primary_term':
                ((item.metadata['primary_term'] as String?) ?? item.title)
                    .trim(),
            'relationship_kind': relationshipKind,
            if (recordType == StructuredRecordType.theoremRuleStatement)
              'theorem':
                  ((item.metadata['academic_title'] as String?) ?? item.title)
                      .trim(),
            if (item.metadata['left'] != null) 'left': item.metadata['left'],
            if (item.metadata['right'] != null) 'right': item.metadata['right'],
          },
          metadata: commonMetadata,
        );
      case ParsedContentType.groupedHeading:
      case ParsedContentType.groupedItem:
      case ParsedContentType.enumerationItem:
      case ParsedContentType.unknown:
        return null;
    }
  }

  StructuredQuizRecord? _promptRecordFromItem(ParsedContentItem item) {
    final relationshipKind =
        ((item.metadata['relationship_kind'] as String?) ?? 'general_fact')
            .trim();
    final sourceEndIndex = _itemSourceEndIndex(item);
    final topicId = _topicIdForItem(item);
    final sectionId = _sectionIdForItem(item);
    final coverageTags = _coverageTagsForItem(item, extra: const ['prompt']);
    final sourceTrace = _sourceTraceForItem(
      item: item,
      topicId: topicId,
      sectionId: sectionId,
      sourceEndIndex: sourceEndIndex,
    );
    switch (item.type) {
      case ParsedContentType.questionAnswer:
        final question = ((item.metadata['question'] as String?) ?? item.title)
            .trim();
        final answer = ((item.metadata['answer'] as String?) ?? item.content)
            .trim();
        if (question.isEmpty || answer.split(RegExp(r'\s+')).length < 4) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}-prompt',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: StructuredRecordType.promptKeyPoints,
          title: question,
          content: answer,
          confidence: (item.confidence - 0.02).clamp(0.0, 1.0),
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'prompt': question,
            'reference_answer': answer,
            'key_points': _keywordListFromText(answer, limit: 6),
          },
          metadata: <String, Object?>{
            'source_parser_type': item.type.id,
            'relationship_kind': relationshipKind,
          },
        );
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
        final term = ((item.metadata['term'] as String?) ?? item.title).trim();
        final definition =
            ((item.metadata['definition'] as String?) ?? item.content).trim();
        if (_isFormulaItem(item) || _isVariableMeaningItem(item)) {
          return null;
        }
        if (term.isEmpty || definition.split(RegExp(r'\s+')).length < 4) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}-prompt',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: StructuredRecordType.promptKeyPoints,
          title: 'Explain "$term"',
          content: definition,
          confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'prompt': 'Explain the meaning of "$term".',
            'reference_answer': definition,
            'key_points': _keywordListFromText('$term $definition', limit: 6),
          },
          metadata: <String, Object?>{
            'source_parser_type': item.type.id,
            'relationship_kind': relationshipKind,
          },
        );
      case ParsedContentType.factualStatement:
      case ParsedContentType.compareContrast:
        final statement = item.displayContent.trim();
        final primaryTerm =
            ((item.metadata['primary_term'] as String?) ?? item.title).trim();
        if (statement.split(RegExp(r'\s+')).length < 5) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}-prompt',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          sourceTrace: sourceTrace,
          type: StructuredRecordType.promptKeyPoints,
          title: primaryTerm.isEmpty
              ? 'Explain this idea'
              : 'Explain $primaryTerm',
          content: statement,
          confidence: (item.confidence - 0.03).clamp(0.0, 1.0),
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'prompt': primaryTerm.isEmpty
                ? 'Explain this part of the lesson in your own words.'
                : 'Explain what the lesson says about $primaryTerm.',
            'reference_answer': statement,
            'key_points': _keywordListFromText(
              '$primaryTerm $statement',
              limit: 6,
            ),
          },
          metadata: <String, Object?>{
            'source_parser_type': item.type.id,
            'relationship_kind': relationshipKind,
          },
        );
      case ParsedContentType.exampleBased:
        return null;
      case ParsedContentType.groupedHeading:
      case ParsedContentType.groupedItem:
      case ParsedContentType.enumerationItem:
      case ParsedContentType.unknown:
        return null;
    }
  }

  StructuredQuizRecord? _supplementalRecordFromItem({
    required ParsedContentItem item,
    required StructuredQuizRecord? baseRecord,
  }) {
    if (baseRecord == null) {
      return null;
    }
    if (baseRecord.type == StructuredRecordType.termDefinition ||
        baseRecord.type == StructuredRecordType.acronymMeaning ||
        baseRecord.type == StructuredRecordType.conceptExplanation) {
      final term =
          '${baseRecord.fields['term'] ?? baseRecord.fields['concept'] ?? baseRecord.title}'
              .trim();
      final definition =
          '${baseRecord.fields['definition'] ?? baseRecord.fields['meaning'] ?? baseRecord.fields['explanation'] ?? baseRecord.content}'
              .trim();
      if (term.isEmpty || definition.isEmpty) {
        return null;
      }
      return baseRecord.copyWith(
        id: '${baseRecord.id}-truth',
        type: StructuredRecordType.truthStatement,
        content: '$term means $definition',
        coverageTags: [...baseRecord.coverageTags, 'truth_variant'],
        fields: <String, Object?>{
          ...baseRecord.fields,
          'statement': '$term means $definition',
          'truth_value': true,
          'primary_term': term,
        },
        metadata: <String, Object?>{
          ...baseRecord.metadata,
          'supplemental_variant': true,
        },
      );
    }
    final relationshipKind =
        ((item.metadata['relationship_kind'] as String?) ?? 'general_fact')
            .trim();
    if (baseRecord.type == StructuredRecordType.statementFact &&
        (relationshipKind == 'cause_effect' ||
            relationshipKind == 'compare_contrast' ||
            relationshipKind == 'function_purpose')) {
      return baseRecord.copyWith(
        id: '${baseRecord.id}-truth',
        type: StructuredRecordType.truthStatement,
        coverageTags: [...baseRecord.coverageTags, 'truth_variant'],
        fields: <String, Object?>{...baseRecord.fields, 'truth_value': true},
        metadata: <String, Object?>{
          ...baseRecord.metadata,
          'supplemental_variant': true,
        },
      );
    }
    return null;
  }

  Map<String, Object?> _itemCommonMetadata(ParsedContentItem item) {
    return <String, Object?>{
      'source_parser_type': _specializedParserRoleForItem(item),
      'heading': item.metadata['heading'],
      'parent_heading': item.metadata['parent_heading'],
      'heading_title': item.metadata['heading_title'],
      'relationship_kind': item.metadata['relationship_kind'],
      'block_id': item.metadata['block_id'],
      'definition_pattern': item.metadata['definition_pattern'],
      'line_span_end': item.metadata['line_span_end'],
      'subject_domain': item.metadata['subject_domain'],
      'academic_title': item.metadata['academic_title'],
      'formula_expression': item.metadata['formula_expression'],
      'formula_explanation': item.metadata['formula_explanation'],
      'formula_context': item.metadata['formula_context'],
      'variable_symbol': item.metadata['variable_symbol'],
      'variable_meaning': item.metadata['variable_meaning'],
      'units': item.metadata['units'],
      'theorem_rule_statement': item.metadata['theorem_rule_statement'],
      'exact_mode_recommended': item.metadata['exact_mode_recommended'],
    };
  }

  StructuredSourceTrace _sourceTraceForItem({
    required ParsedContentItem item,
    required String? topicId,
    required String? sectionId,
    required int sourceEndIndex,
  }) {
    return StructuredSourceTrace(
      sourceRaw: item.raw,
      startLineIndex: item.sourceIndex,
      endLineIndex: sourceEndIndex,
      parserType: _specializedParserRoleForItem(item),
      blockIndex: (item.metadata['block_id'] as num?)?.toInt(),
      topicId: topicId,
      sectionId: sectionId,
      groupId: item.groupId,
      sourceItemIds: <String>[item.id],
      metadata: <String, Object?>{
        if (item.metadata['definition_pattern'] != null)
          'definition_pattern': item.metadata['definition_pattern'],
        if (item.metadata['relationship_kind'] != null)
          'relationship_kind': item.metadata['relationship_kind'],
        if (item.metadata['heading'] != null)
          'heading': item.metadata['heading'],
        if (item.metadata['parent_heading'] != null)
          'parent_heading': item.metadata['parent_heading'],
        if (item.metadata['heading_strength'] != null)
          'heading_strength': item.metadata['heading_strength'],
        if (item.metadata['heading_owner_score'] != null)
          'heading_owner_score': item.metadata['heading_owner_score'],
        if (item.metadata['section_continuity_score'] != null)
          'section_continuity_score': item.metadata['section_continuity_score'],
        if (item.metadata['multi_line'] != null)
          'multi_line': item.metadata['multi_line'],
        'source_line_span': '${item.sourceIndex}-$sourceEndIndex',
      },
    );
  }

  StructuredSourceTrace _sourceTraceForGroup({
    required TopicGroup group,
    required List<ParsedContentItem> sourceItems,
    required int sourceIndex,
    required int sourceEndIndex,
    required String? topicId,
    required String? sectionId,
    required String parserType,
  }) {
    return StructuredSourceTrace(
      sourceRaw: sourceItems.isEmpty
          ? group.title
          : sourceItems.map((item) => item.raw.trim()).join('\n').trim(),
      startLineIndex: sourceIndex,
      endLineIndex: sourceEndIndex,
      parserType: parserType,
      blockIndex: sourceItems.firstOrNull()?.metadata['block_id'] is num
          ? (sourceItems.first.metadata['block_id'] as num).toInt()
          : null,
      topicId: topicId,
      sectionId: sectionId,
      groupId: group.id,
      sourceItemIds: sourceItems.map((item) => item.id).toList(growable: false),
      metadata: <String, Object?>{
        if (group.metadata['group_kind'] != null)
          'group_kind': group.metadata['group_kind'],
        if (group.metadata['heading'] != null)
          'heading': group.metadata['heading'],
        if (group.metadata['parent_heading'] != null)
          'parent_heading': group.metadata['parent_heading'],
        'source_line_span': '$sourceIndex-$sourceEndIndex',
      },
    );
  }

  int _itemSourceEndIndex(ParsedContentItem item) =>
      (item.metadata['line_span_end'] as num?)?.toInt() ?? item.sourceIndex;

  String? _topicIdForItem(ParsedContentItem item) {
    final sectionId = _sectionIdForItem(item);
    if (sectionId != null) {
      return 'topic-$sectionId';
    }
    final blockId = (item.metadata['block_id'] as num?)?.toInt();
    return item.groupId ?? (blockId == null ? null : 'topic-block-$blockId');
  }

  String? _sectionIdForItem(ParsedContentItem item) {
    final heading = _headingForMetadata(item.metadata);
    if (heading.isNotEmpty) {
      return _normalizedSectionKey(heading);
    }
    final blockId = (item.metadata['block_id'] as num?)?.toInt();
    return blockId == null ? null : 'section-block-$blockId';
  }

  String _headingForMetadata(Map<String, Object?> metadata) {
    return ((metadata['heading'] as String?)?.trim().isNotEmpty ?? false)
        ? (metadata['heading'] as String).trim()
        : ((metadata['parent_heading'] as String?)?.trim().isNotEmpty ?? false)
        ? (metadata['parent_heading'] as String).trim()
        : ((metadata['heading_title'] as String?)?.trim() ?? '');
  }

  String _normalizedSectionKey(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').trim();
  }

  String? _sharedSectionId(List<ParsedContentItem> items) {
    final sectionIds = items
        .map(_sectionIdForItem)
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .toSet();
    return sectionIds.length == 1 ? sectionIds.first : null;
  }

  bool _hasMixedSections(List<ParsedContentItem> items) {
    final sectionIds = items
        .map(_sectionIdForItem)
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .toSet();
    return sectionIds.length > 1;
  }

  List<String> _coverageTagsForItem(
    ParsedContentItem item, {
    List<String> extra = const <String>[],
  }) {
    final tags = <String>{
      item.type.id,
      if (item.groupId != null) 'grouped',
      if (item.metadata['multi_line'] == true) 'multi_line',
      if (item.metadata['definition_pattern'] is String)
        '${item.metadata['definition_pattern']}',
      if (item.metadata['relationship_kind'] is String)
        '${item.metadata['relationship_kind']}',
      if (item.metadata['subject_domain'] is String)
        '${item.metadata['subject_domain']}',
      if (item.metadata['exact_mode_recommended'] == true) 'exact_mode',
      ...extra,
    };
    return tags.where((tag) => tag.trim().isNotEmpty).toList(growable: false);
  }

  StructuredQuizRecord? _recordFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) {
    final sourceItems = group.itemIds
        .map((id) => itemMap[id])
        .whereType<ParsedContentItem>()
        .where((item) => item.isEnabled)
        .toList(growable: false);
    final members = sourceItems
        .map(_groupMemberLabel)
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (members.length < 2) {
      return null;
    }
    final groupKind = '${group.metadata['group_kind'] ?? 'category_items'}'
        .trim();
    final allVariableMeanings =
        sourceItems.isNotEmpty &&
        sourceItems.every(
          (item) =>
              item.metadata['variable_meaning'] == true ||
              item.metadata['record_type'] ==
                  StructuredRecordType.variableMeaning.id,
        );
    if (allVariableMeanings) {
      return null;
    }
    final sourceIndex = sourceItems.isEmpty
        ? 0
        : sourceItems
              .map((item) => item.sourceIndex)
              .reduce((left, right) => left < right ? left : right);
    final sourceEndIndex = sourceItems.isEmpty
        ? sourceIndex
        : sourceItems
              .map(_itemSourceEndIndex)
              .reduce((left, right) => left > right ? left : right);
    if (_hasMixedSections(sourceItems)) {
      return null;
    }
    final sectionId =
        _sharedSectionId(sourceItems) ??
        _normalizedSectionKey(
          ((group.metadata['heading'] as String?)?.trim().isNotEmpty ?? false)
              ? (group.metadata['heading'] as String).trim()
              : group.title,
        );
    final topicId = sectionId.isEmpty ? group.id : 'topic-$sectionId';
    final recordType = groupKind == 'process_sequence'
        ? StructuredRecordType.processSteps
        : StructuredRecordType.categoryItems;
    final sourceTrace = _sourceTraceForGroup(
      group: group,
      sourceItems: sourceItems,
      sourceIndex: sourceIndex,
      sourceEndIndex: sourceEndIndex,
      topicId: topicId,
      sectionId: sectionId,
      parserType: recordType == StructuredRecordType.processSteps
          ? 'process_steps_parser'
          : 'category_items_parser',
    );
    return StructuredQuizRecord(
      id: 'record-group-${group.id}',
      sourceRaw: group.title,
      sourceIndex: sourceIndex,
      sourceEndIndex: sourceEndIndex,
      sourceTrace: sourceTrace,
      type: recordType,
      title: group.title,
      content: members.join('\n'),
      confidence: group.confidence,
      topicId: topicId,
      sectionId: sectionId,
      groupId: group.id,
      coverageTags: <String>[
        'group',
        groupKind,
        if (group.metadata['derived'] == true) 'derived_group',
      ],
      sourceItemIds: group.itemIds,
      fields: <String, Object?>{
        'category': group.title,
        'items': members,
        'steps': recordType == StructuredRecordType.processSteps
            ? members
            : null,
        'group_kind': groupKind,
      },
      metadata: <String, Object?>{
        'source_group_id': group.id,
        'source_parser_type': 'group',
        'derived': group.metadata['derived'],
        'heading': group.metadata['heading'],
        'parent_heading': group.metadata['parent_heading'],
      },
    );
  }

  StructuredQuizRecord? _matchingRecordFromGroup(
    TopicGroup group,
    Map<String, ParsedContentItem> itemMap,
  ) {
    final pairs = <Map<String, String>>[];
    for (final itemId in group.itemIds) {
      final item = itemMap[itemId];
      if (item == null || !item.isEnabled) {
        continue;
      }
      if (item.isStructuredDefinition ||
          item.type == ParsedContentType.questionAnswer) {
        final left = ((item.metadata['term'] as String?) ?? item.title).trim();
        final right = ((item.metadata['definition'] as String?) ?? item.content)
            .trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          pairs.add(<String, String>{'left': left, 'right': right});
        }
      } else if (item.type == ParsedContentType.exampleBased) {
        final left = ((item.metadata['concept'] as String?) ?? item.title)
            .trim();
        final right = ((item.metadata['example'] as String?) ?? item.content)
            .trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          pairs.add(<String, String>{'left': left, 'right': right});
        }
      }
    }
    final uniquePairs = <String, Map<String, String>>{
      for (final pair in pairs)
        '${pair['left']!.toLowerCase()}=>${pair['right']!.toLowerCase()}': pair,
    }.values.toList(growable: false);
    if (uniquePairs.length < 2) {
      return null;
    }
    final sourceItems = group.itemIds
        .map((id) => itemMap[id])
        .whereType<ParsedContentItem>()
        .where((item) => item.isEnabled)
        .toList(growable: false);
    final sourceIndex = sourceItems.isEmpty
        ? 0
        : sourceItems
              .map((item) => item.sourceIndex)
              .reduce((left, right) => left < right ? left : right);
    final sourceEndIndex = sourceItems.isEmpty
        ? sourceIndex
        : sourceItems
              .map(_itemSourceEndIndex)
              .reduce((left, right) => left > right ? left : right);
    if (_hasMixedSections(sourceItems)) {
      return null;
    }
    final sectionId =
        _sharedSectionId(sourceItems) ??
        _normalizedSectionKey(
          ((group.metadata['heading'] as String?)?.trim().isNotEmpty ?? false)
              ? (group.metadata['heading'] as String).trim()
              : group.title,
        );
    final topicId = sectionId.isEmpty ? group.id : 'topic-$sectionId';
    final sourceTrace = _sourceTraceForGroup(
      group: group,
      sourceItems: sourceItems,
      sourceIndex: sourceIndex,
      sourceEndIndex: sourceEndIndex,
      topicId: topicId,
      sectionId: sectionId,
      parserType: 'matching_pairs_parser',
    );
    return StructuredQuizRecord(
      id: 'record-match-${group.id}',
      sourceRaw: group.title,
      sourceIndex: sourceIndex,
      sourceEndIndex: sourceEndIndex,
      sourceTrace: sourceTrace,
      type: StructuredRecordType.matchingPairs,
      title: group.title,
      content: uniquePairs
          .map((pair) => '${pair['left']} | ${pair['right']}')
          .join('\n'),
      confidence: group.confidence,
      topicId: topicId,
      sectionId: sectionId,
      groupId: group.id,
      coverageTags: const <String>['group', 'matching'],
      sourceItemIds: group.itemIds,
      fields: <String, Object?>{
        'pairs': uniquePairs,
        'pair_count': uniquePairs.length,
      },
      metadata: const <String, Object?>{'source_parser_type': 'group_matching'},
    );
  }

  List<StructuredQuizRecord> _dedupeAndValidate(
    List<StructuredQuizRecord> records,
  ) {
    final byKey = <String, StructuredQuizRecord>{};
    for (final record in records) {
      if (!_isValidRecord(record)) {
        continue;
      }
      final key = _recordUniquenessKey(record);
      final existing = byKey[key];
      if (existing == null || record.confidence > existing.confidence) {
        byKey[key] = record;
      }
    }
    return byKey.values.toList(growable: false)..sort((left, right) {
      final confidence = right.confidence.compareTo(left.confidence);
      if (confidence != 0) {
        return confidence;
      }
      return left.sourceIndex.compareTo(right.sourceIndex);
    });
  }

  bool _isValidRecord(StructuredQuizRecord record) {
    if (record.title.trim().isEmpty && record.content.trim().isEmpty) {
      return false;
    }
    if (record.confidence < 0.34) {
      return false;
    }
    if (record.sourceTrace != null &&
        (record.sourceTrace!.sourceRaw.trim().isEmpty ||
            record.sourceTrace!.parserType.trim().isEmpty)) {
      return false;
    }
    switch (record.type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.acronymMeaning:
      case StructuredRecordType.conceptExplanation:
      case StructuredRecordType.functionPurpose:
        final term = '${record.fields['term'] ?? record.title}'.trim();
        final definition =
            '${record.fields['definition'] ?? record.fields['explanation'] ?? record.content}'
                .trim();
        final relationshipKind =
            '${record.fields['relationship_kind'] ?? record.metadata['relationship_kind'] ?? ''}'
                .trim();
        final definitionPattern =
            '${record.fields['definition_pattern'] ?? record.metadata['definition_pattern'] ?? ''}'
                .trim();
        final explanationSupported =
            _looksLikeExplanatoryDefinition(definition) ||
            relationshipKind == 'function_purpose' ||
            definitionPattern.isNotEmpty ||
            record.type == StructuredRecordType.acronymMeaning;
        return term.isNotEmpty &&
            definition.isNotEmpty &&
            term.toLowerCase() != definition.toLowerCase() &&
            !_looksLikeFormulaExpression(definition) &&
            !_looksLikeTheoremRuleText('$term $definition') &&
            !_looksLikeWeakKeywordBag(definition) &&
            explanationSupported &&
            (record.type != StructuredRecordType.conceptExplanation ||
                definition.split(RegExp(r'\s+')).length >= 5) &&
            (record.type != StructuredRecordType.functionPurpose ||
                RegExp(
                  r'\b(function|purpose|role|used for|responsible for|helps|allows|enables|serves as|functions as)\b',
                  caseSensitive: false,
                ).hasMatch(definition) ||
                '${record.fields['relationship_kind'] ?? record.metadata['relationship_kind'] ?? ''}'
                        .trim() ==
                    'function_purpose');
      case StructuredRecordType.formulaExplanation:
        final concept =
            '${record.fields['concept'] ?? record.fields['term'] ?? record.title}'
                .trim();
        final formula = _canonicalFormulaExpressionValue(
          '${record.fields['formula_expression'] ?? record.fields['formula'] ?? record.content}'
              .trim(),
        );
        return concept.isNotEmpty &&
            formula.isNotEmpty &&
            _looksLikeFormulaExpression(formula);
      case StructuredRecordType.variableMeaning:
        final symbol =
            '${record.fields['variable_symbol'] ?? record.fields['variable'] ?? record.title}'
                .trim();
        final meaning =
            '${record.fields['meaning'] ?? record.fields['definition'] ?? record.content}'
                .trim();
        return _isVariableSymbol(symbol) &&
            meaning.isNotEmpty &&
            !_looksLikeFormulaExpression(meaning) &&
            symbol.toLowerCase() != meaning.toLowerCase();
      case StructuredRecordType.theoremRuleStatement:
        final theorem =
            '${record.fields['theorem'] ?? record.fields['academic_title'] ?? record.title}'
                .trim();
        final statement = '${record.fields['statement'] ?? record.content}'
            .trim();
        return theorem.isNotEmpty &&
            statement.isNotEmpty &&
            _looksLikeTheoremRuleText('$theorem $statement');
      case StructuredRecordType.questionAnswer:
        final question = '${record.fields['question'] ?? record.title}'.trim();
        final answer = '${record.fields['answer'] ?? record.content}'.trim();
        return question.isNotEmpty &&
            answer.isNotEmpty &&
            question.toLowerCase() != answer.toLowerCase();
      case StructuredRecordType.exampleConcept:
        final concept = '${record.fields['concept'] ?? record.title}'.trim();
        final example =
            '${record.fields['example'] ?? record.fields['definition'] ?? record.content}'
                .trim();
        return concept.isNotEmpty &&
            example.isNotEmpty &&
            concept.toLowerCase() != example.toLowerCase();
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final items = _stringListField(record.fields['items']).isNotEmpty
            ? _stringListField(record.fields['items'])
            : _stringListField(record.fields['steps'])
                  .map((value) => value.trim())
                  .where((value) => value.isNotEmpty)
                  .toSet();
        return items.length >= 2 &&
            !items.any(
              (value) => value.toLowerCase() == record.title.toLowerCase(),
            );
      case StructuredRecordType.statementFact:
      case StructuredRecordType.compareContrast:
      case StructuredRecordType.causeEffect:
        final statement = '${record.fields['statement'] ?? record.content}'
            .trim();
        final primaryTerm = '${record.fields['primary_term'] ?? record.title}'
            .trim();
        return statement.isNotEmpty &&
            primaryTerm.isNotEmpty &&
            statement.toLowerCase() != primaryTerm.toLowerCase() &&
            (record.type != StructuredRecordType.compareContrast ||
                ('${record.fields['left'] ?? ''}'.trim().isNotEmpty &&
                    '${record.fields['right'] ?? ''}'.trim().isNotEmpty)) &&
            (record.type != StructuredRecordType.causeEffect ||
                RegExp(
                  r'\b(causes|because|due to|results in|leads to|affects|influences|contributes to|produces|creates)\b',
                  caseSensitive: false,
                ).hasMatch(statement));
      case StructuredRecordType.truthStatement:
        return '${record.fields['statement'] ?? record.content}'
                .trim()
                .isNotEmpty &&
            (record.fields['truth_value'] is bool ||
                record.fields['truth_value'] == null);
      case StructuredRecordType.promptKeyPoints:
        final prompt = '${record.fields['prompt'] ?? record.title}'.trim();
        final keyPoints = _stringListField(record.fields['key_points']);
        final reference =
            '${record.fields['reference_answer'] ?? record.content}'.trim();
        return prompt.isNotEmpty &&
            (keyPoints.isNotEmpty ||
                reference.split(RegExp(r'\s+')).length >= 4);
      case StructuredRecordType.matchingPairs:
        final pairs = _pairListField(record.fields['pairs']);
        final uniqueLeft = pairs
            .map((pair) => '${pair['left'] ?? ''}'.trim())
            .toSet();
        final uniqueRight = pairs
            .map((pair) => '${pair['right'] ?? ''}'.trim())
            .toSet();
        return pairs.length >= 2 &&
            uniqueLeft.length >= 2 &&
            uniqueRight.length >= 2 &&
            !uniqueLeft.contains('');
    }
  }

  String _recordUniquenessKey(StructuredQuizRecord record) {
    final normalizedTitle = _normalizeKey(record.title);
    final normalizedContent = _normalizeKey(record.content);
    switch (record.type) {
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final members = _stringListField(
          record.fields['items'],
        ).map(_normalizeKey).toList(growable: false)..sort();
        return '${record.type.id}|$normalizedTitle|${members.join('|')}';
      case StructuredRecordType.matchingPairs:
        final pairs =
            _pairListField(record.fields['pairs'])
                .map(
                  (pair) =>
                      '${_normalizeKey(pair['left'] ?? '')}=>${_normalizeKey(pair['right'] ?? '')}',
                )
                .toList(growable: false)
              ..sort();
        return '${record.type.id}|$normalizedTitle|${pairs.join('|')}';
      default:
        return '${record.type.id}|$normalizedTitle|$normalizedContent';
    }
  }

  ParsedContentItem _materializeDefinitionRecord(StructuredQuizRecord record) {
    final term = switch (record.type) {
      StructuredRecordType.formulaExplanation =>
        '${record.fields['concept'] ?? record.fields['term'] ?? record.title}'
            .trim(),
      StructuredRecordType.variableMeaning =>
        '${record.fields['variable_symbol'] ?? record.fields['variable'] ?? record.title}'
            .trim(),
      _ => '${record.fields['term'] ?? record.title}'.trim(),
    };
    final definition = switch (record.type) {
      StructuredRecordType.formulaExplanation => _canonicalFormulaExpressionValue(
        '${record.fields['formula_expression'] ?? record.fields['formula'] ?? record.content}'
            .trim(),
      ),
      StructuredRecordType.variableMeaning =>
        '${record.fields['meaning'] ?? record.fields['definition'] ?? record.content}'
            .trim(),
      _ =>
        '${record.fields['definition'] ?? record.fields['meaning'] ?? record.fields['explanation'] ?? record.content}'
            .trim(),
    };
    final rawSource =
        record.type == StructuredRecordType.formulaExplanation &&
            definition.isNotEmpty &&
            !record.sourceRaw.contains(definition)
        ? '${record.sourceRaw.trim()}\n$definition'.trim()
        : record.sourceRaw;
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type: ParsedContentType.termDefinition,
      title: term,
      content: definition,
      raw: rawSource,
      groupId: record.groupId,
      sourceIndex: record.sourceIndex,
      confidence: record.confidence,
      metadata: _recordItemMetadata(
        record,
        extra: <String, Object?>{
          'term': term,
          'definition': definition,
          'relationship_kind':
              record.fields['relationship_kind'] ??
              record.metadata['relationship_kind'],
          if (record.type == StructuredRecordType.formulaExplanation) ...{
            'formula_expression':
                record.fields['formula_expression'] ?? record.fields['formula'],
            'formula_explanation': record.fields['explanation'],
            'exact_mode_recommended': true,
          },
          if (record.type == StructuredRecordType.variableMeaning) ...{
            'variable_symbol':
                record.fields['variable_symbol'] ?? record.fields['variable'],
            'variable_meaning': true,
            'formula_context': record.fields['formula_context'],
            'units': record.fields['units'],
          },
        },
      ),
    );
  }

  ParsedContentItem _materializeQuestionAnswerRecord(
    StructuredQuizRecord record,
  ) {
    final question = '${record.fields['question'] ?? record.title}'.trim();
    final answer = '${record.fields['answer'] ?? record.content}'.trim();
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type: ParsedContentType.questionAnswer,
      title: question.replaceAll('?', '').trim(),
      content: answer,
      raw: record.sourceRaw,
      groupId: record.groupId,
      sourceIndex: record.sourceIndex,
      confidence: record.confidence,
      metadata: _recordItemMetadata(
        record,
        extra: <String, Object?>{
          'question': question,
          'answer': answer,
          'term': question.replaceAll('?', '').trim(),
          'definition': answer,
        },
      ),
    );
  }

  ParsedContentItem _materializeConceptExampleRecord(
    StructuredQuizRecord record,
  ) {
    final concept =
        '${record.fields['concept'] ?? record.fields['term'] ?? record.title}'
            .trim();
    final example =
        '${record.fields['example'] ?? record.fields['definition'] ?? record.content}'
            .trim();
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type: ParsedContentType.exampleBased,
      title: concept,
      content: example,
      raw: record.sourceRaw,
      groupId: record.groupId,
      sourceIndex: record.sourceIndex,
      confidence: record.confidence,
      metadata: _recordItemMetadata(
        record,
        extra: <String, Object?>{'concept': concept, 'example': example},
      ),
    );
  }

  ParsedContentItem _materializeStatementRecord(StructuredQuizRecord record) {
    final statement = '${record.fields['statement'] ?? record.content}'.trim();
    final relationshipKind =
        '${record.fields['relationship_kind'] ?? 'general_fact'}'.trim();
    final title = record.type == StructuredRecordType.theoremRuleStatement
        ? '${record.fields['theorem'] ?? record.fields['academic_title'] ?? record.title}'
              .trim()
        : '${record.fields['primary_term'] ?? record.title}'.trim();
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type:
          record.type == StructuredRecordType.compareContrast ||
              relationshipKind == 'compare_contrast'
          ? ParsedContentType.compareContrast
          : ParsedContentType.factualStatement,
      title: title,
      content: statement,
      raw: record.sourceRaw,
      groupId: record.groupId,
      sourceIndex: record.sourceIndex,
      confidence: record.confidence,
      metadata: _recordItemMetadata(
        record,
        extra: <String, Object?>{
          'primary_term': title,
          'relationship_kind': relationshipKind,
          if (record.type == StructuredRecordType.theoremRuleStatement)
            'theorem_rule_statement': true,
          if (record.fields['left'] != null) 'left': record.fields['left'],
          if (record.fields['right'] != null) 'right': record.fields['right'],
        },
      ),
    );
  }

  ParsedContentItem _materializePromptRecord(StructuredQuizRecord record) {
    final reference = '${record.fields['reference_answer'] ?? record.content}'
        .trim();
    final prompt = '${record.fields['prompt'] ?? record.title}'.trim();
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type: ParsedContentType.factualStatement,
      title: prompt,
      content: reference,
      raw: record.sourceRaw,
      groupId: record.groupId,
      sourceIndex: record.sourceIndex,
      confidence: record.confidence,
      metadata: _recordItemMetadata(
        record,
        extra: <String, Object?>{
          'primary_term': record.title,
          'relationship_kind': 'prompt_key_points',
        },
      ),
    );
  }

  TopicGroup _materializeCategoryGroup(StructuredQuizRecord record) {
    final groupId = 'record-group-${record.id}';
    final items = _groupValuesForRecord(record);
    final itemIds = <String>[
      for (var index = 0; index < items.length; index++)
        '$groupId::item::$index',
    ];
    return TopicGroup(
      id: groupId,
      title: record.title,
      itemIds: itemIds,
      keywords: _keywordListFromText(
        '${record.title} ${record.content}',
        limit: 8,
      ),
      confidence: record.confidence,
      metadata: <String, Object?>{
        'record_id': record.id,
        'record_type': record.type.id,
        'group_kind':
            record.fields['group_kind'] ??
            (record.type == StructuredRecordType.processSteps
                ? 'process_sequence'
                : 'category_items'),
        'record_supported_quiz_type_ids': record.supportedQuizTypes
            .map((type) => type.id)
            .toList(growable: false),
      },
      isConfirmed: true,
    );
  }

  List<ParsedContentItem> _materializeCategoryItems(
    StructuredQuizRecord record,
    String groupId,
  ) {
    final values = _groupValuesForRecord(record);
    return [
      for (var index = 0; index < values.length; index++)
        ParsedContentItem(
          id: '$groupId::item::$index',
          type: ParsedContentType.groupedItem,
          title: values[index],
          content: values[index],
          raw: record.sourceRaw,
          groupId: groupId,
          sourceIndex: record.sourceIndex + index,
          confidence: record.confidence,
          metadata: _recordItemMetadata(
            record,
            extra: <String, Object?>{
              'heading': record.title,
              'group_kind':
                  record.fields['group_kind'] ??
                  (record.type == StructuredRecordType.processSteps
                      ? 'process_sequence'
                      : 'category_items'),
            },
          ),
        ),
    ];
  }

  TopicGroup _materializeMatchingGroup(StructuredQuizRecord record) {
    final groupId = 'record-group-${record.id}';
    final pairs = _pairListField(record.fields['pairs']);
    final itemIds = <String>[
      for (var index = 0; index < pairs.length; index++)
        '$groupId::pair::$index',
    ];
    return TopicGroup(
      id: groupId,
      title: record.title,
      itemIds: itemIds,
      keywords: _keywordListFromText(record.content, limit: 8),
      confidence: record.confidence,
      metadata: <String, Object?>{
        'record_id': record.id,
        'record_type': record.type.id,
        'record_supported_quiz_type_ids': record.supportedQuizTypes
            .map((type) => type.id)
            .toList(growable: false),
      },
      isConfirmed: true,
    );
  }

  List<ParsedContentItem> _materializeMatchingItems(
    StructuredQuizRecord record,
    String groupId,
  ) {
    final pairs = _pairListField(record.fields['pairs']);
    return [
      for (var index = 0; index < pairs.length; index++)
        ParsedContentItem(
          id: '$groupId::pair::$index',
          type: ParsedContentType.termDefinition,
          title: pairs[index]['left'] ?? '',
          content: pairs[index]['right'] ?? '',
          raw: record.sourceRaw,
          groupId: groupId,
          sourceIndex: record.sourceIndex + index,
          confidence: record.confidence,
          metadata: _recordItemMetadata(
            record,
            extra: <String, Object?>{
              'term': pairs[index]['left'] ?? '',
              'definition': pairs[index]['right'] ?? '',
            },
          ),
        ),
    ];
  }

  Map<String, Object?> _recordItemMetadata(
    StructuredQuizRecord record, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) {
    return <String, Object?>{
      'record_id': record.id,
      'record_type': record.type.id,
      'record_group_id': record.groupId,
      'record_topic_id': record.topicId,
      'record_section_id': record.sectionId,
      'record_supported_quiz_type_ids': record.supportedQuizTypes
          .map((type) => type.id)
          .toList(growable: false),
      'line_span_end': record.sourceEndIndex,
      'record_source_start_line':
          record.sourceTrace?.startLineIndex ?? record.sourceIndex,
      'record_source_end_line':
          record.sourceTrace?.endLineIndex ?? record.sourceEndIndex,
      'record_source_block_index': record.sourceTrace?.blockIndex,
      'record_source_trace_parser': record.sourceTrace?.parserType,
      'record_builder_parser_id':
          record.metadata['record_builder_parser_id'] ??
          record.sourceTrace?.metadata['record_builder_parser_id'],
      'generation_safety_score': record.metadata['generation_safety_score'],
      'subject_mode': record.metadata['subject_mode'],
      'coverage_tags': record.coverageTags,
      ...record.fields,
      ...record.metadata,
      ...extra,
    };
  }

  List<String> _groupValuesForRecord(StructuredQuizRecord record) {
    final items = _stringListField(record.fields['items']);
    if (items.isNotEmpty) {
      return items;
    }
    return _stringListField(record.fields['steps']);
  }

  bool _recordContainsExample(StructuredQuizRecord record) {
    final example = '${record.fields['example'] ?? ''}'.trim();
    return example.isNotEmpty;
  }

  bool _recordHasStatement(StructuredQuizRecord record) {
    final statement = '${record.fields['statement'] ?? ''}'.trim();
    return statement.isNotEmpty;
  }

  bool _looksLikeAcronymToken(String text) =>
      RegExp(r'^[A-Z][A-Z0-9&]{1,15}$').hasMatch(text.trim());

  bool _looksLikeExplanatoryDefinition(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 6 ||
        cleaned.endsWith(':') ||
        cleaned.contains('?') ||
        RegExp(r'[@#%]{2,}|[\\/]{2,}').hasMatch(cleaned)) {
      return false;
    }
    return RegExp(
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|known as|called|can be described as|can be understood as|consists of|includes|contains|uses|definition of|the definition of|meaning of|the meaning of|formula for|the formula for|equation for|the equation for|expression for|the expression for|process of|the process of|act of|the act of|study of|the study of|movement of|the movement of|response to|the response to|use of|the use of|function of|the function of|purpose of|the purpose of|role of|the role of|an example of|example of|a type of|type of|a kind of|kind of|characterized by|is characterized by|is composed of|is made up of|used for|is used for|responsible for|is responsible for|serves as|functions as|helps|allows|enables)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        _looksLikeExplanatoryTextShape(cleaned);
  }

  bool _looksLikeExplanationBody(String text) =>
      _looksLikeExplanatoryTextShape(text);

  List<String> _stringListField(Object? raw) {
    if (raw is! List) {
      return const <String>[];
    }
    return raw
        .map((value) => '$value'.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
  }

  List<Map<String, String>> _pairListField(Object? raw) {
    if (raw is! List) {
      return const <Map<String, String>>[];
    }
    return raw
        .whereType<Map>()
        .map(
          (entry) => <String, String>{
            'left': '${entry['left'] ?? ''}'.trim(),
            'right': '${entry['right'] ?? ''}'.trim(),
          },
        )
        .where(
          (entry) => entry['left']!.isNotEmpty && entry['right']!.isNotEmpty,
        )
        .toList(growable: false);
  }

  List<String> _keywordListFromText(String text, {int limit = 6}) {
    final tokens = text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((token) => token.trim())
        .where((token) => token.length >= 4)
        .where(
          (token) => !const <String>{
            'that',
            'this',
            'with',
            'from',
            'into',
            'your',
            'their',
            'what',
            'when',
            'where',
            'which',
            'while',
            'because',
            'there',
            'about',
            'does',
            'used',
            'helps',
            'allows',
          }.contains(token),
        )
        .toList(growable: false);
    return tokens.toSet().take(limit).toList(growable: false);
  }

  String _normalizeKey(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  String _groupMemberLabel(ParsedContentItem item) {
    if (item.isStructuredDefinition) {
      final term = ((item.metadata['term'] as String?) ?? item.title).trim();
      if (term.isNotEmpty) {
        return term;
      }
    }
    if (item.type == ParsedContentType.exampleBased) {
      final example = ((item.metadata['example'] as String?) ?? item.content)
          .trim();
      if (example.isNotEmpty) {
        return example;
      }
    }
    final content = item.displayContent.trim();
    if (content.isNotEmpty) {
      return content;
    }
    return item.displayTitle.trim();
  }
}

class _CoverageAnalyzer {
  const _CoverageAnalyzer();

  StructuredCoverageReport analyze({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
    required List<StructuredQuizRecord> records,
  }) {
    final nonBlankLines = lines
        .where((line) => !line.isBlank)
        .toList(growable: false);
    final entries = <int, StructuredCoverageEntry>{
      for (final line in nonBlankLines)
        line.index: StructuredCoverageEntry(
          lineIndex: line.index,
          blockIndex: line.blockIndex,
          text: line.text,
          status: StructuredCoverageStatus.skipped,
          reason: _defaultSkipReason(line.text),
        ),
    };

    for (final item in items) {
      final start = item.sourceIndex;
      final end = (item.metadata['line_span_end'] as num?)?.toInt() ?? start;
      final status = switch (item.type) {
        ParsedContentType.groupedHeading ||
        ParsedContentType.groupedItem ||
        ParsedContentType.enumerationItem => StructuredCoverageStatus.grouped,
        ParsedContentType.unknown =>
          item.confidence < 0.46
              ? StructuredCoverageStatus.lowConfidence
              : StructuredCoverageStatus.skipped,
        _ => StructuredCoverageStatus.parsed,
      };
      for (var index = start; index <= end; index++) {
        final current = entries[index];
        if (current == null) {
          continue;
        }
        entries[index] = _mergeEntry(
          current,
          status: status,
          reason: status == StructuredCoverageStatus.lowConfidence
              ? 'Low-confidence fragment needs review.'
              : item.type.label,
          topicId: item.groupId ?? _topicIdFromMetadata(item.metadata),
          sectionId: _sectionIdFromMetadata(item.metadata),
        );
      }
    }

    for (final record in records.where((record) => record.isEnabled)) {
      final start = record.sourceIndex;
      final end = record.sourceEndIndex ?? start;
      final isGroupRecord =
          record.type == StructuredRecordType.categoryItems ||
          record.type == StructuredRecordType.processSteps ||
          record.type == StructuredRecordType.matchingPairs;
      for (var index = start; index <= end; index++) {
        final current = entries[index];
        if (current == null) {
          continue;
        }
        entries[index] = _mergeEntry(
          current,
          status:
              isGroupRecord && current.status != StructuredCoverageStatus.parsed
              ? StructuredCoverageStatus.grouped
              : StructuredCoverageStatus.parsed,
          reason: record.type.label,
          topicId: record.topicId ?? current.topicId,
          sectionId: record.sectionId ?? current.sectionId,
          recordId: record.id,
        );
      }
    }

    final orderedEntries = entries.values.toList(growable: false)
      ..sort((left, right) => left.lineIndex.compareTo(right.lineIndex));
    final topicBuckets = <String, _CoverageTopicAccumulator>{};
    final skipReasons = <String, int>{};
    final uncoveredUsefulCandidates = <StructuredCoverageEntry>[];
    for (final entry in orderedEntries) {
      if (entry.status == StructuredCoverageStatus.skipped ||
          entry.status == StructuredCoverageStatus.lowConfidence) {
        final reason = (entry.reason ?? _defaultSkipReason(entry.text)).trim();
        if (reason.isNotEmpty) {
          skipReasons[reason] = (skipReasons[reason] ?? 0) + 1;
        }
        if (_looksUsefulButUncovered(entry.text)) {
          uncoveredUsefulCandidates.add(entry);
        }
      }
      final topicKey = entry.topicId ?? entry.sectionId ?? 'ungrouped';
      final bucket = topicBuckets.putIfAbsent(
        topicKey,
        () => _CoverageTopicAccumulator(
          id: topicKey,
          label: _topicLabelForEntry(entry),
        ),
      );
      bucket.add(entry.status);
    }

    return StructuredCoverageReport(
      entries: orderedEntries,
      topics:
          topicBuckets.values
              .map((bucket) => bucket.build())
              .toList(growable: false)
            ..sort((left, right) => left.label.compareTo(right.label)),
      skipReasons: skipReasons,
      recordTypeCounts: <String, int>{
        for (final type in StructuredRecordType.values)
          type.id: records.where((record) => record.type == type).length,
      },
      uncoveredUsefulCandidates: uncoveredUsefulCandidates,
    );
  }

  StructuredCoverageEntry _mergeEntry(
    StructuredCoverageEntry current, {
    required StructuredCoverageStatus status,
    required String reason,
    String? topicId,
    String? sectionId,
    String? recordId,
  }) {
    final nextStatus = _maxStatus(current.status, status);
    final nextRecordIds = {
      ...current.recordIds,
      if (recordId != null && recordId.trim().isNotEmpty) recordId.trim(),
    }.toList(growable: false);
    return current.copyWith(
      status: nextStatus,
      reason: reason,
      topicId: topicId ?? current.topicId,
      sectionId: sectionId ?? current.sectionId,
      recordIds: nextRecordIds,
    );
  }

  StructuredCoverageStatus _maxStatus(
    StructuredCoverageStatus left,
    StructuredCoverageStatus right,
  ) {
    const order = <StructuredCoverageStatus, int>{
      StructuredCoverageStatus.skipped: 0,
      StructuredCoverageStatus.lowConfidence: 1,
      StructuredCoverageStatus.grouped: 2,
      StructuredCoverageStatus.parsed: 3,
    };
    return (order[left] ?? 0) >= (order[right] ?? 0) ? left : right;
  }

  String _defaultSkipReason(String text) {
    if (text.trim().length < 4) {
      return 'Short line with no quiz-ready signal.';
    }
    if (RegExp(r'^[A-Za-z0-9]{1,3}$').hasMatch(text.trim())) {
      return 'Short fragment with limited context.';
    }
    return 'No validated structured relationship detected yet.';
  }

  bool _looksUsefulButUncovered(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 6) {
      return false;
    }
    return RegExp(
          r'\b(is|are|means|refers to|is defined as|can be defined as|is defined by|is called|stands for|the meaning of|the definition of|is characterized by|can be identified by|is determined by|is based on|causes|because|therefore|thus|as a result|is used for|used to|used for|serves to|functions to|function of|purpose of|role of|for example|for instance|such as|including|steps in|stages of|process of|formula|equation|theorem|law|principle|property)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        (_looksLikeExplanatoryTextShape(cleaned) &&
            !_looksLikeWeakKeywordBag(cleaned)) ||
        RegExp(r'[A-Za-z]\s*=\s*[A-Za-z0-9(]').hasMatch(cleaned) ||
        RegExp(
          r'^(?:where\s+)?[A-Za-z][A-Za-z0-9_^]{0,10}\s+(?:is|represents|means|refers to|denotes|stands for)\b',
          caseSensitive: false,
        ).hasMatch(cleaned);
  }

  String? _topicIdFromMetadata(Map<String, Object?> metadata) {
    final recordTopicId = (metadata['record_topic_id'] as String?)?.trim();
    if (recordTopicId != null && recordTopicId.isNotEmpty) {
      return recordTopicId;
    }
    final groupId = (metadata['group_id'] as String?)?.trim();
    if (groupId != null && groupId.isNotEmpty) {
      return groupId;
    }
    final heading = (metadata['heading'] as String?)?.trim();
    if (heading != null && heading.isNotEmpty) {
      return 'topic-${heading.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').trim()}';
    }
    final parentHeading = (metadata['parent_heading'] as String?)?.trim();
    if (parentHeading != null && parentHeading.isNotEmpty) {
      return 'topic-${parentHeading.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').trim()}';
    }
    final headingTitle = (metadata['heading_title'] as String?)?.trim();
    if (headingTitle != null && headingTitle.isNotEmpty) {
      return 'topic-${headingTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').trim()}';
    }
    final blockId = (metadata['block_id'] as num?)?.toInt();
    return blockId == null ? null : 'topic-block-$blockId';
  }

  String? _sectionIdFromMetadata(Map<String, Object?> metadata) {
    final recordSectionId = (metadata['record_section_id'] as String?)?.trim();
    if (recordSectionId != null && recordSectionId.isNotEmpty) {
      return recordSectionId;
    }
    final heading = (metadata['heading'] as String?)?.trim() ?? '';
    if (heading.isNotEmpty) {
      return heading.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    }
    final parentHeading = (metadata['parent_heading'] as String?)?.trim() ?? '';
    if (parentHeading.isNotEmpty) {
      return parentHeading.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    }
    final headingTitle = (metadata['heading_title'] as String?)?.trim() ?? '';
    if (headingTitle.isNotEmpty) {
      return headingTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    }
    final blockId = (metadata['block_id'] as num?)?.toInt();
    return blockId == null ? null : 'section-block-$blockId';
  }

  String _topicLabelForEntry(StructuredCoverageEntry entry) {
    final section = (entry.sectionId ?? '').trim();
    if (section.isNotEmpty) {
      return section
          .split('_')
          .where((part) => part.isNotEmpty)
          .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
          .join(' ');
    }
    final topic = (entry.topicId ?? '').trim();
    if (topic.isNotEmpty && topic.startsWith('topic-block-')) {
      return 'Topic ${topic.replaceFirst('topic-block-', '')}';
    }
    if (topic.isNotEmpty) {
      return topic;
    }
    return 'Ungrouped';
  }
}

class _CoverageTopicAccumulator {
  _CoverageTopicAccumulator({required this.id, required this.label});

  final String id;
  final String label;
  int parsed = 0;
  int grouped = 0;
  int skipped = 0;
  int lowConfidence = 0;

  void add(StructuredCoverageStatus status) {
    switch (status) {
      case StructuredCoverageStatus.parsed:
        parsed += 1;
        break;
      case StructuredCoverageStatus.grouped:
        grouped += 1;
        break;
      case StructuredCoverageStatus.skipped:
        skipped += 1;
        break;
      case StructuredCoverageStatus.lowConfidence:
        lowConfidence += 1;
        break;
    }
  }

  StructuredCoverageTopicSummary build() {
    return StructuredCoverageTopicSummary(
      id: id,
      label: label,
      parsedLines: parsed,
      groupedLines: grouped,
      skippedLines: skipped,
      lowConfidenceLines: lowConfidence,
    );
  }
}

class _ParseOutcome {
  const _ParseOutcome({required this.items, required this.consumedLineCount});

  final List<ParsedContentItem> items;
  final int consumedLineCount;
}

class _DefinitionPatternMatch {
  const _DefinitionPatternMatch({
    required this.term,
    required this.definition,
    required this.pattern,
    required this.baseConfidence,
    this.metadata = const <String, Object?>{},
  });

  final String term;
  final String definition;
  final String pattern;
  final double baseConfidence;
  final Map<String, Object?> metadata;
}

class _FormulaPatternMatch {
  const _FormulaPatternMatch({
    required this.concept,
    required this.formula,
    required this.pattern,
    required this.baseConfidence,
    this.explanation,
    this.metadata = const <String, Object?>{},
  });

  final String concept;
  final String formula;
  final String pattern;
  final double baseConfidence;
  final String? explanation;
  final Map<String, Object?> metadata;
}

class _VariableMeaningMatch {
  const _VariableMeaningMatch({
    required this.symbol,
    required this.meaning,
    required this.pattern,
    required this.baseConfidence,
    this.units,
    this.metadata = const <String, Object?>{},
  });

  final String symbol;
  final String meaning;
  final String pattern;
  final double baseConfidence;
  final String? units;
  final Map<String, Object?> metadata;
}

class _NormalizedLine {
  const _NormalizedLine({
    required this.index,
    required this.blockIndex,
    required this.raw,
    required this.text,
    required this.isBlank,
    required this.isBullet,
    required this.isNumbered,
    required this.indentLevel,
    required this.mergedLineCount,
  });

  final int index;
  final int blockIndex;
  final String raw;
  final String text;
  final bool isBlank;
  final bool isBullet;
  final bool isNumbered;
  final int indentLevel;
  final int mergedLineCount;
}

class _NormalizationResult {
  const _NormalizationResult({
    required this.normalizedText,
    required this.lines,
  });

  final String normalizedText;
  final List<_NormalizedLine> lines;
}

class _TextNormalizer {
  const _TextNormalizer();

  static final RegExp _bulletLeaderPattern = RegExp(
    r'^\s*(?:[-*\u2022\u25E6\u25AA\u25AA\u25B8\u25BA\u2013\u2014])\s+',
  );
  static final RegExp _numberLeaderPattern = RegExp(
    r'^\s*(?:\d+[\.\)]|\(\d+\)|[IVXLCDM]+\.|[A-Za-z][\.\)])\s+',
    caseSensitive: false,
  );
  static final RegExp _anyListLeaderPattern = RegExp(
    r'^\s*(?:[-*\u2022\u25E6\u25AA\u25AA\u25B8\u25BA\u2013\u2014]|\d+[\.\)]|\(\d+\)|[IVXLCDM]+\.|[A-Za-z][\.\)])\s+',
    caseSensitive: false,
  );

  static const Map<String, String> _artifactReplacements = {
    'Ã¢â‚¬Â¢': '\u2022',
    'Ã¢â‚¬â€œ': '\u2013',
    'Ã¢â‚¬â€': '\u2014',
    'Ã¢â‚¬Ëœ': "'",
    'Ã¢â‚¬â„¢': "'",
    'Ã¢â‚¬Å“': '"',
    'Ã¢â‚¬Â': '"',
  };

  _NormalizationResult normalize(
    String rawText, {
    required bool preserveSourceWording,
  }) {
    final normalized = _repairCommonArtifacts(rawText)
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ')
        .replaceAll('\t', ' ')
        .trimRight();
    final rawLines = normalized.split('\n');
    final mergedLines = <_MergedRawLine>[];
    _MergedRawLine? pending;
    String? previousNonBlankLine;
    var previousWasBlank = true;
    void flushPending() {
      if (pending == null) {
        return;
      }
      mergedLines.add(pending!);
      pending = null;
    }

    for (var index = 0; index < rawLines.length; index++) {
      final rawLine = rawLines[index];
      final normalizedLine = _normalizeLineArtifacts(
        rawLine,
        preserveSourceWording: preserveSourceWording,
      );
      final compact = preserveSourceWording
          ? normalizedLine.replaceAll(RegExp(r'[ ]{2,}'), ' ').trimRight()
          : normalizedLine.replaceAll(RegExp(r'\s+'), ' ').trimRight();
      final text = compact.trim();
      final isBlank = text.isEmpty;
      final isBullet = _bulletLeaderPattern.hasMatch(rawLine);
      final isNumbered = _numberLeaderPattern.hasMatch(rawLine);

      if (isBlank) {
        flushPending();
        previousWasBlank = true;
        mergedLines.add(
          _MergedRawLine(
            index: index,
            raw: rawLine,
            text: '',
            isBlank: true,
            isBullet: false,
            isNumbered: false,
            mergedLineCount: 1,
          ),
        );
        continue;
      }

      final normalizedDuplicateKey = text.toLowerCase();
      if (!previousWasBlank &&
          previousNonBlankLine == normalizedDuplicateKey &&
          !isNumbered) {
        continue;
      }
      previousWasBlank = false;
      previousNonBlankLine = normalizedDuplicateKey;

      if (pending != null &&
          _shouldMergeWithPrevious(
            previous: pending!,
            currentText: text,
            currentRaw: rawLine,
            currentIsBullet: isBullet,
            currentIsNumbered: isNumbered,
          )) {
        pending = pending!.copyWith(
          raw: '${pending!.raw}\n$rawLine',
          text: '${pending!.text} $text'.replaceAll(RegExp(r'\s+'), ' ').trim(),
          mergedLineCount: pending!.mergedLineCount + 1,
        );
        continue;
      }

      flushPending();
      pending = _MergedRawLine(
        index: index,
        raw: rawLine,
        text: text,
        isBlank: false,
        isBullet: isBullet,
        isNumbered: isNumbered,
        mergedLineCount: 1,
      );
    }
    flushPending();

    final lines = <_NormalizedLine>[];
    final buffer = StringBuffer();
    var blockIndex = 0;
    var previousBlank = true;

    for (final merged in mergedLines) {
      final isBlank = merged.isBlank;
      if (isBlank && previousBlank) {
        continue;
      }
      if (isBlank) {
        blockIndex += 1;
        previousBlank = true;
      } else {
        previousBlank = false;
      }
      lines.add(
        _NormalizedLine(
          index: merged.index,
          blockIndex: blockIndex,
          raw: merged.raw,
          text: merged.text,
          isBlank: isBlank,
          isBullet: merged.isBullet,
          isNumbered: merged.isNumbered,
          indentLevel: _indentLevelForRaw(merged.raw),
          mergedLineCount: merged.mergedLineCount,
        ),
      );
      if (!isBlank) {
        buffer.writeln(merged.text);
      }
    }

    return _NormalizationResult(
      normalizedText: buffer.toString().trim(),
      lines: lines,
    );
  }

  String _repairCommonArtifacts(String input) {
    var repaired = input
        .replaceAll(
          String.fromCharCodes(const [0x00E2, 0x20AC, 0x00A2]),
          '\u2022',
        )
        .replaceAll(
          String.fromCharCodes(const [0x00E2, 0x20AC, 0x201C]),
          '\u2013',
        )
        .replaceAll(
          String.fromCharCodes(const [0x00E2, 0x20AC, 0x201D]),
          '\u2014',
        )
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x02DC]), "'")
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x2122]), "'")
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x0153]), '"')
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x009D]), '"');
    _artifactReplacements.forEach((from, to) {
      repaired = repaired.replaceAll(from, to);
    });
    return repaired;
  }

  String _normalizeLineArtifacts(
    String input, {
    required bool preserveSourceWording,
  }) {
    var normalized = input.replaceAll('\u2212', '-');
    normalized = _normalizeBullets(normalized);
    normalized = _normalizeDashes(normalized);
    if (!preserveSourceWording || !_looksLikeFormulaCarrier(normalized)) {
      normalized = _normalizeFormulaSpacing(normalized);
    }
    normalized = _normalizePunctuation(normalized);
    normalized = _repairSafeSplitWords(normalized);
    return normalized.trimRight();
  }

  String _normalizeBullets(String input) {
    if (_bulletLeaderPattern.hasMatch(input)) {
      final stripped = input.replaceFirst(_bulletLeaderPattern, '').trimLeft();
      return stripped.isEmpty ? '' : '- $stripped';
    }
    return input;
  }

  String _normalizeDashes(String input) {
    return input.replaceAll('\u2013', '-').replaceAll('\u2014', '-');
  }

  String _normalizeFormulaSpacing(String input) {
    var normalized = input;
    normalized = normalized.replaceAllMapped(
      RegExp(r'(?<=[A-Za-z0-9\)])=(?=[A-Za-z0-9\(])'),
      (_) => ' = ',
    );
    if (normalized.contains('=')) {
      normalized = normalized.replaceAllMapped(
        RegExp(r'(?<=[A-Za-z0-9\)])([+\-^])(?=[A-Za-z0-9\(])'),
        (match) => ' ${match.group(1)} ',
      );
      normalized = normalized.replaceAllMapped(
        RegExp(r'(?<=[A-Za-z0-9\)])([*/])(?=[A-Za-z0-9\(])'),
        (match) => ' ${match.group(1)} ',
      );
    }
    return normalized.replaceAll(RegExp(r'[ ]{2,}'), ' ');
  }

  String _normalizePunctuation(String input) {
    return input
        .replaceAll(RegExp(r'\s+([,.;:?!])'), r'$1')
        .replaceAll(RegExp(r'([,:;])(?=\S)'), r'$1 ');
  }

  String _repairSafeSplitWords(String input) {
    return input.replaceAllMapped(
      RegExp(r'\b([A-Za-z]{3,})-\s+([a-z]{2,})\b'),
      (match) => '${match.group(1)}${match.group(2)}',
    );
  }

  int _indentLevelForRaw(String rawLine) {
    final leading = RegExp(r'^\s*').firstMatch(rawLine)?.group(0) ?? '';
    return leading.replaceAll('\t', '  ').length;
  }

  bool _shouldMergeWithPrevious({
    required _MergedRawLine previous,
    required String currentText,
    required String currentRaw,
    required bool currentIsBullet,
    required bool currentIsNumbered,
  }) {
    if (previous.isBlank ||
        currentText.isEmpty ||
        _looksLikeBrokenContinuation(currentText) ||
        currentIsBullet ||
        currentIsNumbered) {
      return false;
    }
    if (_looksLikeStandaloneHeading(currentText)) {
      return false;
    }
    if (_shouldPreserveAcademicBoundary(
      previous: previous,
      currentText: currentText,
    )) {
      return false;
    }
    if (_looksLikeStandaloneConcept(previous.text) &&
        _looksLikeDefinitionBodyStart(currentText)) {
      return false;
    }
    if (RegExp(r'[.!?;:]$').hasMatch(previous.text)) {
      return false;
    }
    final currentIndent = _indentLevelForRaw(currentRaw);
    final previousIndent = _indentLevelForRaw(previous.raw);
    if (currentIndent > previousIndent &&
        !_startsWithListMarker(currentRaw) &&
        !_looksLikeStandaloneHeading(currentText)) {
      return true;
    }
    final startsLowercaseOrConnector =
        RegExp(r'^[a-z\(]').hasMatch(currentText) ||
        RegExp(
          r'^(?:and|or|to|for|with|by|of|in|on|the|a|an|is|are|was|were|that|which|who)\b',
          caseSensitive: false,
        ).hasMatch(currentText);
    if (startsLowercaseOrConnector) {
      return true;
    }
    final previousLooksStructured =
        previous.isBullet ||
        previous.isNumbered ||
        RegExp(r'(?:-|\u2013|\u2014|:)\s+\S*$').hasMatch(previous.text);
    if (previousLooksStructured &&
        _looksLikeStructuredContinuation(
          currentText: currentText,
          currentRaw: currentRaw,
        )) {
      return true;
    }
    return false;
  }

  bool _shouldPreserveAcademicBoundary({
    required _MergedRawLine previous,
    required String currentText,
  }) {
    if (_looksLikeStandaloneAcademicLine(currentText)) {
      return true;
    }
    return _looksLikeFormulaCarrier(previous.text) &&
        (_looksLikeVariableMeaningLine(currentText) ||
            _looksLikeFormulaSupportLine(currentText));
  }

  bool _looksLikeStructuredContinuation({
    required String currentText,
    required String currentRaw,
  }) {
    if (_startsWithListMarker(currentRaw) ||
        currentText.endsWith('?') ||
        _looksLikeStandaloneHeading(currentText)) {
      return false;
    }
    return RegExp(r'^[a-z\(]').hasMatch(currentText) ||
        _looksLikeDefinitionBodyStart(currentText) ||
        RegExp(
          r'^(?:and|or|to|for|with|by|of|in|on|the|a|an)\b',
          caseSensitive: false,
        ).hasMatch(currentText);
  }

  bool _looksLikeStandaloneConcept(String text) {
    final cleaned = text
        .replaceFirst(RegExp(r'^\s*(?:[-*\u2022]|\d+[\.\)])\s*'), '')
        .trim();
    if (cleaned.isEmpty || cleaned.length > 72) {
      return false;
    }
    if (RegExp(r'[.!?]$').hasMatch(cleaned) ||
        RegExp(r'(?:=|:| - |\u2013|\u2014)').hasMatch(cleaned)) {
      return false;
    }
    final words = cleaned
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty || words.length > 7) {
      return false;
    }
    return words.every(
      (word) =>
          RegExp(r'^[A-Za-z0-9][A-Za-z0-9/&()\-]*$').hasMatch(word) &&
          !RegExp(
            r'^(?:is|are|means|refers|defined|known|called|consists|example|meaning)$',
            caseSensitive: false,
          ).hasMatch(word),
    );
  }

  bool _looksLikeDefinitionBodyStart(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 6) {
      return false;
    }
    return RegExp(
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|known as|called|consists of|includes|contains|uses|involves|requires|occurs when|happens when|is characterized by|is determined by|is based on|works by|depends on|serves to|functions to|definition of|the definition of|meaning of|the meaning of|formula for|the formula for|equation for|the equation for|expression for|the expression for|process of|the process of|act of|the act of|study of|the study of|movement of|the movement of|response to|the response to|use of|the use of|function of|the function of|purpose of|the purpose of|role of|the role of|an example of|example of|a type of|type of|for example|such as|including|like|helps|allows|enables|used for|is used for|responsible for|is responsible for)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        _looksLikeExplanatoryTextShape(cleaned);
  }

  bool _looksLikeStandaloneAcademicLine(String text) {
    return _looksLikeFormulaLeadLine(text) ||
        _looksLikeFormulaCarrier(text) ||
        _looksLikeVariableMeaningLine(text) ||
        _looksLikeOrderedStepLine(text);
  }

  bool _looksLikeFormulaLeadLine(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) {
      return false;
    }
    return RegExp(
          r'^(?:the\s+)?(?:formula|equation|expression)\s+for\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        RegExp(
          r'^.{2,80}\b(?:formula|equation|expression)\s*[:\-]',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        RegExp(
          r'^(?:solve for|to determine|to calculate|substitute|simplify|evaluate|derive|prove)\b',
          caseSensitive: false,
        ).hasMatch(cleaned);
  }

  bool _looksLikeFormulaCarrier(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 3 || cleaned.endsWith('?')) {
      return false;
    }
    final hasFormulaLead = RegExp(
      r'\b(?:formula|equation|expression)\b',
      caseSensitive: false,
    ).hasMatch(cleaned);
    final hasEquals = cleaned.contains('=');
    final hasMathOperator =
        RegExp(r'[+*/^()]').hasMatch(cleaned) ||
        RegExp('[\\u00B1\\u221A]').hasMatch(cleaned);
    final hasVariableLike = RegExp(r'[A-Za-z]').hasMatch(cleaned);
    final hasDigits = RegExp(r'\d').hasMatch(cleaned);
    if (!(hasFormulaLead || hasEquals || hasMathOperator)) {
      return false;
    }
    return (hasFormulaLead && (hasEquals || hasMathOperator)) ||
        (hasEquals && hasVariableLike && (hasDigits || hasMathOperator)) ||
        (hasMathOperator && hasVariableLike && hasDigits);
  }

  bool _looksLikeVariableMeaningLine(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) {
      return false;
    }
    return RegExp(
      r'^(?:where\s+)?[A-Za-z][A-Za-z0-9_^]{0,10}\s+(?:is|represents|means|refers to|denotes|stands for)\s+.+$',
      caseSensitive: false,
    ).hasMatch(cleaned);
  }

  bool _looksLikeFormulaSupportLine(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 6) {
      return false;
    }
    return RegExp(
      r'^(?:where|because|therefore|thus|as a result|to determine|to calculate|substitute|simplify|evaluate|derive|prove)\b',
      caseSensitive: false,
    ).hasMatch(cleaned);
  }

  bool _looksLikeOrderedStepLine(String text) {
    return RegExp(
      r'^(?:step\s+\d+|first|second|third|fourth|fifth|next|then|finally)\b',
      caseSensitive: false,
    ).hasMatch(text.trim());
  }

  bool _looksLikeStandaloneHeading(String text) {
    if (text.length < 3 || text.length > 64) {
      return false;
    }
    if (RegExp(r'[.!?]$').hasMatch(text)) {
      return false;
    }
    if (RegExp(r'[:\-\u2013\u2014]\s+').hasMatch(text)) {
      return false;
    }
    final words = text
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty || words.length > 7) {
      return false;
    }
    return words.every(
      (word) =>
          RegExp(r'^[A-Z0-9][A-Za-z0-9/&-]*$').hasMatch(word) ||
          word.toUpperCase() == word,
    );
  }

  bool _startsWithListMarker(String rawLine) {
    return _anyListLeaderPattern.hasMatch(rawLine);
  }

  bool _looksLikeBrokenContinuation(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 4) {
      return !RegExp(r'^[A-Za-z]{2,6}$').hasMatch(cleaned);
    }
    final alphaMatches = RegExp(r'[A-Za-z]').allMatches(cleaned).length;
    if (alphaMatches == 0) {
      return true;
    }
    final symbolMatches = RegExp(
      r'[^A-Za-z0-9\s\-\u2013\u2014\u2022\*\:\,\.\?\!()]',
    ).allMatches(cleaned).length;
    return alphaMatches / cleaned.length < 0.45 ||
        symbolMatches > math.max(3, cleaned.length ~/ 5);
  }
}

class _MergedRawLine {
  const _MergedRawLine({
    required this.index,
    required this.raw,
    required this.text,
    required this.isBlank,
    required this.isBullet,
    required this.isNumbered,
    required this.mergedLineCount,
  });

  final int index;
  final String raw;
  final String text;
  final bool isBlank;
  final bool isBullet;
  final bool isNumbered;
  final int mergedLineCount;

  _MergedRawLine copyWith({String? raw, String? text, int? mergedLineCount}) {
    return _MergedRawLine(
      index: index,
      raw: raw ?? this.raw,
      text: text ?? this.text,
      isBlank: isBlank,
      isBullet: isBullet,
      isNumbered: isNumbered,
      mergedLineCount: mergedLineCount ?? this.mergedLineCount,
    );
  }
}

class _ContentParser {
  const _ContentParser();

  static final RegExp _anyListLeaderPattern = RegExp(
    r'^\s*(?:[-*\u2022\u25E6\u25AA\u25AA\u25B8\u25BA\u2013\u2014]|\d+[\.\)]|\(\d+\)|[IVXLCDM]+\.|[A-Za-z][\.\)])\s+',
    caseSensitive: false,
  );
  static final List<String> _definitionTriggers = [
    'means',
    'refers to',
    'is defined as',
    'can be defined as',
    'can be described as',
    'can be understood as',
    'is described as',
    'is explained as',
    'can be explained as',
    'is best described as',
    'is often described as',
    'is known as',
    'is called',
    'defines',
    'describes',
    'explains',
    'pertains to',
    'involves',
    'belongs to',
    'is categorized as',
    'is classified as',
    'is composed of',
    'is made up of',
    'is characterized by',
    'serves as',
    'functions as',
    'stands for',
  ];
  static final List<String> _categoryLeadKeywords = [
    'types',
    'kinds',
    'elements',
    'parts',
    'components',
    'characteristics',
    'features',
    'uses',
    'functions',
    'steps',
    'stages',
    'examples',
    'advantages',
    'disadvantages',
  ];
  static const List<String> _scienceAcademicKeywords = [
    'atom',
    'cell',
    'coefficient',
    'compound',
    'conclusion',
    'constant',
    'element',
    'energy',
    'equation',
    'exponent',
    'expression',
    'force',
    'graph',
    'hypothesis',
    'law',
    'mass',
    'principle',
    'property',
    'proportion',
    'ratio',
    'reaction',
    'theorem',
    'variable',
    'velocity',
    'acceleration',
  ];
  static const String _quoteCharsPattern = "[\"'\\u201c\\u201d\\u2018\\u2019]";

  List<ParsedContentItem> parse(List<_NormalizedLine> lines) {
    final items = <ParsedContentItem>[];
    String? currentHeading;
    String? currentGroupId;

    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (line.isBlank) {
        currentHeading = null;
        currentGroupId = null;
        continue;
      }

      final academicBlock = _parseAcademicBlock(
        lines: lines,
        lineListIndex: index,
        currentHeading: currentHeading,
        currentGroupId: currentGroupId,
      );
      if (academicBlock != null) {
        items.addAll(academicBlock.items);
        index += academicBlock.consumedLineCount - 1;
        continue;
      }

      final next = _nextMeaningfulLine(lines, index + 1);
      final adjacent = _parseAdjacentPair(
        lines: lines,
        lineListIndex: index,
        line: line,
        next: next,
        currentHeading: currentHeading,
        currentGroupId: currentGroupId,
      );
      if (adjacent != null) {
        items.addAll(adjacent.items);
        index += adjacent.consumedLineCount - 1;
        continue;
      }
      final inlineGroup = _parseInlineStructuredGroup(
        line: line,
        currentHeading: currentHeading,
      );
      if (inlineGroup != null) {
        currentHeading = inlineGroup.items.first.title;
        currentGroupId = inlineGroup.items.first.groupId;
        items.addAll(inlineGroup.items);
        continue;
      }
      if (_isHeadingCandidate(line.text, next)) {
        final previousHeading = currentHeading;
        currentHeading = _stripTrailingSeparator(line.text);
        currentGroupId = 'group-${line.index}';
        items.add(
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.groupedHeading,
            title: currentHeading,
            content: '',
            raw: line.text,
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(line.text, base: 0.84, line: line),
            metadata: <String, Object?>{
              'heading_title': currentHeading,
              'block_id': line.blockIndex,
              if (previousHeading != null &&
                  previousHeading.trim().isNotEmpty &&
                  previousHeading.trim().toLowerCase() !=
                      currentHeading.toLowerCase())
                'parent_heading': previousHeading,
            },
          ),
        );
        continue;
      }

      final parsed = _parseLine(
        line: line,
        currentHeading: currentHeading,
        currentGroupId: currentGroupId,
      );
      if (parsed != null) {
        items.add(parsed);
      }
    }

    return items;
  }

  _ParseOutcome? _parseAdjacentPair({
    required List<_NormalizedLine> lines,
    required int lineListIndex,
    required _NormalizedLine line,
    required _NormalizedLine? next,
    required String? currentHeading,
    required String? currentGroupId,
  }) {
    if (next == null || next.isBlank || next.blockIndex != line.blockIndex) {
      return null;
    }
    if (_looksLikeBrokenFragment(next.text) ||
        _isHeadingCandidate(next.text, null)) {
      return null;
    }

    final question = line.text.trim();
    final questionLead = _extractQuestionLead(question);
    final answerLead = next.text
        .replaceFirst(
          RegExp(r'^(?:a|answer)\s*[:\-]\s*', caseSensitive: false),
          '',
        )
        .trim();
    if (questionLead != null && answerLead.isNotEmpty) {
      final answerLines = _collectSupportingBlockLines(
        lines: lines,
        lineListIndex: lineListIndex + 1,
      );
      final combinedAnswer = answerLines
          .map((entry) => entry.text.trim())
          .where((value) => value.isNotEmpty)
          .join(' ')
          .trim();
      final title = questionLead
          .replaceAll(
            RegExp(
              r'^(?:what|who|why|how|when|where|define|question)\s*(?:is|are|does|do)?\s*',
              caseSensitive: false,
            ),
            '',
          )
          .replaceAll('?', '')
          .trim();
      return _ParseOutcome(
        consumedLineCount: 1 + answerLines.length,
        items: [
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.questionAnswer,
            title: title,
            content: combinedAnswer,
            raw:
                '${line.text}\n${answerLines.map((entry) => entry.text).join('\n')}',
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(
              '${line.text} $combinedAnswer',
              base: 0.92,
              line: line,
            ),
            metadata: <String, Object?>{
              'term': title,
              'definition': combinedAnswer,
              'question': questionLead,
              'answer': combinedAnswer,
              'heading': currentHeading,
              'block_id': line.blockIndex,
              'multi_line': answerLines.length > 1,
              'line_span_end': answerLines.last.index,
              'qa_prefix': true,
              'subject_domain': _subjectDomainForText(combinedAnswer),
            },
          ),
        ],
      );
    }

    if (question.endsWith('?') &&
        !next.isBullet &&
        !next.isNumbered &&
        !next.text.endsWith('?') &&
        next.text.length >= 3) {
      final answerLines = _collectSupportingBlockLines(
        lines: lines,
        lineListIndex: lineListIndex + 1,
      );
      final combinedAnswer = answerLines
          .map((entry) => entry.text.trim())
          .where((value) => value.isNotEmpty)
          .join(' ')
          .trim();
      final title = question
          .replaceAll(
            RegExp(r'^(?:what|define)\s+is\s+', caseSensitive: false),
            '',
          )
          .replaceAll('?', '')
          .trim();
      return _ParseOutcome(
        consumedLineCount: 1 + answerLines.length,
        items: [
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.questionAnswer,
            title: title,
            content: combinedAnswer,
            raw:
                '${line.text}\n${answerLines.map((entry) => entry.text).join('\n')}',
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(
              '${line.text} $combinedAnswer',
              base: 0.91,
              line: line,
            ),
            metadata: <String, Object?>{
              'term': title,
              'definition': combinedAnswer,
              'question': question,
              'answer': combinedAnswer,
              'heading': currentHeading,
              'block_id': line.blockIndex,
              'multi_line': answerLines.length > 1,
              'line_span_end': answerLines.last.index,
              'subject_domain': _subjectDomainForText(combinedAnswer),
            },
          ),
        ],
      );
    }

    final concept = _stripListLeader(line.text);
    final adjacentExample = _extractAdjacentExample(
      concept: concept,
      followUp: next.text,
    );
    if (adjacentExample != null) {
      final exampleLines = _collectSupportingBlockLines(
        lines: lines,
        lineListIndex: lineListIndex + 1,
      );
      final combinedExample = exampleLines
          .map((entry) => entry.text.trim())
          .where((value) => value.isNotEmpty)
          .join(' ')
          .trim();
      return _ParseOutcome(
        consumedLineCount: 1 + exampleLines.length,
        items: [
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.exampleBased,
            title: concept,
            content: combinedExample,
            raw:
                '${line.text}\n${exampleLines.map((entry) => entry.text).join('\n')}',
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(
              '${line.text} $combinedExample',
              base: 0.86,
              line: line,
            ),
            metadata: <String, Object?>{
              'concept': concept,
              'example': combinedExample,
              'heading': currentHeading,
              'block_id': line.blockIndex,
              'multi_line': exampleLines.length > 1,
              'line_span_end': exampleLines.last.index,
              'subject_domain': _subjectDomainForText(
                '$concept $combinedExample',
              ),
            },
          ),
        ],
      );
    }
    if (!_looksLikeStandaloneConcept(concept) ||
        next.text.contains('?') ||
        next.text.trim().endsWith(':') ||
        !_looksLikeDefinitionBody(next.text)) {
      return null;
    }
    final nextLeadingConcept = _leadingConceptPhrase(next.text);
    if (nextLeadingConcept.isNotEmpty &&
        nextLeadingConcept.toLowerCase() != concept.toLowerCase()) {
      return null;
    }
    if (_extractDefinitionPattern(next.text) != null &&
        !_looksLikeDefinitionLeadOnly(next.text)) {
      return null;
    }
    final definitionLines = _collectSupportingBlockLines(
      lines: lines,
      lineListIndex: lineListIndex + 1,
    );
    final combinedDefinition = definitionLines
        .map((entry) => entry.text.trim())
        .where((value) => value.isNotEmpty)
        .join(' ')
        .trim();
    return _ParseOutcome(
      consumedLineCount: 1 + definitionLines.length,
      items: [
        ParsedContentItem(
          id: 'parsed-${line.index}',
          type: line.isBullet
              ? ParsedContentType.bulletTermDefinition
              : ParsedContentType.termDefinition,
          title: concept,
          content: combinedDefinition,
          raw:
              '${line.text}\n${definitionLines.map((entry) => entry.text).join('\n')}',
          groupId: currentGroupId,
          sourceIndex: line.index,
          confidence: _scoreQuality(
            '$concept $combinedDefinition',
            base: line.isBullet || line.isNumbered ? 0.9 : 0.87,
            line: line,
          ),
          metadata: <String, Object?>{
            'term': concept,
            'definition': combinedDefinition,
            'heading': currentHeading,
            'block_id': line.blockIndex,
            'definition_pattern': 'adjacent_line_definition',
            'heading_definition_relation': _looksLikeStandaloneHeading(
              line.text.trim(),
            ),
            'relationship_kind': _relationshipKind(combinedDefinition),
            'multi_line': definitionLines.length > 1,
            'line_span_end': definitionLines.last.index,
            'subject_domain': _subjectDomainForText(
              '$concept $combinedDefinition',
            ),
          },
        ),
      ],
    );
  }

  _ParseOutcome? _parseAcademicBlock({
    required List<_NormalizedLine> lines,
    required int lineListIndex,
    required String? currentHeading,
    required String? currentGroupId,
  }) {
    final line = lines[lineListIndex];
    if (line.isBlank) {
      return null;
    }
    final next = _nextMeaningfulLine(lines, lineListIndex + 1);

    if (next != null &&
        next.blockIndex == line.blockIndex &&
        !_looksLikeBrokenFragment(line.text) &&
        _looksLikeStandaloneHeading(_stripTrailingSeparator(line.text)) &&
        _extractFormulaPattern(
              next.text,
              fallbackConcept: _stripTrailingSeparator(line.text),
            ) !=
            null) {
      final headingTitle = _stripTrailingSeparator(line.text);
      final match = _extractFormulaPattern(
        next.text,
        fallbackConcept: headingTitle,
      );
      if (match != null) {
        return _buildFormulaOutcome(
          lines: lines,
          lineListIndex: lineListIndex,
          sourceLine: line,
          formulaLine: next,
          currentHeading: currentHeading,
          currentGroupId: currentGroupId,
          concept: match.concept,
          formula: match.formula,
          pattern: match.pattern,
          baseConfidence: match.baseConfidence,
          explanation: match.explanation,
          metadata: <String, Object?>{
            ...match.metadata,
            'parent_heading': currentHeading,
            'heading': headingTitle,
            'heading_title': headingTitle,
          },
          consumedLeadingLines: 2,
        );
      }
    }

    final formulaMatch = _extractFormulaPattern(
      line.text,
      fallbackConcept: currentHeading,
    );
    if (formulaMatch != null) {
      return _buildFormulaOutcome(
        lines: lines,
        lineListIndex: lineListIndex,
        sourceLine: line,
        formulaLine: line,
        currentHeading: currentHeading,
        currentGroupId: currentGroupId,
        concept: formulaMatch.concept,
        formula: formulaMatch.formula,
        pattern: formulaMatch.pattern,
        baseConfidence: formulaMatch.baseConfidence,
        explanation: formulaMatch.explanation,
        metadata: formulaMatch.metadata,
        consumedLeadingLines: 1,
      );
    }

    return null;
  }

  _ParseOutcome _buildFormulaOutcome({
    required List<_NormalizedLine> lines,
    required int lineListIndex,
    required _NormalizedLine sourceLine,
    required _NormalizedLine formulaLine,
    required String? currentHeading,
    required String? currentGroupId,
    required String concept,
    required String formula,
    required String pattern,
    required double baseConfidence,
    required Map<String, Object?> metadata,
    required int consumedLeadingLines,
    String? explanation,
  }) {
    final normalizedConcept = concept.trim();
    final rawFormula = formula.trim();
    final normalizedFormula =
        (_extractTrailingFormulaExpression(rawFormula) ?? rawFormula).trim();
    final formulaSupport = <String>[
      if (explanation != null && explanation.trim().isNotEmpty)
        explanation.trim(),
    ];
    final items = <ParsedContentItem>[];
    var consumedLineCount = consumedLeadingLines;
    var lineSpanEnd = formulaLine.index;

    for (
      var lookAhead = lineListIndex + consumedLeadingLines;
      lookAhead < lines.length;
      lookAhead++
    ) {
      final candidate = lines[lookAhead];
      if (candidate.isBlank || candidate.blockIndex != formulaLine.blockIndex) {
        break;
      }
      final variableMatches = _extractVariableMeaningMatches(candidate.text);
      if (variableMatches.isNotEmpty) {
        for (final variableMatch in variableMatches) {
          final meaning = variableMatch.meaning.trim();
          if (meaning.isEmpty) {
            continue;
          }
          items.add(
            ParsedContentItem(
              id: 'parsed-${candidate.index}-${variableMatch.symbol}',
              type: ParsedContentType.termDefinition,
              title: variableMatch.symbol,
              content: meaning,
              raw: candidate.text,
              groupId: currentGroupId,
              sourceIndex: candidate.index,
              confidence: _scoreQuality(
                candidate.text,
                base: variableMatch.baseConfidence,
                line: candidate,
              ),
              metadata: <String, Object?>{
                'term': variableMatch.symbol,
                'definition': meaning,
                'heading': currentHeading ?? normalizedConcept,
                'block_id': candidate.blockIndex,
                'definition_pattern': variableMatch.pattern,
                'relationship_kind': 'variable_meaning',
                'variable_symbol': variableMatch.symbol,
                'variable_meaning': true,
                'formula_context': normalizedConcept,
                'line_span_end': candidate.index,
                'subject_domain': _subjectDomainForText(
                  '$normalizedConcept ${candidate.text}',
                ),
                if (variableMatch.units != null &&
                    variableMatch.units!.trim().isNotEmpty)
                  'units': variableMatch.units!.trim(),
                ...variableMatch.metadata,
              },
            ),
          );
        }
        consumedLineCount += 1;
        lineSpanEnd = candidate.index;
        continue;
      }
      if (_looksLikeSupportingExplanation(candidate.text)) {
        formulaSupport.add(candidate.text.trim());
        consumedLineCount += 1;
        lineSpanEnd = candidate.index;
        continue;
      }
      break;
    }

    final supportingExplanation = formulaSupport.join(' ').trim();
    items.insert(
      0,
      ParsedContentItem(
        id: 'parsed-${sourceLine.index}-formula',
        type: ParsedContentType.termDefinition,
        title: normalizedConcept,
        content: normalizedFormula,
        raw: lines
            .sublist(lineListIndex, lineListIndex + consumedLineCount)
            .map((entry) => entry.text)
            .join('\n'),
        groupId: currentGroupId,
        sourceIndex: sourceLine.index,
        confidence: _scoreQuality(
          '$normalizedConcept $normalizedFormula $supportingExplanation'.trim(),
          base: baseConfidence,
          line: formulaLine,
        ),
        metadata: <String, Object?>{
          'term': normalizedConcept,
          'definition': normalizedFormula,
          'heading': currentHeading,
          'block_id': formulaLine.blockIndex,
          'definition_pattern': pattern,
          'relationship_kind': 'formula_explanation',
          'formula_expression': normalizedFormula,
          if (rawFormula != normalizedFormula)
            'formula_source_sentence': rawFormula,
          'formula_explanation': supportingExplanation,
          'multi_line': consumedLineCount > 1,
          'line_span_end': lineSpanEnd,
          'subject_domain': _subjectDomainForText(
            '$normalizedConcept $normalizedFormula $supportingExplanation',
          ),
          'exact_mode_recommended': true,
          if (items.isNotEmpty)
            'formula_variable_symbols': items
                .map(
                  (entry) =>
                      '${entry.metadata['variable_symbol'] ?? entry.title}',
                )
                .where((value) => value.trim().isNotEmpty)
                .toList(growable: false),
          ...metadata,
        },
      ),
    );

    return _ParseOutcome(items: items, consumedLineCount: consumedLineCount);
  }

  List<_NormalizedLine> _collectSupportingBlockLines({
    required List<_NormalizedLine> lines,
    required int lineListIndex,
  }) {
    if (lineListIndex >= lines.length) {
      return const <_NormalizedLine>[];
    }
    final first = lines[lineListIndex];
    if (first.isBlank) {
      return const <_NormalizedLine>[];
    }
    final collected = <_NormalizedLine>[first];
    for (var index = lineListIndex + 1; index < lines.length; index++) {
      final candidate = lines[index];
      if (candidate.isBlank || candidate.blockIndex != first.blockIndex) {
        break;
      }
      if (candidate.isBullet ||
          candidate.isNumbered ||
          _looksLikeFormulaExpression(candidate.text) ||
          _extractVariableMeaningMatches(candidate.text).isNotEmpty) {
        break;
      }
      final nextMeaningful = _nextMeaningfulLine(lines, index + 1);
      if (_isHeadingCandidate(candidate.text, nextMeaningful) ||
          !_looksLikeSupportingExplanation(candidate.text)) {
        break;
      }
      collected.add(candidate);
    }
    return collected;
  }

  bool _looksLikeSupportingExplanation(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 8 ||
        cleaned.endsWith('?') ||
        _looksLikeBrokenFragment(cleaned)) {
      return false;
    }
    return RegExp(
          r'^(?:where|because|therefore|thus|as a result|in order to|used to|serves to|functions to|which|that|to determine|to calculate|substitute|simplify|evaluate|derive|prove|first|second|next|then|finally|it|they|this|these|those|the)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        _looksLikeDefinitionBody(cleaned) ||
        _looksLikeExplanatoryTextShape(cleaned);
  }

  _FormulaPatternMatch? _extractFormulaPattern(
    String text, {
    String? fallbackConcept,
  }) {
    final stripped = _stripListLeader(text).trim();
    if (stripped.isEmpty) {
      return null;
    }

    final explicitPatterns =
        <
          ({
            RegExp expression,
            String pattern,
            double confidence,
            int conceptGroup,
            int formulaGroup,
            int? explanationGroup,
          })
        >[
          (
            expression: RegExp(
              r'^(?:the\s+)?formula\s+for\s+(.{2,80}?)\s+(?:is|can be written as|is given by)\s+(.+)$',
              caseSensitive: false,
            ),
            pattern: 'formula_for',
            confidence: 0.94,
            conceptGroup: 1,
            formulaGroup: 2,
            explanationGroup: null,
          ),
          (
            expression: RegExp(
              r'^(.{2,80}?)\s+(?:formula|equation|expression)\s*[:\-]\s*(.+)$',
              caseSensitive: false,
            ),
            pattern: 'named_formula',
            confidence: 0.92,
            conceptGroup: 1,
            formulaGroup: 2,
            explanationGroup: null,
          ),
          (
            expression: RegExp(
              r'^(.{2,80}?)\s+(?:is calculated by|can be calculated by|is calculated using|is given by|can be found using)\s+(.+)$',
              caseSensitive: false,
            ),
            pattern: 'calculated_by',
            confidence: 0.9,
            conceptGroup: 1,
            formulaGroup: 2,
            explanationGroup: null,
          ),
          (
            expression: RegExp(
              r'^(.{2,80}?)\s*[:\-]\s*(.+)$',
              caseSensitive: false,
            ),
            pattern: 'formula_separator',
            confidence: 0.88,
            conceptGroup: 1,
            formulaGroup: 2,
            explanationGroup: null,
          ),
        ];

    for (final pattern in explicitPatterns) {
      final match = pattern.expression.firstMatch(stripped);
      if (match == null) {
        continue;
      }
      final concept = (match.group(pattern.conceptGroup) ?? '').trim();
      final formula = (match.group(pattern.formulaGroup) ?? '').trim();
      if (concept.isEmpty || !_looksLikeFormulaExpression(formula)) {
        continue;
      }
      return _FormulaPatternMatch(
        concept: concept,
        formula: formula,
        pattern: pattern.pattern,
        baseConfidence: pattern.confidence,
        explanation: pattern.explanationGroup == null
            ? null
            : match.group(pattern.explanationGroup!)?.trim(),
        metadata: <String, Object?>{
          'academic_type': 'formula',
          'subject_domain': _subjectDomainForText('$concept $formula'),
        },
      );
    }

    final fallback = fallbackConcept?.trim() ?? '';
    final extractedTrailingFormula = _extractTrailingFormulaExpression(
      stripped,
    );
    if (extractedTrailingFormula != null) {
      final fallbackContext = fallback.isNotEmpty
          ? fallback
          : _extractFormulaLeadConcept(stripped);
      if (fallbackContext.isNotEmpty) {
        return _FormulaPatternMatch(
          concept: fallbackContext,
          formula: extractedTrailingFormula,
          pattern: fallback.isNotEmpty
              ? 'formula_under_heading'
              : 'formula_lead_sentence',
          baseConfidence: fallback.isNotEmpty ? 0.92 : 0.89,
          metadata: <String, Object?>{
            'academic_type': 'formula',
            'subject_domain': _subjectDomainForText(
              '$fallbackContext $extractedTrailingFormula',
            ),
          },
        );
      }
    }

    if (fallback.isNotEmpty && _looksLikeFormulaExpression(stripped)) {
      return _FormulaPatternMatch(
        concept: fallback,
        formula: stripped,
        pattern: 'formula_under_heading',
        baseConfidence: 0.91,
        metadata: <String, Object?>{
          'academic_type': 'formula',
          'subject_domain': _subjectDomainForText('$fallback $stripped'),
        },
      );
    }

    return null;
  }

  String _extractFormulaLeadConcept(String text) {
    final cleaned = _stripListLeader(text).trim();
    if (cleaned.isEmpty) {
      return '';
    }
    final explicitLead = RegExp(
      r'^(?:the\s+)?formula\s+for\s+(.{2,80}?)\s+(?:is|can be written as|is given by)\s+.+$',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (explicitLead != null) {
      return (explicitLead.group(1) ?? '').trim();
    }
    final namedLead = RegExp(
      r'^(.{2,80}?)\s+(?:formula|equation|expression)\s*[:\-]\s*.+$',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (namedLead != null) {
      return (namedLead.group(1) ?? '').trim();
    }
    final calculatedLead = RegExp(
      r'^(.{2,80}?)\s+(?:is calculated by|can be calculated by|is calculated using|is given by|can be found using)\s+.+$',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (calculatedLead != null) {
      return (calculatedLead.group(1) ?? '').trim();
    }
    return '';
  }

  String? _extractTrailingFormulaExpression(String text) {
    final cleaned = _stripListLeader(text).trim();
    if (cleaned.isEmpty) {
      return null;
    }
    final patterns = <RegExp>[
      RegExp(
        r'^(?:the\s+)?formula\s+for\s+.{2,80}?\s+(?:is|can be written as|is given by)\s+(.+)$',
        caseSensitive: false,
      ),
      RegExp(
        r'^.{2,80}?\s+(?:formula|equation|expression)\s*[:\-]\s*(.+)$',
        caseSensitive: false,
      ),
      RegExp(
        r'^.{2,80}?\s+(?:is calculated by|can be calculated by|is calculated using|is given by|can be found using)\s+(.+)$',
        caseSensitive: false,
      ),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(cleaned);
      if (match == null) {
        continue;
      }
      final candidate = (match.group(1) ?? '').trim();
      if (_looksLikeFormulaExpression(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  List<_VariableMeaningMatch> _extractVariableMeaningMatches(String text) {
    final stripped = text.trim();
    if (stripped.isEmpty) {
      return const <_VariableMeaningMatch>[];
    }
    final working = stripped.replaceFirst(
      RegExp(r'^where\s+', caseSensitive: false),
      '',
    );
    final chunks = working
        .replaceAll(RegExp(r'\s+and\s+', caseSensitive: false), ', ')
        .split(RegExp(r'\s*[,;]\s*'))
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);

    final matches = <_VariableMeaningMatch>[];
    for (final chunk in chunks) {
      final match = RegExp(
        r'^([A-Za-z][A-Za-z0-9_^]{0,10})\s+(?:is|represents|means|refers to|denotes|stands for)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(chunk);
      if (match == null) {
        continue;
      }
      final symbol = (match.group(1) ?? '').trim();
      final meaning = (match.group(2) ?? '').trim();
      if (symbol.isEmpty ||
          meaning.isEmpty ||
          !_isVariableSymbol(symbol) ||
          _looksLikeBrokenFragment(meaning)) {
        continue;
      }
      matches.add(
        _VariableMeaningMatch(
          symbol: symbol,
          meaning: meaning,
          pattern: 'variable_meaning',
          baseConfidence: 0.92,
          units: _extractUnits(meaning),
          metadata: <String, Object?>{
            'academic_type': 'variable',
            'subject_domain': _subjectDomainForText('$symbol $meaning'),
          },
        ),
      );
    }
    return matches;
  }

  bool _looksLikeFormulaExpression(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 3 || cleaned.endsWith('?')) {
      return false;
    }
    if (_looksLikeUnitAnnotatedMeaning(cleaned)) {
      return false;
    }
    final hasEquals = cleaned.contains('=');
    final hasFunction = RegExp(
      r'\b(?:sin|cos|tan|log|ln|sqrt)\b',
      caseSensitive: false,
    ).hasMatch(cleaned);
    final hasMathOperator =
        RegExp(r'[+*/^()]').hasMatch(cleaned) ||
        RegExp('[\\u00B1\\u221A]').hasMatch(cleaned);
    final hasMinusExpression = RegExp(
      r'\b(?:\d+|[A-Za-z])\s*-\s*(?:\d+|[A-Za-z])\b',
    ).hasMatch(cleaned);
    if (!(hasEquals || hasFunction || hasMathOperator || hasMinusExpression)) {
      return false;
    }
    final operatorCount =
        RegExp(r'[=+*/^()]').allMatches(cleaned).length +
        RegExp('[\\u00B1\\u221A]').allMatches(cleaned).length +
        (hasMinusExpression ? 1 : 0);
    final variableLikeCount =
        RegExp(r'[A-Za-z]').allMatches(cleaned).length +
        RegExp(r'\d').allMatches(cleaned).length;
    final variableTokenCount = RegExp(
      r'\b[A-Za-z](?:_[A-Za-z0-9]+)?\b',
    ).allMatches(cleaned).length;
    final wordCount = cleaned
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    final longWordCount = RegExp(
      r'\b[A-Za-z]{4,}\b',
    ).allMatches(cleaned).length;
    if (!hasEquals && !hasFunction && !hasMathOperator && longWordCount > 0) {
      return false;
    }
    return operatorCount >= 1 &&
        variableLikeCount >= 3 &&
        (hasEquals || hasFunction || variableTokenCount >= 2) &&
        wordCount <= 20 &&
        !_looksLikeBrokenFragment(cleaned);
  }

  bool _looksLikeUnitAnnotatedMeaning(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty || cleaned.contains('=')) {
      return false;
    }
    final match = RegExp(r'^(.*?)\s*\(([^()]+)\)\s*$').firstMatch(cleaned);
    if (match == null) {
      return false;
    }
    final prefix = (match.group(1) ?? '').trim();
    final units = (match.group(2) ?? '')
        .replaceAll('\u00B7', '/')
        .replaceAll('*', '/')
        .trim();
    if (!RegExp(r'\b[A-Za-z]{4,}\b').hasMatch(prefix)) {
      return false;
    }
    if (RegExp(r'[=+^]').hasMatch(prefix)) {
      return false;
    }
    return RegExp(
      r'^[A-Za-z%][A-Za-z0-9%]*(?:\s*/\s*[A-Za-z%][A-Za-z0-9%]*)*(?:\s*\^\s*-?\d+)?(?:\s*/\s*[A-Za-z%][A-Za-z0-9%]*(?:\s*\^\s*-?\d+)?)*$',
    ).hasMatch(units);
  }

  bool _isVariableSymbol(String value) {
    final cleaned = value.trim();
    return RegExp(r'^[A-Za-z][A-Za-z0-9_^]{0,10}$').hasMatch(cleaned) &&
        cleaned.length <= 6;
  }

  String _subjectDomainForText(String text) {
    final normalized = text.toLowerCase();
    if (_looksLikeFormulaExpression(text) ||
        _extractVariableMeaningMatches(text).isNotEmpty ||
        RegExp(
          r'\b(?:solve for|substitute|simplify|evaluate|derive|equation|expression|coefficient|exponent|ratio|proportion)\b',
        ).hasMatch(normalized)) {
      return 'math_science';
    }
    final scienceHits = _scienceAcademicKeywords
        .where((keyword) => normalized.contains(keyword))
        .length;
    if (scienceHits >= 2) {
      return 'science';
    }
    if (scienceHits == 1) {
      return 'academic';
    }
    return 'general';
  }

  String? _extractUnits(String text) {
    final parenthetical = RegExp(
      r'\(([A-Za-z][A-Za-z0-9/%^\-\s]{0,24})\)',
    ).firstMatch(text);
    if (parenthetical != null) {
      final value = (parenthetical.group(1) ?? '').trim();
      if (RegExp(r'[/%^]').hasMatch(value) || value.length <= 8) {
        return value;
      }
    }
    final trailing = RegExp(
      r'\bin\s+([A-Za-z][A-Za-z0-9/%^\-\s]{1,24})$',
      caseSensitive: false,
    ).firstMatch(text);
    final candidate = (trailing?.group(1) ?? '').trim();
    return candidate.isEmpty ? null : candidate;
  }

  String? _extractTheoremRuleTitle(String text) {
    final match = RegExp(
      r"((?:[A-Z][A-Za-z0-9'\-]+\s+){0,5}(?:theorem|law|principle|property|rule))",
      caseSensitive: false,
    ).firstMatch(text);
    final title = (match?.group(1) ?? '').trim();
    return title.isEmpty ? null : title;
  }

  ParsedContentItem? _parseLine({
    required _NormalizedLine line,
    required String? currentHeading,
    required String? currentGroupId,
  }) {
    final text = line.text;
    if (text.length < 3 || _looksLikeBrokenFragment(text)) {
      return null;
    }

    final prefixedQa = RegExp(
      r'^(?:q|question)\s*[:\-]\s*(.+?)\s*(?:\n|\s)+(?:a|answer)\s*[:\-]\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (prefixedQa != null) {
      final question = prefixedQa.group(1)?.trim() ?? '';
      final answer = prefixedQa.group(2)?.trim() ?? '';
      final title = question
          .replaceAll(
            RegExp(
              r'^(?:what|who|why|how|when|where)\s+',
              caseSensitive: false,
            ),
            '',
          )
          .replaceAll('?', '')
          .trim();
      return ParsedContentItem(
        id: 'parsed-${line.index}',
        type: ParsedContentType.questionAnswer,
        title: title,
        content: answer,
        raw: text,
        groupId: currentGroupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(text, base: 0.9, line: line),
        metadata: <String, Object?>{
          'term': title,
          'definition': answer,
          'question': question,
          'answer': answer,
          'heading': currentHeading,
          'block_id': line.blockIndex,
          'qa_prefix': true,
          'subject_domain': _subjectDomainForText('$question $answer'),
        },
      );
    }

    final questionAnswer = RegExp(r'^(.+?\?)\s+(.+)$').firstMatch(text);
    if (questionAnswer != null) {
      final question = questionAnswer.group(1)?.trim() ?? '';
      final answer = questionAnswer.group(2)?.trim() ?? '';
      final title = question
          .replaceAll(RegExp(r'^what is\s+', caseSensitive: false), '')
          .replaceAll('?', '')
          .trim();
      return ParsedContentItem(
        id: 'parsed-${line.index}',
        type: ParsedContentType.questionAnswer,
        title: title,
        content: answer,
        raw: text,
        groupId: currentGroupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(text, base: 0.88, line: line),
        metadata: <String, Object?>{
          'term': title,
          'definition': answer,
          'question': question,
          'answer': answer,
          'heading': currentHeading,
          'block_id': line.blockIndex,
          'subject_domain': _subjectDomainForText('$question $answer'),
        },
      );
    }

    final standaloneQa = RegExp(
      r'^(?:q|question)\s*[:\-]\s*(.+?)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (standaloneQa != null) {
      final question = standaloneQa.group(1)?.trim() ?? '';
      return ParsedContentItem(
        id: 'parsed-${line.index}',
        type: ParsedContentType.questionAnswer,
        title: question.replaceAll('?', '').trim(),
        content: '',
        raw: text,
        groupId: currentGroupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(text, base: 0.46, line: line),
        metadata: <String, Object?>{
          'question': question,
          'heading': currentHeading,
          'block_id': line.blockIndex,
          'incomplete_qa': true,
          'subject_domain': _subjectDomainForText(question),
        },
      );
    }

    final example = RegExp(
      r'^(?:examples?\s+of\s+(.+?)\s+(?:are|include)\s+(.+)|example(?:s)?\s+of\s+(.+?)\s*[:\-]\s*(.+)|(.+?)\s+(?:is|are)\s+an?\s+example(?:s)?\s+of\s+(.+)|(.+?)\s+includes?\s+examples?\s+such\s+as\s+(.+)|(?:for example|such as|including|like)\s+(.+))$',
      caseSensitive: false,
    ).firstMatch(text);
    if (example != null) {
      final concept =
          (example.group(1) ??
                  example.group(3) ??
                  example.group(6) ??
                  example.group(8) ??
                  currentHeading ??
                  '')
              .trim();
      final value =
          (example.group(2) ??
                  example.group(4) ??
                  example.group(5) ??
                  example.group(7) ??
                  example.group(9) ??
                  '')
              .trim();
      if (concept.isNotEmpty && value.isNotEmpty) {
        return ParsedContentItem(
          id: 'parsed-${line.index}',
          type: ParsedContentType.exampleBased,
          title: concept,
          content: value,
          raw: text,
          groupId: currentGroupId,
          sourceIndex: line.index,
          confidence: _scoreQuality(text, base: 0.84, line: line),
          metadata: <String, Object?>{
            'concept': concept,
            'example': value,
            'heading': currentHeading,
            'block_id': line.blockIndex,
            'subject_domain': _subjectDomainForText('$concept $value'),
          },
        );
      }
    }

    final compare = RegExp(
      r'^(?:difference between\s+(.+?)\s+and\s+(.+)|similarities between\s+(.+?)\s+and\s+(.+)|(.+?)\s+vs\.?\s+(.+)|both\s+(.+?)\s+and\s+(.+?)\s+(.+)|(.+?)\s*,?\s*(?:while|whereas|unlike|in contrast to|compared with|compared to)\s+(.+))$',
      caseSensitive: false,
    ).firstMatch(text);
    if (compare != null) {
      final left =
          (compare.group(1) ??
                  compare.group(3) ??
                  compare.group(5) ??
                  compare.group(6) ??
                  compare.group(9) ??
                  '')
              .trim();
      final right =
          (compare.group(2) ??
                  compare.group(4) ??
                  compare.group(6) ??
                  compare.group(7) ??
                  compare.group(10) ??
                  '')
              .trim();
      return ParsedContentItem(
        id: 'parsed-${line.index}',
        type: ParsedContentType.compareContrast,
        title: currentHeading ?? left,
        content: text,
        raw: text,
        groupId: currentGroupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(text, base: 0.8, line: line),
        metadata: <String, Object?>{
          'left': left,
          'right': right,
          'heading': currentHeading,
          'block_id': line.blockIndex,
          'relationship_kind': 'compare_contrast',
          'subject_domain': _subjectDomainForText(text),
        },
      );
    }

    final structured = _parseStructuredDefinition(
      line: line,
      currentHeading: currentHeading,
      currentGroupId: currentGroupId,
    );
    if (structured != null) {
      return structured;
    }

    if ((line.isBullet || line.isNumbered) && currentHeading != null) {
      final member = text
          .replaceFirst(RegExp(r'^(?:[-*\u2022]|\d+[\.\)])\s*'), '')
          .trim();
      if (member.isNotEmpty) {
        return ParsedContentItem(
          id: 'parsed-${line.index}',
          type: line.isNumbered
              ? ParsedContentType.enumerationItem
              : ParsedContentType.groupedItem,
          title: member,
          content: member,
          raw: text,
          groupId: currentGroupId,
          sourceIndex: line.index,
          confidence: _scoreQuality(text, base: 0.78, line: line),
          metadata: <String, Object?>{
            'heading': currentHeading,
            'block_id': line.blockIndex,
            'subject_domain': _subjectDomainForText(member),
          },
        );
      }
    }

    if (currentHeading != null && _looksLikeListMemberCandidate(text)) {
      return ParsedContentItem(
        id: 'parsed-${line.index}',
        type: ParsedContentType.groupedItem,
        title: text,
        content: text,
        raw: text,
        groupId: currentGroupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(text, base: 0.72, line: line),
        metadata: <String, Object?>{
          'heading': currentHeading,
          'block_id': line.blockIndex,
          'implied_list_member': true,
          'subject_domain': _subjectDomainForText(text),
        },
      );
    }

    if (_looksLikeFact(text)) {
      final primaryTerm = _primaryTerm(text);
      final relationshipKind = _relationshipKind(text);
      final theoremTitle = _extractTheoremRuleTitle(text);
      return ParsedContentItem(
        id: 'parsed-${line.index}',
        type: relationshipKind == 'compare_contrast'
            ? ParsedContentType.compareContrast
            : ParsedContentType.factualStatement,
        title: primaryTerm,
        content: text,
        raw: text,
        groupId: currentGroupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(text, base: 0.72, line: line),
        metadata: <String, Object?>{
          'primary_term': primaryTerm,
          'heading': currentHeading,
          'block_id': line.blockIndex,
          'relationship_kind': relationshipKind,
          if (_isSequenceLead(text)) 'sequence_signal': true,
          if (theoremTitle != null) ...{
            'theorem_rule_statement': true,
            'academic_title': theoremTitle,
          },
          'subject_domain': _subjectDomainForText(text),
        },
      );
    }

    return ParsedContentItem(
      id: 'parsed-${line.index}',
      type: ParsedContentType.unknown,
      title: text,
      content: text,
      raw: text,
      groupId: currentGroupId,
      sourceIndex: line.index,
      confidence: _scoreQuality(text, base: 0.38, line: line),
      metadata: <String, Object?>{
        'heading': currentHeading,
        'block_id': line.blockIndex,
        'subject_domain': _subjectDomainForText(text),
      },
    );
  }

  _ParseOutcome? _parseInlineStructuredGroup({
    required _NormalizedLine line,
    required String? currentHeading,
  }) {
    final text = _stripListLeader(line.text);
    final leadMatch = RegExp(
      '^((?:${_categoryLeadKeywords.join('|')})\\s+(?:of|in|for)\\s+.+?)\\s*[:\\-]\\s*(.+)\$',
      caseSensitive: false,
    ).firstMatch(text);
    if (leadMatch != null) {
      final heading = _stripTrailingSeparator(leadMatch.group(1)?.trim() ?? '');
      final rawItems = leadMatch.group(2)?.trim() ?? '';
      final members = _extractDelimitedItems(rawItems);
      if (heading.isNotEmpty && members.length >= 2) {
        final groupId = 'group-${line.index}';
        return _buildInlineGroupOutcome(
          line: line,
          heading: heading,
          members: members,
          groupId: groupId,
          metadata: <String, Object?>{
            'heading_title': heading,
            'block_id': line.blockIndex,
            'group_kind': _groupKindFromHeading(heading),
            if (currentHeading != null) 'parent_heading': currentHeading,
          },
        );
      }
    }

    final subjectList = RegExp(
      r'^(.+?)\s+(includes|contains|consists of|are|has(?: the following)?|features)\s+(.+(?:,|;).+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (subjectList != null) {
      final rawHeading = subjectList.group(1)?.trim() ?? '';
      final heading = _stripTrailingSeparator(rawHeading);
      final members = _extractDelimitedItems(
        subjectList.group(3)?.trim() ?? '',
      );
      if (rawHeading == heading && heading.isNotEmpty && members.length >= 2) {
        final groupId = 'group-${line.index}';
        return _buildInlineGroupOutcome(
          line: line,
          heading: heading,
          members: members,
          groupId: groupId,
          metadata: <String, Object?>{
            'heading_title': heading,
            'block_id': line.blockIndex,
            'group_kind': _relationshipKind(text),
            if (currentHeading != null) 'parent_heading': currentHeading,
          },
        );
      }
    }
    return null;
  }

  _ParseOutcome _buildInlineGroupOutcome({
    required _NormalizedLine line,
    required String heading,
    required List<String> members,
    required String groupId,
    required Map<String, Object?> metadata,
  }) {
    final items = <ParsedContentItem>[
      ParsedContentItem(
        id: 'parsed-${line.index}-heading',
        type: ParsedContentType.groupedHeading,
        title: heading,
        content: '',
        raw: line.text,
        groupId: groupId,
        sourceIndex: line.index,
        confidence: _scoreQuality(line.text, base: 0.88, line: line),
        metadata: metadata,
      ),
    ];
    for (var index = 0; index < members.length; index++) {
      final member = members[index];
      items.add(
        ParsedContentItem(
          id: 'parsed-${line.index}-member-$index',
          type: ParsedContentType.groupedItem,
          title: member,
          content: member,
          raw: member,
          groupId: groupId,
          sourceIndex: line.index,
          confidence: _scoreQuality(member, base: 0.82, line: line),
          metadata: <String, Object?>{
            ...metadata,
            'heading': heading,
            'inline_group': true,
            'inline_member_index': index,
          },
        ),
      );
    }
    return _ParseOutcome(items: items, consumedLineCount: 1);
  }

  ParsedContentItem? _parseStructuredDefinition({
    required _NormalizedLine line,
    required String? currentHeading,
    required String? currentGroupId,
  }) {
    final match = _extractDefinitionPattern(line.text);
    if (match == null) {
      return null;
    }
    final term = match.term;
    final definition = match.definition;
    if (term.isEmpty || definition.length < 3) {
      return null;
    }
    final wordCount = term
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    if (_looksLikeHeadingOnly(term, definition) ||
        wordCount > 8 ||
        term.endsWith('.') ||
        term.endsWith('?') ||
        RegExp(
          r'\b(is|are|was|were|means|refers to|contains|includes|uses)\b',
          caseSensitive: false,
        ).hasMatch(term)) {
      return null;
    }
    return ParsedContentItem(
      id: 'parsed-${line.index}',
      type: line.isBullet
          ? ParsedContentType.bulletTermDefinition
          : ParsedContentType.termDefinition,
      title: term,
      content: definition,
      raw: line.text,
      groupId: currentGroupId,
      sourceIndex: line.index,
      confidence: _scoreQuality(
        line.text,
        base: match.baseConfidence + (line.isBullet ? 0.02 : 0.0),
        line: line,
      ),
      metadata: <String, Object?>{
        'term': term,
        'definition': definition,
        'heading': currentHeading,
        'block_id': line.blockIndex,
        'definition_pattern': match.pattern,
        'relationship_kind': _relationshipKind(definition),
        'subject_domain': _subjectDomainForText('$term $definition'),
        ...match.metadata,
      },
    );
  }

  /*
  _DefinitionPatternMatch? _extractDefinitionPattern(String text) {
    final stripped = _stripListLeader(text);

    final separator = RegExp(
      r'^["â€œâ€\'â€˜â€™]?(.{2,80}?)["â€œâ€\'â€˜â€™]?\s*(?:=|\||~|->|=>|\u2192|-|\u2013|\u2014|:)\s+["â€œâ€\'â€˜â€™]?(.+?)["â€œâ€\'â€˜â€™]?$',
    ).firstMatch(stripped);
    if (separator != null) {
      final term = separator.group(1)?.trim() ?? '';
      final definition = separator.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'separator',
          baseConfidence: 0.91,
        );
      }
    }

    for (final trigger in _definitionTriggers) {
      final triggerMatch = RegExp(
        '^["â€œâ€\'â€˜â€™]?(.{2,80}?)["â€œâ€\'â€˜â€™]?\\s+${RegExp.escape(trigger)}\\s+["â€œâ€\'â€˜â€™]?(.+?)["â€œâ€\'â€˜â€™]?\$',
        caseSensitive: false,
      ).firstMatch(stripped);
      if (triggerMatch == null) {
        continue;
      }
      final term = triggerMatch.group(1)?.trim() ?? '';
      final definition = triggerMatch.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'trigger_phrase',
          baseConfidence: 0.88,
          metadata: {'trigger_phrase': trigger},
        );
      }
    }

    final isPattern = RegExp(
      r'^(.{2,80}?)\s+is\s+(the process of .+|the act of .+|the study of .+|the movement of .+|the response to .+|the use of .+|the ability to .+|the state of .+|the condition of .+|the meaning of .+|a type of .+|an example of .+|a kind of .+|the role of .+|the function of .+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (isPattern != null) {
      final term = isPattern.group(1)?.trim() ?? '';
      final definition = isPattern.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'is_phrase',
          baseConfidence: 0.85,
        );
      }
    }

    final genericIs = RegExp(
      r'^(.{2,80}?)\s+(?:is|are)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (genericIs != null) {
      final term = genericIs.group(1)?.trim() ?? '';
      final definition = genericIs.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition) &&
          (_looksLikeDefinitionBody(definition) ||
              definition.split(RegExp(r'\s+')).length >= 5) &&
          !_relationshipKind(stripped).contains('cause_effect')) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'generic_is',
          baseConfidence: 0.8,
        );
      }
    }

    final essentiallyIs = RegExp(
      r'^(.{2,80}?)\s+(?:is|are)\s+(?:essentially|basically|simply)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (essentiallyIs != null) {
      final term = essentiallyIs.group(1)?.trim() ?? '';
      final definition = essentiallyIs.group(2)?.trim() ?? '';
      final relationshipKind = _relationshipKind(stripped);
      if (_isSafeDefinitionPair(term, definition) &&
          relationshipKind == 'general_fact' &&
          _looksLikeDefinitionBody(definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'is_essentially',
          baseConfidence: 0.79,
        );
      }
    }

    final reverse = RegExp(
      r'^(?:the\s+)?(?:meaning|definition)\s+of\s+(.{2,80}?)\s+is\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (reverse != null) {
      final term = reverse.group(1)?.trim() ?? '';
      final definition = reverse.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'meaning_of',
          baseConfidence: 0.87,
        );
      }
    }

    final reverseBy = RegExp(
      r'^["â€œâ€\'â€˜â€™]?(.{2,80}?)["â€œâ€\'â€˜â€™]?\s+(?:is defined by|can be understood as)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (reverseBy != null) {
      final term = reverseBy.group(1)?.trim() ?? '';
      final definition = reverseBy.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'reverse_phrase',
          baseConfidence: 0.84,
        );
      }
    }

    final parenthetical = RegExp(
      r'^["â€œâ€\'â€˜â€™]?(.{2,80}?)["â€œâ€\'â€˜â€™]?\s*\(([^()]{2,160})\)\s*$',
    ).firstMatch(stripped);
    if (parenthetical != null) {
      var term = parenthetical.group(1)?.trim() ?? '';
      var definition = parenthetical.group(2)?.trim() ?? '';
      if (!_looksLikeAcronym(term) && _looksLikeAcronym(definition)) {
        final swapped = term;
        term = definition;
        definition = swapped;
      }
      if (_isSafeDefinitionPair(term, definition) &&
          (_looksLikeDefinitionBody(definition) ||
              _looksLikeAcronym(definition) ||
              _looksLikeAcronym(term))) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'parenthetical',
          baseConfidence: 0.8,
        );
      }
    }

    final quoted = RegExp(
      r'^[â€œ"\'â€˜â€™]?(.{2,80}?)[â€"\'â€˜â€™]?\s+(means|refers to|is|is defined as|stands for)\s+[â€œ"\'â€˜â€™]?(.+?)[â€"\'â€˜â€™]?$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (quoted != null) {
      final term = quoted.group(1)?.trim() ?? '';
      final definition = quoted.group(3)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'quoted_definition',
          baseConfidence: 0.86,
          metadata: {'trigger_phrase': quoted.group(2)?.trim()},
        );
      }
    }

    return null;
  }

  */
  _DefinitionPatternMatch? _extractDefinitionPattern(String text) {
    final stripped = _stripListLeader(text);
    if (stripped.length < 4) {
      return null;
    }

    for (final trigger in _definitionTriggers) {
      final triggerMatch = RegExp(
        "^$_quoteCharsPattern?(.{2,80}?)$_quoteCharsPattern?\\s+${RegExp.escape(trigger)}\\s+$_quoteCharsPattern?(.+?)$_quoteCharsPattern?\$",
        caseSensitive: false,
      ).firstMatch(stripped);
      if (triggerMatch == null) {
        continue;
      }
      final term = triggerMatch.group(1)?.trim() ?? '';
      final definition = triggerMatch.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'trigger_phrase',
          baseConfidence: 0.88,
          metadata: {'trigger_phrase': trigger},
        );
      }
    }

    final introductory = RegExp(
      r'^(?:in simple terms|simply put|in other words)\s*,?\s*(.{2,80}?)\s+(means|refers to|is|is defined as|can be defined as|can be described as)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (introductory != null) {
      final term = introductory.group(1)?.trim() ?? '';
      final definition = introductory.group(3)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition) &&
          _looksLikeDefinitionBody(definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'intro_phrase',
          baseConfidence: 0.87,
          metadata: {'trigger_phrase': introductory.group(2)?.trim()},
        );
      }
    }

    final conceptOf = RegExp(
      r'^(?:the\s+)?(?:concept|idea|principle|process|method|mechanism|phenomenon)\s+of\s+(.{2,80}?)\s+(?:is|means|refers to|can be defined as|can be described as)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (conceptOf != null) {
      final term = conceptOf.group(1)?.trim() ?? '';
      final definition = conceptOf.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition) &&
          _looksLikeDefinitionBody(definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'concept_of',
          baseConfidence: 0.88,
        );
      }
    }

    final reverseFunction = RegExp(
      r'^(?:the\s+)?(?:function|purpose|role)\s+of\s+(.{2,80}?)\s+is\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (reverseFunction != null) {
      final term = reverseFunction.group(1)?.trim() ?? '';
      final definition = reverseFunction.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition) &&
          _looksLikeDefinitionBody(definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'function_of',
          baseConfidence: 0.89,
          metadata: const {'relationship_kind': 'function_purpose'},
        );
      }
    }

    final isPattern = RegExp(
      r'^(.{2,80}?)\s+is\s+(the process of .+|the act of .+|the study of .+|the movement of .+|the response to .+|the use of .+|the ability to .+|the state of .+|the condition of .+|the meaning of .+|a type of .+|an example of .+|a kind of .+|the role of .+|the function of .+|the purpose of .+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (isPattern != null) {
      final term = isPattern.group(1)?.trim() ?? '';
      final definition = isPattern.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'is_phrase',
          baseConfidence: 0.85,
        );
      }
    }

    final isWhenWhere = RegExp(
      r'^(.{2,80}?)\s+(?:is|are)\s+(when|where)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (isWhenWhere != null) {
      final term = isWhenWhere.group(1)?.trim() ?? '';
      final definition =
          '${isWhenWhere.group(2)?.trim() ?? ''} ${isWhenWhere.group(3)?.trim() ?? ''}'
              .trim();
      final relationshipKind = _relationshipKind(stripped);
      if (_isSafeDefinitionPair(term, definition) &&
          relationshipKind == 'general_fact' &&
          _looksLikeDefinitionBody(definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'is_when_where',
          baseConfidence: 0.82,
        );
      }
    }

    final separator = RegExp(
      "^$_quoteCharsPattern?(.{2,80}?)$_quoteCharsPattern?\\s*(?:=|\\||~|->|=>|\\u2192|-|\\u2013|\\u2014|:)\\s+$_quoteCharsPattern?(.+?)$_quoteCharsPattern?\$",
    ).firstMatch(stripped);
    if (separator != null) {
      final term = separator.group(1)?.trim() ?? '';
      final definition = separator.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'separator',
          baseConfidence: 0.83,
        );
      }
    }

    final genericIs = RegExp(
      r'^(.{2,80}?)\s+(?:is|are)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (genericIs != null) {
      final term = genericIs.group(1)?.trim() ?? '';
      final definition = genericIs.group(2)?.trim() ?? '';
      final relationshipKind = _relationshipKind(stripped);
      if (_isSafeDefinitionPair(term, definition) &&
          !RegExp(
            r'^(?:the\s+)?(?:meaning|definition)\s+of\b',
            caseSensitive: false,
          ).hasMatch(term) &&
          relationshipKind == 'general_fact' &&
          (_looksLikeDefinitionBody(definition) ||
              definition.split(RegExp(r'\s+')).length >= 5) &&
          !relationshipKind.contains('cause_effect')) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'generic_is',
          baseConfidence: 0.8,
        );
      }
    }

    final genericPhrase = RegExp(
      r'^(.{2,80}?)\s+(?:has|have|includes|contains|consists of|features|uses|involves|requires|occurs when|happens when)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (genericPhrase != null) {
      final term = genericPhrase.group(1)?.trim() ?? '';
      final definition = genericPhrase.group(2)?.trim() ?? '';
      final relationshipKind = _relationshipKind(stripped);
      if (_isSafeDefinitionPair(term, definition) &&
          relationshipKind == 'general_fact' &&
          _extractDelimitedItems(definition).length <= 1 &&
          (_looksLikeDefinitionBody(definition) ||
              definition.split(RegExp(r'\s+')).length >= 4)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'generic_phrase',
          baseConfidence: 0.82,
          metadata: {'trigger_phrase': 'has/includes'},
        );
      }
    }

    final reverse = RegExp(
      r'^(?:the\s+)?(?:meaning|definition)\s+of\s+(.{2,80}?)\s+is\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(stripped);
    if (reverse != null) {
      final term = reverse.group(1)?.trim() ?? '';
      final definition = reverse.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'meaning_of',
          baseConfidence: 0.87,
        );
      }
    }

    final reverseBy = RegExp(
      "^$_quoteCharsPattern?(.{2,80}?)$_quoteCharsPattern?\\s+(?:is defined by|can be understood as)\\s+(.+)\$",
      caseSensitive: false,
    ).firstMatch(stripped);
    if (reverseBy != null) {
      final term = reverseBy.group(1)?.trim() ?? '';
      final definition = reverseBy.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'reverse_phrase',
          baseConfidence: 0.84,
        );
      }
    }

    final parenthetical = RegExp(
      "^$_quoteCharsPattern?(.{2,80}?)$_quoteCharsPattern?\\s*\\(([^()]{2,160})\\)\\s*\$",
    ).firstMatch(stripped);
    if (parenthetical != null) {
      var term = parenthetical.group(1)?.trim() ?? '';
      var definition = parenthetical.group(2)?.trim() ?? '';
      if (!_looksLikeAcronym(term) && _looksLikeAcronym(definition)) {
        final swapped = term;
        term = definition;
        definition = swapped;
      }
      if (_isSafeDefinitionPair(term, definition) &&
          (_looksLikeDefinitionBody(definition) ||
              _looksLikeAcronym(definition) ||
              _looksLikeAcronym(term))) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'parenthetical',
          baseConfidence: 0.8,
        );
      }
    }

    final quoted = RegExp(
      "^$_quoteCharsPattern?(.{2,80}?)$_quoteCharsPattern?\\s+(means|refers to|is|is defined as|stands for)\\s+$_quoteCharsPattern?(.+?)$_quoteCharsPattern?\$",
      caseSensitive: false,
    ).firstMatch(stripped);
    if (quoted != null) {
      final term = quoted.group(1)?.trim() ?? '';
      final definition = quoted.group(3)?.trim() ?? '';
      if (_isSafeDefinitionPair(term, definition)) {
        return _DefinitionPatternMatch(
          term: term,
          definition: definition,
          pattern: 'quoted_definition',
          baseConfidence: 0.86,
          metadata: {'trigger_phrase': quoted.group(2)?.trim()},
        );
      }
    }

    final impliedAcronym = RegExp(
      r'^(.{3,120}?)\s+\(([A-Z][A-Z0-9&]{1,15})\)$',
    ).firstMatch(stripped);
    if (impliedAcronym != null) {
      final fullTerm = impliedAcronym.group(1)?.trim() ?? '';
      final acronym = impliedAcronym.group(2)?.trim() ?? '';
      if (_isSafeDefinitionPair(acronym, fullTerm)) {
        return _DefinitionPatternMatch(
          term: acronym,
          definition: fullTerm,
          pattern: 'acronym_parenthetical',
          baseConfidence: 0.86,
        );
      }
    }

    return null;
  }

  _NormalizedLine? _nextMeaningfulLine(List<_NormalizedLine> lines, int start) {
    for (var index = start; index < lines.length; index++) {
      if (!lines[index].isBlank) {
        return lines[index];
      }
    }
    return null;
  }

  bool _isHeadingCandidate(String text, _NormalizedLine? next) {
    if (text.length < 3 || text.length > 72) {
      return false;
    }
    if (text.endsWith('.') || text.endsWith('?')) {
      return false;
    }
    if (RegExp(r'^(?:[-*\u2022]|\d+[\.\)])').hasMatch(text)) {
      return false;
    }
    if (_extractDefinitionPattern(text) != null ||
        RegExp(r'[=:\-]\s+').hasMatch(text)) {
      return false;
    }
    return next != null &&
        (next.isBullet ||
            next.isNumbered ||
            text.endsWith(':') ||
            _looksLikePotentialStructuredDefinition(next.text) ||
            _looksLikeFact(next.text) ||
            _looksLikeListMemberCandidate(next.text) ||
            (_looksLikeStandaloneConcept(text) &&
                _looksLikeDefinitionBody(next.text)) ||
            _isSequenceLead(next.text));
  }

  bool _looksLikeFact(String text) {
    if (text.length < 12 || _looksLikeBrokenFragment(text)) {
      return false;
    }
    final hasSignal = RegExp(
      r'\b(is|are|has|have|includes|contains|consists of|uses|involves|requires|occurs when|happens when|causes|affects|results in|leads to|is used for|used for|is responsible for|responsible for|functions as|serves as|helps|allows|enables|prevents|improves|connects|stores|carries|transmits|supports|organizes|represents|describes|explains|indicates|signifies|is characterized by|characterized by|means|refers to|is defined as|can be defined as|can be described as|can be understood as|is known as|is called|stands for|the function of|the purpose of|the role of|the process of|the act of|a type of|a kind of|an example of|first|second|next|then|finally|because|therefore|thus|as a result|due to|to determine|to calculate|substitute|simplify|evaluate|derive|prove|influences|contributes to|produces|creates|focuses on)\b',
      caseSensitive: false,
    ).hasMatch(text);
    if (!hasSignal) {
      return false;
    }
    final alphaTokens = text
        .split(RegExp(r'[^A-Za-z]+'))
        .where((token) => token.trim().length >= 3)
        .length;
    return alphaTokens >= 3;
  }

  bool _looksLikeHeadingOnly(String term, String definition) {
    return definition.length <= 2 ||
        (definition.split(RegExp(r'\s+')).length == 1 &&
            definition.toLowerCase() == definition);
  }

  bool _looksLikePotentialStructuredDefinition(String text) {
    return _extractDefinitionPattern(text) != null;
  }

  bool _looksLikeListMemberCandidate(String text) {
    if (text.length < 2 || text.length > 72) {
      return false;
    }
    if (RegExp(r'[.!?]$').hasMatch(text)) {
      return false;
    }
    if (RegExp(r'[:\-\u2013\u2014]\s+').hasMatch(text)) {
      return false;
    }
    if (_looksLikeFact(text)) {
      return false;
    }
    final words = text
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .length;
    return words <= 8;
  }

  bool _looksLikeBrokenFragment(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 4) {
      return !RegExp(r'^[A-Za-z]{2,6}$').hasMatch(cleaned);
    }
    final alphaMatches = RegExp(r'[A-Za-z]').allMatches(cleaned).length;
    if (alphaMatches == 0) {
      return true;
    }
    final symbolMatches = RegExp(
      r'[^A-Za-z0-9\s\-\u2013\u2014\u2022\*\:\,\.\?\!()]',
    ).allMatches(cleaned).length;
    final alphaRatio = alphaMatches / cleaned.length;
    if (alphaRatio < 0.45 || symbolMatches > math.max(3, cleaned.length ~/ 5)) {
      return true;
    }
    final shortTokens = cleaned
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty && token.trim().length <= 1)
        .length;
    return shortTokens >= 4;
  }

  String _stripTrailingSeparator(String text) {
    return text.replaceFirst(RegExp(r'[:\-\u2013\u2014]\s*$'), '').trim();
  }

  String _stripListLeader(String text) {
    return text.replaceFirst(_anyListLeaderPattern, '').trim();
  }

  bool _isSafeDefinitionPair(String term, String definition) {
    if (term.isEmpty || definition.length < 3) {
      return false;
    }
    final words = term
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    if (words > 8 || term.endsWith('.') || term.endsWith('?')) {
      return false;
    }
    if (RegExp(
      r'\b(is|are|was|were|means|refers to|contains|includes|uses|involves|requires|defined as|causes|results in|leads to|because)\b',
      caseSensitive: false,
    ).hasMatch(term)) {
      return false;
    }
    if (_looksLikeHeadingOnly(term, definition)) {
      return false;
    }
    if (_looksLikeBrokenFragment(definition)) {
      return false;
    }
    return true;
  }

  bool _looksLikeDefinitionBody(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 3 ||
        cleaned.endsWith(':') ||
        cleaned.contains('?') ||
        _looksLikeBrokenFragment(cleaned)) {
      return false;
    }
    if (_looksLikeStandaloneHeading(cleaned)) {
      return false;
    }
    return _looksLikeDefinitionBodyStart(cleaned) ||
        _looksLikeExplanatoryTextShape(cleaned);
  }

  bool _looksLikeStandaloneHeading(String text) {
    if (text.length < 3 || text.length > 64) {
      return false;
    }
    if (RegExp(r'[.!?]$').hasMatch(text)) {
      return false;
    }
    if (RegExp(r'[:\-\u2013\u2014=]\s+').hasMatch(text)) {
      return false;
    }
    final words = text
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty || words.length > 7) {
      return false;
    }
    return words.every(
      (word) =>
          RegExp(r'^[A-Z0-9][A-Za-z0-9/&()\-]*$').hasMatch(word) ||
          const {
            'a',
            'an',
            'and',
            'by',
            'for',
            'in',
            'of',
            'on',
            'or',
            'the',
            'to',
            'with',
          }.contains(word.toLowerCase()) ||
          word.toUpperCase() == word,
    );
  }

  bool _looksLikeDefinitionBodyStart(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 6) {
      return false;
    }
    return RegExp(
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|known as|called|can be described as|can be understood as|consists of|includes|contains|uses|involves|requires|occurs when|happens when|represents|indicates|signifies|is characterized by|is determined by|is based on|works by|depends on|serves to|functions to|definition of|the definition of|meaning of|the meaning of|formula for|the formula for|equation for|the equation for|expression for|the expression for|process of|the process of|act of|the act of|study of|the study of|movement of|the movement of|response to|the response to|use of|the use of|function of|the function of|purpose of|the purpose of|role of|the role of|an example of|example of|a type of|type of|a kind of|kind of|characterized by|is composed of|is made up of|used for|is used for|responsible for|is responsible for|serves as|functions as|helps|allows|enables)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        _looksLikeExplanatoryTextShape(cleaned);
  }

  bool _looksLikeStandaloneConcept(String text) {
    final cleaned = _stripListLeader(text);
    if (cleaned.isEmpty || cleaned.length > 72) {
      return false;
    }
    if (RegExp(r'[.!?]$').hasMatch(cleaned) ||
        RegExp(r'(?:=|:| - |\u2013|\u2014)').hasMatch(cleaned)) {
      return false;
    }
    final words = cleaned
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty || words.length > 7) {
      return false;
    }
    return words.every(
      (word) =>
          RegExp(r'^[A-Za-z0-9][A-Za-z0-9/&()\-]*$').hasMatch(word) &&
          !RegExp(
            r'^(?:is|are|means|refers|defined|known|called|consists|example|meaning)$',
            caseSensitive: false,
          ).hasMatch(word),
    );
  }

  bool _looksLikeDefinitionLeadOnly(String text) {
    return RegExp(
      r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|known as|called|can be described as|can be understood as|involves|requires|occurs when|happens when|the function of|the purpose of|the role of)\b',
      caseSensitive: false,
    ).hasMatch(text.trim());
  }

  String? _extractQuestionLead(String text) {
    final trimmed = text.trim();
    if (trimmed.endsWith('?')) {
      return trimmed;
    }
    final prefixed = RegExp(
      r'^(?:q|question)\s*[:\-]\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (prefixed != null) {
      return prefixed.group(1)?.trim();
    }
    return null;
  }

  List<String> _extractDelimitedItems(String input) {
    if (input.trim().isEmpty) {
      return const <String>[];
    }
    final normalized = input
        .replaceAll(RegExp(r'\s+(?:and|or)\s+', caseSensitive: false), ', ')
        .replaceAll(';', ',');
    final items = normalized
        .split(',')
        .map((value) => value.trim())
        .map((value) => value.replaceFirst(RegExp(r'^[\-\u2022\u25E6]\s*'), ''))
        .map(
          (value) => value.replaceFirst(
            RegExp(r'^(?:\d+[\.\)]|\(\d+\)|[A-Za-z][\.\)])\s*'),
            '',
          ),
        )
        .map((value) => value.replaceAll(RegExp(r'[.]$'), '').trim())
        .where((value) => value.length >= 2)
        .where((value) => !_looksLikeBrokenFragment(value))
        .toSet()
        .toList(growable: false);
    return items.length >= 2 ? items : const <String>[];
  }

  String _groupKindFromHeading(String heading) {
    final normalized = heading.toLowerCase();
    if (normalized.contains('step') ||
        normalized.contains('stage') ||
        normalized.contains('process') ||
        normalized.contains('procedure') ||
        normalized.contains('sequence')) {
      return 'process_sequence';
    }
    if (normalized.contains('example')) {
      return 'examples';
    }
    if (normalized.contains('characteristic') ||
        normalized.contains('feature') ||
        normalized.contains('property') ||
        normalized.contains('trait')) {
      return 'attributes';
    }
    if (normalized.contains('function') ||
        normalized.contains('use') ||
        normalized.contains('purpose') ||
        normalized.contains('role')) {
      return 'function_purpose';
    }
    return 'category_items';
  }

  String _relationshipKind(String text) {
    final normalized = text.toLowerCase();
    if (RegExp(
      r'\b(while|whereas|unlike|both|similarit|difference|vs\.?)\b',
    ).hasMatch(normalized)) {
      return 'compare_contrast';
    }
    if (RegExp(
      r'\b(causes|because|therefore|thus|as a result|due to|results in|leads to|affects|influences|contributes to|produces|creates)\b',
    ).hasMatch(normalized)) {
      return 'cause_effect';
    }
    if (RegExp(
      r'\b(is used for|used for|is responsible for|responsible for|functions as|serves as|helps|allows|enables|purpose of|role of|function of)\b',
    ).hasMatch(normalized)) {
      return 'function_purpose';
    }
    if (RegExp(
      r'\b(characterized by|features of|properties of|traits|can be identified by)\b',
    ).hasMatch(normalized)) {
      return 'attributes';
    }
    if (_isSequenceLead(text)) {
      return 'process_sequence';
    }
    return 'general_fact';
  }

  bool _isSequenceLead(String text) {
    return RegExp(
      r'^(?:step\s*\d+|phase\s*\d+|stage\s*\d+|first|second|third|next|then|finally|lastly)\b',
      caseSensitive: false,
    ).hasMatch(text.trim());
  }

  bool _looksLikeAcronym(String text) {
    final cleaned = text.trim();
    return RegExp(r'^[A-Z][A-Z0-9&]{1,9}$').hasMatch(cleaned);
  }

  String _stripLeadingArticle(String input) {
    return input
        .replaceFirst(RegExp(r'^(?:a|an|the)\s+', caseSensitive: false), '')
        .trim();
  }

  bool _isNoiseToken(String value) {
    const stopWords = <String>{
      'the',
      'and',
      'for',
      'with',
      'that',
      'this',
      'these',
      'those',
      'from',
      'into',
      'about',
      'because',
      'while',
      'when',
      'where',
      'what',
      'which',
      'who',
      'why',
      'how',
      'using',
      'used',
      'have',
      'has',
      'had',
      'are',
      'was',
      'were',
    };
    return stopWords.contains(value.toLowerCase());
  }

  String _leadingConceptPhrase(String text) {
    final normalized = text.trim();
    final triggerMatch = RegExp(
      r'^(.{2,80}?)\s+(?:is|are|has|have|includes|contains|consists of|uses|involves|requires|occurs when|happens when|causes|affects|results in|leads to|is used for|used for|is responsible for|responsible for|functions as|serves as|helps|allows|enables|prevents|improves|connects|stores|carries|transmits|supports|organizes|represents|describes|explains|indicates|signifies|is characterized by|characterized by|means|refers to|is defined as|can be defined as|is known as|is called)\b',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (triggerMatch != null) {
      return triggerMatch.group(1)?.trim() ?? '';
    }
    return '';
  }

  bool _isSafeBlankAnswer(String value) {
    final normalized = _stripLeadingArticle(value.trim());
    if (normalized.length < 3 || normalized.length > 64) {
      return false;
    }
    if (_looksLikeBrokenFragment(normalized)) {
      return false;
    }
    if (!RegExp(r'[A-Za-z]').hasMatch(normalized)) {
      return false;
    }
    return normalized
        .split(RegExp(r'\s+'))
        .where((token) => token.trim().isNotEmpty)
        .every((token) => !_isNoiseToken(token));
  }

  String _primaryTerm(String text) {
    final leadingConcept = _leadingConceptPhrase(text);
    if (_isSafeBlankAnswer(leadingConcept)) {
      return _stripLeadingArticle(leadingConcept);
    }
    final tokens = text
        .split(RegExp(r'[^A-Za-z0-9+]'))
        .map((token) => token.trim())
        .where((token) => token.length >= 3)
        .where((token) => !_isNoiseToken(token))
        .toList(growable: false);
    return tokens.isEmpty ? text : tokens.first;
  }

  double _scoreQuality(
    String text, {
    required double base,
    required _NormalizedLine line,
  }) {
    var score = base;
    final alphaMatches = RegExp(r'[A-Za-z]').allMatches(text).length;
    final weirdSymbols = RegExp(
      r'[^A-Za-z0-9\s\-\u2013\u2014\u2022\*\:\,\.\?\!()]',
    ).allMatches(text).length;
    if (weirdSymbols > 3) {
      score -= 0.14;
    }
    final alphaRatio = text.isEmpty ? 0.0 : alphaMatches / text.length;
    if (alphaRatio < 0.55) {
      score -= 0.14;
    }
    if (!RegExp(r'[aeiouAEIOU]').hasMatch(text)) {
      score -= 0.12;
    }
    if (text.length < 8) {
      score -= 0.12;
    }
    final definitionPattern = _extractDefinitionPattern(text);
    if (definitionPattern != null) {
      switch (definitionPattern.pattern) {
        case 'separator':
          score += 0.01;
          break;
        case 'parenthetical':
        case 'acronym_parenthetical':
          score += 0.02;
          break;
        default:
          score += 0.05;
          break;
      }
    }
    if (line.isBullet || line.isNumbered) {
      score += 0.01;
    }
    if (line.mergedLineCount > 1) {
      score += 0.02;
    }
    if (_looksLikeAcronym(text)) {
      score += 0.03;
    }
    if (_relationshipKind(text) != 'general_fact') {
      score += 0.03;
    }
    if (_looksLikeBrokenFragment(text)) {
      score -= 0.2;
    }
    return score.clamp(0.0, 1.0);
  }

  String? _extractAdjacentExample({
    required String concept,
    required String followUp,
  }) {
    if (!_looksLikeStandaloneConcept(concept)) {
      return null;
    }
    final trimmed = followUp.trim();
    if (trimmed.isEmpty || trimmed.endsWith('?')) {
      return null;
    }

    final prefixed = RegExp(
      r'^(?:example|for example|such as|including|like)\s*[:,-]?\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (prefixed != null) {
      final value = prefixed.group(1)?.trim() ?? '';
      if (value.isNotEmpty && !_looksLikeBrokenFragment(value)) {
        return value;
      }
    }

    final sentence = RegExp(
      r'^(.+?)\s+is\s+an?\s+example\s+of\b',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (sentence != null) {
      final value = sentence.group(1)?.trim() ?? '';
      if (value.isNotEmpty && !_looksLikeBrokenFragment(value)) {
        return value;
      }
    }

    return null;
  }
}

class _SectionOwnershipResolver {
  const _SectionOwnershipResolver();

  static const int _maxHeadingDistance = 18;

  List<ParsedContentItem> resolve({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
  }) {
    if (items.isEmpty) {
      return const <ParsedContentItem>[];
    }
    final parser = const _ContentParser();
    final listPositionByIndex = <int, int>{
      for (var index = 0; index < lines.length; index++)
        lines[index].index: index,
    };
    final lineByIndex = {for (final line in lines) line.index: line};
    final headings =
        items
            .where((item) => item.type == ParsedContentType.groupedHeading)
            .toList(growable: false)
          ..sort(
            (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
          );
    final headingContexts = <_ResolvedHeadingContext>[];
    _ResolvedHeadingContext? previousHeading;
    for (final heading in headings) {
      final line = lineByIndex[heading.sourceIndex];
      final listPosition = listPositionByIndex[heading.sourceIndex];
      final next = listPosition == null
          ? null
          : parser._nextMeaningfulLine(lines, listPosition + 1);
      final strength = _headingStrength(
        text: heading.title,
        line: line,
        next: next,
      );
      final explicitParent =
          (heading.metadata['parent_heading'] as String?)?.trim() ?? '';
      var level = 1;
      String? parentTitle;
      if (explicitParent.isNotEmpty) {
        parentTitle = explicitParent;
        level = 2;
      } else if (previousHeading != null) {
        final distance = heading.sourceIndex - previousHeading.sourceIndex;
        final nearby =
            distance > 0 &&
            distance <= 3 &&
            ((line?.blockIndex ?? previousHeading.blockIndex) -
                        previousHeading.blockIndex)
                    .abs() <=
                1;
        final shortEnough =
            heading.title.split(RegExp(r'\s+')).length <=
            previousHeading.wordCount + 1;
        if (nearby &&
            shortEnough &&
            strength <= previousHeading.strength + 0.12 &&
            previousHeading.title.toLowerCase() !=
                heading.title.toLowerCase()) {
          parentTitle = previousHeading.title;
          level = math.min(previousHeading.level + 1, 3);
        }
      }
      final resolved = _ResolvedHeadingContext(
        id: heading.id,
        title: heading.title,
        sourceIndex: heading.sourceIndex,
        blockIndex: line?.blockIndex ?? 0,
        level: level,
        strength: strength,
        parentTitle: parentTitle,
      );
      headingContexts.add(resolved);
      previousHeading = resolved;
    }

    return items
        .map((item) {
          if (item.type == ParsedContentType.groupedHeading) {
            final context = headingContexts.firstWhereOrNull(
              (candidate) => candidate.id == item.id,
            );
            if (context == null) {
              return item;
            }
            return item.copyWith(
              confidence: math.max(item.confidence, context.strength),
              metadata: <String, Object?>{
                ...item.metadata,
                'heading_title': context.title,
                'heading_strength': context.strength,
                'heading_level': context.level,
                if (context.parentTitle != null &&
                    context.parentTitle!.trim().isNotEmpty)
                  'parent_heading': context.parentTitle,
              },
            );
          }

          final line = lineByIndex[item.sourceIndex];
          final bestHeading = _bestHeadingForItem(
            item: item,
            line: line,
            headings: headingContexts,
          );
          if (bestHeading == null) {
            return item;
          }

          final existingHeading =
              (item.metadata['heading'] as String?)?.trim() ?? '';
          final nextMetadata = <String, Object?>{
            ...item.metadata,
            'heading_owner_score': bestHeading.score,
            'section_continuity_score': bestHeading.score,
            'heading_level': bestHeading.context.level,
            'heading_strength': bestHeading.context.strength,
          };
          if (existingHeading.isEmpty ||
              existingHeading.toLowerCase() ==
                  bestHeading.context.title.toLowerCase() ||
              bestHeading.score >= 0.78) {
            nextMetadata['heading'] = bestHeading.context.title;
          }
          if (((nextMetadata['parent_heading'] as String?)?.trim().isEmpty ??
                  true) &&
              bestHeading.context.parentTitle != null &&
              bestHeading.context.parentTitle!.trim().isNotEmpty) {
            nextMetadata['parent_heading'] = bestHeading.context.parentTitle;
          }
          if (line != null && nextMetadata['block_id'] == null) {
            nextMetadata['block_id'] = line.blockIndex;
          }
          return item.copyWith(
            confidence: math.max(item.confidence, (bestHeading.score * 0.92)),
            metadata: nextMetadata,
          );
        })
        .toList(growable: false);
  }

  _ResolvedHeadingOwnership? _bestHeadingForItem({
    required ParsedContentItem item,
    required _NormalizedLine? line,
    required List<_ResolvedHeadingContext> headings,
  }) {
    if (headings.isEmpty) {
      return null;
    }
    final existingHeading = (item.metadata['heading'] as String?)?.trim() ?? '';
    final itemText = '${item.title} ${item.content}'.trim();
    _ResolvedHeadingOwnership? best;
    for (final heading in headings) {
      final distance = item.sourceIndex - heading.sourceIndex;
      if (distance <= 0 || distance > _maxHeadingDistance) {
        continue;
      }
      final blockDelta = line == null
          ? 0
          : (line.blockIndex - heading.blockIndex).abs();
      if (blockDelta > 3) {
        continue;
      }
      var score = heading.strength * 0.42;
      if (distance <= 2) {
        score += 0.24;
      } else if (distance <= 5) {
        score += 0.18;
      } else if (distance <= 9) {
        score += 0.12;
      } else {
        score += 0.06;
      }
      if (blockDelta == 0) {
        score += 0.18;
      } else if (blockDelta == 1) {
        score += 0.10;
      } else {
        score += 0.04;
      }
      if (existingHeading.isNotEmpty &&
          existingHeading.toLowerCase() == heading.title.toLowerCase()) {
        score += 0.20;
      }
      final sharedTokens = _sharedTokenCount(heading.title, itemText);
      score += math.min(0.12, sharedTokens * 0.04);
      if (_hasInterveningStrongerHeading(
        headings: headings,
        candidate: heading,
        itemSourceIndex: item.sourceIndex,
      )) {
        score -= 0.16;
      }
      if (item.metadata['sequence_signal'] == true &&
          const _ContentParser()._groupKindFromHeading(heading.title) ==
              'process_sequence') {
        score += 0.12;
      }
      if (item.type == ParsedContentType.unknown) {
        score -= 0.06;
      }
      if (best == null || score > best.score) {
        best = _ResolvedHeadingOwnership(context: heading, score: score);
      }
    }
    if (best == null || best.score < 0.56) {
      return null;
    }
    return best;
  }

  bool _hasInterveningStrongerHeading({
    required List<_ResolvedHeadingContext> headings,
    required _ResolvedHeadingContext candidate,
    required int itemSourceIndex,
  }) {
    return headings.any(
      (heading) =>
          heading.sourceIndex > candidate.sourceIndex &&
          heading.sourceIndex < itemSourceIndex &&
          heading.strength >= candidate.strength + 0.02,
    );
  }

  int _sharedTokenCount(String left, String right) {
    final leftTokens = left
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((value) => value.length >= 4)
        .toSet();
    final rightTokens = right
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((value) => value.length >= 4)
        .toSet();
    return leftTokens.intersection(rightTokens).length;
  }

  double _headingStrength({
    required String text,
    required _NormalizedLine? line,
    required _NormalizedLine? next,
  }) {
    var score = 0.54;
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return 0.0;
    }
    if (trimmed.length <= 48) {
      score += 0.06;
    }
    if (RegExp(
      r'^[A-Z0-9][A-Za-z0-9/&()\-]*(?:\s+[A-Z0-9][A-Za-z0-9/&()\-]*)*$',
    ).hasMatch(trimmed)) {
      score += 0.12;
    }
    if (!RegExp(r'[.!?]$').hasMatch(trimmed)) {
      score += 0.05;
    }
    if (line != null && line.indentLevel == 0) {
      score += 0.05;
    }
    if (line != null && !line.isBullet && !line.isNumbered) {
      score += 0.04;
    }
    if (next != null &&
        !const _ContentParser()._looksLikeStandaloneHeading(next.text)) {
      score += 0.06;
    }
    return score.clamp(0.0, 1.0);
  }
}

class _SecondaryContentPass {
  const _SecondaryContentPass();

  List<ParsedContentItem> recover({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
  }) {
    if (lines.isEmpty || items.isEmpty) {
      return const <ParsedContentItem>[];
    }
    return <ParsedContentItem>[
      ..._recoverHeadingOwnedParagraphDefinitions(lines: lines, items: items),
      ..._recoverHeadingOwnedFormulaBlocks(lines: lines, items: items),
      ..._recoverSequenceGroups(lines: lines, items: items),
    ];
  }

  List<ParsedContentItem> _recoverHeadingOwnedParagraphDefinitions({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
  }) {
    final parser = const _ContentParser();
    final headings =
        items
            .where((item) => item.type == ParsedContentType.groupedHeading)
            .toList(growable: false)
          ..sort(
            (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
          );
    final linePositionByIndex = <int, int>{
      for (var index = 0; index < lines.length; index++)
        lines[index].index: index,
    };
    final itemsByLine = <int, List<ParsedContentItem>>{};
    for (final item in items) {
      itemsByLine
          .putIfAbsent(item.sourceIndex, () => <ParsedContentItem>[])
          .add(item);
    }

    final recovered = <ParsedContentItem>[];
    for (var headingIndex = 0; headingIndex < headings.length; headingIndex++) {
      final heading = headings[headingIndex];
      final headingTitle = heading.title.trim();
      if (!parser._looksLikeStandaloneConcept(headingTitle) &&
          !parser._looksLikeStandaloneHeading(headingTitle)) {
        continue;
      }
      final startPosition = linePositionByIndex[heading.sourceIndex];
      if (startPosition == null) {
        continue;
      }
      final nextHeadingStart = headingIndex + 1 < headings.length
          ? linePositionByIndex[headings[headingIndex + 1].sourceIndex] ??
                lines.length
          : lines.length;
      var recoveredParagraphCount = 0;
      var cursor = startPosition + 1;
      while (cursor < nextHeadingStart && recoveredParagraphCount < 2) {
        while (cursor < nextHeadingStart && lines[cursor].isBlank) {
          cursor++;
        }
        if (cursor >= nextHeadingStart) {
          break;
        }
        if (parser._isHeadingCandidate(
          lines[cursor].text,
          parser._nextMeaningfulLine(lines, cursor + 1),
        )) {
          break;
        }
        final paragraphLines = <_NormalizedLine>[];
        while (cursor < nextHeadingStart && !lines[cursor].isBlank) {
          final line = lines[cursor];
          final overlapping =
              itemsByLine[line.index] ?? const <ParsedContentItem>[];
          if (parser._isHeadingCandidate(
                line.text,
                parser._nextMeaningfulLine(lines, cursor + 1),
              ) ||
              overlapping.any(
                (item) =>
                    item.type == ParsedContentType.groupedHeading ||
                    item.type == ParsedContentType.groupedItem ||
                    item.type == ParsedContentType.enumerationItem,
              )) {
            break;
          }
          paragraphLines.add(line);
          cursor++;
        }
        if (paragraphLines.isEmpty) {
          cursor++;
          continue;
        }
        final paragraphText = paragraphLines
            .map((line) => line.text.trim())
            .where((value) => value.isNotEmpty)
            .join(' ')
            .trim();
        final paragraphItems = <ParsedContentItem>[
          for (final line in paragraphLines)
            ...(itemsByLine[line.index] ?? const <ParsedContentItem>[]),
        ];
        if (_shouldRecoverHeadingParagraph(
          parser: parser,
          heading: heading,
          paragraphText: paragraphText,
          paragraphItems: paragraphItems,
          allItems: items,
        )) {
          final ownerScore = _averageOwnerScore(
            paragraphItems,
            heading: heading,
          );
          final relationshipKind = parser._relationshipKind(paragraphText);
          final confidence = _paragraphRecoveryConfidence(
            parser: parser,
            heading: heading,
            paragraphText: paragraphText,
            paragraphLines: paragraphLines,
            ownerScore: ownerScore,
            relationshipKind: relationshipKind,
          );
          recovered.add(
            ParsedContentItem(
              id: 'secondary-paragraph-${heading.sourceIndex}-${paragraphLines.first.index}',
              type: ParsedContentType.termDefinition,
              title: headingTitle,
              content: paragraphText,
              raw: paragraphLines.map((line) => line.text).join('\n'),
              sourceIndex: paragraphLines.first.index,
              confidence: confidence,
              metadata: <String, Object?>{
                'term': headingTitle,
                'definition': paragraphText,
                'heading': headingTitle,
                'heading_title': headingTitle,
                'heading_owner_score': ownerScore,
                'section_continuity_score': ownerScore,
                'heading_definition_relation': true,
                'definition_pattern': 'heading_owned_paragraph',
                'relationship_kind': relationshipKind,
                'secondary_pass': true,
                'multi_line': paragraphLines.length > 1,
                'line_span_end': paragraphLines.last.index,
                'block_id': paragraphLines.first.blockIndex,
                if (heading.metadata['parent_heading'] != null)
                  'parent_heading': heading.metadata['parent_heading'],
                if (heading.metadata['heading_level'] != null)
                  'heading_level': heading.metadata['heading_level'],
                if (heading.metadata['heading_strength'] != null)
                  'heading_strength': heading.metadata['heading_strength'],
                'subject_domain': parser._subjectDomainForText(
                  '$headingTitle $paragraphText',
                ),
                'secondary_recovery_kind': 'heading_owned_paragraph',
              },
            ),
          );
          recoveredParagraphCount += 1;
        }
      }
    }
    return recovered;
  }

  bool _shouldRecoverHeadingParagraph({
    required _ContentParser parser,
    required ParsedContentItem heading,
    required String paragraphText,
    required List<ParsedContentItem> paragraphItems,
    required List<ParsedContentItem> allItems,
  }) {
    if (paragraphText.length < 18 ||
        paragraphText.endsWith('?') ||
        parser._looksLikeBrokenFragment(paragraphText)) {
      return false;
    }
    if (paragraphItems.any(
      (item) =>
          item.isStructuredDefinition ||
          item.type == ParsedContentType.questionAnswer ||
          item.type == ParsedContentType.exampleBased,
    )) {
      return false;
    }
    final existingHeadingDefinition = allItems.any(
      (item) =>
          item.isStructuredDefinition &&
          item.displayTitle.trim().toLowerCase() ==
              heading.title.trim().toLowerCase() &&
          (item.sourceIndex - heading.sourceIndex).abs() <= 6,
    );
    if (existingHeadingDefinition) {
      return false;
    }
    final directPattern = parser._extractDefinitionPattern(paragraphText);
    if (directPattern != null &&
        directPattern.term.trim().toLowerCase() !=
            heading.title.trim().toLowerCase()) {
      return false;
    }
    if (parser._extractFormulaPattern(
          paragraphText,
          fallbackConcept: heading.title,
        ) !=
        null) {
      return false;
    }
    final relationshipKind = parser._relationshipKind(paragraphText);
    final wordCount = paragraphText
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    final ownerScore = _averageOwnerScore(paragraphItems, heading: heading);
    final implicitDefinitionSignal = _looksLikeImplicitDefinitionParagraph(
      headingTitle: heading.title,
      paragraphText: paragraphText,
    );
    return ownerScore >= 0.56 &&
        (parser._looksLikeDefinitionBody(paragraphText) ||
            relationshipKind != 'general_fact' ||
            implicitDefinitionSignal ||
            wordCount >= 10);
  }

  bool _looksLikeImplicitDefinitionParagraph({
    required String headingTitle,
    required String paragraphText,
  }) {
    final normalizedHeading = headingTitle.trim().toLowerCase();
    final normalizedText = paragraphText.trim().toLowerCase();
    if (normalizedHeading.isEmpty || normalizedText.length < 18) {
      return false;
    }
    final headingTokens = normalizedHeading
        .split(RegExp(r'[^a-z0-9]+'))
        .where((token) => token.length >= 4)
        .toSet();
    final mentionsHeading =
        headingTokens.isNotEmpty &&
        headingTokens.any((token) => normalizedText.contains(token));
    final explanatorySignalCount = RegExp(
      r'\b(?:involves|requires|consists of|works by|occurs when|happens when|used to|serves to|functions to|helps|allows|enables|is responsible for|is characterized by|defined by|determined by|based on)\b',
      caseSensitive: false,
    ).allMatches(normalizedText).length;
    final clauseSignalCount = RegExp(
      r'[,:;]|\b(?:because|therefore|thus|which|that|when|where|while)\b',
      caseSensitive: false,
    ).allMatches(normalizedText).length;
    final wordCount = normalizedText
        .split(RegExp(r'\s+'))
        .where((value) => value.trim().isNotEmpty)
        .length;
    return (mentionsHeading || normalizedText.startsWith('it ')) &&
        explanatorySignalCount > 0 &&
        clauseSignalCount > 0 &&
        wordCount >= 8;
  }

  double _paragraphRecoveryConfidence({
    required _ContentParser parser,
    required ParsedContentItem heading,
    required String paragraphText,
    required List<_NormalizedLine> paragraphLines,
    required double ownerScore,
    required String relationshipKind,
  }) {
    var score = 0.72 + math.min(0.12, ownerScore * 0.18);
    if (parser._looksLikeDefinitionBody(paragraphText)) {
      score += 0.08;
    }
    if (relationshipKind != 'general_fact') {
      score += 0.04;
    }
    if (paragraphLines.length > 1) {
      score += 0.04;
    }
    if ((heading.metadata['heading_strength'] as num?) != null) {
      score += math.min(
        0.04,
        ((heading.metadata['heading_strength'] as num).toDouble()) * 0.05,
      );
    }
    if (parser._looksLikeBrokenFragment(paragraphText)) {
      score -= 0.18;
    }
    return score.clamp(0.0, 1.0);
  }

  double _averageOwnerScore(
    List<ParsedContentItem> paragraphItems, {
    required ParsedContentItem heading,
  }) {
    final scores = paragraphItems
        .map(
          (item) => (item.metadata['heading_owner_score'] as num?)?.toDouble(),
        )
        .whereType<double>()
        .toList(growable: false);
    if (scores.isEmpty) {
      return ((heading.metadata['heading_strength'] as num?)?.toDouble() ??
              0.64)
          .clamp(0.0, 1.0);
    }
    final total = scores.fold<double>(0.0, (sum, score) => sum + score);
    return (total / scores.length).clamp(0.0, 1.0);
  }

  List<ParsedContentItem> _recoverHeadingOwnedFormulaBlocks({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
  }) {
    final parser = const _ContentParser();
    final headings =
        items
            .where((item) => item.type == ParsedContentType.groupedHeading)
            .toList(growable: false)
          ..sort(
            (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
          );
    if (headings.isEmpty) {
      return const <ParsedContentItem>[];
    }

    final linePositionByIndex = <int, int>{
      for (var index = 0; index < lines.length; index++)
        lines[index].index: index,
    };

    final recovered = <ParsedContentItem>[];
    for (var headingIndex = 0; headingIndex < headings.length; headingIndex++) {
      final heading = headings[headingIndex];
      final headingTitle = heading.title.trim();
      if (!parser._looksLikeStandaloneConcept(headingTitle) &&
          !parser._looksLikeStandaloneHeading(headingTitle)) {
        continue;
      }

      final startPosition = linePositionByIndex[heading.sourceIndex];
      if (startPosition == null) {
        continue;
      }

      final nextHeadingStart = headingIndex + 1 < headings.length
          ? linePositionByIndex[headings[headingIndex + 1].sourceIndex] ??
                lines.length
          : lines.length;

      final alreadyRecoveredNearby = items.any((item) {
        if (item.sourceIndex <= heading.sourceIndex ||
            item.sourceIndex - heading.sourceIndex > 8) {
          return false;
        }
        final relationshipKind = '${item.metadata['relationship_kind'] ?? ''}'
            .trim();
        return relationshipKind == 'formula_explanation' ||
            item.metadata['formula_expression'] != null ||
            item.metadata['variable_meaning'] == true;
      });
      if (alreadyRecoveredNearby) {
        continue;
      }

      var scannedNonBlank = 0;
      for (
        var cursor = startPosition + 1;
        cursor < nextHeadingStart;
        cursor++
      ) {
        final candidate = lines[cursor];
        if (candidate.isBlank) {
          continue;
        }

        scannedNonBlank += 1;
        if (scannedNonBlank > 10) {
          break;
        }

        final nextMeaningful = parser._nextMeaningfulLine(lines, cursor + 1);
        if (parser._isHeadingCandidate(candidate.text, nextMeaningful)) {
          break;
        }

        final formulaLike =
            parser._extractFormulaPattern(
              candidate.text,
              fallbackConcept: headingTitle,
            ) !=
            null;
        final variableLike = parser
            ._extractVariableMeaningMatches(candidate.text)
            .isNotEmpty;
        final equationLike = parser._looksLikeFormulaExpression(candidate.text);
        if (!formulaLike && !variableLike && !equationLike) {
          continue;
        }

        final outcome = parser._parseAcademicBlock(
          lines: lines,
          lineListIndex: cursor,
          currentHeading: headingTitle,
          currentGroupId: heading.groupId,
        );
        if (outcome == null || outcome.items.isEmpty) {
          continue;
        }

        recovered.addAll(
          outcome.items.map(
            (item) => item.copyWith(
              id: 'secondary-formula-${item.id}',
              confidence: math.max(item.confidence, 0.76),
              metadata: <String, Object?>{
                ...item.metadata,
                'secondary_pass': true,
                'secondary_recovery_kind': 'heading_formula_block',
                'heading': headingTitle,
                'heading_title': headingTitle,
                if (heading.metadata['parent_heading'] != null)
                  'parent_heading': heading.metadata['parent_heading'],
                if (heading.metadata['heading_level'] != null)
                  'heading_level': heading.metadata['heading_level'],
                if (heading.metadata['heading_strength'] != null)
                  'heading_strength': heading.metadata['heading_strength'],
              },
            ),
          ),
        );
        break;
      }
    }

    return recovered;
  }

  List<ParsedContentItem> _recoverSequenceGroups({
    required List<_NormalizedLine> lines,
    required List<ParsedContentItem> items,
  }) {
    final parser = const _ContentParser();
    final groupedHeadings = items
        .where((item) => item.type == ParsedContentType.groupedHeading)
        .toList(growable: false);
    final recovered = <ParsedContentItem>[];
    final itemsByHeading = <String, List<ParsedContentItem>>{};
    for (final item in items) {
      final heading = '${item.metadata['heading'] ?? ''}'.trim();
      if (heading.isEmpty || item.groupId != null) {
        continue;
      }
      if (item.metadata['sequence_signal'] == true ||
          parser._isSequenceLead(item.displayContent)) {
        itemsByHeading
            .putIfAbsent(heading, () => <ParsedContentItem>[])
            .add(item);
      }
    }
    for (final entry in itemsByHeading.entries) {
      final headingTitle = entry.key;
      final existingProcessGroup = items.any(
        (item) =>
            item.groupId != null &&
            '${item.metadata['group_kind'] ?? ''}'.trim() ==
                'process_sequence' &&
            ('${item.metadata['heading'] ?? item.title}'.trim().toLowerCase() ==
                headingTitle.toLowerCase()),
      );
      if (existingProcessGroup) {
        continue;
      }
      final sequenceItems = entry.value.toList(growable: false)
        ..sort((left, right) => left.sourceIndex.compareTo(right.sourceIndex));
      final runs = <List<ParsedContentItem>>[];
      var currentRun = <ParsedContentItem>[];
      for (final item in sequenceItems) {
        if (currentRun.isEmpty ||
            item.sourceIndex - currentRun.last.sourceIndex <= 6) {
          currentRun.add(item);
        } else {
          if (currentRun.length >= 2) {
            runs.add(currentRun);
          }
          currentRun = <ParsedContentItem>[item];
        }
      }
      if (currentRun.length >= 2) {
        runs.add(currentRun);
      }
      for (final run in runs) {
        final headingItem = groupedHeadings.firstWhereOrNull(
          (item) =>
              item.title.trim().toLowerCase() == headingTitle.toLowerCase(),
        );
        final parentHeading = headingItem?.metadata['parent_heading'];
        final recoveredGroupId = 'secondary-process-${run.first.sourceIndex}';
        recovered.add(
          ParsedContentItem(
            id: 'secondary-process-heading-${run.first.sourceIndex}',
            type: ParsedContentType.groupedHeading,
            title: headingTitle,
            content: '',
            raw: headingTitle,
            groupId: recoveredGroupId,
            sourceIndex: run.first.sourceIndex,
            confidence: _averageSequenceConfidence(run),
            metadata: <String, Object?>{
              'heading_title': headingTitle,
              'heading': headingTitle,
              'group_kind': 'process_sequence',
              'secondary_pass': true,
              'block_id': run.first.metadata['block_id'],
              if (parentHeading != null) 'parent_heading': parentHeading,
            },
          ),
        );
        for (var index = 0; index < run.length; index++) {
          final item = run[index];
          recovered.add(
            item.copyWith(
              id: 'secondary-process-item-${item.id}',
              type: ParsedContentType.enumerationItem,
              title: item.displayContent,
              content: item.displayContent,
              groupId: recoveredGroupId,
              confidence: math.max(item.confidence, 0.74),
              metadata: <String, Object?>{
                ...item.metadata,
                'heading': headingTitle,
                'group_kind': 'process_sequence',
                'secondary_pass': true,
                'derived_from_item_id': item.id,
                'sequence_index': index,
                if (parentHeading != null) 'parent_heading': parentHeading,
              },
            ),
          );
        }
      }
    }
    return recovered;
  }

  double _averageSequenceConfidence(List<ParsedContentItem> items) {
    if (items.isEmpty) {
      return 0.0;
    }
    final total = items.fold<double>(0.0, (sum, item) => sum + item.confidence);
    return (total / items.length).clamp(0.0, 1.0);
  }
}

class _ResolvedHeadingContext {
  const _ResolvedHeadingContext({
    required this.id,
    required this.title,
    required this.sourceIndex,
    required this.blockIndex,
    required this.level,
    required this.strength,
    this.parentTitle,
  });

  final String id;
  final String title;
  final int sourceIndex;
  final int blockIndex;
  final int level;
  final double strength;
  final String? parentTitle;

  int get wordCount => title
      .split(RegExp(r'\s+'))
      .where((value) => value.trim().isNotEmpty)
      .length;
}

class _ResolvedHeadingOwnership {
  const _ResolvedHeadingOwnership({required this.context, required this.score});

  final _ResolvedHeadingContext context;
  final double score;
}

class _ContextGrouper {
  const _ContextGrouper();

  _GroupingResult group({
    required List<ParsedContentItem> items,
    required List<_NormalizedLine> lines,
  }) {
    final updated = items.toList(growable: true);
    final groups = <TopicGroup>[];

    for (final heading in items.where(
      (item) =>
          item.type == ParsedContentType.groupedHeading && item.groupId != null,
    )) {
      final memberIds = items
          .where(
            (item) => item.groupId == heading.groupId && item.id != heading.id,
          )
          .map((item) => item.id)
          .toList(growable: false);
      if (memberIds.isEmpty) {
        continue;
      }
      groups.add(
        TopicGroup(
          id: heading.groupId!,
          title: heading.title,
          itemIds: memberIds,
          keywords: _keywordsFor(
            heading.title,
            items
                .where((item) => memberIds.contains(item.id))
                .toList(growable: false),
          ),
          confidence: _averageConfidence(
            items
                .where((item) => memberIds.contains(item.id))
                .toList(growable: false),
          ),
          metadata: <String, Object?>{
            ...heading.metadata,
            'heading': heading.title,
          },
        ),
      );
    }

    final blockMap = <int, List<ParsedContentItem>>{};
    for (final item in updated.where((item) => item.groupId == null)) {
      final blockId = (item.metadata['block_id'] as num?)?.toInt() ?? 0;
      blockMap.putIfAbsent(blockId, () => <ParsedContentItem>[]).add(item);
    }

    for (final entry in blockMap.entries) {
      final blockItems = entry.value
          .where((item) => item.type != ParsedContentType.unknown)
          .toList(growable: false);
      if (!_shouldCreateDerivedBlockGroup(blockItems)) {
        continue;
      }
      final groupId = 'block-${entry.key}';
      final sharedHeading = blockItems
          .map((item) => (item.metadata['heading'] as String?)?.trim() ?? '')
          .where((value) => value.isNotEmpty)
          .toSet();
      final sharedParentHeading = blockItems
          .map(
            (item) =>
                (item.metadata['parent_heading'] as String?)?.trim() ?? '',
          )
          .where((value) => value.isNotEmpty)
          .toSet();
      groups.add(
        TopicGroup(
          id: groupId,
          title: _groupTitle(blockItems),
          itemIds: blockItems.map((item) => item.id).toList(growable: false),
          keywords: _keywordsFor(_groupTitle(blockItems), blockItems),
          confidence: _averageConfidence(blockItems),
          metadata: <String, Object?>{
            'derived': true,
            'block_id': entry.key,
            if (sharedHeading.length == 1) 'heading': sharedHeading.first,
            if (sharedParentHeading.length == 1)
              'parent_heading': sharedParentHeading.first,
          },
        ),
      );
      for (var index = 0; index < updated.length; index++) {
        if (blockItems.any((item) => item.id == updated[index].id)) {
          updated[index] = updated[index].copyWith(groupId: groupId);
        }
      }
    }

    return _GroupingResult(
      items: updated,
      groups: groups..sort((left, right) => left.title.compareTo(right.title)),
    );
  }

  bool _shouldCreateDerivedBlockGroup(List<ParsedContentItem> items) {
    if (items.length < 2) {
      return false;
    }
    final sharedHeading = items
        .map((item) => (item.metadata['heading'] as String?)?.trim() ?? '')
        .where((value) => value.isNotEmpty)
        .toSet();
    if (sharedHeading.length == 1 && items.length >= 2) {
      return true;
    }
    final structuredCount = items
        .where(
          (item) =>
              item.isStructuredDefinition ||
              item.type == ParsedContentType.questionAnswer ||
              item.type == ParsedContentType.exampleBased,
        )
        .length;
    final listCount = items
        .where(
          (item) =>
              item.type == ParsedContentType.groupedItem ||
              item.type == ParsedContentType.enumerationItem,
        )
        .length;
    if (structuredCount >= 2 || listCount >= 2) {
      return true;
    }
    final keywordHits = <String, int>{};
    for (final item in items) {
      for (final token
          in item.displayTitle
              .toLowerCase()
              .split(RegExp(r'[^a-z0-9]+'))
              .where((token) => token.length >= 4)) {
        keywordHits[token] = (keywordHits[token] ?? 0) + 1;
      }
    }
    return keywordHits.values.any((count) => count >= 2) && items.length >= 3;
  }

  List<String> _keywordsFor(String title, List<ParsedContentItem> items) {
    final keywords = <String>{};
    for (final token
        in title
            .toLowerCase()
            .split(RegExp(r'[^a-z0-9]+'))
            .where((token) => token.length >= 4)) {
      keywords.add(token);
    }
    for (final item in items) {
      for (final token
          in '${item.title} ${item.content}'
              .toLowerCase()
              .split(RegExp(r'[^a-z0-9]+'))
              .where((token) => token.length >= 4)
              .take(4)) {
        keywords.add(token);
      }
    }
    return keywords.take(10).toList(growable: false);
  }

  double _averageConfidence(List<ParsedContentItem> items) {
    if (items.isEmpty) {
      return 0.0;
    }
    final total = items.fold<double>(0, (sum, item) => sum + item.confidence);
    return total / items.length;
  }

  String _groupTitle(List<ParsedContentItem> items) {
    final metadataHeading = items
        .map(
          (item) =>
              (item.metadata['heading'] as String?)?.trim() ??
              (item.metadata['heading_title'] as String?)?.trim() ??
              '',
        )
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    if (metadataHeading.isNotEmpty) {
      return metadataHeading;
    }
    final firstHeading = items.firstWhereOrNull(
      (item) => item.type == ParsedContentType.groupedHeading,
    );
    if (firstHeading != null) {
      return firstHeading.title;
    }
    final tokens = <String, int>{};
    for (final item in items) {
      for (final token
          in item.displayTitle
              .toLowerCase()
              .split(RegExp(r'[^a-z0-9]+'))
              .where((token) => token.length >= 4)) {
        tokens[token] = (tokens[token] ?? 0) + 1;
      }
    }
    if (tokens.isEmpty) {
      return 'Related Concepts';
    }
    final sorted = tokens.entries.toList()
      ..sort((left, right) => right.value.compareTo(left.value));
    final best = sorted.first.key;
    return '${best[0].toUpperCase()}${best.substring(1)}';
  }
}

class _PhraseVariationLayer {
  const _PhraseVariationLayer();

  static const Map<String, String> _safeMappings = {
    'refers to': 'means',
    'is defined as': 'is',
    'the process of': 'the act of',
    'consists of': 'is made up of',
    'can be described as': 'is',
  };

  String apply(
    String text,
    double confidence,
    String seed, {
    required bool enabled,
  }) {
    if (!enabled || confidence < 0.82) {
      return text;
    }
    final orderedKeys = _safeMappings.keys.toList(growable: false);
    if (orderedKeys.isEmpty) {
      return text;
    }
    final offset = _seed(seed) % orderedKeys.length;
    for (var index = 0; index < orderedKeys.length; index++) {
      final key = orderedKeys[(offset + index) % orderedKeys.length];
      final expression = RegExp(key, caseSensitive: false);
      if (!expression.hasMatch(text)) {
        continue;
      }
      return text.replaceFirst(expression, _safeMappings[key]!);
    }
    return text;
  }

  int _seed(String value) {
    var hash = 5381;
    for (final unit in value.codeUnits) {
      hash = ((hash << 5) + hash) ^ unit;
    }
    return hash.abs();
  }
}

class _FalseVariant {
  const _FalseVariant({
    required this.statement,
    required this.transformation,
    this.subjectSafe = true,
  });

  final String statement;
  final String transformation;
  final bool subjectSafe;
}

class _FalseStatementAssessment {
  const _FalseStatementAssessment({
    required this.isValid,
    required this.qualityScore,
    required this.overlapScore,
    required this.changedTokenCount,
    required this.isNatural,
    required this.isAmbiguous,
    required this.subjectSafe,
    required this.rejectionReason,
  });

  final bool isValid;
  final double qualityScore;
  final double overlapScore;
  final int changedTokenCount;
  final bool isNatural;
  final bool isAmbiguous;
  final bool subjectSafe;
  final String rejectionReason;
}

class _DistractorBuilder {
  _DistractorBuilder({
    required List<ParsedContentItem> items,
    required String fingerprint,
  }) : _items = items,
       _fingerprint = fingerprint;

  final List<ParsedContentItem> _items;
  final String _fingerprint;

  List<String> buildTermOptions({
    required String answer,
    required ParsedContentItem source,
    required TopicGroup? group,
    required String difficulty,
    bool includeFallback = false,
  }) {
    return _finalize(
      answer: answer,
      values: _preferredValues(
        source: source,
        group: group,
        selector: _termOptionValue,
        sameCategoryOnly: difficulty == 'hard',
        includeFallback: includeFallback,
      ),
      seed: '${source.id}:term:$difficulty',
    );
  }

  List<String> buildDefinitionOptions({
    required String answer,
    required ParsedContentItem source,
    required TopicGroup? group,
    required String difficulty,
  }) {
    return _finalize(
      answer: answer,
      values: _collect(
        source: source,
        group: group,
        selector: (item) =>
            ((item.metadata['definition'] as String?) ?? item.content).trim(),
        sameCategoryOnly: difficulty == 'hard',
      ),
      seed: '${source.id}:definition:$difficulty',
    );
  }

  List<String> buildGroupMemberOptions({
    required String answer,
    required ParsedContentItem source,
    required TopicGroup? group,
    required String difficulty,
  }) {
    final sameGroup = _items
        .where(
          (item) =>
              item.groupId == group?.id &&
              item.id != source.id &&
              item.confidence >= 0.62,
        )
        .map(_groupMemberText)
        .where((value) => value.trim().isNotEmpty)
        .toList(growable: false);
    if (sameGroup.length < 3) {
      return const [];
    }
    return _finalize(
      answer: answer,
      values: sameGroup,
      seed: '${source.id}:member:$difficulty',
    );
  }

  String _groupMemberText(ParsedContentItem item) {
    if (item.type == ParsedContentType.groupedItem ||
        item.type == ParsedContentType.enumerationItem) {
      final content = item.displayContent.trim();
      if (content.isNotEmpty) {
        return content;
      }
    }
    if (item.isStructuredDefinition) {
      final term = ((item.metadata['term'] as String?) ?? item.title).trim();
      if (term.isNotEmpty) {
        return term;
      }
    }
    return item.displayTitle.trim();
  }

  String _termOptionValue(ParsedContentItem item) {
    final explicit =
        ((item.metadata['term'] as String?) ??
                (item.metadata['primary_term'] as String?) ??
                (item.metadata['concept'] as String?))
            ?.trim() ??
        '';
    if (explicit.isNotEmpty) {
      return explicit;
    }
    if (item.isStructuredDefinition ||
        item.type == ParsedContentType.factualStatement ||
        item.type == ParsedContentType.compareContrast ||
        item.type == ParsedContentType.exampleBased) {
      final title = item.displayTitle.trim();
      if (title.isNotEmpty && title != item.type.label) {
        return title;
      }
    }
    return '';
  }

  List<String> buildStatementOptions({
    required String answer,
    required ParsedContentItem source,
    required TopicGroup? group,
    required String difficulty,
  }) {
    return _finalize(
      answer: answer,
      values: _collect(
        source: source,
        group: group,
        selector: (item) => item.displayContent,
        sameCategoryOnly: difficulty == 'hard',
      ),
      seed: '${source.id}:statement:$difficulty',
    );
  }

  List<String> buildExampleOptions({
    required String answer,
    required ParsedContentItem source,
    required TopicGroup? group,
    required String difficulty,
  }) {
    return _finalize(
      answer: answer,
      values: _collect(
        source: source,
        group: group,
        selector: (item) =>
            ((item.metadata['example'] as String?) ?? item.content).trim(),
        sameCategoryOnly: false,
      ),
      seed: '${source.id}:example:$difficulty',
    );
  }

  List<String> buildConceptOptions({
    required String answer,
    required ParsedContentItem source,
    required TopicGroup? group,
    required String difficulty,
    bool includeFallback = false,
  }) {
    return _finalize(
      answer: answer,
      values: _preferredValues(
        source: source,
        group: group,
        selector: _conceptOptionValue,
        sameCategoryOnly: difficulty == 'hard',
        includeFallback: includeFallback,
      ),
      seed: '${source.id}:concept:$difficulty',
    );
  }

  String _conceptOptionValue(ParsedContentItem item) {
    final explicit =
        ((item.metadata['concept'] as String?) ??
                (item.metadata['term'] as String?) ??
                (item.metadata['primary_term'] as String?))
            ?.trim() ??
        '';
    if (explicit.isNotEmpty) {
      return explicit;
    }
    if (item.type == ParsedContentType.exampleBased ||
        item.isStructuredDefinition) {
      final title = item.displayTitle.trim();
      if (title.isNotEmpty && title != item.type.label) {
        return title;
      }
    }
    return '';
  }

  _FalseVariant? safeFalseDefinitionVariant({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    if (_isExactSubjectSource(source)) {
      return null;
    }
    final sourceDefinition =
        ((source.metadata['definition'] as String?) ?? source.content).trim();
    var definitions = _collect(
      source: source,
      group: group,
      selector: (item) =>
          ((item.metadata['definition'] as String?) ?? item.content).trim(),
      sameCategoryOnly: true,
    );
    if (definitions.isEmpty) {
      definitions = _collectFallback(
        source: source,
        selector: (item) =>
            ((item.metadata['definition'] as String?) ?? item.content).trim(),
        requireSameParsedType: true,
      );
    }
    for (final definition in definitions) {
      final candidate = definition.trim();
      if (candidate.isEmpty) {
        continue;
      }
      if (_isTooSimilar(sourceDefinition, candidate)) {
        continue;
      }
      if (candidate.split(RegExp(r'\s+')).length < 2) {
        continue;
      }
      return _FalseVariant(
        statement: candidate,
        transformation: 'definition_swap',
      );
    }
    return null;
  }

  String? safeFalseDefinition({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) => safeFalseDefinitionVariant(source: source, group: group)?.statement;

  _FalseVariant? safeFalseStatementVariant({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    final sourceStatement = source.displayContent.trim();
    if (sourceStatement.length < 12) {
      return null;
    }

    final relationshipKind =
        ((source.metadata['relationship_kind'] as String?) ?? 'general_fact')
            .trim();
    var sourceTerm =
        ((source.metadata['primary_term'] as String?) ?? source.title).trim();
    if (sourceTerm.isEmpty || sourceTerm.split(RegExp(r'\s+')).length > 8) {
      final inferredSubject = RegExp(
        r'^(.{2,80}?)\s+(?:is|are|has|have|includes|contains|consists of|causes|affects|results in|leads to|is used for|is responsible for|functions as|serves as|helps|allows|prevents|improves)\b',
        caseSensitive: false,
      ).firstMatch(sourceStatement);
      final inferred = (inferredSubject?.group(1) ?? '').trim();
      if (inferred.isNotEmpty) {
        sourceTerm = inferred;
      }
    }
    if (sourceTerm.isEmpty) {
      sourceTerm = sourceStatement.split(RegExp(r'\s+')).firstOrNull() ?? '';
    }
    final sourceIsSubjectSensitive = _isExactSubjectSource(source);

    if (relationshipKind == 'compare_contrast') {
      final left = ((source.metadata['left'] as String?) ?? '').trim();
      final right = ((source.metadata['right'] as String?) ?? '').trim();
      var replacements = _collect(
        source: source,
        group: group,
        selector: (item) =>
            ((item.metadata['term'] as String?) ?? item.title).trim(),
        sameCategoryOnly: false,
      );
      if (replacements.isEmpty) {
        replacements = _collectFallback(
          source: source,
          selector: (item) =>
              ((item.metadata['term'] as String?) ?? item.title).trim(),
        );
      }
      for (final replacement in replacements) {
        if (replacement.trim().isEmpty) {
          continue;
        }
        if (left.isNotEmpty &&
            replacement.toLowerCase() != left.toLowerCase() &&
            replacement.toLowerCase() != right.toLowerCase()) {
          final swappedRight = _replaceWholeWord(
            sourceStatement,
            right,
            replacement,
          );
          if (swappedRight != null &&
              !_isTooSimilar(sourceStatement, swappedRight)) {
            return _FalseVariant(
              statement: swappedRight,
              transformation: 'compare_term_swap',
              subjectSafe: !sourceIsSubjectSensitive,
            );
          }
        }
      }
    }

    if (!sourceIsSubjectSensitive) {
      final numericShift = _numericShiftStatement(sourceStatement);
      if (numericShift != null &&
          !_isTooSimilar(sourceStatement, numericShift)) {
        return _FalseVariant(
          statement: numericShift,
          transformation: 'numeric_detail_shift',
        );
      }
    }

    var replacements = _collect(
      source: source,
      group: group,
      selector: (item) =>
          ((item.metadata['term'] as String?) ??
                  item.title.split(RegExp(r'\s+')).firstOrNull() ??
                  item.title)
              .trim(),
      sameCategoryOnly: false,
    );
    if (replacements.isEmpty) {
      replacements = _collectFallback(
        source: source,
        selector: (item) =>
            ((item.metadata['term'] as String?) ??
                    item.title.split(RegExp(r'\s+')).firstOrNull() ??
                    item.title)
                .trim(),
      );
    }
    if (sourceTerm.isNotEmpty) {
      for (final replacement in replacements) {
        final swapped = _replaceWholeWord(
          sourceStatement,
          sourceTerm,
          replacement,
        );
        if (swapped == null) {
          continue;
        }
        if (_isTooSimilar(sourceStatement, swapped)) {
          continue;
        }
        return _FalseVariant(
          statement: swapped,
          transformation: relationshipKind == 'cause_effect'
              ? 'cause_effect_subject_swap'
              : relationshipKind == 'function_purpose'
              ? 'function_purpose_subject_swap'
              : 'statement_subject_swap',
          subjectSafe: !sourceIsSubjectSensitive,
        );
      }
    }

    var siblingStatements = _collect(
      source: source,
      group: group,
      selector: (item) => item.displayContent.trim(),
      sameCategoryOnly: true,
    );
    if (siblingStatements.isEmpty) {
      siblingStatements = _collectFallback(
        source: source,
        selector: (item) => item.displayContent.trim(),
        requireSameParsedType: true,
      );
    }
    for (final sibling in siblingStatements) {
      if (sibling.trim().isEmpty || _isTooSimilar(sourceStatement, sibling)) {
        continue;
      }
      if (sourceTerm.isEmpty) {
        continue;
      }
      final siblingTermMatch = RegExp(
        r'^(.{2,80}?)\s+(?:is|are|has|have|includes|contains|consists of|causes|affects|results in|leads to|is used for|is responsible for|functions as|serves as|helps|allows|prevents|improves)\b',
        caseSensitive: false,
      ).firstMatch(sibling);
      final siblingTerm = (siblingTermMatch?.group(1) ?? '').trim();
      final grafted = siblingTerm.isEmpty
          ? null
          : _replaceWholeWord(sibling, siblingTerm, sourceTerm);
      final candidate = (grafted ?? sibling).trim();
      if (candidate.isEmpty || _isTooSimilar(sourceStatement, candidate)) {
        continue;
      }
      return _FalseVariant(
        statement: candidate,
        transformation: 'predicate_swap',
        subjectSafe: !sourceIsSubjectSensitive,
      );
    }

    return null;
  }

  String? safeFalseStatement({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) => safeFalseStatementVariant(source: source, group: group)?.statement;

  _FalseVariant? safeFalseConceptVariant({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    final sourceConcept =
        ((source.metadata['concept'] as String?) ?? source.title).trim();
    var concepts = _collect(
      source: source,
      group: group,
      selector: (item) =>
          ((item.metadata['concept'] as String?) ?? item.title).trim(),
      sameCategoryOnly: false,
    );
    if (concepts.isEmpty) {
      concepts = _collectFallback(
        source: source,
        selector: (item) =>
            ((item.metadata['concept'] as String?) ?? item.title).trim(),
      );
    }
    for (final concept in concepts) {
      final candidate = concept.trim();
      if (candidate.isEmpty) {
        continue;
      }
      if (_isTooSimilar(sourceConcept, candidate)) {
        continue;
      }
      return _FalseVariant(
        statement: candidate,
        transformation: 'concept_swap',
      );
    }
    return null;
  }

  String? safeFalseConcept({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) => safeFalseConceptVariant(source: source, group: group)?.statement;

  _FalseVariant? safeFalseGroupTitleVariant({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    final sourceGroupId = group?.id ?? source.groupId;
    final sourceHeading =
        ((group?.title ?? source.metadata['heading']) as String?)?.trim() ?? '';
    final candidates = _items
        .where((item) => item.groupId != null && item.groupId != sourceGroupId)
        .map((item) => (item.metadata['heading'] as String?)?.trim() ?? '')
        .where((value) => value.isNotEmpty)
        .where((value) => value.toLowerCase() != sourceHeading.toLowerCase())
        .toSet()
        .toList(growable: false);
    for (final title in candidates) {
      final candidate = title.trim();
      if (candidate.isEmpty) {
        continue;
      }
      return _FalseVariant(
        statement: candidate,
        transformation: 'group_membership_swap',
      );
    }
    return null;
  }

  String? safeFalseGroupTitle({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) => safeFalseGroupTitleVariant(source: source, group: group)?.statement;

  String? _replaceWholeWord(String input, String from, String to) {
    final source = from.trim();
    final replacement = to.trim();
    if (source.isEmpty || replacement.isEmpty) {
      return null;
    }
    if (source.toLowerCase() == replacement.toLowerCase()) {
      return null;
    }
    final expression = RegExp(
      '\\b${RegExp.escape(source)}\\b',
      caseSensitive: false,
    );
    if (!expression.hasMatch(input)) {
      return null;
    }
    final result = input.replaceFirst(expression, replacement).trim();
    if (result.isEmpty || result.toLowerCase() == input.trim().toLowerCase()) {
      return null;
    }
    return result;
  }

  String? _numericShiftStatement(String statement) {
    final normalized = statement.trim();
    if (normalized.isEmpty || _looksLikeCanonicalFormulaShape(normalized)) {
      return null;
    }
    final numberPattern = RegExp(r'\\b\\d+(?:\\.\\d+)?\\b');
    final match = numberPattern.firstMatch(normalized);
    if (match == null) {
      return null;
    }
    final rawNumber = match.group(0) ?? '';
    final parsed = double.tryParse(rawNumber);
    if (parsed == null) {
      return null;
    }
    final shifted = parsed >= 0 ? parsed + 1 : parsed - 1;
    final replacement = rawNumber.contains('.')
        ? shifted.toStringAsFixed(1)
        : shifted.toInt().toString();
    final changed = normalized.replaceFirst(numberPattern, replacement).trim();
    if (changed.isEmpty || changed.toLowerCase() == normalized.toLowerCase()) {
      return null;
    }
    return changed;
  }

  List<String> _preferredValues({
    required ParsedContentItem source,
    required TopicGroup? group,
    required String Function(ParsedContentItem item) selector,
    required bool sameCategoryOnly,
    bool includeFallback = false,
  }) {
    final preferred = _collect(
      source: source,
      group: group,
      selector: selector,
      sameCategoryOnly: sameCategoryOnly,
    );
    if (!includeFallback || preferred.length >= 3) {
      return preferred;
    }
    return <String>[
      ...preferred,
      ..._collectFallback(source: source, selector: selector),
    ];
  }

  List<String> _collect({
    required ParsedContentItem source,
    required TopicGroup? group,
    required String Function(ParsedContentItem item) selector,
    required bool sameCategoryOnly,
  }) {
    final candidates =
        _items
            .where(
              (item) => _isDistractorCompatible(
                source: source,
                candidate: item,
                group: group,
                sameCategoryOnly: sameCategoryOnly,
              ),
            )
            .map(
              (item) => (
                item: item,
                score: _relevanceScore(
                  source: source,
                  candidate: item,
                  group: group,
                ),
              ),
            )
            .where((entry) => entry.score >= (group == null ? 4 : 5))
            .toList(growable: false)
          ..sort((left, right) {
            final byScore = right.score.compareTo(left.score);
            if (byScore != 0) {
              return byScore;
            }
            final distanceLeft = (left.item.sourceIndex - source.sourceIndex)
                .abs();
            final distanceRight = (right.item.sourceIndex - source.sourceIndex)
                .abs();
            return distanceLeft.compareTo(distanceRight);
          });
    final values = <String>[];
    final seen = <String>{};
    for (final entry in candidates) {
      final value = selector(entry.item).trim();
      if (value.isEmpty) {
        continue;
      }
      final key = value.toLowerCase();
      if (seen.add(key)) {
        values.add(value);
      }
    }
    return values;
  }

  List<String> _collectFallback({
    required ParsedContentItem source,
    required String Function(ParsedContentItem item) selector,
    bool requireSameParsedType = false,
    String? relationshipKind,
  }) {
    final sourceRecordType = '${source.metadata['record_type'] ?? ''}'.trim();
    final sourceDomain = '${source.metadata['subject_domain'] ?? ''}'.trim();
    final values = <String>[];
    final seen = <String>{};

    final ranked =
        _items
            .where((candidate) {
              if (candidate.id == source.id || candidate.confidence < 0.62) {
                return false;
              }
              if (requireSameParsedType && candidate.type != source.type) {
                return false;
              }
              final candidateRecordType =
                  '${candidate.metadata['record_type'] ?? ''}'.trim();
              if (sourceRecordType.isNotEmpty &&
                  candidateRecordType.isNotEmpty &&
                  sourceRecordType != candidateRecordType) {
                return false;
              }
              final candidateDomain =
                  '${candidate.metadata['subject_domain'] ?? ''}'.trim();
              if (sourceDomain.isNotEmpty &&
                  sourceDomain != 'general' &&
                  candidateDomain.isNotEmpty &&
                  candidateDomain != sourceDomain) {
                return false;
              }
              if (relationshipKind != null && relationshipKind.isNotEmpty) {
                final candidateRelationship =
                    '${candidate.metadata['relationship_kind'] ?? ''}'.trim();
                if (candidateRelationship.isNotEmpty &&
                    candidateRelationship != relationshipKind) {
                  return false;
                }
              }
              return true;
            })
            .toList(growable: false)
          ..sort((left, right) {
            final distanceLeft = (left.sourceIndex - source.sourceIndex).abs();
            final distanceRight = (right.sourceIndex - source.sourceIndex)
                .abs();
            final byDistance = distanceLeft.compareTo(distanceRight);
            if (byDistance != 0) {
              return byDistance;
            }
            return right.confidence.compareTo(left.confidence);
          });

    for (final candidate in ranked) {
      final value = selector(candidate).trim();
      if (value.isEmpty) {
        continue;
      }
      final normalized = value.toLowerCase();
      if (!seen.add(normalized)) {
        continue;
      }
      values.add(value);
      if (values.length >= 8) {
        break;
      }
    }

    return values;
  }

  bool _isDistractorCompatible({
    required ParsedContentItem source,
    required ParsedContentItem candidate,
    required TopicGroup? group,
    required bool sameCategoryOnly,
  }) {
    if (candidate.id == source.id || candidate.confidence < 0.58) {
      return false;
    }
    if (sameCategoryOnly && candidate.type != source.type) {
      return false;
    }
    if (!_sharesTopicOrSection(
      source: source,
      candidate: candidate,
      group: group,
    )) {
      return false;
    }
    final sourceRecordType = '${source.metadata['record_type'] ?? ''}'.trim();
    final candidateRecordType = '${candidate.metadata['record_type'] ?? ''}'
        .trim();
    if (_isExactSubjectSource(source)) {
      if (sourceRecordType.isNotEmpty &&
          candidateRecordType.isNotEmpty &&
          sourceRecordType != candidateRecordType) {
        return false;
      }
      if (sourceRecordType == StructuredRecordType.formulaExplanation.id &&
          ((candidate.metadata['formula_expression'] as String?) ?? '')
              .trim()
              .isEmpty) {
        return false;
      }
      if (sourceRecordType == StructuredRecordType.variableMeaning.id &&
          candidate.metadata['variable_meaning'] != true) {
        return false;
      }
    }
    final sourceDomain = '${source.metadata['subject_domain'] ?? ''}'.trim();
    final candidateDomain = '${candidate.metadata['subject_domain'] ?? ''}'
        .trim();
    if (sourceDomain.isNotEmpty &&
        sourceDomain != 'general' &&
        candidateDomain.isNotEmpty &&
        candidateDomain != sourceDomain) {
      return false;
    }
    return true;
  }

  bool _sharesTopicOrSection({
    required ParsedContentItem source,
    required ParsedContentItem candidate,
    required TopicGroup? group,
  }) {
    if (group != null && candidate.groupId == group.id) {
      return true;
    }
    final sourceTopic = '${source.metadata['record_topic_id'] ?? ''}'.trim();
    final candidateTopic = '${candidate.metadata['record_topic_id'] ?? ''}'
        .trim();
    if (sourceTopic.isNotEmpty || candidateTopic.isNotEmpty) {
      return sourceTopic.isNotEmpty && sourceTopic == candidateTopic;
    }
    final sourceSection = '${source.metadata['record_section_id'] ?? ''}'
        .trim();
    final candidateSection = '${candidate.metadata['record_section_id'] ?? ''}'
        .trim();
    if (sourceSection.isNotEmpty || candidateSection.isNotEmpty) {
      return sourceSection.isNotEmpty && sourceSection == candidateSection;
    }
    final sourceHeading = (source.metadata['heading'] as String?)?.trim() ?? '';
    final candidateHeading =
        (candidate.metadata['heading'] as String?)?.trim() ?? '';
    if (sourceHeading.isNotEmpty || candidateHeading.isNotEmpty) {
      return sourceHeading.isNotEmpty &&
          sourceHeading.toLowerCase() == candidateHeading.toLowerCase();
    }
    final sourceBlock = (source.metadata['block_id'] as num?)?.toInt();
    final candidateBlock = (candidate.metadata['block_id'] as num?)?.toInt();
    return sourceBlock != null && sourceBlock == candidateBlock;
  }

  bool _isExactSubjectSource(ParsedContentItem item) =>
      item.metadata['exact_mode_recommended'] == true ||
      '${item.metadata['record_type'] ?? ''}' ==
          StructuredRecordType.formulaExplanation.id ||
      '${item.metadata['record_type'] ?? ''}' ==
          StructuredRecordType.variableMeaning.id;

  int _relevanceScore({
    required ParsedContentItem source,
    required ParsedContentItem candidate,
    required TopicGroup? group,
  }) {
    var score = 0;
    if (group != null && candidate.groupId == group.id) {
      score += 8;
    }
    final sourceBlock = (source.metadata['block_id'] as num?)?.toInt();
    final candidateBlock = (candidate.metadata['block_id'] as num?)?.toInt();
    if (sourceBlock != null && sourceBlock == candidateBlock) {
      score += 4;
    }
    if (candidate.type == source.type) {
      score += 3;
    }
    final sourceHeading = (source.metadata['heading'] as String?)?.trim() ?? '';
    final candidateHeading =
        (candidate.metadata['heading'] as String?)?.trim() ?? '';
    if (sourceHeading.isNotEmpty &&
        candidateHeading.isNotEmpty &&
        sourceHeading.toLowerCase() == candidateHeading.toLowerCase()) {
      score += 4;
    }
    final sourceKind =
        (source.metadata['relationship_kind'] as String?)?.trim() ?? '';
    final candidateKind =
        (candidate.metadata['relationship_kind'] as String?)?.trim() ?? '';
    if (sourceKind.isNotEmpty &&
        candidateKind.isNotEmpty &&
        sourceKind == candidateKind) {
      score += 2;
    }
    if (candidate.isStructuredDefinition == source.isStructuredDefinition) {
      score += 1;
    }
    final distance = (candidate.sourceIndex - source.sourceIndex).abs();
    if (distance <= 3) {
      score += 3;
    } else if (distance <= 6) {
      score += 1;
    }
    final sharedTokens = _itemTokens(
      source,
    ).intersection(_itemTokens(candidate));
    score += math.min(3, sharedTokens.length);
    if (candidate.confidence >= 0.76) {
      score += 1;
    }
    return score;
  }

  Set<String> _itemTokens(ParsedContentItem item) {
    return '${item.title} ${item.content} ${item.metadata['heading'] ?? ''}'
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((value) => value.trim())
        .where((value) => value.length >= 4)
        .where((value) => !_stopTokens.contains(value))
        .toSet();
  }

  static const Set<String> _stopTokens = {
    'about',
    'after',
    'again',
    'also',
    'because',
    'being',
    'between',
    'could',
    'does',
    'from',
    'into',
    'that',
    'their',
    'there',
    'these',
    'those',
    'under',
    'what',
    'when',
    'which',
    'with',
    'your',
  };

  List<String> _finalize({
    required String answer,
    required List<String> values,
    required String seed,
  }) {
    final cleaned = <String>[];
    final seen = <String>{answer.trim().toLowerCase()};
    for (final value in values) {
      final normalized = value.trim();
      if (normalized.isEmpty) {
        continue;
      }
      final lower = normalized.toLowerCase();
      if (seen.contains(lower) || _isTooSimilar(answer, normalized)) {
        continue;
      }
      seen.add(lower);
      cleaned.add(normalized);
      if (cleaned.length >= 3) {
        break;
      }
    }
    if (cleaned.length < 3) {
      return const [];
    }
    final options = [answer, ...cleaned.take(3)];
    return _shuffleSeeded(options, seed);
  }

  List<String> _shuffleSeeded(List<String> values, String seed) {
    final shuffled = List<String>.of(values);
    final random = math.Random(_seed(seed));
    for (var index = shuffled.length - 1; index > 0; index--) {
      final swapIndex = random.nextInt(index + 1);
      final current = shuffled[index];
      shuffled[index] = shuffled[swapIndex];
      shuffled[swapIndex] = current;
    }
    return shuffled;
  }

  bool _isTooSimilar(String answer, String candidate) {
    final a = answer.toLowerCase();
    final b = candidate.toLowerCase();
    if (a == b || a.contains(b) || b.contains(a)) {
      return true;
    }
    final minLength = math.min(a.length, b.length);
    var prefix = 0;
    for (var index = 0; index < minLength; index++) {
      if (a[index] != b[index]) {
        break;
      }
      prefix++;
    }
    return prefix >= math.min(4, minLength);
  }

  int _seed(String value) {
    var hash = 17;
    for (final unit in '$_fingerprint:$value'.codeUnits) {
      hash = ((hash * 31) + unit) & 0x7fffffff;
    }
    return hash;
  }
}

class _QuizValidator {
  const _QuizValidator();

  SmartQuizValidationResult validate(
    SmartQuizCandidate candidate, {
    required List<SmartQuizCandidate> existing,
    required _EngineProfile profile,
  }) {
    final errors = <String>[];
    final quizType = QuizTypeX.fromId(candidate.questionTypeId);
    final visibleOptions = candidate.options
        .map((option) => option.trim())
        .where((option) => option.isNotEmpty)
        .toList(growable: false);
    final generationSafety = _safeNumericValue(
      candidate.traceability.metadata['generation_safety_score'],
      fallback: candidate.traceability.confidenceScore,
    );
    final traceabilityScore = _safeNumericValue(
      candidate.traceability.metadata['source_traceability_score'],
      fallback: candidate.traceability.confidenceScore,
    );
    final structuralScore = _safeNumericValue(
      candidate.traceability.metadata['structural_relationship_score'],
      fallback: traceabilityScore,
    );
    final definitionEvidenceScore = _safeNumericValue(
      candidate.traceability.metadata['definition_evidence_score'],
      fallback: structuralScore,
    );
    final topicIntegrityScore = _safeNumericValue(
      candidate.traceability.metadata['topic_integrity_score'],
      fallback: 0.0,
    );
    final isFlashcard = quizType == QuizType.flashcard;
    final isMultipleResponse = quizType == QuizType.multipleResponse;
    if (candidate.question.trim().isEmpty) {
      errors.add('Quiz item has an empty question.');
    }
    switch (quizType) {
      case QuizType.multipleChoice:
      case QuizType.identification:
        if (visibleOptions.length != 4) {
          errors.add(
            'Single-answer quiz items must contain exactly 4 options.',
          );
        }
      case QuizType.multipleResponse:
        if (visibleOptions.length != 4) {
          errors.add(
            'Multiple response items must contain exactly 4 visible options.',
          );
        }
      case QuizType.trueFalse:
        final normalized = visibleOptions
            .map((option) => option.toLowerCase())
            .toSet();
        if (visibleOptions.length != 2 ||
            !normalized.contains('true') ||
            !normalized.contains('false')) {
          errors.add('True/False items must contain only True and False.');
        }
      case QuizType.matching:
        if (visibleOptions.length < 3) {
          errors.add('Matching items must contain at least 3 match targets.');
        }
      case QuizType.fillInTheBlanks:
      case QuizType.evaluation:
      case QuizType.flashcard:
      case null:
        break;
    }
    if (quizType != QuizType.flashcard &&
        quizType != QuizType.fillInTheBlanks &&
        quizType != QuizType.evaluation &&
        visibleOptions.toSet().length != visibleOptions.length) {
      errors.add('Quiz item contains duplicate choices.');
    }
    if (candidate.correctIndex < 0 ||
        candidate.correctIndex >= candidate.options.length) {
      errors.add('Quiz item points to an invalid answer index.');
    }
    if (candidate.traceability.sourceRaw.trim().isEmpty ||
        candidate.traceability.parsedItemId.trim().isEmpty) {
      errors.add('Quiz item is missing source traceability.');
    }
    final sourceTraceParser =
        (candidate.traceability.metadata['record_source_trace_parser']
                as String?)
            ?.trim() ??
        '';
    if (sourceTraceParser.isEmpty) {
      errors.add('Quiz item is missing validated record trace metadata.');
    }
    if (traceabilityScore < 0.58) {
      errors.add('Quiz item is missing strong source traceability.');
    }
    if (topicIntegrityScore > 0.0 && topicIntegrityScore < 0.54) {
      errors.add('Quiz item does not preserve a stable topic boundary.');
    }
    final supportedTypeIds = _supportedTypeIdsFromTrace(candidate);
    if (supportedTypeIds != null &&
        !supportedTypeIds.contains(candidate.questionTypeId)) {
      errors.add('Quiz item uses a quiz type unsupported by its record.');
    }
    final recordTypeId = _candidateRecordTypeId(candidate);
    if ((recordTypeId == StructuredRecordType.termDefinition.id ||
            recordTypeId == StructuredRecordType.conceptExplanation.id ||
            recordTypeId == StructuredRecordType.functionPurpose.id ||
            recordTypeId == StructuredRecordType.acronymMeaning.id) &&
        definitionEvidenceScore < 0.68) {
      errors.add(
        'Definition-style quiz items require stronger structural evidence.',
      );
    }
    if (!profile.exactMode && candidate.traceability.confidenceScore < 0.3) {
      errors.add('Quiz item was generated from low-confidence source text.');
    }
    if ((quizType == QuizType.multipleChoice ||
            quizType == QuizType.matching ||
            quizType == QuizType.multipleResponse) &&
        (candidate.traceability.confidenceScore < 0.56 ||
            generationSafety < 0.62 ||
            traceabilityScore < 0.66 ||
            structuralScore < 0.62)) {
      errors.add('Complex quiz items require clearer source text.');
    }
    if (quizType == QuizType.identification &&
        (candidate.traceability.confidenceScore < 0.5 ||
            generationSafety < 0.58 ||
            definitionEvidenceScore < 0.62)) {
      errors.add('Identification items require clearer source text.');
    }
    if (quizType == QuizType.evaluation &&
        candidate.traceability.confidenceScore < 0.68) {
      errors.add('This quiz type needs higher-confidence source content.');
    }
    if (quizType == QuizType.trueFalse &&
        candidate.traceability.confidenceScore < 0.46) {
      errors.add('This quiz type needs higher-confidence source content.');
    }
    if (quizType == QuizType.trueFalse) {
      final answerLabel =
          (candidate.correctIndex >= 0 &&
              candidate.correctIndex < candidate.options.length)
          ? candidate.options[candidate.correctIndex].trim().toLowerCase()
          : '';
      final polarity = '${candidate.metadata['true_false_polarity'] ?? ''}'
          .trim()
          .toLowerCase();
      final statement = _trueFalseStatementText(candidate.question);
      if (statement.length < 10) {
        errors.add('True/False statements must be clear and complete.');
      }
      if (polarity == 'true' && answerLabel != 'true') {
        errors.add('True/False item is mislabeled for a true statement.');
      }
      if (polarity == 'false' && answerLabel != 'false') {
        errors.add('True/False item is mislabeled for a false statement.');
      }
      if (answerLabel == 'false') {
        final transformation =
            '${candidate.metadata['false_transformation'] ?? ''}'.trim();
        final falseQualityScore = _safeNumericValue(
          candidate.metadata['false_quality_score'],
        );
        final falseOverlapScore = _safeNumericValue(
          candidate.metadata['false_source_overlap_score'],
        );
        final changedTokenCount =
            (candidate.metadata['false_changed_token_count'] as num?)
                ?.toInt() ??
            0;
        final falseNatural = candidate.metadata['false_natural'] == true;
        final falseAmbiguous = candidate.metadata['false_ambiguous'] == true;
        final falseSubjectSafe =
            candidate.metadata['false_subject_safe'] != false;

        if (transformation.isEmpty) {
          errors.add(
            'False True/False items must use a recorded safe transformation.',
          );
        }
        if (falseQualityScore < 0.58) {
          errors.add('False True/False statement quality is too weak.');
        }
        if (falseOverlapScore < 0.34) {
          errors.add(
            'False True/False statement drifted away from source topic.',
          );
        }
        if (changedTokenCount < 1) {
          errors.add(
            'False True/False statement does not differ from the source.',
          );
        }
        if (!falseNatural) {
          errors.add('False True/False statement is unnatural.');
        }
        if (falseAmbiguous) {
          errors.add('False True/False statement is ambiguous.');
        }
        if (!falseSubjectSafe) {
          errors.add(
            'False True/False statement is unsafe for subject precision.',
          );
        }
      }
    }
    if (candidate.question.contains('null')) {
      errors.add('Quiz item contains malformed generated text.');
    }
    if (candidate.metadata['strategy'] == 'exact_recall_fallback') {
      errors.add('Unsafe raw-token fallback is not allowed.');
    }
    if (visibleOptions.any(
      (option) =>
          option.toLowerCase() == 'concept' ||
          option.toLowerCase() == 'meaning' ||
          option.toLowerCase() == 'detail' ||
          option.toLowerCase() == 'example' ||
          option.toLowerCase().contains('null'),
    )) {
      errors.add('Quiz item contains malformed or generic choices.');
    }
    if (isMultipleResponse) {
      final raw = candidate.answerPayload['correct_indices'];
      final indices = raw is List
          ? raw
                .map(
                  (value) =>
                      value is num ? value.toInt() : int.tryParse('$value'),
                )
                .whereType<int>()
                .where(
                  (value) => value >= 0 && value < candidate.options.length,
                )
                .toSet()
                .toList(growable: false)
          : const <int>[];
      if (indices.length < 2) {
        errors.add(
          'Multiple response items must store more than one correct answer.',
        );
      }
    }
    if (quizType == QuizType.fillInTheBlanks) {
      final raw = candidate.answerPayload['acceptable_answers'];
      final answers = raw is List
          ? raw
                .map((value) => '$value'.trim())
                .where((value) => value.isNotEmpty)
                .toList(growable: false)
          : const <String>[];
      final blankSource =
          (candidate.answerPayload['blank_source'] as String?)?.trim() ?? '';
      if (answers.isEmpty) {
        errors.add(
          'Fill in the blank items must store typed acceptable answers.',
        );
      }
      if (blankSource.isEmpty || !blankSource.contains('_____')) {
        errors.add(
          'Fill in the blank items must include a clear blank in the source prompt.',
        );
      }
    }
    if (quizType == QuizType.evaluation) {
      final reference =
          (candidate.answerPayload['reference_answer'] as String?)?.trim() ??
          '';
      if (reference.isEmpty) {
        errors.add('Evaluation items must store a reference answer.');
      }
    }
    if (isFlashcard) {
      final front =
          (candidate.answerPayload['flashcard_front'] as String?)?.trim() ?? '';
      final back =
          (candidate.answerPayload['flashcard_back'] as String?)?.trim() ?? '';
      if (front.isEmpty || back.isEmpty) {
        errors.add('Flashcard items must have both front and back text.');
      }
    }
    if (quizType == QuizType.matching) {
      final rawPairs = candidate.answerPayload['matching_pairs'];
      final pairs = rawPairs is List
          ? rawPairs
                .whereType<Map>()
                .map(
                  (entry) => (
                    left: '${entry['left'] ?? ''}'.trim(),
                    right: '${entry['right'] ?? ''}'.trim(),
                  ),
                )
                .where(
                  (entry) => entry.left.isNotEmpty && entry.right.isNotEmpty,
                )
                .toList(growable: false)
          : const [];
      if (pairs.length < 3) {
        errors.add('Matching items must contain valid non-duplicate pairs.');
      } else {
        final pairKeys = pairs
            .map(
              (entry) =>
                  '${entry.left.toLowerCase()}::${entry.right.toLowerCase()}',
            )
            .toSet();
        if (pairKeys.length != pairs.length) {
          errors.add('Matching items must not repeat the same pair.');
        }
      }
    }
    if (!_isAnswerTraceable(candidate)) {
      errors.add('Quiz item answer is not traceable to its validated record.');
    }
    final key = _smartQuizCandidateUniquenessKey(candidate);
    if (existing.any((other) {
      final otherKey = _smartQuizCandidateUniquenessKey(other);
      return otherKey == key;
    })) {
      errors.add('Quiz item duplicates an existing generated item.');
    }
    return SmartQuizValidationResult(isValid: errors.isEmpty, errors: errors);
  }

  Set<String>? _supportedTypeIdsFromTrace(SmartQuizCandidate candidate) {
    final raw =
        candidate.traceability.metadata['record_supported_quiz_type_ids'];
    if (raw is! List) {
      return null;
    }
    final values = raw
        .map((value) => '$value'.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    return values.isEmpty ? null : values;
  }

  bool _isAnswerTraceable(SmartQuizCandidate candidate) {
    final quizType = QuizTypeX.fromId(candidate.questionTypeId);
    if (quizType == QuizType.trueFalse) {
      return true;
    }
    final corpus = _traceableCorpus(candidate);
    if (corpus.isEmpty) {
      return false;
    }
    switch (quizType) {
      case QuizType.matching:
        final rawPairs = candidate.answerPayload['matching_pairs'];
        final pairs = rawPairs is List
            ? rawPairs
                  .whereType<Map>()
                  .map(
                    (entry) => (
                      left: '${entry['left'] ?? ''}'.trim(),
                      right: '${entry['right'] ?? ''}'.trim(),
                    ),
                  )
                  .where(
                    (entry) => entry.left.isNotEmpty && entry.right.isNotEmpty,
                  )
                  .toList(growable: false)
            : const [];
        return pairs.length >= 3 &&
            pairs.every(
              (entry) =>
                  _containsTraceableText(
                    entry.left,
                    candidate: candidate,
                    corpus: corpus,
                  ) &&
                  _containsTraceableText(
                    entry.right,
                    candidate: candidate,
                    corpus: corpus,
                  ),
            );
      case QuizType.multipleResponse:
        final raw = candidate.answerPayload['correct_indices'];
        final indices = raw is List
            ? raw
                  .map(
                    (value) =>
                        value is num ? value.toInt() : int.tryParse('$value'),
                  )
                  .whereType<int>()
                  .where(
                    (value) => value >= 0 && value < candidate.options.length,
                  )
                  .toSet()
                  .toList(growable: false)
            : const <int>[];
        return indices.length >= 2 &&
            indices.every(
              (index) => _containsTraceableText(
                candidate.options[index],
                candidate: candidate,
                corpus: corpus,
              ),
            );
      case QuizType.fillInTheBlanks:
        final answers =
            (candidate.answerPayload['acceptable_answers'] as List?)
                ?.map((value) => '$value'.trim())
                .where((value) => value.isNotEmpty)
                .toList(growable: false) ??
            <String>[candidate.options[candidate.correctIndex].trim()];
        return answers.isNotEmpty &&
            answers.every(
              (answer) => _containsTraceableText(
                answer,
                candidate: candidate,
                corpus: corpus,
              ),
            );
      case QuizType.evaluation:
        final reference =
            (candidate.answerPayload['reference_answer'] as String?)?.trim() ??
            candidate.options[candidate.correctIndex].trim();
        return reference.isNotEmpty &&
            _containsTraceableText(
              reference,
              candidate: candidate,
              corpus: corpus,
            );
      case QuizType.flashcard:
        final front =
            (candidate.answerPayload['flashcard_front'] as String?)?.trim() ??
            '';
        final back =
            (candidate.answerPayload['flashcard_back'] as String?)?.trim() ??
            '';
        return front.isNotEmpty &&
            back.isNotEmpty &&
            (_containsTraceableText(
                  front,
                  candidate: candidate,
                  corpus: corpus,
                ) ||
                _containsTraceableText(
                  back,
                  candidate: candidate,
                  corpus: corpus,
                ));
      case QuizType.multipleChoice:
      case QuizType.identification:
      case null:
        final answer = candidate.options[candidate.correctIndex].trim();
        return answer.isNotEmpty &&
            _containsTraceableText(
              answer,
              candidate: candidate,
              corpus: corpus,
            );
      case QuizType.trueFalse:
        return true;
    }
  }

  Set<String> _traceableCorpus(SmartQuizCandidate candidate) {
    final metadata = candidate.traceability.metadata;
    final title = '${metadata['title'] ?? ''}'.trim();
    final content = '${metadata['content'] ?? ''}'.trim();
    final heading =
        '${metadata['heading'] ?? metadata['group_title'] ?? candidate.answerPayload['group_title'] ?? ''}'
            .trim();
    final term = '${metadata['term'] ?? ''}'.trim();
    final definition = '${metadata['definition'] ?? metadata['meaning'] ?? ''}'
        .trim();
    final concept = '${metadata['concept'] ?? term}'.trim();
    final example = '${metadata['example'] ?? ''}'.trim();
    final variableSymbol =
        '${metadata['variable_symbol'] ?? metadata['term'] ?? ''}'.trim();
    final variableMeaning =
        '${metadata['meaning'] ?? metadata['definition'] ?? ''}'.trim();
    final formulaContext =
        '${metadata['formula_context'] ?? metadata['heading'] ?? ''}'.trim();
    final primaryTerm =
        '${metadata['primary_term'] ?? (title.isNotEmpty ? title : term)}'
            .trim();
    final statement = '${metadata['statement'] ?? content}'.trim();
    final question = '${metadata['question'] ?? ''}'.trim();
    final answer = '${metadata['answer'] ?? ''}'.trim();
    final left = '${metadata['left'] ?? ''}'.trim();
    final right = '${metadata['right'] ?? ''}'.trim();

    final rawValues = <Object?>[
      candidate.traceability.sourceRaw,
      title,
      content,
      heading,
      term,
      definition,
      metadata['formula_expression'],
      metadata['formula'],
      metadata['meaning'],
      primaryTerm,
      metadata['reference_answer'],
      example,
      concept,
      statement,
      question,
      answer,
      left,
      right,
      metadata['items'],
      metadata['steps'],
      metadata['pairs'],
      metadata['key_points'],
      candidate.answerPayload['matching_pairs'],
      candidate.answerPayload['left_items'],
      candidate.answerPayload['right_items'],
      candidate.answerPayload['reference_answer'],
    ];
    final values = <String>{};
    for (final raw in rawValues) {
      _collectTraceableStrings(raw, values);
    }
    if (term.isNotEmpty && definition.isNotEmpty) {
      values.add('$term: $definition');
      values.add('$term - $definition');
      values.add('$term means $definition');
    }
    if (concept.isNotEmpty && example.isNotEmpty) {
      values.add('$example is an example of $concept.');
      values.add('$concept example: $example');
    }
    if (primaryTerm.isNotEmpty && statement.isNotEmpty) {
      values.add('$primaryTerm $statement');
    }
    if (question.isNotEmpty && answer.isNotEmpty) {
      values.add(question);
      values.add(answer);
      values.add('$question $answer');
    }
    if (heading.isNotEmpty && title.isNotEmpty) {
      values.add('$title belongs under $heading.');
      values.add('$title is one item under "$heading".');
    }
    if (variableSymbol.isNotEmpty && variableMeaning.isNotEmpty) {
      values.add('$variableSymbol represents $variableMeaning');
      if (formulaContext.isNotEmpty) {
        values.add(
          'In $formulaContext, $variableSymbol represents $variableMeaning',
        );
      }
    }
    return values
        .map(_normalizeTraceText)
        .where((value) => value.isNotEmpty)
        .toSet();
  }

  void _collectTraceableStrings(Object? raw, Set<String> sink) {
    if (raw == null) {
      return;
    }
    if (raw is String) {
      final value = raw.trim();
      if (value.isNotEmpty) {
        sink.add(value);
      }
      return;
    }
    if (raw is Iterable) {
      for (final value in raw) {
        _collectTraceableStrings(value, sink);
      }
      return;
    }
    if (raw is Map) {
      for (final value in raw.values) {
        _collectTraceableStrings(value, sink);
      }
      return;
    }
    final value = '$raw'.trim();
    if (value.isNotEmpty) {
      sink.add(value);
    }
  }

  bool _containsTraceableText(
    String value, {
    required SmartQuizCandidate candidate,
    required Set<String> corpus,
  }) {
    final normalized = _normalizeTraceText(value);
    if (normalized.isEmpty) {
      return false;
    }
    if (corpus.contains(normalized)) {
      return true;
    }
    final compact = _compactTraceText(normalized);
    for (final entry in corpus) {
      if (entry == normalized || entry == compact) {
        return true;
      }
      if (normalized.length >= 6 && entry.contains(normalized)) {
        return true;
      }
      if (entry.length >= 8 && normalized.contains(entry)) {
        return true;
      }
      final compactEntry = _compactTraceText(entry);
      if (compactEntry == compact) {
        return true;
      }
      if (compact.length >= 6 && compactEntry.contains(compact)) {
        return true;
      }
    }
    if (candidate.traceability.metadata['record_type'] ==
            StructuredRecordType.formulaExplanation.id ||
        candidate.traceability.metadata['exact_mode_recommended'] == true) {
      return corpus.any((entry) => _compactTraceText(entry) == compact);
    }
    return false;
  }

  String _compactTraceText(String input) =>
      _normalizeTraceText(input).replaceAll(' ', '');

  String _normalizeTraceText(String input) {
    return input
        .toLowerCase()
        .replaceAll('−', '-')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll('÷', '/')
        .replaceAll('×', 'x')
        .replaceAll('±', 'plusminus')
        .replaceAll('√', 'sqrt')
        .replaceAll(RegExp(r'[^a-z0-9=+\-*/^ ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _trueFalseStatementText(String question) {
    final normalized = question.trim();
    final prefix = RegExp(r'^true\s*or\s*false\s*:\s*', caseSensitive: false);
    return normalized.replaceFirst(prefix, '').trim();
  }
}

String _smartQuizCandidateUniquenessKey(SmartQuizCandidate candidate) {
  final base =
      '${candidate.questionTypeId}|${candidate.question.toLowerCase()}|${candidate.options[candidate.correctIndex].toLowerCase()}';
  final quizType = QuizTypeX.fromId(candidate.questionTypeId);
  switch (quizType) {
    case QuizType.matching:
      final pairs =
          (candidate.answerPayload['matching_pairs'] as List?)
              ?.whereType<Map>()
              .map(
                (entry) => '${entry['left'] ?? ''}=>${entry['right'] ?? ''}'
                    .toLowerCase(),
              )
              .join('|') ??
          '';
      final rightItems =
          (candidate.answerPayload['right_items'] as List?)
              ?.map((value) => '$value'.toLowerCase())
              .join('|') ??
          '';
      final matchingMode =
          (candidate.answerPayload['matching_mode'] as String?)?.trim() ?? '';
      return '$base|$pairs|$rightItems|${matchingMode.toLowerCase()}';
    case QuizType.multipleResponse:
      final indices =
          (candidate.answerPayload['correct_indices'] as List?)
              ?.map((value) => '$value')
              .join(',') ??
          '';
      return '$base|${candidate.options.join('|').toLowerCase()}|$indices';
    case QuizType.flashcard:
      final front =
          (candidate.answerPayload['flashcard_front'] as String?)?.trim() ?? '';
      final back =
          (candidate.answerPayload['flashcard_back'] as String?)?.trim() ?? '';
      return '$base|${front.toLowerCase()}|${back.toLowerCase()}';
    case QuizType.fillInTheBlanks:
      final blankSource =
          (candidate.answerPayload['blank_source'] as String?)?.trim() ?? '';
      return '$base|${blankSource.toLowerCase()}';
    case QuizType.identification:
    case QuizType.evaluation:
    case QuizType.multipleChoice:
    case QuizType.trueFalse:
    case null:
      return base;
  }
}

extension<T> on Iterable<T> {
  T? firstOrNull() => isEmpty ? null : first;
  T? firstWhereOrNull(bool Function(T value) test) {
    for (final value in this) {
      if (test(value)) {
        return value;
      }
    }
    return null;
  }
}
