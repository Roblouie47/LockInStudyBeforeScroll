import '../models/quiz_type.dart';

enum ParsedContentType {
  termDefinition,
  bulletTermDefinition,
  factualStatement,
  groupedHeading,
  groupedItem,
  enumerationItem,
  questionAnswer,
  compareContrast,
  exampleBased,
  unknown,
}

extension ParsedContentTypeX on ParsedContentType {
  String get id {
    switch (this) {
      case ParsedContentType.termDefinition:
        return 'term_definition';
      case ParsedContentType.bulletTermDefinition:
        return 'bullet_term_definition';
      case ParsedContentType.factualStatement:
        return 'factual_statement';
      case ParsedContentType.groupedHeading:
        return 'grouped_heading';
      case ParsedContentType.groupedItem:
        return 'grouped_item';
      case ParsedContentType.enumerationItem:
        return 'enumeration_item';
      case ParsedContentType.questionAnswer:
        return 'question_answer';
      case ParsedContentType.compareContrast:
        return 'compare_contrast';
      case ParsedContentType.exampleBased:
        return 'example_based';
      case ParsedContentType.unknown:
        return 'unknown';
    }
  }

  String get label {
    switch (this) {
      case ParsedContentType.termDefinition:
        return 'Term Definition';
      case ParsedContentType.bulletTermDefinition:
        return 'Bullet Definition';
      case ParsedContentType.factualStatement:
        return 'Fact';
      case ParsedContentType.groupedHeading:
        return 'Heading';
      case ParsedContentType.groupedItem:
        return 'Grouped Item';
      case ParsedContentType.enumerationItem:
        return 'Enumeration';
      case ParsedContentType.questionAnswer:
        return 'Question/Answer';
      case ParsedContentType.compareContrast:
        return 'Compare/Contrast';
      case ParsedContentType.exampleBased:
        return 'Example';
      case ParsedContentType.unknown:
        return 'Unclassified';
    }
  }

  static ParsedContentType fromId(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in ParsedContentType.values) {
      if (type.id == normalized) {
        return type;
      }
    }
    return ParsedContentType.unknown;
  }
}

class ParsedContentItem {
  const ParsedContentItem({
    required this.id,
    required this.type,
    required this.title,
    required this.content,
    required this.raw,
    required this.sourceIndex,
    required this.confidence,
    this.groupId,
    this.metadata = const <String, Object?>{},
    this.isEnabled = true,
  });

  final String id;
  final ParsedContentType type;
  final String title;
  final String content;
  final String raw;
  final String? groupId;
  final int sourceIndex;
  final double confidence;
  final Map<String, Object?> metadata;
  final bool isEnabled;

  bool get isStructuredDefinition =>
      type == ParsedContentType.termDefinition ||
      type == ParsedContentType.bulletTermDefinition;

  bool get canEditTitle =>
      isStructuredDefinition ||
      type == ParsedContentType.groupedHeading ||
      type == ParsedContentType.exampleBased;

  bool get canEditContent =>
      type != ParsedContentType.groupedHeading &&
      type != ParsedContentType.unknown;

  String get displayTitle => title.trim().isEmpty ? type.label : title.trim();

  String get displayContent =>
      content.trim().isEmpty ? raw.trim() : content.trim();

  ParsedContentItem copyWith({
    String? id,
    ParsedContentType? type,
    String? title,
    String? content,
    String? raw,
    String? groupId,
    int? sourceIndex,
    double? confidence,
    Map<String, Object?>? metadata,
    bool? isEnabled,
    bool clearGroupId = false,
  }) {
    return ParsedContentItem(
      id: id ?? this.id,
      type: type ?? this.type,
      title: title ?? this.title,
      content: content ?? this.content,
      raw: raw ?? this.raw,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      sourceIndex: sourceIndex ?? this.sourceIndex,
      confidence: confidence ?? this.confidence,
      metadata: metadata ?? this.metadata,
      isEnabled: isEnabled ?? this.isEnabled,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'type': type.id,
      'title': title,
      'content': content,
      'raw': raw,
      'group_id': groupId,
      'source_index': sourceIndex,
      'confidence': confidence,
      'metadata': metadata,
      'is_enabled': isEnabled,
    };
  }

