import 'dart:math' as math;

import '../models/models.dart';
import '../models/quiz_type.dart';
import 'smart_quiz_models.dart';
import 'smart_quiz_preview_cache_service.dart';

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
  static const String _fingerprintVersion = 'smart-quiz-v4';

  SmartQuizEngine()
    : _normalizer = const _TextNormalizer(),
      _parser = const _ContentParser(),
      _grouper = const _ContextGrouper(),
      _recordBuilder = const _StructuredRecordBuilder(),
      _coverageAnalyzer = const _CoverageAnalyzer(),
      _phraseVariation = const _PhraseVariationLayer(),
      _validator = const _QuizValidator();

  final _TextNormalizer _normalizer;
  final _ContentParser _parser;
  final _ContextGrouper _grouper;
  final _StructuredRecordBuilder _recordBuilder;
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
    final fingerprint = _fingerprint(sourceText);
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

    final preview = buildPreviewSync(
      sourceText: sourceText,
      quizTypes: quizTypes,
      targetCount: targetCount,
      difficulty: difficulty,
      preserveSourceWording: preserveSourceWording,
    );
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
    final fingerprint = _fingerprint(sourceText);

    final normalized = _normalizer.normalize(
      sourceText,
      preserveSourceWording: preserveSourceWording,
    );
    final parsed = _parser.parse(normalized.lines);
    final grouped = _grouper.group(items: parsed, lines: normalized.lines);
    final records = _recordBuilder.build(
      items: grouped.items,
      groups: grouped.groups,
    );
    final coverage = _coverageAnalyzer.analyze(
      lines: normalized.lines,
      items: grouped.items,
      groups: grouped.groups,
      records: records,
    );
    final preview = SmartQuizPreview(
      fingerprint: fingerprint,
      rawText: sourceText,
      normalizedText: normalized.normalizedText,
      items: grouped.items,
      groups: grouped.groups,
      records: records,
      coverage: coverage,
      estimatedQuestionCount: _estimateQuestionCountFromRecords(
        records: records,
        quizTypes: quizTypes,
        targetCount: targetCount,
        difficulty: difficulty,
      ),
      averageConfidence: _averageRecordConfidence(records),
      metadata: {
        'difficulty': difficulty,
        'quiz_type_ids': quizTypes.map((type) => type.id).toList(),
        'preserve_source_wording': preserveSourceWording,
        'line_count': normalized.lines.length,
        'record_count': records.length,
        'coverage_ratio': coverage.coverageRatio,
        'parsed_line_count': coverage.parsedLineCount,
        'grouped_line_count': coverage.groupedLineCount,
        'skipped_line_count': coverage.skippedLineCount,
        'low_confidence_line_count': coverage.lowConfidenceLineCount,
      },
    );
    return preview;
  }

  SmartQuizGenerationResult generate({
    required SmartQuizPreview preview,
    required SmartQuizGenerationConfig config,
  }) {
    final records = preview.records.isNotEmpty
        ? preview.records
        : _recordBuilder.build(items: preview.items, groups: preview.groups);
    final activeRecords =
        records.where((record) => record.isEnabled).toList(growable: false)
          ..sort((left, right) {
            final confidence = right.confidence.compareTo(left.confidence);
            if (confidence != 0) {
              return confidence;
            }
            return left.sourceIndex.compareTo(right.sourceIndex);
          });
    final structured = _recordBuilder.materialize(activeRecords);
    final activeGroups = structured.groups;
    final activeItems = structured.items;

    final profile = _buildProfile(
      items: activeItems,
      groups: activeGroups,
      difficulty: config.difficulty,
      preserveSourceWording: config.preserveSourceWording,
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
      final fallbackMatchesRequestedType =
          fallback?.questionTypeId == requestedType.id;
      final allowCrossTypeFallback = config.perTypeTargetCounts.isEmpty;
      if (fallback != null &&
          (fallbackMatchesRequestedType || allowCrossTypeFallback) &&
          _validator
              .validate(fallback, existing: candidates, profile: profile)
              .isValid) {
        candidates.add(fallback);
        usedFallbackCount += 1;
        warnings.add(
          '$context fell back to exact recall for source line ${source.sourceIndex + 1}.',
        );
        return;
      }
      discardedCount += 1;
      warnings.addAll(validation.errors);
    }

    final orderedItems = activeItems.toList()
      ..sort((left, right) {
        final confidence = right.confidence.compareTo(left.confidence);
        if (confidence != 0) {
          return confidence;
        }
        return left.sourceIndex.compareTo(right.sourceIndex);
      });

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
        final confidence = right.confidence.compareTo(left.confidence);
        if (confidence != 0) {
          return confidence;
        }
        return left.traceability.sourceIndex.compareTo(
          right.traceability.sourceIndex,
        );
      });
    final finalCandidates = config.perTypeTargetCounts.isEmpty
        ? ranked.take(config.targetCount).toList(growable: false)
        : _selectCandidatesForRequestedCounts(ranked, targets: typeTargets);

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
            ? 'Identify the term described by this meaning: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: profile.allowPhraseVariation)}'
            : config.difficulty == 'medium'
            ? 'Which term refers to: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: profile.allowPhraseVariation)}'
            : 'Which term means: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: profile.allowPhraseVariation)}';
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
        if (config.difficulty == 'hard') {
          final options = distractorBuilder.buildTermOptions(
            answer: term,
            source: item,
            group: group,
            difficulty: config.difficulty,
          );
          if (options.length < 4) {
            return null;
          }
          return _candidate(
            item: item,
            question:
                'Which concept matches this meaning: ${_phraseVariation.apply(definition, item.confidence, item.id, enabled: profile.allowPhraseVariation)}',
            options: options,
            answer: term,
            difficulty: config.difficulty,
            questionTypeId: questionType.id,
            confidence: _candidateConfidence(item, options),
            metadata: {'strategy': 'definition_reverse_mcq'},
          );
        }
        final options = distractorBuilder.buildDefinitionOptions(
          answer: definition,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        final prompt = config.difficulty == 'easy'
            ? 'What does "$term" mean?'
            : 'Which statement best describes "$term"?';
        return _candidate(
          item: item,
          question: prompt,
          options: options,
          answer: definition,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'definition_mcq'},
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
        final safeFalse = distractorBuilder.safeFalseDefinition(
          source: item,
          group: group,
        );
        if (safeFalse == null) {
          return null;
        }
        final useFalse = _seedFrom('${item.id}:tf').isOdd;
        return _candidate(
          item: item,
          question:
              'True or False: $term means ${useFalse ? safeFalse : definition}',
          options: const ['True', 'False'],
          answer: useFalse ? 'False' : 'True',
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {'strategy': 'definition_true_false'},
        );
      case QuizType.multipleResponse:
      case QuizType.matching:
        return null;
    }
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
        final options = distractorBuilder.buildStatementOptions(
          answer: statement,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: questionType == QuizType.evaluation
              ? 'Based on your notes, which statement is accurate about $keyword?'
              : relationshipKind == 'function_purpose'
              ? 'Which statement correctly describes the function of $keyword?'
              : relationshipKind == 'cause_effect'
              ? 'Which statement correctly describes the cause or effect involving $keyword?'
              : 'Which statement correctly describes $keyword?',
          options: options,
          answer: statement,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'fact_mcq'},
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
        final falseVariant = distractorBuilder.safeFalseStatement(
          source: item,
          group: group,
        );
        if (falseVariant == null) {
          return null;
        }
        final useFalse = _seedFrom('${item.id}:fact:tf').isOdd;
        return _candidate(
          item: item,
          question: 'True or False: ${useFalse ? falseVariant : statement}',
          options: const ['True', 'False'],
          answer: useFalse ? 'False' : 'True',
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {'strategy': 'fact_true_false'},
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
        final options = distractorBuilder.buildStatementOptions(
          answer: statement,
          source: item,
          group: group,
          difficulty: config.difficulty,
        );
        if (options.length < 4) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Which statement best compares $left and $right?',
          options: options,
          answer: statement,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'compare_mcq'},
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
        if (questionType == QuizType.flashcard) {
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
        }
        return _candidate(
          item: item,
          question: 'Which is an example of "$concept"?',
          options: options,
          answer: example,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'example_mcq'},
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
    return candidates;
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
        final falseDefinition = distractorBuilder.safeFalseDefinition(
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
          metadata: {'strategy': 'definition_true_false_exact'},
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (falseDefinition != null && falseDefinition.trim().isNotEmpty) {
          final falseCandidate = _candidate(
            item: item,
            question: 'True or False: $term means $falseDefinition',
            options: const ['True', 'False'],
            answer: 'False',
            difficulty: config.difficulty,
            questionTypeId: QuizType.trueFalse.id,
            confidence: (item.confidence - 0.03).clamp(0.0, 1.0),
            answerPayload: const {'response_mode': 'true_false'},
            metadata: {'strategy': 'definition_true_false_safe_false'},
          );
          if (falseCandidate != null) {
            candidates.add(falseCandidate);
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
        final falseVariant = distractorBuilder.safeFalseStatement(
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
          metadata: {'strategy': 'fact_true_false_exact'},
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (truthValue &&
            falseVariant != null &&
            falseVariant.trim().isNotEmpty) {
          final falseCandidate = _candidate(
            item: item,
            question: 'True or False: $falseVariant',
            options: const ['True', 'False'],
            answer: 'False',
            difficulty: config.difficulty,
            questionTypeId: QuizType.trueFalse.id,
            confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
            answerPayload: const {'response_mode': 'true_false'},
            metadata: {'strategy': 'fact_true_false_safe_false'},
          );
          if (falseCandidate != null) {
            candidates.add(falseCandidate);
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
        final alternativeConcept = distractorBuilder.safeFalseConcept(
          source: item,
          group: group,
        );
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $example is an example of $concept.',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {'strategy': 'example_true_false_exact'},
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (alternativeConcept != null &&
            alternativeConcept.trim().isNotEmpty) {
          final falseCandidate = _candidate(
            item: item,
            question:
                'True or False: $example is an example of $alternativeConcept.',
            options: const ['True', 'False'],
            answer: 'False',
            difficulty: config.difficulty,
            questionTypeId: QuizType.trueFalse.id,
            confidence: (item.confidence - 0.04).clamp(0.0, 1.0),
            answerPayload: const {'response_mode': 'true_false'},
            metadata: {'strategy': 'example_true_false_safe_false'},
          );
          if (falseCandidate != null) {
            candidates.add(falseCandidate);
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
        final falseGroupTitle = distractorBuilder.safeFalseGroupTitle(
          source: item,
          group: group,
        );
        final candidates = <SmartQuizCandidate>[];
        final trueCandidate = _candidate(
          item: item,
          question: 'True or False: $member belongs to "$groupTitle".',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {'strategy': 'group_true_false_exact'},
        );
        if (trueCandidate != null) {
          candidates.add(trueCandidate);
        }
        if (falseGroupTitle != null && falseGroupTitle.trim().isNotEmpty) {
          final falseCandidate = _candidate(
            item: item,
            question: 'True or False: $member belongs to "$falseGroupTitle".',
            options: const ['True', 'False'],
            answer: 'False',
            difficulty: config.difficulty,
            questionTypeId: QuizType.trueFalse.id,
            confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
            answerPayload: const {'response_mode': 'true_false'},
            metadata: {'strategy': 'group_true_false_safe_false'},
          );
          if (falseCandidate != null) {
            candidates.add(falseCandidate);
          }
        }
        return candidates;
      case ParsedContentType.compareContrast:
        final statement = item.displayContent.trim();
        if (statement.isEmpty) {
          return const <SmartQuizCandidate>[];
        }
        final candidate = _candidate(
          item: item,
          question: 'True or False: $statement',
          options: const ['True', 'False'],
          answer: 'True',
          difficulty: config.difficulty,
          questionTypeId: QuizType.trueFalse.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: const {'response_mode': 'true_false'},
          metadata: {'strategy': 'compare_true_false_exact'},
        );
        return candidate == null
            ? const <SmartQuizCandidate>[]
            : <SmartQuizCandidate>[candidate];
      case ParsedContentType.groupedHeading:
      case ParsedContentType.unknown:
        return const <SmartQuizCandidate>[];
    }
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
        return _buildExactRecallFallbackCandidate(
          item: item,
          requestedType: requestedType,
          config: config,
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
    final answer =
        ((item.metadata['term'] as String?) ??
                item.title.split(RegExp(r'\s+')).firstOrNull() ??
                _firstMeaningfulToken(item.raw))
            .trim();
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
    final front = item.title.trim().isNotEmpty
        ? item.title.trim()
        : _firstMeaningfulToken(item.raw);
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
      metadata: {'strategy': 'flashcard_fallback'},
    );
  }

  SmartQuizCandidate? _buildEvaluationFallbackCandidate({
    required ParsedContentItem item,
    required SmartQuizGenerationConfig config,
  }) {
    final front = item.title.trim().isNotEmpty
        ? item.title.trim()
        : _firstMeaningfulToken(item.raw);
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

  SmartQuizCandidate? _buildExactRecallFallbackCandidate({
    required ParsedContentItem item,
    required QuizType requestedType,
    required SmartQuizGenerationConfig config,
  }) {
    final answer =
        ((item.metadata['term'] as String?) ?? _firstMeaningfulToken(item.raw))
            .trim();
    if (answer.isEmpty) {
      return null;
    }
    final options = _fallbackOptions(answer, item);
    if (options.length < 4) {
      return null;
    }
    final prompt = switch (requestedType) {
      QuizType.multipleChoice =>
        'Which option matches this exact source line: ${item.raw}',
      QuizType.identification =>
        'Identify the exact term from this source line: ${item.raw}',
      _ => 'Identify the exact term from this source line: ${item.raw}',
    };
    return _candidate(
      item: item,
      question: prompt,
      options: options,
      answer: answer,
      difficulty: config.difficulty,
      questionTypeId: requestedType.id,
      confidence: (item.confidence - 0.1).clamp(0.0, 1.0),
      metadata: {'strategy': 'exact_recall_fallback'},
    );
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
        parserType: item.type.id,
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

  List<String> _fallbackOptions(String answer, ParsedContentItem item) {
    final values = <String>{
      answer,
      ...item.raw
          .split(RegExp(r'[^A-Za-z0-9+]'))
          .map((value) => value.trim())
          .where((value) => value.length >= 3),
    }.toList(growable: false);
    if (values.length >= 4) {
      return values.take(4).toList(growable: false);
    }
    final extras = [
      'concept',
      'meaning',
      'detail',
      'example',
    ].where((value) => !values.contains(value)).take(4 - values.length);
    return [...values, ...extras];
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
  }) {
    final structuredCount = items
        .where((item) => item.isStructuredDefinition)
        .length;
    final groupedCount = items.where((item) => item.groupId != null).length;
    final averageConfidence = _averageConfidence(items);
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
      exactMode: difficulty == 'exact' || preserveSourceWording,
      allowPhraseVariation:
          difficulty != 'exact' &&
          !preserveSourceWording &&
          averageConfidence >= 0.82,
    );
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
      QuizType.multipleChoice,
      QuizType.evaluation,
      QuizType.matching,
      QuizType.trueFalse,
      QuizType.flashcard,
      QuizType.multipleResponse,
    ];
    return order.where(input.contains).toList(growable: false);
  }

  List<SmartQuizCandidate> _selectCandidatesForRequestedCounts(
    List<SmartQuizCandidate> ranked, {
    required Map<QuizType, int> targets,
  }) {
    final selected = <SmartQuizCandidate>[];
    final usedKeys = <String>{};
    for (final type in _questionTypeOrder(targets.keys.toList())) {
      final target = targets[type] ?? 0;
      if (target <= 0) {
        continue;
      }
      final typeCandidates = ranked.where(
        (candidate) => candidate.questionTypeId == type.id,
      );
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

  int _seedFrom(String input) {
    var hash = 17;
    for (final unit in input.codeUnits) {
      hash = ((hash * 31) + unit) & 0x7fffffff;
    }
    return hash;
  }

  String _fingerprint(String input) => _seedFrom(
    '$_fingerprintVersion:${input.trim()}',
  ).toRadixString(16).padLeft(8, '0');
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
  });

  final double averageConfidence;
  final double structuredRatio;
  final double groupedRatio;
  final bool messyInput;
  final bool allowMatching;
  final bool allowTrueFalse;
  final bool exactMode;
  final bool allowPhraseVariation;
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

class _StructuredRecordBuilder {
  const _StructuredRecordBuilder();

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
          items.add(_materializeDefinitionRecord(record));
          break;
        case StructuredRecordType.conceptExplanation:
          items.add(
            _recordContainsExample(record)
                ? _materializeConceptExampleRecord(record)
                : _materializeDefinitionRecord(record),
          );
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
    final baseRecord = _recordFromItem(item);
    if (baseRecord != null) {
      records.add(baseRecord);
    }
    final promptRecord = _promptRecordFromItem(item);
    if (promptRecord != null) {
      records.add(promptRecord);
    }
    final supplemental = _supplementalRecordFromItem(
      item: item,
      baseRecord: baseRecord,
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
    final categoryRecord = _recordFromGroup(group, itemMap);
    if (categoryRecord != null) {
      records.add(categoryRecord);
    }
    final matchingRecord = _matchingRecordFromGroup(group, itemMap);
    if (matchingRecord != null) {
      records.add(matchingRecord);
    }
    return records;
  }

  StructuredQuizRecord? _recordFromItem(ParsedContentItem item) {
    final commonMetadata = _itemCommonMetadata(item);
    final sourceEndIndex = _itemSourceEndIndex(item);
    final topicId = _topicIdForItem(item);
    final sectionId = _sectionIdForItem(item);
    final coverageTags = _coverageTagsForItem(item);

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
        if (term.isEmpty || definition.isEmpty) {
          return null;
        }
        final recordType =
            _looksLikeAcronymToken(term) ||
                definitionPattern.contains('acronym') ||
                (_looksLikeAcronymToken(definition) &&
                    !_looksLikeExplanationBody(term))
            ? StructuredRecordType.acronymMeaning
            : relationshipKind == 'function_purpose'
            ? StructuredRecordType.functionPurpose
            : ((item.metadata['multi_line'] as bool?) ?? false) &&
                  definition.split(RegExp(r'\s+')).length >= 9
            ? StructuredRecordType.conceptExplanation
            : StructuredRecordType.termDefinition;
        return StructuredQuizRecord(
          id: 'record-${item.id}',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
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
            'term': term,
            'definition': definition,
            if (recordType == StructuredRecordType.acronymMeaning) ...{
              'acronym': term,
              'meaning': definition,
            },
            if (recordType == StructuredRecordType.conceptExplanation) ...{
              'concept': term,
              'explanation': definition,
            },
            if (relationshipKind.isNotEmpty)
              'relationship_kind': relationshipKind,
            if (definitionPattern.isNotEmpty)
              'definition_pattern': definitionPattern,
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
          type: StructuredRecordType.conceptExplanation,
          title: concept,
          content: '$example is an example of $concept.',
          confidence: item.confidence,
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'concept': concept,
            'example': example,
            'explanation': '$example is an example of $concept.',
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
        if (term.isEmpty || definition.split(RegExp(r'\s+')).length < 4) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}-prompt',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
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
        final concept = ((item.metadata['concept'] as String?) ?? item.title)
            .trim();
        final example = ((item.metadata['example'] as String?) ?? item.content)
            .trim();
        if (concept.isEmpty || example.isEmpty) {
          return null;
        }
        return StructuredQuizRecord(
          id: 'record-${item.id}-prompt',
          sourceRaw: item.raw,
          sourceIndex: item.sourceIndex,
          sourceEndIndex: sourceEndIndex,
          type: StructuredRecordType.promptKeyPoints,
          title: 'Explain why "$example" fits "$concept"',
          content: '$example is an example of $concept.',
          confidence: (item.confidence - 0.05).clamp(0.0, 1.0),
          topicId: topicId,
          sectionId: sectionId,
          groupId: item.groupId,
          coverageTags: coverageTags,
          sourceItemIds: <String>[item.id],
          fields: <String, Object?>{
            'prompt': 'Explain why "$example" is an example of "$concept".',
            'reference_answer': '$example is an example of $concept.',
            'key_points': _keywordListFromText('$concept $example', limit: 6),
          },
          metadata: <String, Object?>{
            'source_parser_type': item.type.id,
            'relationship_kind': 'example',
          },
        );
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
      'source_parser_type': item.type.id,
      'heading': item.metadata['heading'],
      'parent_heading': item.metadata['parent_heading'],
      'heading_title': item.metadata['heading_title'],
      'relationship_kind': item.metadata['relationship_kind'],
      'block_id': item.metadata['block_id'],
      'definition_pattern': item.metadata['definition_pattern'],
      'line_span_end': item.metadata['line_span_end'],
    };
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
    return StructuredQuizRecord(
      id: 'record-group-${group.id}',
      sourceRaw: group.title,
      sourceIndex: sourceIndex,
      sourceEndIndex: sourceEndIndex,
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
    return StructuredQuizRecord(
      id: 'record-match-${group.id}',
      sourceRaw: group.title,
      sourceIndex: sourceIndex,
      sourceEndIndex: sourceEndIndex,
      type: StructuredRecordType.matchingPairs,
      title: group.title,
      content: uniquePairs
          .map((pair) => '${pair['left']} | ${pair['right']}')
          .join('\n'),
      confidence: group.confidence,
      topicId: sectionId.isEmpty ? group.id : 'topic-$sectionId',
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
    switch (record.type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.acronymMeaning:
      case StructuredRecordType.conceptExplanation:
      case StructuredRecordType.functionPurpose:
        final term = '${record.fields['term'] ?? record.title}'.trim();
        final definition =
            '${record.fields['definition'] ?? record.fields['explanation'] ?? record.content}'
                .trim();
        return term.isNotEmpty &&
            definition.isNotEmpty &&
            term.toLowerCase() != definition.toLowerCase() &&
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
      case StructuredRecordType.questionAnswer:
        final question = '${record.fields['question'] ?? record.title}'.trim();
        final answer = '${record.fields['answer'] ?? record.content}'.trim();
        return question.isNotEmpty &&
            answer.isNotEmpty &&
            question.toLowerCase() != answer.toLowerCase();
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final items = _stringListField(record.fields['items'])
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
    final term = '${record.fields['term'] ?? record.title}'.trim();
    final definition =
        '${record.fields['definition'] ?? record.fields['meaning'] ?? record.fields['explanation'] ?? record.content}'
            .trim();
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type: ParsedContentType.termDefinition,
      title: term,
      content: definition,
      raw: record.sourceRaw,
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
    return ParsedContentItem(
      id: 'record-item-${record.id}',
      type:
          record.type == StructuredRecordType.compareContrast ||
              relationshipKind == 'compare_contrast'
          ? ParsedContentType.compareContrast
          : ParsedContentType.factualStatement,
      title: '${record.fields['primary_term'] ?? record.title}'.trim(),
      content: statement,
      raw: record.sourceRaw,
      groupId: record.groupId,
      sourceIndex: record.sourceIndex,
      confidence: record.confidence,
      metadata: _recordItemMetadata(
        record,
        extra: <String, Object?>{
          'primary_term': '${record.fields['primary_term'] ?? record.title}'
              .trim(),
          'relationship_kind': relationshipKind,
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

  bool _looksLikeExplanationBody(String text) =>
      text
          .split(RegExp(r'\s+'))
          .where((part) => part.trim().isNotEmpty)
          .length >=
      4;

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
    for (final entry in orderedEntries) {
      if (entry.status == StructuredCoverageStatus.skipped ||
          entry.status == StructuredCoverageStatus.lowConfidence) {
        final reason = (entry.reason ?? _defaultSkipReason(entry.text)).trim();
        if (reason.isNotEmpty) {
          skipReasons[reason] = (skipReasons[reason] ?? 0) + 1;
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

class _NormalizedLine {
  const _NormalizedLine({
    required this.index,
    required this.blockIndex,
    required this.raw,
    required this.text,
    required this.isBlank,
    required this.isBullet,
    required this.isNumbered,
    required this.mergedLineCount,
  });

  final int index;
  final int blockIndex;
  final String raw;
  final String text;
  final bool isBlank;
  final bool isBullet;
  final bool isNumbered;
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
    'â€¢': '\u2022',
    'â€“': '\u2013',
    'â€”': '\u2014',
    'â€˜': "'",
    'â€™': "'",
    'â€œ': '"',
    'â€': '"',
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
    void flushPending() {
      if (pending == null) {
        return;
      }
      mergedLines.add(pending!);
      pending = null;
    }

    for (var index = 0; index < rawLines.length; index++) {
      final rawLine = rawLines[index];
      final compact = preserveSourceWording
          ? rawLine.replaceAll(RegExp(r'[ ]{2,}'), ' ').trimRight()
          : rawLine.replaceAll(RegExp(r'\s+'), ' ').trimRight();
      final text = compact.trim();
      final isBlank = text.isEmpty;
      final isBullet = _bulletLeaderPattern.hasMatch(rawLine);
      final isNumbered = _numberLeaderPattern.hasMatch(rawLine);

      if (isBlank) {
        flushPending();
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
    if (_looksLikeStandaloneConcept(previous.text) &&
        _looksLikeDefinitionBodyStart(currentText)) {
      return false;
    }
    if (RegExp(r'[.!?;:]$').hasMatch(previous.text)) {
      return false;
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
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|known as|called|consists of|includes|contains|uses|the process of|the act of|the study of|the movement of|the response to|the use of|the function of|the purpose of|the role of|an example of|a type of|for example|such as|including|like|helps|allows|enables|used for|is used for|responsible for|is responsible for)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        RegExp(r'^[a-z]').hasMatch(cleaned);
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

      final next = _nextMeaningfulLine(lines, index + 1);
      final adjacent = _parseAdjacentPair(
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
        consumedLineCount: 2,
        items: [
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.questionAnswer,
            title: title,
            content: answerLead,
            raw: '${line.text}\n${next.text}',
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(
              '${line.text} ${next.text}',
              base: 0.92,
              line: line,
            ),
            metadata: <String, Object?>{
              'term': title,
              'definition': answerLead,
              'question': questionLead,
              'answer': answerLead,
              'heading': currentHeading,
              'block_id': line.blockIndex,
              'multi_line': true,
              'line_span_end': next.index,
              'qa_prefix': true,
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
      final title = question
          .replaceAll(
            RegExp(r'^(?:what|define)\s+is\s+', caseSensitive: false),
            '',
          )
          .replaceAll('?', '')
          .trim();
      return _ParseOutcome(
        consumedLineCount: 2,
        items: [
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.questionAnswer,
            title: title,
            content: next.text.trim(),
            raw: '${line.text}\n${next.text}',
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(
              '${line.text} ${next.text}',
              base: 0.91,
              line: line,
            ),
            metadata: <String, Object?>{
              'term': title,
              'definition': next.text.trim(),
              'question': question,
              'answer': next.text.trim(),
              'heading': currentHeading,
              'block_id': line.blockIndex,
              'multi_line': true,
              'line_span_end': next.index,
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
      return _ParseOutcome(
        consumedLineCount: 2,
        items: [
          ParsedContentItem(
            id: 'parsed-${line.index}',
            type: ParsedContentType.exampleBased,
            title: concept,
            content: adjacentExample,
            raw: '${line.text}\n${next.text}',
            groupId: currentGroupId,
            sourceIndex: line.index,
            confidence: _scoreQuality(
              '${line.text} ${next.text}',
              base: 0.86,
              line: line,
            ),
            metadata: <String, Object?>{
              'concept': concept,
              'example': adjacentExample,
              'heading': currentHeading,
              'block_id': line.blockIndex,
              'multi_line': true,
              'line_span_end': next.index,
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
    return _ParseOutcome(
      consumedLineCount: 2,
      items: [
        ParsedContentItem(
          id: 'parsed-${line.index}',
          type: line.isBullet
              ? ParsedContentType.bulletTermDefinition
              : ParsedContentType.termDefinition,
          title: concept,
          content: next.text.trim(),
          raw: '${line.text}\n${next.text}',
          groupId: currentGroupId,
          sourceIndex: line.index,
          confidence: _scoreQuality(
            '$concept ${next.text}',
            base: line.isBullet || line.isNumbered ? 0.9 : 0.87,
            line: line,
          ),
          metadata: <String, Object?>{
            'term': concept,
            'definition': next.text.trim(),
            'heading': currentHeading,
            'block_id': line.blockIndex,
            'definition_pattern': 'adjacent_line_definition',
            'relationship_kind': _relationshipKind(next.text),
            'multi_line': true,
            'line_span_end': next.index,
          },
        ),
      ],
    );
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
        },
      );
    }

    if (_looksLikeFact(text)) {
      final primaryTerm = _primaryTerm(text);
      final relationshipKind = _relationshipKind(text);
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
        ...match.metadata,
      },
    );
  }

  /*
  _DefinitionPatternMatch? _extractDefinitionPattern(String text) {
    final stripped = _stripListLeader(text);

    final separator = RegExp(
      r'^["“”\'‘’]?(.{2,80}?)["“”\'‘’]?\s*(?:=|\||~|->|=>|\u2192|-|\u2013|\u2014|:)\s+["“”\'‘’]?(.+?)["“”\'‘’]?$',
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
        '^["“”\'‘’]?(.{2,80}?)["“”\'‘’]?\\s+${RegExp.escape(trigger)}\\s+["“”\'‘’]?(.+?)["“”\'‘’]?\$',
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
      r'^["“”\'‘’]?(.{2,80}?)["“”\'‘’]?\s+(?:is defined by|can be understood as)\s+(.+)$',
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
      r'^["“”\'‘’]?(.{2,80}?)["“”\'‘’]?\s*\(([^()]{2,160})\)\s*$',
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
      r'^[“"\'‘’]?(.{2,80}?)[”"\'‘’]?\s+(means|refers to|is|is defined as|stands for)\s+[“"\'‘’]?(.+?)[”"\'‘’]?$',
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
      r'^(.{2,80}?)\s+(?:has|have|includes|contains|consists of|features|uses)\s+(.+)$',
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
      r'\b(is|are|has|have|includes|contains|consists of|uses|causes|affects|results in|leads to|is used for|used for|is responsible for|responsible for|functions as|serves as|helps|allows|enables|prevents|improves|connects|stores|carries|transmits|supports|organizes|represents|describes|explains|is characterized by|characterized by|means|refers to|is defined as|can be defined as|can be described as|can be understood as|is known as|is called|stands for|the function of|the purpose of|the role of|the process of|the act of|a type of|a kind of|an example of|first|second|next|then|finally|because|due to|influences|contributes to|produces|creates|focuses on)\b',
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
      r'\b(is|are|was|were|means|refers to|contains|includes|uses|defined as|causes|results in|leads to|because)\b',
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
        cleaned.split(RegExp(r'\s+')).length >= 4;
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
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|known as|called|can be described as|can be understood as|consists of|includes|contains|uses|the process of|the act of|the study of|the movement of|the response to|the use of|the function of|the purpose of|the role of|an example of|a type of|a kind of|characterized by|is characterized by|used for|is used for|responsible for|is responsible for|serves as|functions as|helps|allows|enables)\b',
          caseSensitive: false,
        ).hasMatch(cleaned) ||
        RegExp(r'^[a-z]').hasMatch(cleaned);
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
      r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|can be defined as|known as|called|can be described as|can be understood as|the function of|the purpose of|the role of)\b',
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
      r'\b(causes|because|due to|results in|leads to|affects|influences|contributes to|produces|creates)\b',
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
      r'^(?:first|second|third|next|then|finally|lastly)\b',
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
      r'^(.{2,80}?)\s+(?:is|are|has|have|includes|contains|consists of|causes|affects|results in|leads to|is used for|used for|is responsible for|responsible for|functions as|serves as|helps|allows|enables|prevents|improves|connects|stores|carries|transmits|supports|organizes|represents|describes|explains|is characterized by|characterized by|means|refers to|is defined as|can be defined as|is known as|is called)\b',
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
  }) {
    return _finalize(
      answer: answer,
      values: _collect(
        source: source,
        group: group,
        selector: (item) =>
            ((item.metadata['term'] as String?) ?? item.title).trim(),
        sameCategoryOnly: difficulty == 'hard',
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
  }) {
    return _finalize(
      answer: answer,
      values: _collect(
        source: source,
        group: group,
        selector: (item) =>
            ((item.metadata['concept'] as String?) ?? item.title).trim(),
        sameCategoryOnly: difficulty == 'hard',
      ),
      seed: '${source.id}:concept:$difficulty',
    );
  }

  String? safeFalseDefinition({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    final definitions = _collect(
      source: source,
      group: group,
      selector: (item) =>
          ((item.metadata['definition'] as String?) ?? item.content).trim(),
      sameCategoryOnly: true,
    );
    return definitions.cast<String?>().firstWhere(
      (value) => value != null && value.trim().isNotEmpty,
      orElse: () => null,
    );
  }

  String? safeFalseStatement({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    final subject =
        ((source.metadata['primary_term'] as String?) ?? source.title).trim();
    if (subject.isEmpty) {
      return null;
    }
    final replacements = _collect(
      source: source,
      group: group,
      selector: (item) =>
          ((item.metadata['term'] as String?) ??
                  item.title.split(RegExp(r'\s+')).firstOrNull() ??
                  item.title)
              .trim(),
      sameCategoryOnly: false,
    );
    for (final replacement in replacements) {
      final expression = RegExp(
        '\\b${RegExp.escape(subject)}\\b',
        caseSensitive: false,
      );
      if (expression.hasMatch(source.displayContent)) {
        return source.displayContent.replaceFirst(expression, replacement);
      }
    }
    return null;
  }

  String? safeFalseConcept({
    required ParsedContentItem source,
    required TopicGroup? group,
  }) {
    final concepts = _collect(
      source: source,
      group: group,
      selector: (item) =>
          ((item.metadata['concept'] as String?) ?? item.title).trim(),
      sameCategoryOnly: false,
    );
    return concepts.cast<String?>().firstWhere(
      (value) => value != null && value.trim().isNotEmpty,
      orElse: () => null,
    );
  }

  String? safeFalseGroupTitle({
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
    return candidates.cast<String?>().firstWhere(
      (value) => value != null && value.trim().isNotEmpty,
      orElse: () => null,
    );
  }

  List<String> _collect({
    required ParsedContentItem source,
    required TopicGroup? group,
    required String Function(ParsedContentItem item) selector,
    required bool sameCategoryOnly,
  }) {
    final candidates =
        _items
            .where((item) => item.id != source.id)
            .where((item) => item.confidence >= 0.58)
            .where((item) => !sameCategoryOnly || item.type == source.type)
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
    final seen = <String>{answer.toLowerCase()};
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
    final shift = _seed(seed) % options.length;
    return [
      for (var index = 0; index < options.length; index++)
        options[(index + shift) % options.length],
    ];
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
    if (!profile.exactMode && candidate.traceability.confidenceScore < 0.3) {
      errors.add('Quiz item was generated from low-confidence source text.');
    }
    if ((quizType == QuizType.multipleChoice ||
            quizType == QuizType.matching ||
            quizType == QuizType.multipleResponse) &&
        candidate.traceability.confidenceScore < 0.56) {
      errors.add('Complex quiz items require clearer source text.');
    }
    if (quizType == QuizType.identification &&
        candidate.traceability.confidenceScore < 0.5) {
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
    if (candidate.question.contains('null')) {
      errors.add('Quiz item contains malformed generated text.');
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
    final key = _smartQuizCandidateUniquenessKey(candidate);
    if (existing.any((other) {
      final otherKey = _smartQuizCandidateUniquenessKey(other);
      return otherKey == key;
    })) {
      errors.add('Quiz item duplicates an existing generated item.');
    }
    return SmartQuizValidationResult(isValid: errors.isEmpty, errors: errors);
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
