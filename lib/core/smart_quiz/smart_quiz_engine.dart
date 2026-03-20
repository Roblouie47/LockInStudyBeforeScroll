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
  static const String _fingerprintVersion = 'smart-quiz-v2';

  SmartQuizEngine()
    : _normalizer = const _TextNormalizer(),
      _parser = const _ContentParser(),
      _grouper = const _ContextGrouper(),
      _phraseVariation = const _PhraseVariationLayer(),
      _validator = const _QuizValidator();

  final _TextNormalizer _normalizer;
  final _ContentParser _parser;
  final _ContextGrouper _grouper;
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
      if (cached != null) {
        return cached.copyWith(
          estimatedQuestionCount: _estimateQuestionCount(
            items: cached.items,
            groups: cached.groups,
            quizTypes: quizTypes,
            targetCount: targetCount,
            difficulty: difficulty,
          ),
          averageConfidence: _averageConfidence(cached.items),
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
    final preview = SmartQuizPreview(
      fingerprint: fingerprint,
      rawText: sourceText,
      normalizedText: normalized.normalizedText,
      items: grouped.items,
      groups: grouped.groups,
      estimatedQuestionCount: _estimateQuestionCount(
        items: grouped.items,
        groups: grouped.groups,
        quizTypes: quizTypes,
        targetCount: targetCount,
        difficulty: difficulty,
      ),
      averageConfidence: _averageConfidence(grouped.items),
      metadata: {
        'difficulty': difficulty,
        'quiz_type_ids': quizTypes.map((type) => type.id).toList(),
        'preserve_source_wording': preserveSourceWording,
        'line_count': normalized.lines.length,
      },
    );
    return preview;
  }

  SmartQuizGenerationResult generate({
    required SmartQuizPreview preview,
    required SmartQuizGenerationConfig config,
  }) {
    final activeGroups = preview.groups
        .where((group) => group.isConfirmed)
        .toList(growable: false);
    final activeItems = preview.items
        .where((item) => item.isEnabled)
        .map(
          (item) => activeGroups.any((group) => group.id == item.groupId)
              ? item
              : item.copyWith(clearGroupId: true),
        )
        .toList(growable: false);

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
      if (fallback != null &&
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
        for (final candidate in matching.take(target)) {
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
        for (final candidate in multipleResponse.take(target)) {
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

      for (final item in orderedItems) {
        if (_countByType(candidates, type.id) >= target) {
          break;
        }
        final group = item.groupId == null
            ? null
            : activeGroups.firstWhereOrNull(
                (candidate) => candidate.id == item.groupId,
              );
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

    return SmartQuizGenerationResult(
      preview: preview.copyWith(
        estimatedQuestionCount: _estimateQuestionCount(
          items: activeItems,
          groups: activeGroups,
          quizTypes: config.quizTypes,
          targetCount: config.targetCount,
          difficulty: config.difficulty,
        ),
        averageConfidence: _averageConfidence(activeItems),
      ),
      candidates: ranked.take(config.targetCount).toList(growable: false),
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
        if (item.confidence < 0.74 ||
            definition.split(RegExp(r'\s+')).length < 5) {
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
        return _candidate(
          item: item,
          question: 'Flashcard: $term',
          options: _flashcardSupportOptions(
            answer: definition,
            front: term,
            seed: '${item.id}:definition_flashcard',
          ),
          answer: definition,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: {
            'flashcard_front': term,
            'flashcard_back': definition,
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
          return _candidate(
            item: item,
            question: 'Flashcard: $member',
            options: _flashcardSupportOptions(
              answer: '$member belongs under $groupTitle.',
              front: member,
              seed: '${item.id}:group_flashcard',
            ),
            answer: '$member belongs under $groupTitle.',
            difficulty: config.difficulty,
            questionTypeId: questionType.id,
            confidence: item.confidence.clamp(0.0, 1.0),
            answerPayload: {
              'flashcard_front': member,
              'flashcard_back': '$member belongs under $groupTitle.',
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
          question: 'Which of the following belongs to "$groupTitle"?',
          options: options,
          answer: member,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'group_membership', 'group_title': groupTitle},
        );
      case QuizType.fillInTheBlanks:
        return _candidate(
          item: item,
          question: 'Give one example or type under "$groupTitle".',
          options: <String>[member],
          answer: member,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [member],
            blankSource: groupTitle,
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
          question: 'Give one example or type under "$groupTitle".',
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
    final keyword =
        ((item.metadata['primary_term'] as String?) ??
                _firstMeaningfulToken(statement))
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
              ? 'Which key term is described in this statement?'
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
              : 'Which statement correctly describes $keyword?',
          options: options,
          answer: statement,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: _candidateConfidence(item, options),
          metadata: {'strategy': 'fact_mcq'},
        );
      case QuizType.evaluation:
        if (item.confidence < 0.76) {
          return null;
        }
        return _candidate(
          item: item,
          question: 'Explain what the lesson says about $keyword.',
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
        return _candidate(
          item: item,
          question: 'Flashcard: $keyword',
          options: _flashcardSupportOptions(
            answer: statement,
            front: keyword,
            seed: '${item.id}:fact_flashcard',
          ),
          answer: statement,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: {
            'flashcard_front': keyword,
            'flashcard_back': statement,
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
        return _candidate(
          item: item,
          question: '"$example" is an example of what?',
          options: <String>[concept],
          answer: concept,
          difficulty: config.difficulty,
          questionTypeId: questionType.id,
          confidence: item.confidence.clamp(0.0, 1.0),
          answerPayload: _typedBlankPayload(
            answers: [concept],
            blankSource: example,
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

  List<SmartQuizCandidate> _buildMatchingCandidates({
    required List<TopicGroup> groups,
    required List<ParsedContentItem> items,
    required SmartQuizGenerationConfig config,
  }) {
    final itemMap = {for (final item in items) item.id: item};
    final candidates = <SmartQuizCandidate>[];
    for (final group in groups.where(
      (group) => group.itemIds.length >= 4 && group.confidence >= 0.72,
    )) {
      final groupItems = group.itemIds
          .map((id) => itemMap[id])
          .whereType<ParsedContentItem>()
          .where(
            (item) => item.isStructuredDefinition && item.confidence >= 0.7,
          )
          .toList(growable: false);
      if (groupItems.length < 4) {
        continue;
      }
      final selectedPairs = groupItems
          .take(4)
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
        continue;
      }
      final rightItems = selectedPairs
          .map((pair) => pair['right']!)
          .toList(growable: false);
      final shift = rightItems.isEmpty
          ? 0
          : _seedFrom('${group.id}:matching') % rightItems.length;
      final shuffledRightItems = [
        for (var index = 0; index < rightItems.length; index++)
          rightItems[(index + shift) % rightItems.length],
      ];
      final sourceItem = groupItems.first;
      final candidate = _candidate(
        item: sourceItem,
        question:
            'Matching: Match each concept with its meaning from "${group.title}".',
        options: shuffledRightItems,
        answer: shuffledRightItems.first,
        difficulty: config.difficulty,
        questionTypeId: QuizType.matching.id,
        confidence: ((sourceItem.confidence + group.confidence) / 2).clamp(
          0.0,
          1.0,
        ),
        answerPayload: {
          'matching_mode': 'pair_match',
          'group_title': group.title,
          'matching_pairs': selectedPairs,
          'left_items': selectedPairs
              .map((pair) => pair['left'])
              .toList(growable: false),
          'right_items': shuffledRightItems,
        },
        metadata: {'strategy': 'matching_pairs', 'group_title': group.title},
      );
      if (candidate != null) {
        candidates.add(candidate);
      }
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
      (group) => group.itemIds.length >= 4 && group.confidence >= 0.68,
    )) {
      final members = group.itemIds
          .map((id) => itemMap[id])
          .whereType<ParsedContentItem>()
          .where(
            (item) =>
                item.confidence >= 0.64 &&
                (item.type == ParsedContentType.groupedItem ||
                    item.type == ParsedContentType.enumerationItem ||
                    item.isStructuredDefinition),
          )
          .toList(growable: false);
      if (members.length < 3) {
        continue;
      }

      final correctMembers = members
          .take(members.length >= 5 ? 3 : 2)
          .toList(growable: false);
      if (correctMembers.length < 2) {
        continue;
      }

      final distractors = items
          .where((item) => item.groupId != group.id)
          .where((item) => item.confidence >= 0.62)
          .where(
            (item) =>
                item.type == ParsedContentType.groupedItem ||
                item.type == ParsedContentType.enumerationItem ||
                item.isStructuredDefinition,
          )
          .map(_multipleResponseLabelForItem)
          .where((value) => value.trim().isNotEmpty)
          .where(
            (value) => !correctMembers.any(
              (member) =>
                  _multipleResponseLabelForItem(member).toLowerCase() ==
                  value.toLowerCase(),
            ),
          )
          .toSet()
          .take(4)
          .toList(growable: false);
      final neededDistractors = 4 - correctMembers.length;
      if (distractors.length < neededDistractors) {
        continue;
      }

      final optionValues = <String>[
        ...correctMembers.map(_multipleResponseLabelForItem),
        ...distractors.take(neededDistractors),
      ];
      final shift = optionValues.isEmpty
          ? 0
          : _seedFrom('${group.id}:multiple_response') % optionValues.length;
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
        },
      );
      if (candidate != null) {
        candidates.add(candidate);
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
    final exactFill = _buildExactFallbackCandidate(
      item: item,
      config: config,
      profile: profile,
    );
    if (exactFill != null) {
      return exactFill;
    }
    final flashcard = _buildFlashcardFallbackCandidate(
      item: item,
      config: config,
    );
    if (flashcard != null) {
      return flashcard;
    }
    return _buildExactRecallFallbackCandidate(
      item: item,
      requestedType: requestedType,
      config: config,
    );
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
    return _candidate(
      item: item,
      question: 'Flashcard: $front',
      options: _flashcardSupportOptions(
        answer: back,
        front: front,
        seed: '${item.id}:flashcard_fallback',
      ),
      answer: back,
      difficulty: config.difficulty,
      questionTypeId: QuizType.flashcard.id,
      confidence: (item.confidence - 0.06).clamp(0.0, 1.0),
      answerPayload: {
        'flashcard_front': front,
        'flashcard_back': back,
        'flashcard_mode': 'exact_fallback',
      },
      metadata: {'strategy': 'flashcard_fallback'},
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
    return _candidate(
      item: item,
      question: 'Identify the exact term from this source line: ${item.raw}',
      options: options,
      answer: answer,
      difficulty: config.difficulty,
      questionTypeId: requestedType == QuizType.multipleResponse
          ? QuizType.identification.id
          : requestedType.id,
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
        metadata: metadata,
      ),
      metadata: metadata,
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
    return {
      'response_mode': 'typed_blank',
      'acceptable_answers': answers,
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
        .toList(growable: false);
    return tokens.isEmpty ? '' : tokens.first;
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
            (group) => group.confidence >= 0.7 && group.itemIds.length >= 4,
          ),
      allowTrueFalse: averageConfidence >= 0.72,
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

  int _countByType(List<SmartQuizCandidate> candidates, String typeId) {
    return candidates
        .where((candidate) => candidate.questionTypeId == typeId)
        .length;
  }

  int _estimateQuestionCount({
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
    required Set<QuizType> quizTypes,
    required int targetCount,
    required String difficulty,
  }) {
    final selected = quizTypes.isEmpty ? allQuizTypes() : quizTypes;
    final definitionItems = items
        .where((item) => item.isStructuredDefinition)
        .length;
    final factualItems = items
        .where((item) => item.type == ParsedContentType.factualStatement)
        .length;
    final groupedItems = items
        .where((item) => item.type == ParsedContentType.groupedItem)
        .length;
    var estimate = 0;
    for (final type in selected) {
      switch (type) {
        case QuizType.fillInTheBlanks:
        case QuizType.identification:
          estimate += definitionItems + factualItems;
        case QuizType.multipleChoice:
        case QuizType.evaluation:
        case QuizType.flashcard:
          estimate += definitionItems + groupedItems;
        case QuizType.matching:
          estimate += definitionItems >= 4
              ? math.max(1, definitionItems ~/ 4)
              : 0;
        case QuizType.trueFalse:
          estimate += difficulty == 'exact'
              ? definitionItems
              : math.min(definitionItems + factualItems, targetCount);
        case QuizType.multipleResponse:
          estimate += groups.where((group) => group.itemIds.length >= 3).length;
      }
    }
    return estimate.clamp(0, targetCount * 2);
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
      final isBullet = RegExp(r'^\s*[-*\u2022]\s+').hasMatch(rawLine);
      final isNumbered = RegExp(r'^\s*\d+[\.\)]\s+').hasMatch(rawLine);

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
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|known as|called|consists of|includes|contains|uses|the process of|the act of|the study of|the movement of|the response to|the use of|an example of|a type of)\b',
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
    return RegExp(r'^\s*(?:[-*\u2022]|\d+[\.\)])\s+').hasMatch(rawLine);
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
  static final List<String> _definitionTriggers = [
    'means',
    'refers to',
    'is defined as',
    'can be defined as',
    'can be described as',
    'can be understood as',
    'is known as',
    'is called',
    'describes',
    'explains',
    'pertains to',
    'involves',
    'includes',
    'contains',
    'consists of',
    'belongs to',
    'is categorized as',
    'is classified as',
    'functions as',
    'serves as',
    'stands for',
    'is used for',
    'is responsible for',
    'helps',
    'allows',
    'enables',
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
    if (!_looksLikeStandaloneConcept(concept) ||
        next.text.contains('?') ||
        next.text.trim().endsWith(':') ||
        !_looksLikeDefinitionBody(next.text)) {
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
          .replaceAll(RegExp(r'^(?:what|who|why|how|when|where)\s+', caseSensitive: false), '')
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
      r'^(?:difference between\s+(.+?)\s+and\s+(.+)|similarities between\s+(.+?)\s+and\s+(.+)|(.+?)\s+vs\.?\s+(.+)|both\s+(.+?)\s+and\s+(.+?)\s+(.+)|(.+?)\b(?:while|whereas|unlike|in contrast to|compared with|compared to)\b(.+))$',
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
        type: ParsedContentType.factualStatement,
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
      r'^(.+?)\s+(includes|contains|consists of|are|has(?: the following)?|uses|features)\s+(.+(?:,|;).+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (subjectList != null) {
      final heading = subjectList.group(1)?.trim() ?? '';
      final members = _extractDelimitedItems(subjectList.group(3)?.trim() ?? '');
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
        ...match.metadata,
      },
    );
  }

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
      final term = parenthetical.group(1)?.trim() ?? '';
      final definition = parenthetical.group(2)?.trim() ?? '';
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
            _looksLikeListMemberCandidate(next.text));
  }

  bool _looksLikeFact(String text) {
    if (text.length < 12 || _looksLikeBrokenFragment(text)) {
      return false;
    }
    final hasSignal = RegExp(
      r'\b(is|are|means|refers to|consists of|uses|includes|contains)\b',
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
    return words <= 6;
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
    return text
        .replaceFirst(RegExp(r'^\s*(?:[-*\u2022]|\d+[\.\)])\s*'), '')
        .trim();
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
      r'\b(is|are|was|were|means|refers to|contains|includes|uses|defined as)\b',
      caseSensitive: false,
    ).hasMatch(term)) {
      return false;
    }
    return !_looksLikeHeadingOnly(term, definition);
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
          r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|known as|called|consists of|includes|contains|uses|the process of|the act of|the study of|the movement of|the response to|the use of|an example of|a type of)\b',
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
      r'^(?:it\s+)?(?:is|are|means|refers to|is defined as|known as|called)\b',
      caseSensitive: false,
    ).hasMatch(text.trim());
  }

  String _primaryTerm(String text) {
    final tokens = text
        .split(RegExp(r'[^A-Za-z0-9+]'))
        .map((token) => token.trim())
        .where((token) => token.length >= 3)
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
    if (line.isBullet || line.isNumbered) {
      score += 0.03;
    }
    if (line.mergedLineCount > 1) {
      score += 0.02;
    }
    if (_looksLikeBrokenFragment(text)) {
      score -= 0.2;
    }
    return score.clamp(0.0, 1.0);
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
          metadata: heading.metadata,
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
      groups.add(
        TopicGroup(
          id: groupId,
          title: _groupTitle(blockItems),
          itemIds: blockItems.map((item) => item.id).toList(growable: false),
          keywords: _keywordsFor(_groupTitle(blockItems), blockItems),
          confidence: _averageConfidence(blockItems),
          metadata: <String, Object?>{'derived': true, 'block_id': entry.key},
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
    final structuredCount = items
        .where(
          (item) =>
              item.isStructuredDefinition ||
              item.type == ParsedContentType.questionAnswer,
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
            .where((entry) => entry.score >= (group == null ? 3 : 4))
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
    if ((quizType == QuizType.trueFalse || quizType == QuizType.evaluation) &&
        candidate.traceability.confidenceScore < 0.68) {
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
      if (answers.isEmpty) {
        errors.add(
          'Fill in the blank items must store typed acceptable answers.',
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
    final key =
        '${candidate.question.toLowerCase()}|${candidate.options[candidate.correctIndex].toLowerCase()}|${candidate.questionTypeId}';
    if (existing.any((other) {
      final otherKey =
          '${other.question.toLowerCase()}|${other.options[other.correctIndex].toLowerCase()}|${other.questionTypeId}';
      return otherKey == key;
    })) {
      errors.add('Quiz item duplicates an existing generated item.');
    }
    return SmartQuizValidationResult(isValid: errors.isEmpty, errors: errors);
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
