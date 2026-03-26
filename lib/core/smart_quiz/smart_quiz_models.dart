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
      type != ParsedContentType.groupedHeading && type != ParsedContentType.unknown;

  String get displayTitle =>
      title.trim().isEmpty ? type.label : title.trim();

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
      confidenceScore:
          ((map['confidence_score'] as num?)?.toDouble() ?? 0.0).clamp(
            0.0,
            1.0,
          ),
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

enum StructuredRecordType {
  termDefinition,
  questionAnswer,
  conceptExample,
  categoryItems,
  statementTruth,
  promptKeyPoints,
  matchingPairs,
}

extension StructuredRecordTypeX on StructuredRecordType {
  String get id {
    switch (this) {
      case StructuredRecordType.termDefinition:
        return 'term_definition';
      case StructuredRecordType.questionAnswer:
        return 'question_answer';
      case StructuredRecordType.conceptExample:
        return 'concept_example';
      case StructuredRecordType.categoryItems:
        return 'category_items';
      case StructuredRecordType.statementTruth:
        return 'statement_truth';
      case StructuredRecordType.promptKeyPoints:
        return 'prompt_key_points';
      case StructuredRecordType.matchingPairs:
        return 'matching_pairs';
    }
  }

  String get label {
    switch (this) {
      case StructuredRecordType.termDefinition:
        return 'Term / Definition';
      case StructuredRecordType.questionAnswer:
        return 'Question / Answer';
      case StructuredRecordType.conceptExample:
        return 'Concept / Example';
      case StructuredRecordType.categoryItems:
        return 'Category / Items';
      case StructuredRecordType.statementTruth:
        return 'Statement / Truth';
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
          QuizType.evaluation,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.questionAnswer:
        return const <QuizType>[
          QuizType.flashcard,
          QuizType.identification,
          QuizType.evaluation,
          QuizType.multipleChoice,
          QuizType.fillInTheBlanks,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.conceptExample:
        return const <QuizType>[
          QuizType.matching,
          QuizType.multipleChoice,
          QuizType.flashcard,
          QuizType.identification,
          QuizType.fillInTheBlanks,
          QuizType.trueFalse,
        ];
      case StructuredRecordType.categoryItems:
        return const <QuizType>[
          QuizType.multipleResponse,
          QuizType.matching,
          QuizType.fillInTheBlanks,
          QuizType.identification,
          QuizType.flashcard,
        ];
      case StructuredRecordType.statementTruth:
        return const <QuizType>[
          QuizType.trueFalse,
          QuizType.fillInTheBlanks,
          QuizType.identification,
          QuizType.multipleChoice,
          QuizType.flashcard,
          QuizType.evaluation,
        ];
      case StructuredRecordType.promptKeyPoints:
        return const <QuizType>[
          QuizType.evaluation,
          QuizType.flashcard,
        ];
      case StructuredRecordType.matchingPairs:
        return const <QuizType>[
          QuizType.matching,
          QuizType.multipleChoice,
        ];
    }
  }

  static StructuredRecordType fromId(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in StructuredRecordType.values) {
      if (type.id == normalized) {
        return type;
      }
    }
    return StructuredRecordType.statementTruth;
  }
}

class StructuredQuizRecord {
  const StructuredQuizRecord({
    required this.id,
    required this.sourceRaw,
    required this.sourceIndex,
    required this.type,
    required this.title,
    required this.content,
    required this.confidence,
    this.groupId,
    this.sourceItemIds = const <String>[],
    this.fields = const <String, Object?>{},
    this.metadata = const <String, Object?>{},
    this.isEnabled = true,
  });

  final String id;
  final String sourceRaw;
  final int sourceIndex;
  final StructuredRecordType type;
  final String title;
  final String content;
  final double confidence;
  final String? groupId;
  final List<String> sourceItemIds;
  final Map<String, Object?> fields;
  final Map<String, Object?> metadata;
  final bool isEnabled;

  List<QuizType> get supportedQuizTypes => type.supportedQuizTypes;

  StructuredQuizRecord copyWith({
    String? id,
    String? sourceRaw,
    int? sourceIndex,
    StructuredRecordType? type,
    String? title,
    String? content,
    double? confidence,
    String? groupId,
    List<String>? sourceItemIds,
    Map<String, Object?>? fields,
    Map<String, Object?>? metadata,
    bool? isEnabled,
    bool clearGroupId = false,
  }) {
    return StructuredQuizRecord(
      id: id ?? this.id,
      sourceRaw: sourceRaw ?? this.sourceRaw,
      sourceIndex: sourceIndex ?? this.sourceIndex,
      type: type ?? this.type,
      title: title ?? this.title,
      content: content ?? this.content,
      confidence: confidence ?? this.confidence,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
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
      'type': type.id,
      'title': title,
      'content': content,
      'confidence': confidence,
      'group_id': groupId,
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
      type: StructuredRecordTypeX.fromId((map['type'] as String?) ?? ''),
      title: (map['title'] as String?) ?? '',
      content: (map['content'] as String?) ?? '',
      confidence: ((map['confidence'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        1.0,
      ),
      groupId: map['group_id'] as String?,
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
      estimatedQuestionCount: estimatedQuestionCount ?? this.estimatedQuestionCount,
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
          .map((item) => ParsedContentItem.fromMap(Map<String, Object?>.from(item)))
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