  factory ParsedContentItem.fromMap(Map<String, Object?> map) {
    return ParsedContentItem(
      id: (map['id'] as String?) ?? '',
      type: ParsedContentTypeX.fromId((map['type'] as String?) ?? ''),
      title: (map['title'] as String?) ?? '',
      content: (map['content'] as String?) ?? '',
      raw: (map['raw'] as String?) ?? '',
      groupId: map['group_id'] as String?,
      sourceIndex: (map['source_index'] as num?)?.toInt() ?? 0,
      confidence: ((map['confidence'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        1.0,
      ),
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
      isEnabled: map['is_enabled'] as bool? ?? true,
    );
  }
}

class TopicGroup {
  const TopicGroup({
    required this.id,
    required this.title,
    required this.itemIds,
    required this.keywords,
    required this.confidence,
    this.metadata = const <String, Object?>{},
    this.isConfirmed = true,
  });

  final String id;
  final String title;
  final List<String> itemIds;
  final List<String> keywords;
  final double confidence;
  final Map<String, Object?> metadata;
  final bool isConfirmed;

  TopicGroup copyWith({
    String? id,
    String? title,
    List<String>? itemIds,
    List<String>? keywords,
    double? confidence,
    Map<String, Object?>? metadata,
    bool? isConfirmed,
  }) {
    return TopicGroup(
      id: id ?? this.id,
      title: title ?? this.title,
      itemIds: itemIds ?? this.itemIds,
      keywords: keywords ?? this.keywords,
      confidence: confidence ?? this.confidence,
      metadata: metadata ?? this.metadata,
      isConfirmed: isConfirmed ?? this.isConfirmed,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'title': title,
      'item_ids': itemIds,
      'keywords': keywords,
      'confidence': confidence,
      'metadata': metadata,
      'is_confirmed': isConfirmed,
    };
  }

  factory TopicGroup.fromMap(Map<String, Object?> map) {
    return TopicGroup(
      id: (map['id'] as String?) ?? '',
      title: (map['title'] as String?) ?? '',
      itemIds: ((map['item_ids'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      keywords: ((map['keywords'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      confidence: ((map['confidence'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        1.0,
      ),
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
      isConfirmed: map['is_confirmed'] as bool? ?? true,
    );
  }
}

class QuizSourceTraceModel {
  const QuizSourceTraceModel({
    required this.sourceRaw,
    required this.parsedItemId,
    required this.sourceIndex,
    required this.parserType,
    required this.confidenceScore,
    this.groupId,
    this.metadata = const <String, Object?>{},
  });

  final String sourceRaw;
  final String parsedItemId;
  final int sourceIndex;
  final String parserType;
  final double confidenceScore;
  final String? groupId;
  final Map<String, Object?> metadata;

  QuizSourceTraceModel copyWith({
    String? sourceRaw,
    String? parsedItemId,
    int? sourceIndex,
    String? parserType,
    double? confidenceScore,
    String? groupId,
    Map<String, Object?>? metadata,
    bool clearGroupId = false,
  }) {
    return QuizSourceTraceModel(
      sourceRaw: sourceRaw ?? this.sourceRaw,
      parsedItemId: parsedItemId ?? this.parsedItemId,
      sourceIndex: sourceIndex ?? this.sourceIndex,
      parserType: parserType ?? this.parserType,
      confidenceScore: confidenceScore ?? this.confidenceScore,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'source_raw': sourceRaw,
      'parsed_item_id': parsedItemId,
      'source_index': sourceIndex,
      'parser_type': parserType,
      'confidence_score': confidenceScore,
      'group_id': groupId,
      'metadata': metadata,
    };
  }

  factory QuizSourceTraceModel.fromMap(Map<String, Object?> map) {
    return QuizSourceTraceModel(
      sourceRaw: (map['source_raw'] as String?) ?? '',
      parsedItemId: (map['parsed_item_id'] as String?) ?? '',
      sourceIndex: (map['source_index'] as num?)?.toInt() ?? 0,
      parserType: (map['parser_type'] as String?) ?? '',
      confidenceScore: ((map['confidence_score'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0),
      groupId: map['group_id'] as String?,
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
    );
  }
}

class SmartQuizCandidate {
  const SmartQuizCandidate({
    required this.id,
    required this.question,
    required this.options,
    required this.correctIndex,
    required this.difficulty,
    required this.questionTypeId,
    required this.confidence,
    required this.traceability,
    this.answerPayload = const <String, Object?>{},
    this.metadata = const <String, Object?>{},
  });

  final String id;
  final String question;
  final List<String> options;
  final int correctIndex;
  final String difficulty;
  final String questionTypeId;
  final double confidence;
  final QuizSourceTraceModel traceability;
  final Map<String, Object?> answerPayload;
  final Map<String, Object?> metadata;

  SmartQuizCandidate copyWith({
    String? id,
    String? question,
    List<String>? options,
    int? correctIndex,
    String? difficulty,
    String? questionTypeId,
    double? confidence,
    QuizSourceTraceModel? traceability,
    Map<String, Object?>? answerPayload,
    Map<String, Object?>? metadata,
  }) {
    return SmartQuizCandidate(
      id: id ?? this.id,
      question: question ?? this.question,
      options: options ?? this.options,
      correctIndex: correctIndex ?? this.correctIndex,
      difficulty: difficulty ?? this.difficulty,
      questionTypeId: questionTypeId ?? this.questionTypeId,
      confidence: confidence ?? this.confidence,
      traceability: traceability ?? this.traceability,
      answerPayload: answerPayload ?? this.answerPayload,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'question': question,
      'options': options,
      'correct_index': correctIndex,
      'difficulty': difficulty,
      'question_type_id': questionTypeId,
      'confidence': confidence,
      'traceability': traceability.toMap(),
      'answer_payload': answerPayload,
      'metadata': metadata,
    };
  }

  factory SmartQuizCandidate.fromMap(Map<String, Object?> map) {
    return SmartQuizCandidate(
      id: (map['id'] as String?) ?? '',
      question: (map['question'] as String?) ?? '',
      options: ((map['options'] as List?) ?? const <Object?>[])
          .map((value) => '$value'.trim())
          .toList(growable: false),
      correctIndex: (map['correct_index'] as num?)?.toInt() ?? 0,
      difficulty: (map['difficulty'] as String?) ?? 'medium',
      questionTypeId: (map['question_type_id'] as String?) ?? '',
      confidence: ((map['confidence'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        1.0,
      ),
      traceability: QuizSourceTraceModel.fromMap(
        Map<String, Object?>.from(
          (map['traceability'] as Map?) ?? const <String, Object?>{},
        ),
      ),
      answerPayload: Map<String, Object?>.from(
        (map['answer_payload'] as Map?) ?? const <String, Object?>{},
      ),
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
    );
  }
}

class SmartQuizValidationResult {
  const SmartQuizValidationResult({
    required this.isValid,
    required this.errors,
    this.correctedCandidate,
  });

  final bool isValid;
  final List<String> errors;
  final SmartQuizCandidate? correctedCandidate;
}

enum StructuredCoverageStatus { parsed, grouped, skipped, lowConfidence }

extension StructuredCoverageStatusX on StructuredCoverageStatus {
  String get id {
    switch (this) {
      case StructuredCoverageStatus.parsed:
        return 'parsed';
      case StructuredCoverageStatus.grouped:
        return 'grouped';
      case StructuredCoverageStatus.skipped:
        return 'skipped';
      case StructuredCoverageStatus.lowConfidence:
        return 'low_confidence';
    }
  }

  String get label {
    switch (this) {
      case StructuredCoverageStatus.parsed:
        return 'Parsed';
      case StructuredCoverageStatus.grouped:
        return 'Grouped';
      case StructuredCoverageStatus.skipped:
        return 'Skipped';
      case StructuredCoverageStatus.lowConfidence:
        return 'Needs Review';
    }
  }

  static StructuredCoverageStatus fromId(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in StructuredCoverageStatus.values) {
      if (status.id == normalized) {
        return status;
      }
    }
    return StructuredCoverageStatus.skipped;
  }
}

class StructuredCoverageEntry {
  const StructuredCoverageEntry({
    required this.lineIndex,
    required this.blockIndex,
    required this.text,
    required this.status,
    this.reason,
    this.topicId,
    this.sectionId,
    this.recordIds = const <String>[],
  });

  final int lineIndex;
  final int blockIndex;
  final String text;
  final StructuredCoverageStatus status;
  final String? reason;
  final String? topicId;
  final String? sectionId;
  final List<String> recordIds;

  StructuredCoverageEntry copyWith({
    int? lineIndex,
    int? blockIndex,
    String? text,
    StructuredCoverageStatus? status,
    String? reason,
    String? topicId,
    String? sectionId,
    List<String>? recordIds,
    bool clearReason = false,
    bool clearTopicId = false,
    bool clearSectionId = false,
  }) {
    return StructuredCoverageEntry(
      lineIndex: lineIndex ?? this.lineIndex,
      blockIndex: blockIndex ?? this.blockIndex,
      text: text ?? this.text,
      status: status ?? this.status,
      reason: clearReason ? null : (reason ?? this.reason),
      topicId: clearTopicId ? null : (topicId ?? this.topicId),
      sectionId: clearSectionId ? null : (sectionId ?? this.sectionId),
      recordIds: recordIds ?? this.recordIds,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'line_index': lineIndex,
      'block_index': blockIndex,
      'text': text,
      'status': status.id,
      'reason': reason,
      'topic_id': topicId,
      'section_id': sectionId,
      'record_ids': recordIds,
    };
  }

  factory StructuredCoverageEntry.fromMap(Map<String, Object?> map) {
    return StructuredCoverageEntry(
      lineIndex: (map['line_index'] as num?)?.toInt() ?? 0,
      blockIndex: (map['block_index'] as num?)?.toInt() ?? 0,
      text: (map['text'] as String?) ?? '',
      status: StructuredCoverageStatusX.fromId(
        (map['status'] as String?) ?? '',
      ),
      reason: map['reason'] as String?,
      topicId: map['topic_id'] as String?,
      sectionId: map['section_id'] as String?,
      recordIds: ((map['record_ids'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
    );
  }
}

class StructuredCoverageTopicSummary {
  const StructuredCoverageTopicSummary({
    required this.id,
    required this.label,
    required this.parsedLines,
    required this.groupedLines,
    required this.skippedLines,
    required this.lowConfidenceLines,
  });

  final String id;
  final String label;
  final int parsedLines;
  final int groupedLines;
  final int skippedLines;
  final int lowConfidenceLines;

  int get totalLines =>
      parsedLines + groupedLines + skippedLines + lowConfidenceLines;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'label': label,
      'parsed_lines': parsedLines,
      'grouped_lines': groupedLines,
      'skipped_lines': skippedLines,
      'low_confidence_lines': lowConfidenceLines,
    };
  }

  factory StructuredCoverageTopicSummary.fromMap(Map<String, Object?> map) {
    return StructuredCoverageTopicSummary(
      id: (map['id'] as String?) ?? '',
      label: (map['label'] as String?) ?? '',
      parsedLines: (map['parsed_lines'] as num?)?.toInt() ?? 0,
      groupedLines: (map['grouped_lines'] as num?)?.toInt() ?? 0,
      skippedLines: (map['skipped_lines'] as num?)?.toInt() ?? 0,
      lowConfidenceLines: (map['low_confidence_lines'] as num?)?.toInt() ?? 0,
    );
  }
}

class StructuredCoverageReport {
  const StructuredCoverageReport({
    this.entries = const <StructuredCoverageEntry>[],
    this.topics = const <StructuredCoverageTopicSummary>[],
    this.skipReasons = const <String, int>{},
    this.recordTypeCounts = const <String, int>{},
    this.uncoveredUsefulCandidates = const <StructuredCoverageEntry>[],
  });

  final List<StructuredCoverageEntry> entries;
  final List<StructuredCoverageTopicSummary> topics;
  final Map<String, int> skipReasons;
  final Map<String, int> recordTypeCounts;
  final List<StructuredCoverageEntry> uncoveredUsefulCandidates;

  int get totalLineCount => entries.length;

  int get parsedLineCount => entries
      .where((entry) => entry.status == StructuredCoverageStatus.parsed)
      .length;

  int get groupedLineCount => entries
      .where((entry) => entry.status == StructuredCoverageStatus.grouped)
      .length;

  int get skippedLineCount => entries
      .where((entry) => entry.status == StructuredCoverageStatus.skipped)
      .length;

  int get lowConfidenceLineCount => entries
      .where((entry) => entry.status == StructuredCoverageStatus.lowConfidence)
      .length;

  int get coveredLineCount => parsedLineCount + groupedLineCount;

  int get uncoveredUsefulCandidateCount => uncoveredUsefulCandidates.length;

  double get coverageRatio =>
      totalLineCount == 0 ? 0.0 : coveredLineCount / totalLineCount;

  StructuredCoverageReport copyWith({
    List<StructuredCoverageEntry>? entries,
    List<StructuredCoverageTopicSummary>? topics,
    Map<String, int>? skipReasons,
    Map<String, int>? recordTypeCounts,
    List<StructuredCoverageEntry>? uncoveredUsefulCandidates,
  }) {
    return StructuredCoverageReport(
      entries: entries ?? this.entries,
      topics: topics ?? this.topics,
      skipReasons: skipReasons ?? this.skipReasons,
      recordTypeCounts: recordTypeCounts ?? this.recordTypeCounts,
      uncoveredUsefulCandidates:
          uncoveredUsefulCandidates ?? this.uncoveredUsefulCandidates,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'entries': entries.map((entry) => entry.toMap()).toList(growable: false),
      'topics': topics.map((topic) => topic.toMap()).toList(growable: false),
      'skip_reasons': skipReasons,
      'record_type_counts': recordTypeCounts,
      'uncovered_useful_candidates': uncoveredUsefulCandidates
          .map((entry) => entry.toMap())
          .toList(growable: false),
    };
  }

  factory StructuredCoverageReport.fromMap(Map<String, Object?> map) {
    return StructuredCoverageReport(
      entries: ((map['entries'] as List?) ?? const <Object?>[])
          .whereType<Map>()
          .map(
            (entry) => StructuredCoverageEntry.fromMap(
              Map<String, Object?>.from(entry),
            ),
          )
          .toList(growable: false),
      topics: ((map['topics'] as List?) ?? const <Object?>[])
          .whereType<Map>()
          .map(
            (topic) => StructuredCoverageTopicSummary.fromMap(
              Map<String, Object?>.from(topic),
            ),
          )
          .toList(growable: false),
      skipReasons: ((map['skip_reasons'] as Map?) ?? const <Object?, Object?>{})
          .map(
            (key, value) => MapEntry(
              '$key',
              value is num ? value.toInt() : int.tryParse('$value') ?? 0,
            ),
          ),
      recordTypeCounts:
          ((map['record_type_counts'] as Map?) ?? const <Object?, Object?>{})
              .map(
                (key, value) => MapEntry(
                  '$key',
                  value is num ? value.toInt() : int.tryParse('$value') ?? 0,
                ),
              ),
      uncoveredUsefulCandidates:
          ((map['uncovered_useful_candidates'] as List?) ?? const <Object?>[])
              .whereType<Map>()
              .map(
                (entry) => StructuredCoverageEntry.fromMap(
                  Map<String, Object?>.from(entry),
                ),
              )
              .toList(growable: false),
    );
  }
}

enum SmartQuizSubjectMode {
  generalStudy,
  definitionHeavy,
  mathAlgebra,
  science,
  processHeavy,
}

extension SmartQuizSubjectModeX on SmartQuizSubjectMode {
  String get id {
    switch (this) {
      case SmartQuizSubjectMode.generalStudy:
        return 'general_study';
      case SmartQuizSubjectMode.definitionHeavy:
        return 'definition_heavy';
      case SmartQuizSubjectMode.mathAlgebra:
        return 'math_algebra';
      case SmartQuizSubjectMode.science:
        return 'science';
      case SmartQuizSubjectMode.processHeavy:
        return 'process_heavy';
    }
  }

  String get label {
    switch (this) {
      case SmartQuizSubjectMode.generalStudy:
        return 'General study mode';
      case SmartQuizSubjectMode.definitionHeavy:
        return 'Definition-heavy mode';
      case SmartQuizSubjectMode.mathAlgebra:
        return 'Math / Algebra mode';
      case SmartQuizSubjectMode.science:
        return 'Science mode';
      case SmartQuizSubjectMode.processHeavy:
        return 'Process-focused mode';
    }
  }

  static SmartQuizSubjectMode fromId(String value) {
    final normalized = value.trim().toLowerCase();
    for (final mode in SmartQuizSubjectMode.values) {
      if (mode.id == normalized) {
        return mode;
      }
    }
    return SmartQuizSubjectMode.generalStudy;
  }
}

class StructuredSourceTrace {
  const StructuredSourceTrace({
    required this.sourceRaw,
    required this.startLineIndex,
    required this.endLineIndex,
    required this.parserType,
    this.blockIndex,
    this.topicId,
    this.sectionId,
    this.groupId,
    this.sourceItemIds = const <String>[],
    this.metadata = const <String, Object?>{},
  });

  final String sourceRaw;
  final int startLineIndex;
  final int endLineIndex;
  final String parserType;
  final int? blockIndex;
  final String? topicId;
  final String? sectionId;
  final String? groupId;
  final List<String> sourceItemIds;
  final Map<String, Object?> metadata;

  StructuredSourceTrace copyWith({
    String? sourceRaw,
    int? startLineIndex,
    int? endLineIndex,
    String? parserType,
    int? blockIndex,
    String? topicId,
    String? sectionId,
    String? groupId,
    List<String>? sourceItemIds,
    Map<String, Object?>? metadata,
    bool clearBlockIndex = false,
    bool clearTopicId = false,
    bool clearSectionId = false,
    bool clearGroupId = false,
  }) {
    return StructuredSourceTrace(
      sourceRaw: sourceRaw ?? this.sourceRaw,
      startLineIndex: startLineIndex ?? this.startLineIndex,
      endLineIndex: endLineIndex ?? this.endLineIndex,
      parserType: parserType ?? this.parserType,
      blockIndex: clearBlockIndex ? null : (blockIndex ?? this.blockIndex),
      topicId: clearTopicId ? null : (topicId ?? this.topicId),
      sectionId: clearSectionId ? null : (sectionId ?? this.sectionId),
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      sourceItemIds: sourceItemIds ?? this.sourceItemIds,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'source_raw': sourceRaw,
      'start_line_index': startLineIndex,
      'end_line_index': endLineIndex,
      'parser_type': parserType,
      'block_index': blockIndex,
      'topic_id': topicId,
      'section_id': sectionId,
      'group_id': groupId,
      'source_item_ids': sourceItemIds,
      'metadata': metadata,
    };
  }

  factory StructuredSourceTrace.fromMap(Map<String, Object?> map) {
    return StructuredSourceTrace(
      sourceRaw: (map['source_raw'] as String?) ?? '',
      startLineIndex: (map['start_line_index'] as num?)?.toInt() ?? 0,
      endLineIndex:
          (map['end_line_index'] as num?)?.toInt() ??
          (map['start_line_index'] as num?)?.toInt() ??
          0,
      parserType: (map['parser_type'] as String?) ?? '',
      blockIndex: (map['block_index'] as num?)?.toInt(),
      topicId: map['topic_id'] as String?,
      sectionId: map['section_id'] as String?,
      groupId: map['group_id'] as String?,
      sourceItemIds: ((map['source_item_ids'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
    );
  }
}

class SmartQuizPipelineStageSummary {
  const SmartQuizPipelineStageSummary({
    required this.id,
    required this.label,
    required this.inputCount,
    required this.outputCount,
    this.notes = const <String>[],
  });

  final String id;
  final String label;
  final int inputCount;
  final int outputCount;
  final List<String> notes;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'label': label,
      'input_count': inputCount,
      'output_count': outputCount,
      'notes': notes,
    };
  }

  factory SmartQuizPipelineStageSummary.fromMap(Map<String, Object?> map) {
    return SmartQuizPipelineStageSummary(
      id: (map['id'] as String?) ?? '',
      label: (map['label'] as String?) ?? '',
      inputCount: (map['input_count'] as num?)?.toInt() ?? 0,
      outputCount: (map['output_count'] as num?)?.toInt() ?? 0,
      notes: ((map['notes'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
    );
  }
}

class SmartQuizDiagnostics {
  const SmartQuizDiagnostics({
    this.subjectMode = SmartQuizSubjectMode.generalStudy,
    this.stageSummaries = const <SmartQuizPipelineStageSummary>[],
    this.parserCounts = const <String, int>{},
    this.recordCounts = const <String, int>{},
    this.skippedReasonCounts = const <String, int>{},
    this.sectionCoverage = const <String, double>{},
    this.weakAreas = const <String>[],
    this.repairedRecordCount = 0,
    this.rejectedRecordCount = 0,
    this.conflictResolvedCount = 0,
    this.unresolvedConflictCount = 0,
    this.secondPassRecoveredItemCount = 0,
    this.secondPassRecoveredRecordCount = 0,
    this.validatedRecordCount = 0,
    this.rankedRecordCount = 0,
    this.metadata = const <String, Object?>{},
  });

  final SmartQuizSubjectMode subjectMode;
  final List<SmartQuizPipelineStageSummary> stageSummaries;
  final Map<String, int> parserCounts;
  final Map<String, int> recordCounts;
  final Map<String, int> skippedReasonCounts;
  final Map<String, double> sectionCoverage;
  final List<String> weakAreas;
  final int repairedRecordCount;
  final int rejectedRecordCount;
  final int conflictResolvedCount;
  final int unresolvedConflictCount;
  final int secondPassRecoveredItemCount;
  final int secondPassRecoveredRecordCount;
  final int validatedRecordCount;
  final int rankedRecordCount;
  final Map<String, Object?> metadata;

  SmartQuizDiagnostics copyWith({
    SmartQuizSubjectMode? subjectMode,
    List<SmartQuizPipelineStageSummary>? stageSummaries,
    Map<String, int>? parserCounts,
    Map<String, int>? recordCounts,
    Map<String, int>? skippedReasonCounts,
    Map<String, double>? sectionCoverage,
    List<String>? weakAreas,
    int? repairedRecordCount,
    int? rejectedRecordCount,
    int? conflictResolvedCount,
    int? unresolvedConflictCount,
    int? secondPassRecoveredItemCount,
    int? secondPassRecoveredRecordCount,
    int? validatedRecordCount,
    int? rankedRecordCount,
    Map<String, Object?>? metadata,
  }) {
    return SmartQuizDiagnostics(
      subjectMode: subjectMode ?? this.subjectMode,
      stageSummaries: stageSummaries ?? this.stageSummaries,
      parserCounts: parserCounts ?? this.parserCounts,
      recordCounts: recordCounts ?? this.recordCounts,
      skippedReasonCounts: skippedReasonCounts ?? this.skippedReasonCounts,
      sectionCoverage: sectionCoverage ?? this.sectionCoverage,
      weakAreas: weakAreas ?? this.weakAreas,
      repairedRecordCount: repairedRecordCount ?? this.repairedRecordCount,
      rejectedRecordCount: rejectedRecordCount ?? this.rejectedRecordCount,
      conflictResolvedCount:
          conflictResolvedCount ?? this.conflictResolvedCount,
      unresolvedConflictCount:
          unresolvedConflictCount ?? this.unresolvedConflictCount,
      secondPassRecoveredItemCount:
          secondPassRecoveredItemCount ?? this.secondPassRecoveredItemCount,
      secondPassRecoveredRecordCount:
          secondPassRecoveredRecordCount ?? this.secondPassRecoveredRecordCount,
      validatedRecordCount: validatedRecordCount ?? this.validatedRecordCount,
      rankedRecordCount: rankedRecordCount ?? this.rankedRecordCount,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'subject_mode': subjectMode.id,
      'stage_summaries': stageSummaries
          .map((summary) => summary.toMap())
          .toList(growable: false),
      'parser_counts': parserCounts,
      'record_counts': recordCounts,
      'skipped_reason_counts': skippedReasonCounts,
      'section_coverage': sectionCoverage,
      'weak_areas': weakAreas,
      'repaired_record_count': repairedRecordCount,
      'rejected_record_count': rejectedRecordCount,
      'conflict_resolved_count': conflictResolvedCount,
      'unresolved_conflict_count': unresolvedConflictCount,
      'second_pass_recovered_item_count': secondPassRecoveredItemCount,
      'second_pass_recovered_record_count': secondPassRecoveredRecordCount,
      'validated_record_count': validatedRecordCount,
      'ranked_record_count': rankedRecordCount,
      'metadata': metadata,
    };
  }

  factory SmartQuizDiagnostics.fromMap(Map<String, Object?> map) {
    return SmartQuizDiagnostics(
      subjectMode: SmartQuizSubjectModeX.fromId(
        (map['subject_mode'] as String?) ?? '',
      ),
      stageSummaries: ((map['stage_summaries'] as List?) ?? const <Object?>[])
          .whereType<Map>()
          .map(
            (summary) => SmartQuizPipelineStageSummary.fromMap(
              Map<String, Object?>.from(summary),
            ),
          )
          .toList(growable: false),
      parserCounts:
          ((map['parser_counts'] as Map?) ?? const <Object?, Object?>{}).map(
            (key, value) => MapEntry(
              '$key',
              value is num ? value.toInt() : int.tryParse('$value') ?? 0,
            ),
          ),
      recordCounts:
          ((map['record_counts'] as Map?) ?? const <Object?, Object?>{}).map(
            (key, value) => MapEntry(
              '$key',
              value is num ? value.toInt() : int.tryParse('$value') ?? 0,
            ),
          ),
      skippedReasonCounts:
          ((map['skipped_reason_counts'] as Map?) ?? const <Object?, Object?>{})
              .map(
                (key, value) => MapEntry(
                  '$key',
                  value is num ? value.toInt() : int.tryParse('$value') ?? 0,
                ),
              ),
      sectionCoverage:
          ((map['section_coverage'] as Map?) ?? const <Object?, Object?>{}).map(
            (key, value) => MapEntry(
              '$key',
              value is num ? value.toDouble() : double.tryParse('$value') ?? 0,
            ),
          ),
      weakAreas: ((map['weak_areas'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      repairedRecordCount: (map['repaired_record_count'] as num?)?.toInt() ?? 0,
      rejectedRecordCount: (map['rejected_record_count'] as num?)?.toInt() ?? 0,
      conflictResolvedCount:
          (map['conflict_resolved_count'] as num?)?.toInt() ?? 0,
      unresolvedConflictCount:
          (map['unresolved_conflict_count'] as num?)?.toInt() ?? 0,
      secondPassRecoveredItemCount:
          (map['second_pass_recovered_item_count'] as num?)?.toInt() ?? 0,
      secondPassRecoveredRecordCount:
          (map['second_pass_recovered_record_count'] as num?)?.toInt() ?? 0,
      validatedRecordCount:
          (map['validated_record_count'] as num?)?.toInt() ?? 0,
      rankedRecordCount: (map['ranked_record_count'] as num?)?.toInt() ?? 0,
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
    );
  }
}

enum StructuredRecordType {
  termDefinition,
  conceptExplanation,
  formulaExplanation,
  variableMeaning,
  theoremRuleStatement,
  questionAnswer,
  statementFact,
  categoryItems,
  processSteps,
  functionPurpose,
  compareContrast,
  causeEffect,
  acronymMeaning,
  exampleConcept,
  truthStatement,
  promptKeyPoints,
  matchingPairs,
}

extension StructuredRecordTypeX on StructuredRecordType {
  String get id {
    switch (this) {
      case StructuredRecordType.termDefinition:
        return 'term_definition';
      case StructuredRecordType.conceptExplanation:
        return 'concept_explanation';
      case StructuredRecordType.formulaExplanation:
        return 'formula_explanation';
      case StructuredRecordType.variableMeaning:
        return 'variable_meaning';
      case StructuredRecordType.theoremRuleStatement:
        return 'theorem_rule_statement';
      case StructuredRecordType.questionAnswer:
        return 'question_answer';
      case StructuredRecordType.statementFact:
        return 'statement_fact';
      case StructuredRecordType.categoryItems:
        return 'category_items';
      case StructuredRecordType.processSteps:
        return 'process_steps';
      case StructuredRecordType.functionPurpose:
        return 'function_purpose';
      case StructuredRecordType.compareContrast:
        return 'compare_contrast';
      case StructuredRecordType.causeEffect:
        return 'cause_effect';
      case StructuredRecordType.acronymMeaning:
        return 'acronym_meaning';
      case StructuredRecordType.exampleConcept:
        return 'example_concept';
      case StructuredRecordType.truthStatement:
        return 'truth_statement';
      case StructuredRecordType.promptKeyPoints:
        return 'prompt_keypoints';
      case StructuredRecordType.matchingPairs:
        return 'matching_pairs';
    }
  }

  String get label {
    switch (this) {
      case StructuredRecordType.termDefinition:
        return 'Term / Definition';
      case StructuredRecordType.conceptExplanation:
        return 'Concept / Explanation';
      case StructuredRecordType.formulaExplanation:
        return 'Formula / Explanation';
      case StructuredRecordType.variableMeaning:
        return 'Variable / Meaning';
      case StructuredRecordType.theoremRuleStatement:
        return 'Theorem / Rule';
      case StructuredRecordType.questionAnswer:
        return 'Question / Answer';
      case StructuredRecordType.statementFact:
        return 'Statement / Fact';
      case StructuredRecordType.categoryItems:
        return 'Category / Items';
      case StructuredRecordType.processSteps:
        return 'Process / Steps';
      case StructuredRecordType.functionPurpose:
        return 'Function / Purpose';
      case StructuredRecordType.compareContrast:
        return 'Compare / Contrast';
      case StructuredRecordType.causeEffect:
        return 'Cause / Effect';
      case StructuredRecordType.acronymMeaning:
        return 'Acronym / Meaning';
      case StructuredRecordType.exampleConcept:
        return 'Example / Concept';
      case StructuredRecordType.truthStatement:
        return 'Truth Statement';
      case StructuredRecordType.promptKeyPoints:
        return 'Prompt / Key Points';
      case StructuredRecordType.matchingPairs:
        return 'Pair A / Pair B';
    }
  }

  List<QuizType> get supportedQuizTypes {
    switch (this) {
      case StructuredRecordType.termDefinition:
        return const <QuizType>[
          QuizType.identification,
          QuizType.flashcard,
          QuizType.fillInTheBlanks,
          QuizType.multipleChoice,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.conceptExplanation:
        return const <QuizType>[
          QuizType.identification,
          QuizType.flashcard,
          QuizType.evaluation,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.formulaExplanation:
        return const <QuizType>[
          QuizType.identification,
          QuizType.fillInTheBlanks,
          QuizType.multipleChoice,
        ];
      case StructuredRecordType.variableMeaning:
        return const <QuizType>[
          QuizType.matching,
          QuizType.identification,
          QuizType.fillInTheBlanks,
        ];
      case StructuredRecordType.theoremRuleStatement:
        return const <QuizType>[
          QuizType.trueFalse,
          QuizType.fillInTheBlanks,
          QuizType.identification,
        ];
      case StructuredRecordType.questionAnswer:
        return const <QuizType>[
          QuizType.flashcard,
          QuizType.identification,
          QuizType.evaluation,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.statementFact:
        return const <QuizType>[
          QuizType.fillInTheBlanks,
          QuizType.trueFalse,
          QuizType.identification,
          QuizType.multipleChoice,
          QuizType.flashcard,
        ];
      case StructuredRecordType.categoryItems:
        return const <QuizType>[
          QuizType.multipleResponse,
          QuizType.matching,
          QuizType.identification,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.processSteps:
        return const <QuizType>[
          QuizType.matching,
          QuizType.fillInTheBlanks,
          QuizType.evaluation,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.functionPurpose:
        return const <QuizType>[
          QuizType.identification,
          QuizType.multipleChoice,
          QuizType.flashcard,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.compareContrast:
        return const <QuizType>[
          QuizType.evaluation,
          QuizType.multipleChoice,
          QuizType.matching,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.causeEffect:
        return const <QuizType>[
          QuizType.evaluation,
          QuizType.fillInTheBlanks,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.acronymMeaning:
        return const <QuizType>[
          QuizType.matching,
          QuizType.identification,
          QuizType.flashcard,
        ];
      case StructuredRecordType.exampleConcept:
        return const <QuizType>[
          QuizType.matching,
          QuizType.multipleChoice,
          QuizType.identification,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.truthStatement:
        return const <QuizType>[QuizType.trueFalse];
      case StructuredRecordType.promptKeyPoints:
        return const <QuizType>[QuizType.evaluation];
      case StructuredRecordType.matchingPairs:
        return const <QuizType>[QuizType.matching];
    }
  }

  static StructuredRecordType fromId(String value) {
    final normalized = value.trim().toLowerCase();
    switch (normalized) {
      case 'concept_example':
        return StructuredRecordType.exampleConcept;
      case 'statement_truth':
        return StructuredRecordType.truthStatement;
      case 'prompt_key_points':
        return StructuredRecordType.promptKeyPoints;
    }
    for (final type in StructuredRecordType.values) {
      if (type.id == normalized) {
        return type;
      }
    }
    return StructuredRecordType.statementFact;
  }
}

class StructuredQuizRecord {
  const StructuredQuizRecord({
    required this.id,
    required this.sourceRaw,
    required this.sourceIndex,
    this.sourceEndIndex,
    this.sourceTrace,
    required this.type,
    required this.title,
    required this.content,
    required this.confidence,
    this.topicId,
    this.sectionId,
    this.groupId,
    this.coverageTags = const <String>[],
    this.sourceItemIds = const <String>[],
    this.fields = const <String, Object?>{},
    this.metadata = const <String, Object?>{},
    this.isEnabled = true,
  });

  final String id;
  final String sourceRaw;
  final int sourceIndex;
  final int? sourceEndIndex;
  final StructuredSourceTrace? sourceTrace;
  final StructuredRecordType type;
  final String title;
  final String content;
  final double confidence;
  final String? topicId;
  final String? sectionId;
  final String? groupId;
  final List<String> coverageTags;
  final List<String> sourceItemIds;
  final Map<String, Object?> fields;
  final Map<String, Object?> metadata;
  final bool isEnabled;

  List<QuizType> get supportedQuizTypes => type.supportedQuizTypes;

  StructuredQuizRecord copyWith({
    String? id,
    String? sourceRaw,
    int? sourceIndex,
    int? sourceEndIndex,
    StructuredSourceTrace? sourceTrace,
    StructuredRecordType? type,
    String? title,
    String? content,
    double? confidence,
    String? topicId,
    String? sectionId,
    String? groupId,
    List<String>? coverageTags,
    List<String>? sourceItemIds,
    Map<String, Object?>? fields,
    Map<String, Object?>? metadata,
    bool? isEnabled,
    bool clearGroupId = false,
    bool clearTopicId = false,
    bool clearSectionId = false,
  }) {
    return StructuredQuizRecord(
      id: id ?? this.id,
      sourceRaw: sourceRaw ?? this.sourceRaw,
      sourceIndex: sourceIndex ?? this.sourceIndex,
      sourceEndIndex: sourceEndIndex ?? this.sourceEndIndex,
      sourceTrace: sourceTrace ?? this.sourceTrace,
      type: type ?? this.type,
      title: title ?? this.title,
      content: content ?? this.content,
      confidence: confidence ?? this.confidence,
      topicId: clearTopicId ? null : (topicId ?? this.topicId),
      sectionId: clearSectionId ? null : (sectionId ?? this.sectionId),
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      coverageTags: coverageTags ?? this.coverageTags,
      sourceItemIds: sourceItemIds ?? this.sourceItemIds,
      fields: fields ?? this.fields,
      metadata: metadata ?? this.metadata,
      isEnabled: isEnabled ?? this.isEnabled,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'source_raw': sourceRaw,
      'source_index': sourceIndex,
      'source_end_index': sourceEndIndex,
      'source_trace': sourceTrace?.toMap(),
      'type': type.id,
      'title': title,
      'content': content,
      'confidence': confidence,
      'topic_id': topicId,
      'section_id': sectionId,
      'group_id': groupId,
      'coverage_tags': coverageTags,
      'source_item_ids': sourceItemIds,
      'fields': fields,
      'metadata': metadata,
      'is_enabled': isEnabled,
    };
  }

  factory StructuredQuizRecord.fromMap(Map<String, Object?> map) {
    return StructuredQuizRecord(
      id: (map['id'] as String?) ?? '',
      sourceRaw: (map['source_raw'] as String?) ?? '',
      sourceIndex: (map['source_index'] as num?)?.toInt() ?? 0,
      sourceEndIndex: (map['source_end_index'] as num?)?.toInt(),
      sourceTrace: map['source_trace'] is Map
          ? StructuredSourceTrace.fromMap(
              Map<String, Object?>.from(map['source_trace'] as Map),
            )
          : null,
      type: StructuredRecordTypeX.fromId((map['type'] as String?) ?? ''),
      title: (map['title'] as String?) ?? '',
      content: (map['content'] as String?) ?? '',
      confidence: ((map['confidence'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        1.0,
      ),
      topicId: map['topic_id'] as String?,
      sectionId: map['section_id'] as String?,
      groupId: map['group_id'] as String?,
      coverageTags: ((map['coverage_tags'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      sourceItemIds: ((map['source_item_ids'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      fields: Map<String, Object?>.from(
        (map['fields'] as Map?) ?? const <String, Object?>{},
      ),
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
      isEnabled: map['is_enabled'] as bool? ?? true,
    );
  }
}

class SmartQuizPreview {
  const SmartQuizPreview({
    required this.fingerprint,
    required this.rawText,
    required this.normalizedText,
    required this.items,
    required this.groups,
    this.records = const <StructuredQuizRecord>[],
    this.coverage = const StructuredCoverageReport(),
    this.diagnostics = const SmartQuizDiagnostics(),
    required this.estimatedQuestionCount,
    required this.averageConfidence,
    this.metadata = const <String, Object?>{},
  });

  final String fingerprint;
  final String rawText;
  final String normalizedText;
  final List<ParsedContentItem> items;
  final List<TopicGroup> groups;
  final List<StructuredQuizRecord> records;
  final StructuredCoverageReport coverage;
  final SmartQuizDiagnostics diagnostics;
  final int estimatedQuestionCount;
  final double averageConfidence;
  final Map<String, Object?> metadata;

  Map<String, int> get typeCounts {
    final counts = <String, int>{};
    for (final item in items) {
      counts[item.type.id] = (counts[item.type.id] ?? 0) + 1;
    }
    return counts;
  }

  List<ParsedContentItem> get enabledItems =>
      items.where((item) => item.isEnabled).toList(growable: false);

  List<StructuredQuizRecord> get enabledRecords =>
      records.where((record) => record.isEnabled).toList(growable: false);

  SmartQuizPreview copyWith({
    String? fingerprint,
    String? rawText,
    String? normalizedText,
    List<ParsedContentItem>? items,
    List<TopicGroup>? groups,
    List<StructuredQuizRecord>? records,
    StructuredCoverageReport? coverage,
    SmartQuizDiagnostics? diagnostics,
    int? estimatedQuestionCount,
    double? averageConfidence,
    Map<String, Object?>? metadata,
  }) {
    return SmartQuizPreview(
      fingerprint: fingerprint ?? this.fingerprint,
      rawText: rawText ?? this.rawText,
      normalizedText: normalizedText ?? this.normalizedText,
      items: items ?? this.items,
      groups: groups ?? this.groups,
      records: records ?? this.records,
      coverage: coverage ?? this.coverage,
      diagnostics: diagnostics ?? this.diagnostics,
      estimatedQuestionCount:
          estimatedQuestionCount ?? this.estimatedQuestionCount,
      averageConfidence: averageConfidence ?? this.averageConfidence,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'fingerprint': fingerprint,
      'raw_text': rawText,
      'normalized_text': normalizedText,
      'items': items.map((item) => item.toMap()).toList(growable: false),
      'groups': groups.map((group) => group.toMap()).toList(growable: false),
      'records': records
          .map((record) => record.toMap())
          .toList(growable: false),
      'coverage': coverage.toMap(),
      'diagnostics': diagnostics.toMap(),
      'estimated_question_count': estimatedQuestionCount,
      'average_confidence': averageConfidence,
      'metadata': metadata,
    };
  }

  factory SmartQuizPreview.fromMap(Map<String, Object?> map) {
    return SmartQuizPreview(
      fingerprint: (map['fingerprint'] as String?) ?? '',
      rawText: (map['raw_text'] as String?) ?? '',
      normalizedText: (map['normalized_text'] as String?) ?? '',
      items: ((map['items'] as List?) ?? const <Object?>[])
          .whereType<Map>()
          .map(
            (item) =>
                ParsedContentItem.fromMap(Map<String, Object?>.from(item)),
          )
          .toList(growable: false),
      groups: ((map['groups'] as List?) ?? const <Object?>[])
          .whereType<Map>()
          .map((group) => TopicGroup.fromMap(Map<String, Object?>.from(group)))
          .toList(growable: false),
      records: ((map['records'] as List?) ?? const <Object?>[])
          .whereType<Map>()
          .map(
            (record) =>
                StructuredQuizRecord.fromMap(Map<String, Object?>.from(record)),
          )
          .toList(growable: false),
      coverage: map['coverage'] is Map
          ? StructuredCoverageReport.fromMap(
              Map<String, Object?>.from(map['coverage'] as Map),
            )
          : const StructuredCoverageReport(),
      diagnostics: map['diagnostics'] is Map
          ? SmartQuizDiagnostics.fromMap(
              Map<String, Object?>.from(map['diagnostics'] as Map),
            )
          : const SmartQuizDiagnostics(),
      estimatedQuestionCount:
          (map['estimated_question_count'] as num?)?.toInt() ?? 0,
      averageConfidence:
          ((map['average_confidence'] as num?)?.toDouble() ?? 0.0).clamp(
            0.0,
            1.0,
          ),
      metadata: Map<String, Object?>.from(
        (map['metadata'] as Map?) ?? const <String, Object?>{},
      ),
    );
  }
}

class SmartQuizGenerationResult {
  const SmartQuizGenerationResult({
    required this.preview,
    required this.candidates,
    required this.discardedCount,
    required this.validationWarnings,
    required this.usedFallbackCount,
  });

  final SmartQuizPreview preview;
  final List<SmartQuizCandidate> candidates;
  final int discardedCount;
  final List<String> validationWarnings;
  final int usedFallbackCount;
}
