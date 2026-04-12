import 'package:flutter/material.dart';

import '../../../core/models/quiz_type.dart';
import '../../../core/services/quiz_generator_service.dart';
import '../../../core/smart_quiz/smart_quiz_models.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';

String _safeTextValue(Object? value) {
  if (value == null) {
    return '';
  }
  return '$value'.trim();
}

List<Object?> _safeObjectList(Object? value) {
  if (value is List) {
    return List<Object?>.from(value);
  }
  return const <Object?>[];
}

bool _safeBoolValue(Object? value, {bool fallback = false}) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  final normalized = _safeTextValue(value).toLowerCase();
  if (normalized == 'true' || normalized == 'yes' || normalized == '1') {
    return true;
  }
  if (normalized == 'false' || normalized == 'no' || normalized == '0') {
    return false;
  }
  return fallback;
}

double _safeUnitInterval(double value, {double fallback = 0.0}) {
  final normalizedFallback = !fallback.isFinite
      ? 0.0
      : (fallback < 0.0)
      ? 0.0
      : (fallback > 1.0)
      ? 1.0
      : fallback;
  if (!value.isFinite) {
    return normalizedFallback;
  }
  if (value < 0.0) {
    return 0.0;
  }
  if (value > 1.0) {
    return 1.0;
  }
  return value;
}

int _safeConfidencePercent(double value, {int fallback = 0}) {
  final boundedFallback = fallback < 0
      ? 0
      : fallback > 100
      ? 100
      : fallback;
  return (_safeUnitInterval(value, fallback: boundedFallback / 100) * 100)
      .round();
}

String _subjectModeLabel(SmartQuizSubjectMode mode) {
  switch (mode) {
    case SmartQuizSubjectMode.generalStudy:
      return 'General study';
    case SmartQuizSubjectMode.definitionHeavy:
      return 'Definition-heavy';
    case SmartQuizSubjectMode.mathAlgebra:
      return 'Math / Algebra';
    case SmartQuizSubjectMode.science:
      return 'Science';
    case SmartQuizSubjectMode.processHeavy:
      return 'Process-heavy';
  }
}

String _parserLabel(String raw) {
  final value = _safeTextValue(raw);
  if (value.isEmpty) {
    return 'Unknown parser';
  }
  return value
      .replaceAll('_parser', '')
      .replaceAll('_', ' ')
      .split(' ')
      .where((part) => part.trim().isNotEmpty)
      .map(
        (part) => '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}',
      )
      .join(' ');
}

String _lineRangeLabel({required int startLineIndex, int? endLineIndex}) {
  final safeStart = startLineIndex < 0 ? 0 : startLineIndex;
  final safeEnd = endLineIndex == null || endLineIndex < safeStart
      ? safeStart
      : endLineIndex;
  if (safeEnd <= safeStart) {
    return 'Line ${safeStart + 1}';
  }
  return 'Lines ${safeStart + 1}-${safeEnd + 1}';
}

String _recordQualityHint(StructuredQuizRecord record) {
  final generationSafety = record.metadata['generation_safety_score'];
  final safetyValue = generationSafety is num
      ? generationSafety.toDouble()
      : double.tryParse('$generationSafety') ?? record.confidence;
  final exactMode = _safeBoolValue(record.metadata['exact_mode_recommended']);
  if (safetyValue >= 0.88) {
    return exactMode
        ? 'Ready, exact wording preferred'
        : 'Ready for transformation';
  }
  if (safetyValue >= 0.68) {
    return exactMode
        ? 'Review with exact wording'
        : 'Review before transformation';
  }
  return 'Needs careful review';
}

String _prettyTraceLabel(String raw, {String prefix = ''}) {
  final value = _safeTextValue(raw);
  if (value.isEmpty) {
    return '';
  }
  final normalized = value
      .replaceAll(RegExp(r'^topic[-_]?'), '')
      .replaceAll(RegExp(r'^section[-_]?'), '')
      .replaceAll(RegExp(r'^block[-_]?'), '')
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .trim();
  if (normalized.isEmpty) {
    return '';
  }
  final label = normalized
      .split(' ')
      .where((part) => part.trim().isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
  return prefix.isEmpty ? label : '$prefix: $label';
}

String _recordEvidenceLabel(StructuredQuizRecord record) {
  final evidence = record.metadata['definition_evidence_score'];
  final value = evidence is num
      ? evidence.toDouble()
      : double.tryParse('$evidence') ?? record.confidence;
  return 'Evidence ${_safeConfidencePercent(value)}%';
}

class SmartQuizPreviewScreen extends StatefulWidget {
  const SmartQuizPreviewScreen({
    super.key,
    required this.initialPreview,
    required this.difficulty,
    required this.quizTypes,
    required this.usesOfflineExtraction,
    required this.modeLabel,
    this.quizGeneratorService,
  });

  final SmartQuizPreview initialPreview;
  final String difficulty;
  final Set<QuizType> quizTypes;
  final bool usesOfflineExtraction;
  final String modeLabel;
  final QuizGeneratorService? quizGeneratorService;

  @override
  State<SmartQuizPreviewScreen> createState() => _SmartQuizPreviewScreenState();
}

class _SmartQuizPreviewScreenState extends State<SmartQuizPreviewScreen> {
  static const _cardRadius = AppLayoutTokens.cardRadius;
  static const _maxSyncPreviewRecoveryChars = 8000;
  static const _quizTypeFilterOrder = <QuizType>[
    QuizType.trueFalse,
    QuizType.identification,
    QuizType.multipleChoice,
    QuizType.fillInTheBlanks,
    QuizType.matching,
    QuizType.flashcard,
    QuizType.evaluation,
    QuizType.multipleResponse,
  ];

  late final QuizGeneratorService _quizGeneratorService;
  late SmartQuizPreview _basePreview;
  late List<ParsedContentItem> _items;
  late List<TopicGroup> _groups;
  late List<StructuredQuizRecord> _records;
  late List<SmartQuizCandidate> _generatedCandidates;
  late final ScrollController _contentScrollController;
  final Set<String> _suppressedAutoCandidateIds = <String>{};
  bool _isRecoveringPreviewContent = false;
  bool _attemptedPreviewRecovery = false;
  QuizType? _selectedRecordQuizTypeFilter;
  QuizType? _selectedQuizTypeFilter;

  @override
  void initState() {
    super.initState();
    _contentScrollController = ScrollController(keepScrollOffset: false);
    _quizGeneratorService =
        widget.quizGeneratorService ?? QuizGeneratorService();
    _applyPreviewSnapshot(
      _prepareInitialPreview(widget.initialPreview),
      preferSerializedCandidates: true,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_contentScrollController.hasClients) {
        return;
      }
      _contentScrollController.jumpTo(0);
    });
    _schedulePreviewRecoveryIfNeeded();
  }

  @override
  void dispose() {
    _contentScrollController.dispose();
    super.dispose();
  }

  void _applyPreviewSnapshot(
    SmartQuizPreview preview, {
    required bool preferSerializedCandidates,
  }) {
    _basePreview = preview;
    _items = preview.items.map((item) => item.copyWith()).toList(growable: true)
      ..sort((left, right) => left.sourceIndex.compareTo(right.sourceIndex));
    _groups =
        preview.groups.map((group) => group.copyWith()).toList(growable: true)
          ..sort((left, right) => left.title.compareTo(right.title));
    _records =
        preview.records
            .map((record) => record.copyWith())
            .toList(growable: true)
          ..sort(
            (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
          );
    _generatedCandidates = _buildGeneratedCandidates(
      _currentPreview,
      preferSerializedCandidates: preferSerializedCandidates,
    );
  }

  String get _previewSourceText {
    final normalized = _basePreview.normalizedText.trim();
    if (normalized.isNotEmpty) {
      return normalized;
    }
    return _basePreview.rawText.trim();
  }

  bool get _needsPreviewRecovery =>
      _previewSourceText.isNotEmpty &&
      (_items.isEmpty ||
        _groups.isEmpty ||
        _records.isEmpty ||
        _basePreview.coverage.totalLineCount <= 0);

  void _schedulePreviewRecoveryIfNeeded() {
    if (_attemptedPreviewRecovery || !_needsPreviewRecovery) {
      return;
    }
    _attemptedPreviewRecovery = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _recoverPreviewContent();
    });
  }

  Future<void> _recoverPreviewContent() async {
    if (_isRecoveringPreviewContent || !_needsPreviewRecovery) {
      return;
    }

    setState(() {
      _isRecoveringPreviewContent = true;
    });

    try {
      final recovered = _prepareInitialPreview(
        await _quizGeneratorService.buildPreview(
          noteText: _previewSourceText,
          quizTypes: widget.quizTypes,
          difficulty: widget.difficulty,
          preserveSourceWording: true,
          forceRefresh: true,
        ),
      );
      if (!mounted) {
        return;
      }
      if (recovered.items.isEmpty &&
          recovered.groups.isEmpty &&
          recovered.records.isEmpty) {
        return;
      }
      setState(() {
        _applyPreviewSnapshot(
          recovered.copyWith(
            metadata: {
              ...recovered.metadata,
              'preview_rehydrated_for_display': true,
            },
          ),
          preferSerializedCandidates: true,
        );
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_contentScrollController.hasClients) {
          return;
        }
        _contentScrollController.jumpTo(0);
      });
    } catch (_) {
      // Keep the current preview snapshot if recovery does not improve it.
    } finally {
      if (mounted) {
        setState(() {
          _isRecoveringPreviewContent = false;
        });
      }
    }
  }

  List<StructuredQuizRecord> get _enabledRecords =>
      _records.where((record) => record.isEnabled).toList(growable: false);

  List<ParsedContentItem> get _enabledItems =>
      _items.where((item) => item.isEnabled).toList(growable: false);

  List<QuizType> get _availableRecordQuizTypeFilters {
    return List<QuizType>.from(_quizTypeFilterOrder, growable: false);
  }

  List<QuizType> get _availableQuizTypeFilters {
    return List<QuizType>.from(_quizTypeFilterOrder, growable: false);
  }

  List<SmartQuizCandidate> get _filteredCandidates {
    final selectedType = _selectedQuizTypeFilter;
    final filtered = selectedType == null
        ? _generatedCandidates
        : _generatedCandidates
              .where((candidate) => candidate.questionTypeId == selectedType.id)
              .toList(growable: false);
    return _sortCandidatesForDisplay(filtered);
  }

  Map<QuizType, List<SmartQuizCandidate>> get _candidatesGroupedByType {
    final grouped = <QuizType, List<SmartQuizCandidate>>{
      for (final type in _availableQuizTypeFilters)
        type: <SmartQuizCandidate>[],
    };
    for (final candidate in _generatedCandidates) {
      final type = QuizTypeX.fromId(candidate.questionTypeId);
      if (type == null) {
        continue;
      }
      grouped.putIfAbsent(type, () => <SmartQuizCandidate>[]).add(candidate);
    }
    for (final type in grouped.keys) {
      grouped[type] = _sortCandidatesForDisplay(grouped[type]!);
    }
    return grouped;
  }

  Map<QuizType, List<StructuredQuizRecord>> get _recordsGroupedByType {
    final grouped = <QuizType, List<StructuredQuizRecord>>{
      for (final type in _availableRecordQuizTypeFilters)
        type: <StructuredQuizRecord>[],
    };
    for (final record in _enabledRecords) {
      final type = _primaryQuizTypeForRecord(record);
      if (type == null) {
        continue;
      }
      grouped.putIfAbsent(type, () => <StructuredQuizRecord>[]).add(record);
    }
    for (final type in grouped.keys) {
      grouped[type] = grouped[type]!..sort(_compareStructuredRecordsForDisplay);
    }
    return grouped;
  }

  List<StructuredQuizRecord> get _filteredRecords {
    final selectedType = _selectedRecordQuizTypeFilter;
    final filtered = selectedType == null
        ? _enabledRecords
        : _enabledRecords
              .where(
                (record) => _primaryQuizTypeForRecord(record) == selectedType,
              )
              .toList(growable: false);
    final sorted = filtered.toList(growable: false)
      ..sort(_compareStructuredRecordsForDisplay);
    return sorted;
  }

  List<SmartQuizCandidate> _sortCandidatesForDisplay(
    Iterable<SmartQuizCandidate> candidates,
  ) {
    final sorted = candidates.toList(growable: false)
      ..sort((left, right) {
        final typeCompare = _quizTypeOrderForCandidate(
          left,
        ).compareTo(_quizTypeOrderForCandidate(right));
        if (typeCompare != 0) {
          return typeCompare;
        }
        final sourceCompare = left.traceability.sourceIndex.compareTo(
          right.traceability.sourceIndex,
        );
        if (sourceCompare != 0) {
          return sourceCompare;
        }
        final confidenceCompare = _safeUnitInterval(
          right.confidence,
        ).compareTo(_safeUnitInterval(left.confidence));
        if (confidenceCompare != 0) {
          return confidenceCompare;
        }
        return left.question.toLowerCase().compareTo(
          right.question.toLowerCase(),
        );
      });
    return sorted;
  }

  int _quizTypeOrderForCandidate(SmartQuizCandidate candidate) {
    final type = QuizTypeX.fromId(candidate.questionTypeId);
    if (type == null) {
      return _quizTypeFilterOrder.length + 1;
    }
    final configured = _quizTypeFilterOrder.indexOf(type);
    if (configured >= 0) {
      return configured;
    }
    final fallback = QuizType.values.indexOf(type);
    if (fallback >= 0) {
      return _quizTypeFilterOrder.length + fallback;
    }
    return _quizTypeFilterOrder.length + 1;
  }

  int _primaryRecordTypeOrder(StructuredQuizRecord record) {
    final primaryType = _primaryQuizTypeForRecord(record);
    if (primaryType == null) {
      return _quizTypeFilterOrder.length + 1;
    }
    final configured = _quizTypeFilterOrder.indexOf(primaryType);
    if (configured >= 0) {
      return configured;
    }
    final fallback = QuizType.values.indexOf(primaryType);
    if (fallback >= 0) {
      return _quizTypeFilterOrder.length + fallback;
    }
    return _quizTypeFilterOrder.length + 1;
  }

  int _compareStructuredRecordsForDisplay(
    StructuredQuizRecord left,
    StructuredQuizRecord right,
  ) {
    final typeCompare = _primaryRecordTypeOrder(
      left,
    ).compareTo(_primaryRecordTypeOrder(right));
    if (typeCompare != 0) {
      return typeCompare;
    }
    final sourceCompare = left.sourceIndex.compareTo(right.sourceIndex);
    if (sourceCompare != 0) {
      return sourceCompare;
    }
    return left.title.toLowerCase().compareTo(right.title.toLowerCase());
  }

  QuizType? _primaryQuizTypeForRecord(StructuredQuizRecord record) {
    final supportedTypes = record.supportedQuizTypes;
    if (supportedTypes.isEmpty) {
      return null;
    }

    final allowed = _availableRecordQuizTypeFilters.toSet();
    for (final type in supportedTypes) {
      if (allowed.contains(type)) {
        return type;
      }
    }

    return supportedTypes.first;
  }

  bool _isManualCandidate(SmartQuizCandidate candidate) {
    return candidate.metadata['manual_preview_item'] == true ||
        candidate.traceability.metadata['manual_preview_item'] == true ||
        candidate.traceability.parserType == 'manual';
  }

  bool _isEditedCandidate(SmartQuizCandidate candidate) {
    return candidate.metadata['preview_edited'] == true;
  }

  List<SmartQuizCandidate> _mergeGeneratedCandidatesAfterRecordUpdate(
    List<SmartQuizCandidate> regenerated,
  ) {
    final editedOverrides = <String, SmartQuizCandidate>{};
    final manualCandidates = <SmartQuizCandidate>[];
    for (final candidate in _generatedCandidates) {
      if (_isManualCandidate(candidate)) {
        manualCandidates.add(candidate);
        continue;
      }
      if (_isEditedCandidate(candidate)) {
        editedOverrides[candidate.id] = candidate;
      }
    }

    final merged = <SmartQuizCandidate>[];
    final mergedIds = <String>{};

    for (final candidate in regenerated) {
      if (_suppressedAutoCandidateIds.contains(candidate.id)) {
        continue;
      }
      final override = editedOverrides[candidate.id];
      final selected = override ?? candidate;
      if (mergedIds.add(selected.id)) {
        merged.add(selected);
      }
    }

    for (final candidate in editedOverrides.values) {
      if (_suppressedAutoCandidateIds.contains(candidate.id)) {
        continue;
      }
      if (!_candidateMatchesActivePreview(candidate)) {
        continue;
      }
      if (mergedIds.add(candidate.id)) {
        merged.add(candidate);
      }
    }

    for (final candidate in manualCandidates) {
      if (mergedIds.add(candidate.id)) {
        merged.add(candidate);
      }
    }

    return merged;
  }

  SmartQuizPreview get _currentPreview => _buildPreview();

  SmartQuizPreview get _returnPreview =>
      _buildPreview(metadata: _serializedGeneratedCandidateMetadata);

  Map<String, Object?> get _serializedGeneratedCandidateMetadata => {
    ..._basePreview.metadata,
    QuizGeneratorService.previewCandidateOverrideKey: _generatedCandidates
        .map((candidate) => candidate.toMap())
        .toList(growable: false),
  };

  SmartQuizPreview _buildPreview({
    List<ParsedContentItem>? items,
    List<TopicGroup>? groups,
    List<StructuredQuizRecord>? records,
    Map<String, Object?>? metadata,
  }) {
    final nextItems = items ?? _items;
    final nextGroups = groups ?? _groups;
    final nextRecords = records ?? _records;
    final enabledItems = nextItems
        .where((item) => item.isEnabled)
        .toList(growable: false);
    final confirmedGroups = nextGroups
        .where((group) => group.isConfirmed)
        .toList(growable: false);
    final enabledRecords = nextRecords
        .where((record) => record.isEnabled)
        .toList(growable: false);

    return widget.initialPreview.copyWith(
      fingerprint: _basePreview.fingerprint,
      rawText: _basePreview.rawText,
      normalizedText: _basePreview.normalizedText,
      items: nextItems,
      groups: nextGroups,
      records: nextRecords,
      coverage: _basePreview.coverage,
      estimatedQuestionCount: _estimateQuestionCountFor(records: nextRecords),
      averageConfidence: _averageRecordConfidenceFor(enabledRecords),
      metadata: {
        ..._basePreview.metadata,
        'difficulty': widget.difficulty,
        'quiz_type_ids': widget.quizTypes.map((type) => type.id).toList(),
        'preview_reviewed': true,
        'confirmed_group_count': confirmedGroups.length,
        'enabled_item_count': enabledItems.length,
        'enabled_record_count': enabledRecords.length,
        ...?metadata,
      },
    );
  }

  SmartQuizPreview _prepareInitialPreview(SmartQuizPreview preview) {
    final sourceText = preview.normalizedText.trim().isNotEmpty
        ? preview.normalizedText
        : preview.rawText.trim();
    if (sourceText.isEmpty) {
      return preview;
    }

    final needsItems = preview.items.isEmpty;
    final needsGroups = preview.groups.isEmpty;
    final needsRecords = preview.records.isEmpty;
    final needsCoverage = preview.coverage.totalLineCount <= 0;
    if (!needsItems && !needsGroups && !needsRecords && !needsCoverage) {
      return preview;
    }

    if (sourceText.length > _maxSyncPreviewRecoveryChars) {
      return preview;
    }

    try {
      final recovered = _quizGeneratorService.buildPreviewSync(
        noteText: sourceText,
        quizTypes: widget.quizTypes,
        difficulty: widget.difficulty,
        preserveSourceWording: true,
      );
      final mergedItems = needsItems && recovered.items.isNotEmpty
          ? recovered.items
          : preview.items;
      final mergedGroups = needsGroups && recovered.groups.isNotEmpty
          ? recovered.groups
          : preview.groups;
      final mergedRecords = needsRecords && recovered.records.isNotEmpty
          ? recovered.records
          : preview.records;
      final mergedCoverage =
          needsCoverage && recovered.coverage.totalLineCount > 0
          ? recovered.coverage
          : preview.coverage;
      final mergedEstimatedQuestionCount = preview.estimatedQuestionCount > 0
          ? preview.estimatedQuestionCount
          : recovered.estimatedQuestionCount;
      final mergedAverageConfidence = _safeUnitInterval(
        preview.averageConfidence,
        fallback: recovered.averageConfidence,
      );

      final recoveredAnything =
          mergedItems.length != preview.items.length ||
          mergedGroups.length != preview.groups.length ||
          mergedRecords.length != preview.records.length ||
          mergedCoverage.totalLineCount != preview.coverage.totalLineCount;
      if (!recoveredAnything) {
        return preview;
      }

      return preview.copyWith(
        normalizedText: preview.normalizedText.trim().isNotEmpty
            ? preview.normalizedText
            : recovered.normalizedText,
        items: mergedItems,
        groups: mergedGroups,
        records: mergedRecords,
        coverage: mergedCoverage,
        estimatedQuestionCount: mergedEstimatedQuestionCount,
        averageConfidence: mergedAverageConfidence,
        metadata: {...preview.metadata, 'preview_rehydrated_for_display': true},
      );
    } catch (_) {
      return preview;
    }
  }

  List<String> _sourceExcerptLinesFor(SmartQuizPreview preview) {
    final source = preview.normalizedText.trim().isNotEmpty
        ? preview.normalizedText
        : preview.rawText;
    if (source.trim().isEmpty) {
      return const <String>[];
    }

    final lines = <String>[];
    final seen = <String>{};
    for (final rawLine in source.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final key = line.toLowerCase();
      if (!seen.add(key)) {
        continue;
      }
      lines.add(line);
      if (lines.length >= 12) {
        break;
      }
    }
    return lines;
  }

  ({String title, String content, String sourceLabel})?
  _summaryPreviewExcerptFor(SmartQuizPreview preview) {
    if (_enabledRecords.isNotEmpty) {
      final record = _enabledRecords.first;
      final title = record.title.trim().isNotEmpty
          ? record.title.trim()
          : record.type.label;
      final content = record.content.trim().isNotEmpty
          ? record.content.trim()
          : record.sourceRaw.trim();
      if (content.isNotEmpty) {
        return (
          title: title,
          content: content,
          sourceLabel: 'Structured record from line ${record.sourceIndex + 1}',
        );
      }
    }

    if (_enabledItems.isNotEmpty) {
      final item = _enabledItems.first;
      final title = item.displayTitle.trim().isNotEmpty
          ? item.displayTitle.trim()
          : item.type.label;
      final content = item.displayContent.trim().isNotEmpty
          ? item.displayContent.trim()
          : item.raw.trim();
      if (content.isNotEmpty) {
        return (
          title: title,
          content: content,
          sourceLabel: 'Parsed content from line ${item.sourceIndex + 1}',
        );
      }
    }

    final excerptLines = _sourceExcerptLinesFor(preview);
    if (excerptLines.isNotEmpty) {
      return (
        title: 'Source excerpt',
        content: excerptLines.first,
        sourceLabel: 'Recovered from the latest source text',
      );
    }
    return null;
  }

  double _averageRecordConfidenceFor(
    List<StructuredQuizRecord> enabledRecords,
  ) {
    if (enabledRecords.isEmpty) {
      return 0;
    }
    final total = enabledRecords.fold<double>(
      0,
      (sum, record) => sum + _safeUnitInterval(record.confidence),
    );
    return _safeUnitInterval(total / enabledRecords.length);
  }

  int _estimateQuestionCountFor({required List<StructuredQuizRecord> records}) {
    final enabled = records
        .where((record) => record.isEnabled)
        .toList(growable: false);
    final direct = enabled
        .where(
          (record) =>
              record.type != StructuredRecordType.categoryItems &&
              record.type != StructuredRecordType.processSteps &&
              record.type != StructuredRecordType.matchingPairs,
        )
        .length;
    final grouped = enabled
        .where(
          (record) =>
              record.type == StructuredRecordType.categoryItems ||
              record.type == StructuredRecordType.processSteps ||
              record.type == StructuredRecordType.matchingPairs,
        )
        .length;
    final matchingReady = enabled
        .where((record) => record.type == StructuredRecordType.matchingPairs)
        .length;
    return direct * 2 + grouped + matchingReady;
  }

  List<ParsedContentItem> _itemsForGroup(String groupId) => _items
      .where((item) => item.groupId == groupId && item.isEnabled)
      .toList(growable: false);

  List<StructuredQuizRecord> _recordsForGroup(TopicGroup group) => _records
      .where(
        (record) => record.isEnabled && _recordBelongsToGroup(record, group),
      )
      .toList(growable: false);

  List<SmartQuizCandidate> _buildGeneratedCandidates(
    SmartQuizPreview preview, {
    bool preferSerializedCandidates = false,
  }) {
    if (preferSerializedCandidates) {
      final raw =
          preview.metadata[QuizGeneratorService.previewCandidateOverrideKey];
      if (raw is List) {
        try {
          final restored = raw
              .whereType<Map>()
              .map(
                (candidate) => SmartQuizCandidate.fromMap(
                  Map<String, Object?>.from(candidate),
                ),
              )
              .toList(growable: false);
          final normalized = _normalizeGeneratedCandidates(restored);
          if (normalized.isNotEmpty) {
            return normalized;
          }
        } catch (_) {
          // Fall back to regenerating candidates from the preview when
          // serialized metadata is stale or malformed.
        }
      }
    }
    try {
      final result = _quizGeneratorService.generateAvailabilityFromPreview(
        noteText: preview.normalizedText.isNotEmpty
            ? preview.normalizedText
            : preview.rawText,
        preview: preview,
        quizTypes: widget.quizTypes,
        difficulty: widget.difficulty,
        preserveSourceWording: true,
        perTypeCap: 24,
      );
      return _normalizeGeneratedCandidates(result.candidates);
    } catch (_) {
      return const <SmartQuizCandidate>[];
    }
  }

  List<SmartQuizCandidate> _normalizeGeneratedCandidates(
    Iterable<SmartQuizCandidate> candidates,
  ) {
    final seenIds = <String>{};
    final normalized = <SmartQuizCandidate>[];

    for (final candidate in candidates) {
      final typeId = candidate.questionTypeId.trim();
      if (typeId.isEmpty) {
        continue;
      }

      final candidateId = candidate.id.trim();
      final dedupeKey = candidateId.isNotEmpty
          ? candidateId
          : '${candidate.traceability.parsedItemId}_${typeId}_${candidate.traceability.sourceIndex}_${candidate.question.trim()}';
      if (!seenIds.add(dedupeKey)) {
        continue;
      }

      normalized.add(candidate);
    }

    return normalized;
  }

  List<int> _correctIndicesForCandidate(SmartQuizCandidate candidate) {
    final raw = candidate.answerPayload['correct_indices'];
    if (raw is! List) {
      return candidate.correctIndex >= 0 &&
              candidate.correctIndex < candidate.options.length
          ? <int>[candidate.correctIndex]
          : const <int>[];
    }
    return raw
        .map((value) => value is num ? value.toInt() : int.tryParse('$value'))
        .whereType<int>()
        .where((index) => index >= 0 && index < candidate.options.length)
        .toSet()
        .toList(growable: false)
      ..sort();
  }

  List<String> _acceptableAnswersForCandidate(SmartQuizCandidate candidate) {
    final raw = candidate.answerPayload['acceptable_answers'];
    if (raw is! List) {
      final fallback =
          candidate.correctIndex >= 0 &&
              candidate.correctIndex < candidate.options.length
          ? candidate.options[candidate.correctIndex].trim()
          : '';
      return fallback.isEmpty ? const <String>[] : <String>[fallback];
    }
    return raw
        .map((value) => '$value'.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  List<Map<String, String>> _matchingPairsForCandidate(
    SmartQuizCandidate candidate,
  ) {
    final raw = candidate.answerPayload['matching_pairs'];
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

  SmartQuizCandidate _draftCandidateForType(QuizType type) {
    final nextSourceIndex = _items.isEmpty
        ? 0
        : _items
                  .map((item) => item.sourceIndex)
                  .reduce((left, right) => left > right ? left : right) +
              1;
    final manualId =
        'manual_${DateTime.now().microsecondsSinceEpoch}_${type.id}';
    final traceability = QuizSourceTraceModel(
      sourceRaw: 'Manually added in Smart Quiz Preview',
      parsedItemId: manualId,
      sourceIndex: nextSourceIndex,
      parserType: 'manual',
      confidenceScore: 1,
      metadata: const <String, Object?>{'manual_preview_item': true},
    );

    switch (type) {
      case QuizType.trueFalse:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const ['True', 'False'],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          answerPayload: const <String, Object?>{'response_mode': 'true_false'},
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
      case QuizType.flashcard:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const [''],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          answerPayload: const <String, Object?>{
            'flashcard_front': '',
            'flashcard_back': '',
          },
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
      case QuizType.fillInTheBlanks:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const [''],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          answerPayload: const <String, Object?>{
            'response_mode': 'typed_blank',
            'acceptable_answers': <String>[],
          },
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
      case QuizType.evaluation:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const [''],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          answerPayload: const <String, Object?>{
            'response_mode': 'long_text',
            'reference_answer': '',
            'expected_keywords': <String>[],
          },
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
      case QuizType.matching:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const ['', '', '', ''],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          answerPayload: const <String, Object?>{
            'matching_pairs': <Map<String, String>>[],
            'right_items': <String>[],
          },
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
      case QuizType.multipleResponse:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const ['', '', '', ''],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          answerPayload: const <String, Object?>{
            'correct_indices': <int>[0, 1],
          },
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
      case QuizType.identification:
      case QuizType.multipleChoice:
        return SmartQuizCandidate(
          id: manualId,
          question: '',
          options: const ['', '', '', ''],
          correctIndex: 0,
          difficulty: widget.difficulty,
          questionTypeId: type.id,
          confidence: 1,
          traceability: traceability,
          metadata: const <String, Object?>{
            'manual_preview_item': true,
            'preview_new_draft': true,
          },
        );
    }
  }

  bool _shouldDiscardDraftCandidate(SmartQuizCandidate candidate) {
    final type = QuizTypeX.fromId(candidate.questionTypeId);
    if (type == null) {
      return true;
    }
    final question = candidate.question.trim();
    switch (type) {
      case QuizType.flashcard:
        final front = _safeTextValue(
          candidate.answerPayload['flashcard_front'],
        );
        final back = _safeTextValue(candidate.answerPayload['flashcard_back']);
        return front.isEmpty && back.isEmpty && question.isEmpty;
      case QuizType.matching:
        return _matchingPairsForCandidate(candidate).isEmpty &&
            question.isEmpty;
      case QuizType.fillInTheBlanks:
        return question.isEmpty &&
            _acceptableAnswersForCandidate(candidate).isEmpty;
      case QuizType.trueFalse:
        return question.isEmpty;
      case QuizType.evaluation:
        final reference = _safeTextValue(
          candidate.answerPayload['reference_answer'],
        );
        return question.isEmpty && reference.isEmpty;
      default:
        final hasChoice = candidate.options.any(
          (option) => option.trim().isNotEmpty,
        );
        return question.isEmpty && !hasChoice;
    }
  }

  Future<void> _addGeneratedCandidate() async {
    final selectedType = await showModalBottomSheet<QuizType>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        final allTypes = const <QuizType>[
          QuizType.identification,
          QuizType.trueFalse,
          QuizType.multipleChoice,
          QuizType.fillInTheBlanks,
          QuizType.matching,
          QuizType.flashcard,
          QuizType.evaluation,
          QuizType.multipleResponse,
        ];
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.8,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add quiz item',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Choose the quiz type you want to create.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  ...allTypes.map(
                    (type) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(_iconForQuizType(type)),
                      title: Text(_quizTypeLabel(type)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).pop(type),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (selectedType == null || !mounted) {
      return;
    }

    final draft = _draftCandidateForType(selectedType);
    setState(() {
      _generatedCandidates = List<SmartQuizCandidate>.from(
        _generatedCandidates,
        growable: true,
      )..add(draft);
      _selectedQuizTypeFilter = selectedType;
    });

    await _editGeneratedCandidate(draft);
    if (!mounted) {
      return;
    }

    final current = _generatedCandidates.firstWhere(
      (candidate) => candidate.id == draft.id,
      orElse: () => draft,
    );
    if (_shouldDiscardDraftCandidate(current)) {
      setState(() {
        _generatedCandidates = _generatedCandidates
            .where((candidate) => candidate.id != draft.id)
            .toList(growable: true);
      });
    }
  }

  Future<void> _removeGeneratedCandidate(SmartQuizCandidate candidate) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete quiz item?'),
          content: const Text(
            'Are you sure you want to delete this quiz item?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirm != true || !mounted) {
      return;
    }

    setState(() {
      if (!_isManualCandidate(candidate)) {
        _suppressedAutoCandidateIds.add(candidate.id);
      }
      _generatedCandidates = _generatedCandidates
          .where((current) => current.id != candidate.id)
          .toList(growable: true);
    });
  }

  Future<void> _editGeneratedCandidate(SmartQuizCandidate candidate) async {
    final type = QuizTypeX.fromId(candidate.questionTypeId);
    if (type == null) {
      return;
    }
    final isNewDraft = candidate.metadata['preview_new_draft'] == true;

    final questionController = TextEditingController(text: candidate.question);
    final optionControllers = List<TextEditingController>.generate(
      4,
      (index) => TextEditingController(
        text: index < candidate.options.length ? candidate.options[index] : '',
      ),
    );
    final acceptableAnswersController = TextEditingController(
      text: _acceptableAnswersForCandidate(candidate).join(', '),
    );
    final flashcardFrontController = TextEditingController(
      text: _safeTextValue(candidate.answerPayload['flashcard_front']).isEmpty
          ? candidate.question.trim()
          : _safeTextValue(candidate.answerPayload['flashcard_front']),
    );
    final flashcardBackController = TextEditingController(
      text: _safeTextValue(candidate.answerPayload['flashcard_back']).isEmpty
          ? (candidate.correctIndex >= 0 &&
                    candidate.correctIndex < candidate.options.length
                ? candidate.options[candidate.correctIndex].trim()
                : '')
          : _safeTextValue(candidate.answerPayload['flashcard_back']),
    );
    final referenceAnswerController = TextEditingController(
      text: _safeTextValue(candidate.answerPayload['reference_answer']).isEmpty
          ? (candidate.correctIndex >= 0 &&
                    candidate.correctIndex < candidate.options.length
                ? candidate.options[candidate.correctIndex].trim()
                : '')
          : _safeTextValue(candidate.answerPayload['reference_answer']),
    );
    final keywordsController = TextEditingController(
      text: _safeObjectList(candidate.answerPayload['expected_keywords'])
          .map((value) => '$value'.trim())
          .where((value) => value.isNotEmpty)
          .join(', '),
    );
    final pairControllers = _matchingPairsForCandidate(candidate)
        .map(
          (pair) => (
            left: TextEditingController(text: pair['left'] ?? ''),
            right: TextEditingController(text: pair['right'] ?? ''),
          ),
        )
        .toList(growable: true);
    while (pairControllers.length < 3) {
      pairControllers.add((
        left: TextEditingController(),
        right: TextEditingController(),
      ));
    }

    var selectedCorrectIndex = candidate.correctIndex.clamp(0, 3);
    var selectedMultipleIndices = _correctIndicesForCandidate(
      candidate,
    ).toSet();
    if (selectedMultipleIndices.isEmpty && candidate.correctIndex >= 0) {
      selectedMultipleIndices = {candidate.correctIndex};
    }
    String? validationMessage;
    SmartQuizCandidate? updatedCandidate;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            Future<void> save() async {
              final built = _buildEditedGeneratedCandidate(
                original: candidate,
                type: type,
                question: questionController.text.trim(),
                options: optionControllers
                    .map((controller) => controller.text.trim())
                    .toList(growable: false),
                selectedCorrectIndex: selectedCorrectIndex,
                selectedMultipleIndices: selectedMultipleIndices,
                acceptableAnswers: acceptableAnswersController.text,
                flashcardFront: flashcardFrontController.text.trim(),
                flashcardBack: flashcardBackController.text.trim(),
                referenceAnswer: referenceAnswerController.text.trim(),
                keywords: keywordsController.text,
                matchingPairs: pairControllers
                    .map(
                      (pair) => (
                        left: pair.left.text.trim(),
                        right: pair.right.text.trim(),
                      ),
                    )
                    .toList(growable: false),
              );
              if (built == null) {
                setSheetState(() {
                  validationMessage =
                      'Please complete the required fields for this quiz type.';
                });
                return;
              }
              updatedCandidate = built;
              if (mounted) {
                Navigator.of(context).pop();
              }
            }

            Widget buildOptionFields({required bool multiSelect}) {
              return Column(
                children: List.generate(4, (index) {
                  final optionLabel = String.fromCharCode(65 + index);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 40,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text(
                              optionLabel,
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        Expanded(
                          child: TextField(
                            controller: optionControllers[index],
                            decoration: InputDecoration(
                              labelText: 'Choice $optionLabel',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (multiSelect)
                          Checkbox(
                            value: selectedMultipleIndices.contains(index),
                            onChanged: (value) {
                              setSheetState(() {
                                if (value == true) {
                                  selectedMultipleIndices.add(index);
                                } else {
                                  selectedMultipleIndices.remove(index);
                                }
                              });
                            },
                          )
                        else
                          IconButton(
                            onPressed: () {
                              setSheetState(() => selectedCorrectIndex = index);
                            },
                            tooltip: index == selectedCorrectIndex
                                ? 'Correct answer'
                                : 'Mark as correct answer',
                            icon: Icon(
                              index == selectedCorrectIndex
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded,
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              );
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  16 + MediaQuery.of(context).viewInsets.bottom,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${isNewDraft ? 'Add' : 'Edit'} ${_quizTypeLabel(type)} item',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isNewDraft
                            ? 'Create a complete quiz item with the right structure for this quiz type.'
                            : 'Save changes only when the quiz item stays accurate and complete.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      if (type != QuizType.flashcard) ...[
                        TextField(
                          controller: questionController,
                          minLines: 2,
                          maxLines: 5,
                          decoration: InputDecoration(
                            labelText: type == QuizType.trueFalse
                                ? 'Statement'
                                : 'Question',
                            border: const OutlineInputBorder(),
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (type == QuizType.multipleChoice ||
                          type == QuizType.identification) ...[
                        buildOptionFields(multiSelect: false),
                      ] else if (type == QuizType.multipleResponse) ...[
                        Text(
                          'Mark every correct answer.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        buildOptionFields(multiSelect: true),
                      ] else if (type == QuizType.trueFalse) ...[
                        Text(
                          'Correct answer',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<int>(
                          segments: const [
                            ButtonSegment<int>(value: 0, label: Text('True')),
                            ButtonSegment<int>(value: 1, label: Text('False')),
                          ],
                          selected: {selectedCorrectIndex.clamp(0, 1)},
                          onSelectionChanged: (selection) {
                            setSheetState(() {
                              selectedCorrectIndex = selection.first;
                            });
                          },
                        ),
                      ] else if (type == QuizType.fillInTheBlanks) ...[
                        TextField(
                          controller: acceptableAnswersController,
                          decoration: const InputDecoration(
                            labelText: 'Accepted answers',
                            hintText: 'Separate answers with commas',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ] else if (type == QuizType.flashcard) ...[
                        TextField(
                          controller: flashcardFrontController,
                          minLines: 2,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: 'Front',
                            border: OutlineInputBorder(),
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: flashcardBackController,
                          minLines: 2,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: 'Back',
                            border: OutlineInputBorder(),
                            alignLabelWithHint: true,
                          ),
                        ),
                      ] else if (type == QuizType.evaluation) ...[
                        TextField(
                          controller: referenceAnswerController,
                          minLines: 3,
                          maxLines: 6,
                          decoration: const InputDecoration(
                            labelText: 'Reference answer',
                            border: OutlineInputBorder(),
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: keywordsController,
                          decoration: const InputDecoration(
                            labelText: 'Key points',
                            hintText: 'Separate keywords with commas',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ] else if (type == QuizType.matching) ...[
                        Text(
                          'Edit the matching pairs.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        ...List.generate(pairControllers.length, (index) {
                          final pair = pairControllers[index];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: pair.left,
                                    decoration: InputDecoration(
                                      labelText: 'Left ${index + 1}',
                                      border: const OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: pair.right,
                                    decoration: InputDecoration(
                                      labelText: 'Right ${index + 1}',
                                      border: const OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  onPressed: pairControllers.length <= 3
                                      ? null
                                      : () {
                                          final removed = pairControllers
                                              .removeAt(index);
                                          removed.left.dispose();
                                          removed.right.dispose();
                                          setSheetState(() {});
                                        },
                                  icon: const Icon(
                                    Icons.remove_circle_outline_rounded,
                                  ),
                                  tooltip: 'Remove pair',
                                ),
                              ],
                            ),
                          );
                        }),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () {
                              pairControllers.add((
                                left: TextEditingController(),
                                right: TextEditingController(),
                              ));
                              setSheetState(() {});
                            },
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add pair'),
                          ),
                        ),
                      ],
                      if (validationMessage != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          validationMessage!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: save,
                              icon: const Icon(Icons.check_rounded),
                              label: Text(
                                isNewDraft ? 'Add item' : 'Save changes',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (updatedCandidate == null) {
      return;
    }

    final index = _generatedCandidates.indexWhere(
      (current) => current.id == candidate.id,
    );
    if (index == -1) {
      return;
    }
    final nextCandidates = List<SmartQuizCandidate>.from(
      _generatedCandidates,
      growable: true,
    );
    _suppressedAutoCandidateIds.remove(updatedCandidate!.id);
    nextCandidates[index] = updatedCandidate!;
    setState(() => _generatedCandidates = nextCandidates);
  }

  SmartQuizCandidate? _buildEditedGeneratedCandidate({
    required SmartQuizCandidate original,
    required QuizType type,
    required String question,
    required List<String> options,
    required int selectedCorrectIndex,
    required Set<int> selectedMultipleIndices,
    required String acceptableAnswers,
    required String flashcardFront,
    required String flashcardBack,
    required String referenceAnswer,
    required String keywords,
    required List<({String left, String right})> matchingPairs,
  }) {
    final metadata = <String, Object?>{
      ...original.metadata,
      'preview_edited': true,
    }..remove('preview_new_draft');
    final traceability = original.traceability.copyWith(
      metadata: {...original.traceability.metadata, 'preview_edited': true},
    );

    switch (type) {
      case QuizType.multipleChoice:
      case QuizType.identification:
        final cleanedOptions = options
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        if (question.isEmpty || cleanedOptions.length != 4) {
          return null;
        }
        if (selectedCorrectIndex < 0 ||
            selectedCorrectIndex >= options.length ||
            options[selectedCorrectIndex].trim().isEmpty) {
          return null;
        }
        return original.copyWith(
          question: question,
          options: options.map((value) => value.trim()).toList(growable: false),
          correctIndex: selectedCorrectIndex,
          traceability: traceability,
          metadata: metadata,
        );
      case QuizType.trueFalse:
        if (question.isEmpty) {
          return null;
        }
        return original.copyWith(
          question: question,
          options: const ['True', 'False'],
          correctIndex: selectedCorrectIndex.clamp(0, 1),
          answerPayload: const {'response_mode': 'true_false'},
          traceability: traceability,
          metadata: metadata,
        );
      case QuizType.multipleResponse:
        final cleanedOptions = options
            .map((value) => value.trim())
            .toList(growable: false);
        if (question.isEmpty ||
            cleanedOptions.where((value) => value.isNotEmpty).length != 4 ||
            selectedMultipleIndices.length < 2 ||
            selectedMultipleIndices.any(
              (index) =>
                  index < 0 ||
                  index >= cleanedOptions.length ||
                  cleanedOptions[index].isEmpty,
            )) {
          return null;
        }
        final sortedIndices = selectedMultipleIndices.toList(growable: false)
          ..sort();
        return original.copyWith(
          question: question,
          options: cleanedOptions,
          correctIndex: sortedIndices.first,
          answerPayload: {
            ...original.answerPayload,
            'correct_indices': sortedIndices,
          },
          traceability: traceability,
          metadata: metadata,
        );
      case QuizType.fillInTheBlanks:
        final answers = acceptableAnswers
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false);
        if (question.isEmpty ||
            !question.contains('_____') ||
            answers.isEmpty) {
          return null;
        }
        return original.copyWith(
          question: question,
          options: <String>[answers.first],
          correctIndex: 0,
          answerPayload: {
            ...original.answerPayload,
            'response_mode': 'typed_blank',
            'acceptable_answers': answers,
            'blank_source': question,
          },
          traceability: traceability,
          metadata: metadata,
        );
      case QuizType.flashcard:
        if (flashcardFront.isEmpty || flashcardBack.isEmpty) {
          return null;
        }
        return original.copyWith(
          question: flashcardFront,
          options: <String>[flashcardBack],
          correctIndex: 0,
          answerPayload: {
            ...original.answerPayload,
            'flashcard_front': flashcardFront,
            'flashcard_back': flashcardBack,
          },
          traceability: traceability,
          metadata: metadata,
        );
      case QuizType.evaluation:
        final keywordList = keywords
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        if (question.isEmpty || referenceAnswer.isEmpty) {
          return null;
        }
        return original.copyWith(
          question: question,
          options: <String>[referenceAnswer],
          correctIndex: 0,
          answerPayload: {
            ...original.answerPayload,
            'response_mode': 'long_text',
            'reference_answer': referenceAnswer,
            'expected_keywords': keywordList,
          },
          traceability: traceability,
          metadata: metadata,
        );
      case QuizType.matching:
        final cleanedPairs = matchingPairs
            .map((pair) => (left: pair.left.trim(), right: pair.right.trim()))
            .where((pair) => pair.left.isNotEmpty && pair.right.isNotEmpty)
            .toList(growable: false);
        final uniquePairs = cleanedPairs
            .map(
              (pair) =>
                  '${pair.left.toLowerCase()}::${pair.right.toLowerCase()}',
            )
            .toSet();
        if (question.isEmpty ||
            cleanedPairs.length < 3 ||
            uniquePairs.length != cleanedPairs.length) {
          return null;
        }
        final rightItems = cleanedPairs
            .map((pair) => pair.right)
            .toSet()
            .toList(growable: false);
        return original.copyWith(
          question: question,
          options: rightItems.take(4).toList(growable: false),
          correctIndex: 0,
          answerPayload: {
            ...original.answerPayload,
            'matching_pairs': [
              for (final pair in cleanedPairs)
                {'left': pair.left, 'right': pair.right},
            ],
            'right_items': rightItems,
          },
          traceability: traceability,
          metadata: metadata,
        );
    }
  }

  String _difficultyLabel() {
    switch (widget.difficulty) {
      case 'exact':
        return 'Exact';
      case 'easy':
        return 'Easy';
      case 'hard':
        return 'Hard';
      case 'medium':
      default:
        return 'Medium';
    }
  }

  String _confidenceLabel(double value) {
    final normalized = _safeUnitInterval(value);
    if (normalized >= 0.82) {
      return 'High confidence';
    }
    if (normalized >= 0.64) {
      return 'Moderate confidence';
    }
    return 'Review carefully';
  }

  Color _confidenceColor(BuildContext context, double value) {
    final scheme = Theme.of(context).colorScheme;
    final normalized = _safeUnitInterval(value);
    if (normalized >= 0.82) {
      return scheme.primary;
    }
    if (normalized >= 0.64) {
      return scheme.tertiary;
    }
    return scheme.error;
  }

  IconData _iconForQuizType(QuizType type) {
    switch (type) {
      case QuizType.trueFalse:
        return Icons.toggle_on_rounded;
      case QuizType.identification:
        return Icons.badge_rounded;
      case QuizType.multipleChoice:
        return Icons.radio_button_checked_rounded;
      case QuizType.fillInTheBlanks:
        return Icons.edit_note_rounded;
      case QuizType.matching:
        return Icons.link_rounded;
      case QuizType.flashcard:
        return Icons.style_rounded;
      case QuizType.evaluation:
        return Icons.rate_review_rounded;
      case QuizType.multipleResponse:
        return Icons.checklist_rounded;
    }
  }

  String _quizTypeLabel(QuizType type) {
    switch (type) {
      case QuizType.trueFalse:
        return 'True or False';
      case QuizType.identification:
        return 'Identification';
      case QuizType.multipleChoice:
        return 'Multiple Choice';
      case QuizType.fillInTheBlanks:
        return 'Fill in the Blank';
      case QuizType.matching:
        return 'Matching';
      case QuizType.flashcard:
        return 'Flashcard';
      case QuizType.evaluation:
        return 'Evaluation';
      case QuizType.multipleResponse:
        return 'Multiple Response';
    }
  }

  QuizType _displayQuizTypeForCandidate(SmartQuizCandidate candidate) {
    return QuizTypeX.fromId(candidate.questionTypeId) ??
        QuizType.identification;
  }

  String _displayQuizTypeLabelForCandidate(SmartQuizCandidate candidate) {
    final resolved = QuizTypeX.fromId(candidate.questionTypeId);
    if (resolved != null) {
      return _quizTypeLabel(resolved);
    }
    return 'Imported quiz item';
  }

  IconData _displayQuizTypeIconForCandidate(SmartQuizCandidate candidate) {
    final resolved = QuizTypeX.fromId(candidate.questionTypeId);
    if (resolved != null) {
      return _iconForQuizType(resolved);
    }
    return Icons.quiz_rounded;
  }

  IconData _iconForType(ParsedContentType type) {
    switch (type) {
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
        return Icons.bookmark_added_rounded;
      case ParsedContentType.factualStatement:
        return Icons.fact_check_rounded;
      case ParsedContentType.groupedHeading:
        return Icons.topic_rounded;
      case ParsedContentType.groupedItem:
      case ParsedContentType.enumerationItem:
        return Icons.format_list_bulleted_rounded;
      case ParsedContentType.questionAnswer:
        return Icons.quiz_rounded;
      case ParsedContentType.compareContrast:
        return Icons.compare_arrows_rounded;
      case ParsedContentType.exampleBased:
        return Icons.lightbulb_outline_rounded;
      case ParsedContentType.unknown:
        return Icons.help_outline_rounded;
    }
  }

  IconData _iconForRecordType(StructuredRecordType type) {
    switch (type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.acronymMeaning:
        return Icons.library_books_rounded;
      case StructuredRecordType.formulaExplanation:
        return Icons.functions_rounded;
      case StructuredRecordType.variableMeaning:
        return Icons.straighten_rounded;
      case StructuredRecordType.theoremRuleStatement:
        return Icons.gavel_rounded;
      case StructuredRecordType.questionAnswer:
        return Icons.live_help_rounded;
      case StructuredRecordType.conceptExplanation:
        return Icons.tips_and_updates_rounded;
      case StructuredRecordType.exampleConcept:
        return Icons.lightbulb_outline_rounded;
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        return Icons.folder_open_rounded;
      case StructuredRecordType.statementFact:
      case StructuredRecordType.truthStatement:
        return Icons.fact_check_rounded;
      case StructuredRecordType.functionPurpose:
        return Icons.build_circle_rounded;
      case StructuredRecordType.compareContrast:
        return Icons.compare_arrows_rounded;
      case StructuredRecordType.causeEffect:
        return Icons.alt_route_rounded;
      case StructuredRecordType.promptKeyPoints:
        return Icons.notes_rounded;
      case StructuredRecordType.matchingPairs:
        return Icons.compare_arrows_rounded;
    }
  }

  bool _usesTruthToggle(StructuredRecordType type) =>
      type == StructuredRecordType.truthStatement;

  String _titleLabelForRecord(StructuredRecordType type) {
    switch (type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.acronymMeaning:
        return 'Term';
      case StructuredRecordType.formulaExplanation:
        return 'Concept';
      case StructuredRecordType.variableMeaning:
        return 'Variable';
      case StructuredRecordType.theoremRuleStatement:
        return 'Theorem or rule';
      case StructuredRecordType.questionAnswer:
        return 'Question';
      case StructuredRecordType.conceptExplanation:
      case StructuredRecordType.exampleConcept:
        return 'Concept';
      case StructuredRecordType.categoryItems:
        return 'Category';
      case StructuredRecordType.processSteps:
        return 'Process';
      case StructuredRecordType.functionPurpose:
        return 'Function';
      case StructuredRecordType.compareContrast:
        return 'Compare topic';
      case StructuredRecordType.causeEffect:
        return 'Cause or effect topic';
      case StructuredRecordType.statementFact:
      case StructuredRecordType.truthStatement:
        return 'Key term';
      case StructuredRecordType.promptKeyPoints:
        return 'Prompt';
      case StructuredRecordType.matchingPairs:
        return 'Pair group title';
    }
  }

  String _contentLabelForRecord(StructuredRecordType type) {
    switch (type) {
      case StructuredRecordType.termDefinition:
        return 'Definition';
      case StructuredRecordType.acronymMeaning:
        return 'Meaning';
      case StructuredRecordType.formulaExplanation:
        return 'Formula';
      case StructuredRecordType.variableMeaning:
        return 'Meaning';
      case StructuredRecordType.theoremRuleStatement:
        return 'Statement';
      case StructuredRecordType.questionAnswer:
        return 'Answer';
      case StructuredRecordType.conceptExplanation:
        return 'Explanation';
      case StructuredRecordType.exampleConcept:
        return 'Example';
      case StructuredRecordType.functionPurpose:
        return 'Purpose';
      case StructuredRecordType.compareContrast:
        return 'Comparison';
      case StructuredRecordType.causeEffect:
        return 'Cause / effect statement';
      case StructuredRecordType.statementFact:
      case StructuredRecordType.truthStatement:
        return 'Statement';
      case StructuredRecordType.promptKeyPoints:
        return 'Reference answer';
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
      case StructuredRecordType.matchingPairs:
        return '';
    }
  }

  String _listLabelForRecord(StructuredRecordType type) {
    switch (type) {
      case StructuredRecordType.formulaExplanation:
        return 'Explanation';
      case StructuredRecordType.categoryItems:
        return 'Items';
      case StructuredRecordType.processSteps:
        return 'Steps';
      case StructuredRecordType.promptKeyPoints:
        return 'Key points';
      case StructuredRecordType.matchingPairs:
        return 'Pairs';
      default:
        return '';
    }
  }

  String _listHintForRecord(StructuredRecordType type) {
    switch (type) {
      case StructuredRecordType.formulaExplanation:
        return 'Enter the exact explanation for the formula';
      case StructuredRecordType.categoryItems:
        return 'Enter one item per line';
      case StructuredRecordType.processSteps:
        return 'Enter one step per line';
      case StructuredRecordType.promptKeyPoints:
        return 'Enter one key point per line';
      case StructuredRecordType.matchingPairs:
        return 'Enter one pair per line as left | right';
      default:
        return '';
    }
  }

  bool _candidateMatchesActivePreview(SmartQuizCandidate candidate) {
    if (_isManualCandidate(candidate)) {
      return true;
    }
    final recordId =
        '${candidate.metadata['record_id'] ?? candidate.traceability.metadata['record_id'] ?? ''}'
            .trim();
    if (recordId.isNotEmpty) {
      return _records.any(
        (record) => record.id == recordId && record.isEnabled,
      );
    }
    final parsedItemId = candidate.traceability.parsedItemId.trim();
    if (parsedItemId.isEmpty) {
      return false;
    }
    return _items.any((item) => item.id == parsedItemId && item.isEnabled);
  }

  bool _recordBelongsToGroup(StructuredQuizRecord record, TopicGroup group) {
    if (record.groupId == group.id) {
      return true;
    }
    if (record.sourceItemIds.isEmpty || group.itemIds.isEmpty) {
      return false;
    }
    final itemIds = group.itemIds.toSet();
    return record.sourceItemIds.any(itemIds.contains);
  }

  bool _isGroupAggregateRecord(StructuredQuizRecord record) =>
      record.type == StructuredRecordType.categoryItems ||
      record.type == StructuredRecordType.processSteps ||
      record.type == StructuredRecordType.matchingPairs;

  void _refreshGeneratedCandidates() {
    final regenerated = _buildGeneratedCandidates(_currentPreview);
    _generatedCandidates = _mergeGeneratedCandidatesAfterRecordUpdate(
      regenerated,
    );
  }

  void _toggleGroup(TopicGroup group, bool value) {
    setState(() {
      _groups = _groups
          .map(
            (current) => current.id == group.id
                ? current.copyWith(
                    isConfirmed: value,
                    metadata: {...current.metadata, 'preview_reviewed': true},
                  )
                : current,
          )
          .toList(growable: true);
      _items = _items
          .map(
            (item) => item.groupId == group.id
                ? item.copyWith(
                    isEnabled: value,
                    metadata: {...item.metadata, 'group_review_enabled': value},
                  )
                : item,
          )
          .toList(growable: true);
      _records =
          _records
              .map(
                (record) => _recordBelongsToGroup(record, group)
                    ? record.copyWith(
                        isEnabled: value,
                        metadata: {
                          ...record.metadata,
                          'group_review_enabled': value,
                        },
                      )
                    : record,
              )
              .toList(growable: true)
            ..sort(
              (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
            );
      _refreshGeneratedCandidates();
    });
  }

  Future<void> _editGroup(TopicGroup group) async {
    final titleController = TextEditingController(text: group.title);
    String? validationMessage;
    String? nextTitle;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        final viewInsets = MediaQuery.of(context).viewInsets;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + viewInsets.bottom),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rename topic group',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Update the topic label without changing unrelated records.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      _RecordField(
                        controller: titleController,
                        label: 'Topic group',
                        hint: 'Enter the topic group title',
                      ),
                      if (validationMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          validationMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                final trimmed = titleController.text.trim();
                                if (trimmed.isEmpty) {
                                  setSheetState(() {
                                    validationMessage =
                                        'Please enter a topic group title.';
                                  });
                                  return;
                                }
                                nextTitle = trimmed;
                                Navigator.of(context).pop();
                              },
                              child: const Text('Save'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    titleController.dispose();

    if (nextTitle == null || !mounted || nextTitle == group.title) {
      return;
    }
    final resolvedTitle = nextTitle!;

    setState(() {
      _groups =
          _groups
              .map(
                (current) => current.id == group.id
                    ? current.copyWith(
                        title: resolvedTitle,
                        metadata: {
                          ...current.metadata,
                          'preview_reviewed': true,
                        },
                      )
                    : current,
              )
              .toList(growable: true)
            ..sort((left, right) => left.title.compareTo(right.title));
      _items = _items
          .map(
            (item) =>
                item.groupId == group.id &&
                    item.type == ParsedContentType.groupedHeading
                ? item.copyWith(
                    title: resolvedTitle,
                    metadata: {...item.metadata, 'preview_edited': true},
                  )
                : item,
          )
          .toList(growable: true);
      _records =
          _records
              .map((record) {
                if (!_isGroupAggregateRecord(record) ||
                    record.groupId != group.id) {
                  return record;
                }
                return record.copyWith(
                  title: resolvedTitle,
                  fields: {
                    ...record.fields,
                    if (record.type == StructuredRecordType.categoryItems ||
                        record.type == StructuredRecordType.processSteps)
                      'category': resolvedTitle,
                    'group_title': resolvedTitle,
                  },
                  metadata: {...record.metadata, 'preview_edited': true},
                );
              })
              .toList(growable: true)
            ..sort(
              (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
            );
      _refreshGeneratedCandidates();
    });
  }

  void _toggleItem(ParsedContentItem item, bool value) {
    setState(() {
      _items =
          _items
              .map(
                (current) => current.id == item.id
                    ? current.copyWith(
                        isEnabled: value,
                        metadata: {
                          ...current.metadata,
                          'preview_reviewed': true,
                        },
                      )
                    : current,
              )
              .toList(growable: true)
            ..sort(
              (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
            );
      _records =
          _records
              .map(
                (record) =>
                    record.sourceItemIds.length == 1 &&
                        record.sourceItemIds.contains(item.id)
                    ? record.copyWith(
                        isEnabled: value,
                        metadata: {
                          ...record.metadata,
                          'preview_reviewed': true,
                        },
                      )
                    : record,
              )
              .toList(growable: true)
            ..sort(
              (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
            );
      _refreshGeneratedCandidates();
    });
  }

  Future<void> _editItem(ParsedContentItem item) async {
    final titleController = TextEditingController(text: item.title);
    final contentController = TextEditingController(text: item.content);
    String? validationMessage;
    ParsedContentItem? updatedItem;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        final viewInsets = MediaQuery.of(context).viewInsets;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + viewInsets.bottom),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Refine ${item.type.label}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Adjust the parsed line before keeping it in the preview.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      if (item.canEditTitle) ...[
                        _RecordField(
                          controller: titleController,
                          label: 'Title',
                          hint: 'Enter the title',
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (item.canEditContent)
                        _RecordField(
                          controller: contentController,
                          label: 'Content',
                          hint: 'Enter the source-based content',
                          minLines: 3,
                          maxLines: 6,
                        ),
                      if (validationMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          validationMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                final nextTitle = item.canEditTitle
                                    ? titleController.text.trim()
                                    : item.title;
                                final nextContent = item.canEditContent
                                    ? contentController.text.trim()
                                    : item.content;
                                if ((item.canEditTitle && nextTitle.isEmpty) ||
                                    (item.canEditContent &&
                                        nextContent.isEmpty)) {
                                  setSheetState(() {
                                    validationMessage =
                                        'Please complete the editable fields.';
                                  });
                                  return;
                                }
                                updatedItem = item.copyWith(
                                  title: nextTitle,
                                  content: nextContent,
                                  metadata: {
                                    ...item.metadata,
                                    'preview_edited': true,
                                  },
                                );
                                Navigator.of(context).pop();
                              },
                              child: const Text('Save'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    titleController.dispose();
    contentController.dispose();

    final nextItem = updatedItem;
    if (nextItem == null || !mounted) {
      return;
    }

    setState(() {
      _items =
          _items
              .map((current) => current.id == nextItem.id ? nextItem : current)
              .toList(growable: true)
            ..sort(
              (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
            );
      _refreshGeneratedCandidates();
    });
  }

  Future<void> _removeStructuredRecord(StructuredQuizRecord record) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete structured record?'),
          content: const Text(
            'Are you sure you want to remove this structured record from the quiz preview?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirm != true || !mounted) {
      return;
    }

    setState(() {
      _records = _records
          .where((current) => current.id != record.id)
          .toList(growable: true);
      final regenerated = _buildGeneratedCandidates(_currentPreview);
      _generatedCandidates = _mergeGeneratedCandidatesAfterRecordUpdate(
        regenerated,
      );
    });
  }

  Future<void> _editStructuredRecord(StructuredQuizRecord record) async {
    final titleController = TextEditingController(text: record.title);
    final contentController = TextEditingController(text: record.content);
    final listController = TextEditingController(
      text: switch (record.type) {
        StructuredRecordType.formulaExplanation =>
          '${record.fields['explanation'] ?? ''}'.trim(),
        StructuredRecordType.categoryItems ||
        StructuredRecordType.processSteps =>
          ((_safeObjectList(record.fields['items']).isNotEmpty
                  ? _safeObjectList(record.fields['items'])
                  : _safeObjectList(record.fields['steps'])))
              .map((value) => '$value'.trim())
              .where((value) => value.isNotEmpty)
              .join('\n'),
        StructuredRecordType.promptKeyPoints =>
          _safeObjectList(record.fields['key_points'])
              .map((value) => '$value'.trim())
              .where((value) => value.isNotEmpty)
              .join('\n'),
        StructuredRecordType.matchingPairs =>
          _safeObjectList(record.fields['pairs'])
              .whereType<Map>()
              .map(
                (pair) =>
                    '${pair['left']?.toString().trim() ?? ''} | ${pair['right']?.toString().trim() ?? ''}',
              )
              .where((value) => !value.startsWith(' |'))
              .join('\n'),
        _ => '',
      },
    );
    var truthValue = _safeBoolValue(
      record.fields['truth_value'],
      fallback: true,
    );
    String? validationMessage;
    StructuredQuizRecord? updatedRecord;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        final viewInsets = MediaQuery.of(context).viewInsets;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            Future<void> save() async {
              final built = _buildEditedStructuredRecord(
                original: record,
                title: titleController.text.trim(),
                content: contentController.text.trim(),
                listValue: listController.text,
                truthValue: truthValue,
              );
              if (built == null) {
                setSheetState(() {
                  validationMessage =
                      'Please complete the required fields for this structured record.';
                });
                return;
              }
              updatedRecord = built;
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + viewInsets.bottom),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Edit ${record.type.label}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Review the fields before saving.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      ...switch (record.type) {
                        StructuredRecordType.termDefinition ||
                        StructuredRecordType.acronymMeaning ||
                        StructuredRecordType.conceptExplanation ||
                        StructuredRecordType.variableMeaning ||
                        StructuredRecordType.exampleConcept ||
                        StructuredRecordType.functionPurpose ||
                        StructuredRecordType.compareContrast ||
                        StructuredRecordType.causeEffect => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint:
                                'Enter the ${_titleLabelForRecord(record.type).toLowerCase()}',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: contentController,
                            label: _contentLabelForRecord(record.type),
                            hint:
                                'Enter the ${_contentLabelForRecord(record.type).toLowerCase()}',
                            minLines: 3,
                            maxLines: 6,
                          ),
                        ],
                        StructuredRecordType.formulaExplanation => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint: 'Enter the concept',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: contentController,
                            label: _contentLabelForRecord(record.type),
                            hint: 'Enter the exact formula',
                            minLines: 2,
                            maxLines: 4,
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: listController,
                            label: _listLabelForRecord(record.type),
                            hint: _listHintForRecord(record.type),
                            minLines: 3,
                            maxLines: 6,
                          ),
                        ],
                        StructuredRecordType.theoremRuleStatement => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint: 'Enter the theorem or rule title',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: contentController,
                            label: _contentLabelForRecord(record.type),
                            hint: 'Enter the exact statement',
                            minLines: 3,
                            maxLines: 6,
                          ),
                        ],
                        StructuredRecordType.questionAnswer => [
                          _RecordField(
                            controller: titleController,
                            label: 'Question',
                            hint: 'Enter the question',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: contentController,
                            label: 'Answer',
                            hint: 'Enter the answer',
                            minLines: 3,
                            maxLines: 6,
                          ),
                        ],
                        StructuredRecordType.categoryItems ||
                        StructuredRecordType.processSteps => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint:
                                'Enter the ${_titleLabelForRecord(record.type).toLowerCase()} title',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: listController,
                            label: _listLabelForRecord(record.type),
                            hint: _listHintForRecord(record.type),
                            minLines: 4,
                            maxLines: 10,
                          ),
                        ],
                        StructuredRecordType.statementFact ||
                        StructuredRecordType.truthStatement => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint: 'Enter the main concept',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: contentController,
                            label: _contentLabelForRecord(record.type),
                            hint: 'Enter the source-based statement',
                            minLines: 3,
                            maxLines: 6,
                          ),
                          if (_usesTruthToggle(record.type)) ...[
                            const SizedBox(height: 12),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Statement is true'),
                              subtitle: const Text(
                                'Use false only if this record intentionally represents a false-variant statement.',
                              ),
                              value: truthValue,
                              onChanged: (value) {
                                setSheetState(() {
                                  truthValue = value;
                                });
                              },
                            ),
                          ],
                        ],
                        StructuredRecordType.promptKeyPoints => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint: 'Enter the evaluation prompt',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: contentController,
                            label: _contentLabelForRecord(record.type),
                            hint: 'Enter the expected answer',
                            minLines: 4,
                            maxLines: 8,
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: listController,
                            label: _listLabelForRecord(record.type),
                            hint: _listHintForRecord(record.type),
                            minLines: 3,
                            maxLines: 8,
                          ),
                        ],
                        StructuredRecordType.matchingPairs => [
                          _RecordField(
                            controller: titleController,
                            label: _titleLabelForRecord(record.type),
                            hint: 'Enter the pair set title',
                          ),
                          const SizedBox(height: 12),
                          _RecordField(
                            controller: listController,
                            label: _listLabelForRecord(record.type),
                            hint: _listHintForRecord(record.type),
                            minLines: 4,
                            maxLines: 10,
                          ),
                        ],
                      },
                      if (validationMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          validationMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: save,
                              child: const Text('Save'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    titleController.dispose();
    contentController.dispose();
    listController.dispose();

    final nextRecord = updatedRecord;
    if (nextRecord == null || !mounted) {
      return;
    }

    setState(() {
      _records =
          _records
              .map(
                (current) => current.id == nextRecord.id ? nextRecord : current,
              )
              .toList(growable: true)
            ..sort(
              (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
            );
      final regenerated = _buildGeneratedCandidates(_currentPreview);
      _generatedCandidates = _mergeGeneratedCandidatesAfterRecordUpdate(
        regenerated,
      );
    });
  }

  StructuredQuizRecord? _buildEditedStructuredRecord({
    required StructuredQuizRecord original,
    required String title,
    required String content,
    required String listValue,
    required bool truthValue,
  }) {
    switch (original.type) {
      case StructuredRecordType.termDefinition:
      case StructuredRecordType.acronymMeaning:
      case StructuredRecordType.conceptExplanation:
      case StructuredRecordType.variableMeaning:
      case StructuredRecordType.exampleConcept:
      case StructuredRecordType.functionPurpose:
      case StructuredRecordType.compareContrast:
      case StructuredRecordType.causeEffect:
        if (title.isEmpty || content.isEmpty) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: content,
          fields: {
            ...original.fields,
            'term': title,
            'definition': content,
            if (original.type == StructuredRecordType.acronymMeaning) ...{
              'acronym': title,
              'meaning': content,
            },
            if (original.type == StructuredRecordType.conceptExplanation) ...{
              'concept': title,
              'explanation': content,
            },
            if (original.type == StructuredRecordType.variableMeaning) ...{
              'variable': title,
              'variable_symbol': title,
              'meaning': content,
            },
            if (original.type == StructuredRecordType.exampleConcept) ...{
              'concept': title,
              'example': content,
            },
            if (original.type == StructuredRecordType.functionPurpose ||
                original.type == StructuredRecordType.compareContrast ||
                original.type == StructuredRecordType.causeEffect) ...{
              'statement': content,
              'primary_term': title,
            },
          },
          metadata: {...original.metadata, 'preview_edited': true},
        );
      case StructuredRecordType.formulaExplanation:
        final explanation = listValue.trim();
        if (title.isEmpty || content.isEmpty) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: content,
          fields: {
            ...original.fields,
            'term': title,
            'definition': content,
            'concept': title,
            'formula': content,
            'formula_expression': content,
            'explanation': explanation,
          },
          metadata: {
            ...original.metadata,
            'preview_edited': true,
            'exact_mode_recommended': true,
          },
        );
      case StructuredRecordType.theoremRuleStatement:
        if (title.isEmpty || content.isEmpty) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: content,
          fields: {
            ...original.fields,
            'theorem': title,
            'academic_title': title,
            'statement': content,
            'primary_term': title,
          },
          metadata: {...original.metadata, 'preview_edited': true},
        );
      case StructuredRecordType.questionAnswer:
        if (title.isEmpty || content.isEmpty) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: content,
          fields: {...original.fields, 'question': title, 'answer': content},
          metadata: {...original.metadata, 'preview_edited': true},
        );
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final items = listValue
            .split(RegExp(r'\r?\n'))
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        if (title.isEmpty || items.length < 2) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: items.join('\n'),
          fields: {
            ...original.fields,
            'category': title,
            'items': items,
            if (original.type == StructuredRecordType.processSteps)
              'steps': items,
          },
          metadata: {...original.metadata, 'preview_edited': true},
        );
      case StructuredRecordType.statementFact:
      case StructuredRecordType.truthStatement:
        if (content.isEmpty) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: content,
          fields: {
            ...original.fields,
            'statement': content,
            'truth_value': truthValue,
            'primary_term': title,
          },
          metadata: {...original.metadata, 'preview_edited': true},
        );
      case StructuredRecordType.promptKeyPoints:
        final keyPoints = listValue
            .split(RegExp(r'[\r\n,]+'))
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        if (title.isEmpty || content.isEmpty) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: content,
          fields: {
            ...original.fields,
            'prompt': title,
            'reference_answer': content,
            'key_points': keyPoints,
          },
          metadata: {...original.metadata, 'preview_edited': true},
        );
      case StructuredRecordType.matchingPairs:
        final pairs = listValue
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .map((line) {
              final separator = line.contains('|')
                  ? '|'
                  : line.contains('->')
                  ? '->'
                  : ':';
              final parts = line.split(separator);
              if (parts.length < 2) {
                return const <String, String>{};
              }
              return <String, String>{
                'left': parts.first.trim(),
                'right': parts.sublist(1).join(separator).trim(),
              };
            })
            .where(
              (pair) =>
                  (pair['left'] ?? '').trim().isNotEmpty &&
                  (pair['right'] ?? '').trim().isNotEmpty,
            )
            .toList(growable: false);
        if (title.isEmpty || pairs.length < 2) {
          return null;
        }
        return original.copyWith(
          title: title,
          content: pairs
              .map((pair) => '${pair['left']} | ${pair['right']}')
              .join('\n'),
          fields: {...original.fields, 'pairs': pairs},
          metadata: {...original.metadata, 'preview_edited': true},
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview = _currentPreview;
    final screenWidth = MediaQuery.sizeOf(context).width;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: const Text('Smart Quiz Preview')),
      bottomNavigationBar: SafeArea(
        minimum: EdgeInsets.zero,
        child: AppPageFrame(
          padding: EdgeInsets.fromLTRB(
            AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
            8,
            AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
            12,
          ),
          child: AppSectionCard(
            padding: const EdgeInsets.all(12),
            accentColor: scheme.primary,
            child: AppAdaptiveButtonGroup(
              breakpoint: 540,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back'),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(_returnPreview),
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  label: const Text('Use these quiz items'),
                ),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          controller: _contentScrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.zero,
          child: AppPageFrame(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSummaryCard(theme, scheme, preview),
                const SizedBox(height: 16),
                _buildParsedContentCard(theme, scheme, preview),
                const SizedBox(height: 16),
                _buildTopicGroupsCard(theme, scheme, preview),
                const SizedBox(height: 16),
                _buildStructuredRecordsCard(theme, scheme, preview),
                const SizedBox(height: 16),
                _buildGeneratedQuizCard(theme, scheme),
                const SizedBox(height: 112),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopicGroupsCard(
    ThemeData theme,
    ColorScheme scheme,
    SmartQuizPreview preview,
  ) {
    final confirmedCount = _groups.where((group) => group.isConfirmed).length;
    final needsReviewCount = _groups.length - confirmedCount;
    return AppSectionCard(
      accentColor: scheme.tertiary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Topic review',
            title: 'Topic Groups',
            description:
                'Confirm section boundaries before final quiz generation.',
            icon: Icons.topic_rounded,
            accentColor: scheme.tertiary,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _PreviewStatChip(
                icon: Icons.topic_rounded,
                label: 'Detected groups',
                value: '${_groups.length}',
              ),
              _PreviewStatChip(
                icon: Icons.verified_rounded,
                label: 'Confirmed',
                value: '$confirmedCount',
              ),
              _PreviewStatChip(
                icon: Icons.pending_actions_rounded,
                label: 'Needs review',
                value: '$needsReviewCount',
              ),
              _PreviewStatChip(
                icon: Icons.find_in_page_rounded,
                label: 'Uncovered useful',
                value: '${preview.coverage.uncoveredUsefulCandidateCount}',
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_groups.isEmpty)
            const _PreviewEmptyCard(
              icon: Icons.topic_rounded,
              message:
                  'No topic groups were detected yet. Structured records are still available for review below.',
            )
          else
            Column(
              children: _groups
                  .asMap()
                  .entries
                  .map((entry) {
                    final group = entry.value;
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == _groups.length - 1 ? 0 : 10,
                      ),
                      child: _buildGroupCard(theme, scheme, group),
                    );
                  })
                  .toList(growable: false),
            ),
        ],
      ),
    );
  }

  Widget _buildParsedContentCard(
    ThemeData theme,
    ColorScheme scheme,
    SmartQuizPreview preview,
  ) {
    final excerptLines = _sourceExcerptLinesFor(preview);
    return AppSectionCard(
      accentColor: scheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Source review',
            title: 'Parsed Content',
            description:
                'Review the extracted lines and detected relationships before confirming the quiz items.',
            icon: Icons.segment_rounded,
            accentColor: scheme.primary,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _PreviewStatChip(
                icon: Icons.notes_rounded,
                label: 'Parsed items',
                value: '${_items.length}',
              ),
              _PreviewStatChip(
                icon: Icons.checklist_rounded,
                label: 'Enabled items',
                value: '${_enabledItems.length}',
              ),
              _PreviewStatChip(
                icon: Icons.article_outlined,
                label: 'Source lines',
                value: '${preview.coverage.totalLineCount}',
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_items.isNotEmpty)
            Column(
              children: _items
                  .asMap()
                  .entries
                  .map((entry) {
                    final item = entry.value;
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == _items.length - 1 ? 0 : 10,
                      ),
                      child: KeyedSubtree(
                        key: ValueKey<String>('parsed-item-${item.id}'),
                        child: _buildParsedItemCard(theme, scheme, item),
                      ),
                    );
                  })
                  .toList(growable: false),
            )
          else if (excerptLines.isNotEmpty)
            Column(
              children: excerptLines
                  .asMap()
                  .entries
                  .map((entry) {
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == excerptLines.length - 1 ? 0 : 10,
                      ),
                      child: _SourceExcerptCard(
                        key: ValueKey<String>(
                          'source-excerpt-line-${entry.key}',
                        ),
                        index: entry.key + 1,
                        line: entry.value,
                      ),
                    );
                  })
                  .toList(growable: false),
            )
          else
            const _PreviewEmptyCard(
              icon: Icons.segment_rounded,
              message:
                  'No parsed content is available to review yet. Add source text, then open the preview again.',
            ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(
    ThemeData theme,
    ColorScheme scheme,
    SmartQuizPreview preview,
  ) {
    final averageConfidence = _safeUnitInterval(preview.averageConfidence);
    final previewExcerpt = _summaryPreviewExcerptFor(preview);
    final diagnostics = preview.diagnostics;
    final recordParserCounts =
        diagnostics.metadata['record_parser_counts'] is Map
        ? Map<String, Object?>.from(
            diagnostics.metadata['record_parser_counts'] as Map,
          )
        : const <String, Object?>{};
    final topicCoverageSummary =
        diagnostics.metadata['topic_coverage_summary'] is Map
        ? Map<String, Object?>.from(
            diagnostics.metadata['topic_coverage_summary'] as Map,
          )
        : const <String, Object?>{};
    final recordTopicDistribution =
        diagnostics.metadata['record_topic_distribution'] is Map
        ? Map<String, Object?>.from(
            diagnostics.metadata['record_topic_distribution'] as Map,
          )
        : const <String, Object?>{};
    final secondPassRecovery =
        diagnostics.metadata['second_pass_recovery'] is Map
        ? Map<String, Object?>.from(
            diagnostics.metadata['second_pass_recovery'] as Map,
          )
        : const <String, Object?>{};
    final ocrDiagnosticsRaw =
      preview.metadata['ocr_extraction_diagnostics'] ??
      diagnostics.metadata['ocr_extraction_diagnostics'];
    final ocrDiagnostics = ocrDiagnosticsRaw is Map
      ? Map<String, Object?>.from(ocrDiagnosticsRaw)
      : const <String, Object?>{};
    final ocrImagesProcessed =
      (ocrDiagnostics['images_processed'] as num?)?.toInt() ?? 0;
    final ocrImagesAccepted =
      (ocrDiagnostics['images_with_usable_ocr'] as num?)?.toInt() ?? 0;
    final ocrImagesRejected =
      (ocrDiagnostics['images_rejected_noisy'] as num?)?.toInt() ?? 0;
    final ocrAcceptedChars =
      (ocrDiagnostics['ocr_text_accepted_chars'] as num?)?.toInt() ?? 0;
    final ocrRejectedChars =
      (ocrDiagnostics['ocr_text_rejected_chars'] as num?)?.toInt() ?? 0;
    final ocrAverageQuality =
      (ocrDiagnostics['average_accepted_quality_score'] as num?)?.toDouble() ??
      0.0;
    final ocrAcceptedSources =
      ocrDiagnostics['accepted_sources'] is List
      ? List<Map<String, Object?>>.from(
        (ocrDiagnostics['accepted_sources'] as List)
          .whereType<Map>()
          .map((entry) => Map<String, Object?>.from(entry)),
        )
      : const <Map<String, Object?>>[];
    final ocrRejectedSources =
      ocrDiagnostics['rejected_sources'] is List
      ? List<Map<String, Object?>>.from(
        (ocrDiagnostics['rejected_sources'] as List)
          .whereType<Map>()
          .map((entry) => Map<String, Object?>.from(entry)),
        )
      : const <Map<String, Object?>>[];
    final skippedTopicDiagnostics =
        diagnostics.metadata['skipped_topic_diagnostics'] is List
        ? List<Map<String, Object?>>.from(
            (diagnostics.metadata['skipped_topic_diagnostics'] as List)
                .whereType<Map>()
                .map((entry) => Map<String, Object?>.from(entry)),
          )
        : const <Map<String, Object?>>[];
    final dominantTopicShare = _safeUnitInterval(
      (diagnostics.metadata['dominant_record_topic_share'] as num?)
              ?.toDouble() ??
          0.0,
    );
    final recoveryCandidateLineCount =
        (secondPassRecovery['candidate_line_count'] as num?)?.toInt() ?? 0;
    final fullyUncoveredTopicCount =
        (diagnostics.metadata['fully_uncovered_topic_count'] as num?)
            ?.toInt() ??
        0;
    final heavilySkippedTopicCount =
        (diagnostics.metadata['heavily_skipped_topic_count'] as num?)
            ?.toInt() ??
        0;
    var summaryUncoveredTopics = 0;
    for (final value in topicCoverageSummary.values) {
      if (value is! Map) {
        continue;
      }
      final topicMap = Map<String, Object?>.from(value);
      final totalLines = (topicMap['total_lines'] as num?)?.toInt() ?? 0;
      final parsedLines = (topicMap['parsed_lines'] as num?)?.toInt() ?? 0;
      final groupedLines = (topicMap['grouped_lines'] as num?)?.toInt() ?? 0;
      if (totalLines > 0 && (parsedLines + groupedLines) <= 0) {
        summaryUncoveredTopics += 1;
      }
    }
    final topRecordParserEntry = recordParserCounts.entries
        .fold<MapEntry<String, Object?>?>(null, (best, entry) {
          final bestCount = best?.value is num
              ? (best!.value as num).toInt()
              : -1;
          final nextCount = entry.value is num
              ? (entry.value as num).toInt()
              : int.tryParse('${entry.value}') ?? -1;
          if (nextCount <= bestCount) {
            return best;
          }
          return entry;
        });
    return AppSectionCard(
      accentColor: widget.usesOfflineExtraction
          ? scheme.tertiary
          : scheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            key: const ValueKey<String>('smart-preview-summary-header'),
            eyebrow: 'Smart Quiz Generator',
            title: 'Review structure',
            description: 'Review records first, then confirm the quiz items.',
            icon: widget.usesOfflineExtraction
                ? Icons.offline_bolt_rounded
                : Icons.auto_awesome_rounded,
            accentColor: widget.usesOfflineExtraction
                ? scheme.tertiary
                : scheme.primary,
            trailing: FilledButton.icon(
              key: const ValueKey<String>('smart-preview-add-item'),
              onPressed: _addGeneratedCandidate,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add'),
            ),
          ),
          if (previewExcerpt != null) ...[
            const SizedBox(height: 16),
            _PreviewExcerptCard(
              key: const ValueKey<String>('smart-preview-excerpt'),
              title: previewExcerpt.title,
              content: previewExcerpt.content,
              sourceLabel: previewExcerpt.sourceLabel,
            ),
          ],
          if (_isRecoveringPreviewContent) ...[
            const SizedBox(height: 16),
            AppInfoBanner(
              icon: Icons.refresh_rounded,
              title: 'Refreshing preview',
              message:
                  'Rebuilding the latest review content from your source text.',
              accentColor: scheme.primary,
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _PreviewStatChip(
                icon: Icons.auto_graph_rounded,
                label: 'Estimated',
                value: '${preview.estimatedQuestionCount}',
              ),
              _PreviewStatChip(
                icon: Icons.tune_rounded,
                label: 'Difficulty',
                value: _difficultyLabel(),
              ),
              _PreviewStatChip(
                icon: Icons.widgets_rounded,
                label: 'Quiz types',
                value: '${widget.quizTypes.length}',
              ),
              _PreviewStatChip(
                icon: Icons.checklist_rounded,
                label: 'Structured records',
                value: '${_enabledRecords.length}',
              ),
              _PreviewStatChip(
                icon: Icons.rule_folder_rounded,
                label: 'Covered lines',
                value:
                    '${preview.coverage.coveredLineCount}/${preview.coverage.totalLineCount}',
              ),
              _PreviewStatChip(
                icon: Icons.visibility_off_rounded,
                label: 'Needs review',
                value:
                    '${preview.coverage.lowConfidenceLineCount + preview.coverage.skippedLineCount}',
              ),
              _PreviewStatChip(
                icon: Icons.school_rounded,
                label: 'Subject mode',
                value: _subjectModeLabel(diagnostics.subjectMode),
              ),
              _PreviewStatChip(
                icon: Icons.build_circle_outlined,
                label: 'Repaired',
                value: '${diagnostics.repairedRecordCount}',
              ),
              _PreviewStatChip(
                icon: Icons.merge_type_rounded,
                label: 'Conflicts',
                value:
                    '${diagnostics.conflictResolvedCount}/${diagnostics.unresolvedConflictCount}',
              ),
              _PreviewStatChip(
                icon: Icons.refresh_rounded,
                label: 'Recovered',
                value: '${diagnostics.secondPassRecoveredRecordCount}',
              ),
              if (ocrImagesProcessed > 0)
                _PreviewStatChip(
                  icon: Icons.image_search_rounded,
                  label: 'OCR images',
                  value: '$ocrImagesAccepted/$ocrImagesProcessed',
                ),
              if (ocrAcceptedChars > 0)
                _PreviewStatChip(
                  icon: Icons.text_fields_rounded,
                  label: 'OCR chars',
                  value: '$ocrAcceptedChars',
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: averageConfidence,
                    minHeight: 10,
                    backgroundColor: scheme.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      _confidenceColor(context, averageConfidence),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _confidenceLabel(averageConfidence),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: _confidenceColor(context, averageConfidence),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (preview.coverage.skipReasons.isNotEmpty) ...[
            const SizedBox(height: 14),
            AppInfoBanner(
              icon: Icons.rule_rounded,
              title: 'Coverage review',
              message: preview.coverage.skipReasons.entries.first.key,
              accentColor: scheme.primary,
            ),
          ],
          if (topRecordParserEntry != null ||
              diagnostics.weakAreas.isNotEmpty ||
              diagnostics.sectionCoverage.isNotEmpty ||
              ocrDiagnostics.isNotEmpty ||
              topicCoverageSummary.isNotEmpty ||
              recordTopicDistribution.isNotEmpty ||
              skippedTopicDiagnostics.isNotEmpty ||
              secondPassRecovery.isNotEmpty ||
              dominantTopicShare > 0) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Diagnostics snapshot',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (topRecordParserEntry != null)
                        Chip(
                          label: Text(
                            'Top parser: ${_parserLabel(topRecordParserEntry.key)}',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (diagnostics.sectionCoverage.isNotEmpty)
                        Chip(
                          label: Text(
                            'Sections tracked: ${diagnostics.sectionCoverage.length}',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (ocrDiagnostics.isNotEmpty)
                        Chip(
                          label: Text(
                            'OCR usable: $ocrImagesAccepted/$ocrImagesProcessed',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (ocrImagesRejected > 0)
                        Chip(
                          label: Text('OCR rejected: $ocrImagesRejected'),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (ocrAverageQuality > 0)
                        Chip(
                          label: Text(
                            'OCR quality: ${ocrAverageQuality.toStringAsFixed(2)}',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (ocrRejectedChars > 0)
                        Chip(
                          label: Text('OCR rejected chars: $ocrRejectedChars'),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (topicCoverageSummary.isNotEmpty)
                        Chip(
                          label: Text(
                            'Topics tracked: ${topicCoverageSummary.length}',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (recordTopicDistribution.isNotEmpty)
                        Chip(
                          label: Text(
                            'Topics represented: ${recordTopicDistribution.length}',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if ((summaryUncoveredTopics + fullyUncoveredTopicCount) >
                          0)
                        Chip(
                          label: Text(
                            'Uncovered topics: ${summaryUncoveredTopics + fullyUncoveredTopicCount}',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (heavilySkippedTopicCount > 0)
                        Chip(
                          label: Text(
                            'Partially covered topics: $heavilySkippedTopicCount',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (dominantTopicShare > 0)
                        Chip(
                          label: Text(
                            'Dominant share: ${(dominantTopicShare * 100).toStringAsFixed(0)}%',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (recoveryCandidateLineCount > 0)
                        Chip(
                          label: Text(
                            'Recovery candidates: $recoveryCandidateLineCount',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      Chip(
                        label: Text(
                          'Stages: ${diagnostics.stageSummaries.length}',
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  if (ocrAcceptedSources.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Top OCR source: ${ocrAcceptedSources.first['source_tag'] ?? 'unknown'}',
                      style: theme.textTheme.bodySmall,
                    ),
                    if ('${ocrAcceptedSources.first['context_heading'] ?? ''}'
                        .trim()
                        .isNotEmpty)
                      Text(
                        'Mapped context: ${ocrAcceptedSources.first['context_heading']}',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                  if (ocrRejectedSources.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Most recent OCR rejection: ${ocrRejectedSources.first['reason'] ?? 'quality_gate'}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (diagnostics.weakAreas.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      diagnostics.weakAreas.first,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStructuredRecordsCard(
    ThemeData theme,
    ColorScheme scheme,
    SmartQuizPreview preview,
  ) {
    final enabledRecords = _enabledRecords;
    final filteredRecords = _filteredRecords;
    final groupedRecords = _recordsGroupedByType;
    final recordCountsByType = <QuizType, int>{
      for (final type in _availableRecordQuizTypeFilters)
        type: (groupedRecords[type] ?? const <StructuredQuizRecord>[]).length,
    };
    final enabledRecordTypeCounts = <StructuredRecordType, int>{
      for (final type in StructuredRecordType.values) type: 0,
    };
    for (final record in preview.records) {
      if (!record.isEnabled) {
        continue;
      }
      enabledRecordTypeCounts[record.type] =
          (enabledRecordTypeCounts[record.type] ?? 0) + 1;
    }

    return AppSectionCard(
      accentColor: scheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Structured import',
            title: 'Structured Records',
            description: 'Review the validated records used to build the quiz.',
            icon: Icons.account_tree_rounded,
            accentColor: scheme.primary,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: StructuredRecordType.values
                .map(
                  (type) => _PreviewStatChip(
                    icon: _iconForRecordType(type),
                    label: type.label,
                    value: '${enabledRecordTypeCounts[type] ?? 0}',
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _QuizTypeFilterChip(
                key: const ValueKey<String>('record-filter-all'),
                label: 'All',
                count: enabledRecords.length,
                isSelected: _selectedRecordQuizTypeFilter == null,
                onSelected: () {
                  setState(() {
                    _selectedRecordQuizTypeFilter = null;
                  });
                },
              ),
              ..._availableRecordQuizTypeFilters.map((type) {
                return _QuizTypeFilterChip(
                  key: ValueKey<String>('record-filter-${type.id}'),
                  label: _quizTypeLabel(type),
                  count: recordCountsByType[type] ?? 0,
                  isSelected: _selectedRecordQuizTypeFilter == type,
                  onSelected: () {
                    setState(() {
                      _selectedRecordQuizTypeFilter = type;
                    });
                  },
                );
              }),
            ],
          ),
          const SizedBox(height: 16),
          if (_records.isEmpty)
            const _PreviewEmptyCard(
              icon: Icons.inventory_2_rounded,
              message: 'No structured records were found yet.',
            )
          else if (filteredRecords.isEmpty &&
              _selectedRecordQuizTypeFilter != null)
            _PreviewEmptyCard(
              icon: _iconForQuizType(_selectedRecordQuizTypeFilter!),
              message:
                  'No ${_quizTypeLabel(_selectedRecordQuizTypeFilter!)} records are available.',
            )
          else if (_selectedRecordQuizTypeFilter == null)
            Builder(
              builder: (context) {
                final sections = _availableRecordQuizTypeFilters
                    .where(
                      (type) =>
                          (groupedRecords[type] ??
                                  const <StructuredQuizRecord>[])
                              .isNotEmpty,
                    )
                    .toList(growable: false);
                if (sections.isEmpty) {
                  return Column(
                    children: filteredRecords
                        .asMap()
                        .entries
                        .map((entry) {
                          final record = entry.value;
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom: entry.key == filteredRecords.length - 1
                                  ? 0
                                  : 10,
                            ),
                            child: _StructuredRecordCard(
                              key: ValueKey<String>(
                                'structured-record-${record.id}',
                              ),
                              record: record,
                              icon: _iconForRecordType(record.type),
                              onEdit: () => _editStructuredRecord(record),
                              onDelete: () => _removeStructuredRecord(record),
                              quizTypeLabelBuilder: _quizTypeLabel,
                            ),
                          );
                        })
                        .toList(growable: false),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final type in sections)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _buildRecordTypeSection(
                          theme,
                          scheme,
                          type,
                          groupedRecords[type]!,
                        ),
                      ),
                  ],
                );
              },
            )
          else
            Column(
              children: filteredRecords
                  .asMap()
                  .entries
                  .map((entry) {
                    final record = entry.value;
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == filteredRecords.length - 1
                            ? 0
                            : 10,
                      ),
                      child: _StructuredRecordCard(
                        key: ValueKey<String>('structured-record-${record.id}'),
                        record: record,
                        icon: _iconForRecordType(record.type),
                        onEdit: () => _editStructuredRecord(record),
                        onDelete: () => _removeStructuredRecord(record),
                        quizTypeLabelBuilder: _quizTypeLabel,
                      ),
                    );
                  })
                  .toList(growable: false),
            ),
        ],
      ),
    );
  }

  Widget _buildRecordTypeSection(
    ThemeData theme,
    ColorScheme scheme,
    QuizType type,
    List<StructuredQuizRecord> records,
  ) {
    return Column(
      key: ValueKey<String>('record-section-${type.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(_iconForQuizType(type), size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${_quizTypeLabel(type)} (${records.length})',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Column(
          children: records
              .asMap()
              .entries
              .map((entry) {
                final record = entry.value;
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: entry.key == records.length - 1 ? 0 : 10,
                  ),
                  child: _StructuredRecordCard(
                    key: ValueKey<String>('structured-record-${record.id}'),
                    record: record,
                    icon: _iconForRecordType(record.type),
                    onEdit: () => _editStructuredRecord(record),
                    onDelete: () => _removeStructuredRecord(record),
                    quizTypeLabelBuilder: _quizTypeLabel,
                  ),
                );
              })
              .toList(growable: false),
        ),
      ],
    );
  }

  Widget _buildGeneratedQuizCard(ThemeData theme, ColorScheme scheme) {
    final groupedCandidates = _candidatesGroupedByType;
    final filteredCandidates = _filteredCandidates;
    final candidateCountsByType = <QuizType, int>{
      for (final type in _availableQuizTypeFilters)
        type: (groupedCandidates[type] ?? const <SmartQuizCandidate>[]).length,
    };
    return AppSectionCard(
      accentColor: scheme.secondary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Final review',
            title: 'Quiz items',
            description: 'Filter by type and review the final set.',
            icon: Icons.sort_rounded,
            accentColor: scheme.secondary,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _QuizTypeFilterChip(
                key: const ValueKey<String>('candidate-filter-all'),
                label: 'All',
                count: _generatedCandidates.length,
                isSelected: _selectedQuizTypeFilter == null,
                onSelected: () {
                  setState(() {
                    _selectedQuizTypeFilter = null;
                  });
                },
              ),
              ..._availableQuizTypeFilters.map((type) {
                return _QuizTypeFilterChip(
                  key: ValueKey<String>('candidate-filter-${type.id}'),
                  label: _quizTypeLabel(type),
                  count: candidateCountsByType[type] ?? 0,
                  isSelected: _selectedQuizTypeFilter == type,
                  onSelected: () {
                    setState(() {
                      _selectedQuizTypeFilter = type;
                    });
                  },
                );
              }),
            ],
          ),
          const SizedBox(height: 16),
          if (_generatedCandidates.isEmpty && _selectedQuizTypeFilter != null)
            _PreviewEmptyCard(
              icon: _iconForQuizType(_selectedQuizTypeFilter!),
              message:
                  'No ${_quizTypeLabel(_selectedQuizTypeFilter!)} items are available from the current structure.',
            )
          else if (_generatedCandidates.isEmpty)
            const _PreviewEmptyCard(
              icon: Icons.quiz_rounded,
              message:
                  'No quiz items are ready from the current structure yet. Refine or enable more reliable content first.',
            )
          else if (filteredCandidates.isEmpty &&
              _selectedQuizTypeFilter != null)
            _PreviewEmptyCard(
              icon: _iconForQuizType(_selectedQuizTypeFilter!),
              message:
                  'No ${_quizTypeLabel(_selectedQuizTypeFilter!)} items are available from the current structure.',
            )
          else if (_selectedQuizTypeFilter == null)
            Builder(
              builder: (context) {
                final sections = _availableQuizTypeFilters
                    .where(
                      (type) =>
                          (groupedCandidates[type] ??
                                  const <SmartQuizCandidate>[])
                              .isNotEmpty,
                    )
                    .toList(growable: false);

                if (sections.isEmpty) {
                  return Column(
                    children: filteredCandidates
                        .asMap()
                        .entries
                        .map((entry) {
                          final candidate = entry.value;
                          final displayType = _displayQuizTypeForCandidate(
                            candidate,
                          );
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom:
                                  entry.key == filteredCandidates.length - 1
                                  ? 0
                                  : 10,
                            ),
                            child: _GeneratedQuizCandidateCard(
                              key: ValueKey<String>(
                                'generated-candidate-${candidate.id}',
                              ),
                              index: entry.key + 1,
                              candidate: candidate,
                              type: displayType,
                              typeLabel: _displayQuizTypeLabelForCandidate(
                                candidate,
                              ),
                              icon: _displayQuizTypeIconForCandidate(candidate),
                              onEdit: () => _editGeneratedCandidate(candidate),
                              onDelete: () =>
                                  _removeGeneratedCandidate(candidate),
                            ),
                          );
                        })
                        .toList(growable: false),
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final type in sections)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _buildCandidateTypeSection(
                          theme,
                          scheme,
                          type,
                          groupedCandidates[type]!,
                        ),
                      ),
                  ],
                );
              },
            )
          else
            Column(
              children: filteredCandidates
                  .asMap()
                  .entries
                  .map((entry) {
                    final candidate = entry.value;
                    final type = _displayQuizTypeForCandidate(candidate);
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == filteredCandidates.length - 1
                            ? 0
                            : 10,
                      ),
                      child: _GeneratedQuizCandidateCard(
                        key: ValueKey<String>(
                          'generated-candidate-${candidate.id}',
                        ),
                        index: entry.key + 1,
                        candidate: candidate,
                        type: type,
                        typeLabel: _displayQuizTypeLabelForCandidate(candidate),
                        icon: _displayQuizTypeIconForCandidate(candidate),
                        onEdit: () => _editGeneratedCandidate(candidate),
                        onDelete: () => _removeGeneratedCandidate(candidate),
                      ),
                    );
                  })
                  .toList(growable: false),
            ),
        ],
      ),
    );
  }

  Widget _buildCandidateTypeSection(
    ThemeData theme,
    ColorScheme scheme,
    QuizType type,
    List<SmartQuizCandidate> items,
  ) {
    return Column(
      key: ValueKey<String>('candidate-section-${type.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(_iconForQuizType(type), size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${_quizTypeLabel(type)} (${items.length})',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Column(
          children: items
              .asMap()
              .entries
              .map((entry) {
                final candidate = entry.value;
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: entry.key == items.length - 1 ? 0 : 10,
                  ),
                  child: _GeneratedQuizCandidateCard(
                    key: ValueKey<String>(
                      'generated-candidate-${candidate.id}',
                    ),
                    index: entry.key + 1,
                    candidate: candidate,
                    type: type,
                    typeLabel: _quizTypeLabel(type),
                    icon: _iconForQuizType(type),
                    onEdit: () => _editGeneratedCandidate(candidate),
                    onDelete: () => _removeGeneratedCandidate(candidate),
                  ),
                );
              })
              .toList(growable: false),
        ),
      ],
    );
  }

  // ignore: unused_element
  Widget _buildGroupCard(
    ThemeData theme,
    ColorScheme scheme,
    TopicGroup group,
  ) {
    final groupItems = _itemsForGroup(group.id);
    final groupRecords = _recordsForGroup(group);
    return Card(
      key: ValueKey<String>('topic-group-${group.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(
          color: group.isConfirmed
              ? scheme.outlineVariant
              : scheme.tertiary.withValues(alpha: 0.32),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${groupRecords.length} structured records',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${groupItems.length} active items • ${_confidenceLabel(group.confidence)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              key: ValueKey<String>('group-edit-${group.id}'),
              tooltip: 'Rename group',
              onPressed: () => _editGroup(group),
              icon: const Icon(Icons.edit_outlined),
            ),
            Switch.adaptive(
              key: ValueKey<String>('group-toggle-${group.id}'),
              value: group.isConfirmed,
              onChanged: (value) => _toggleGroup(group, value),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParsedItemCard(
    ThemeData theme,
    ColorScheme scheme,
    ParsedContentItem item,
  ) {
    final confidenceColor = _confidenceColor(context, item.confidence);
    final group = item.groupId == null
        ? null
        : _groups.firstWhereOrNull((candidate) => candidate.id == item.groupId);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(
          color: item.isEnabled
              ? confidenceColor.withValues(alpha: 0.18)
              : scheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 430;

            final leading = Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: confidenceColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(_iconForType(item.type), color: confidenceColor),
            );

            final details = Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.displayTitle,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(item.displayContent, style: theme.textTheme.bodyMedium),
                ],
              ),
            );

            final toggle = Switch.adaptive(
              value: item.isEnabled,
              onChanged: (value) => _toggleItem(item, value),
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!compact)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      leading,
                      const SizedBox(width: 12),
                      details,
                      toggle,
                    ],
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [leading, const SizedBox(width: 12), details],
                      ),
                      const SizedBox(height: 10),
                      Align(alignment: Alignment.centerRight, child: toggle),
                    ],
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(
                      label: Text(item.type.label),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text(
                        '${_safeConfidencePercent(item.confidence)}% confidence',
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text('Line ${item.sourceIndex + 1}'),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (group != null)
                      Chip(
                        label: Text(group.title),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (item.canEditTitle || item.canEditContent)
                      TextButton.icon(
                        onPressed: () => _editItem(item),
                        icon: const Icon(Icons.edit_rounded),
                        label: const Text('Refine'),
                      ),
                    TextButton.icon(
                      onPressed: () {
                        showDialog<void>(
                          context: context,
                          builder: (context) {
                            return AlertDialog(
                              title: const Text('Source line'),
                              content: SingleChildScrollView(
                                child: Text(item.raw.trim()),
                              ),
                              actions: [
                                FilledButton(
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: const Text('Close'),
                                ),
                              ],
                            );
                          },
                        );
                      },
                      icon: const Icon(Icons.description_outlined),
                      label: const Text('View source'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StructuredRecordCard extends StatelessWidget {
  const _StructuredRecordCard({
    super.key,
    required this.record,
    required this.icon,
    required this.onEdit,
    required this.onDelete,
    required this.quizTypeLabelBuilder,
  });

  final StructuredQuizRecord record;
  final IconData icon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final String Function(QuizType type) quizTypeLabelBuilder;

  String get _bodyPreview {
    switch (record.type) {
      case StructuredRecordType.formulaExplanation:
        final formula =
            '${record.fields['formula_expression'] ?? record.fields['formula'] ?? record.content}'
                .trim();
        final explanation = '${record.fields['explanation'] ?? ''}'.trim();
        return explanation.isEmpty ? formula : '$formula\n$explanation';
      case StructuredRecordType.variableMeaning:
        final meaning =
            '${record.fields['meaning'] ?? record.fields['definition'] ?? record.content}'
                .trim();
        final units = '${record.fields['units'] ?? ''}'.trim();
        return units.isEmpty ? meaning : '$meaning ($units)';
      case StructuredRecordType.theoremRuleStatement:
        return '${record.fields['statement'] ?? record.content}'.trim();
      case StructuredRecordType.exampleConcept:
        final example =
            '${record.fields['example'] ?? record.fields['definition'] ?? record.content}'
                .trim();
        return example;
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final explicitItems = _safeObjectList(record.fields['items']);
        final items =
            (explicitItems.isNotEmpty
                    ? explicitItems
                    : _safeObjectList(record.fields['steps']))
                .map((value) => '$value'.trim())
                .where((value) => value.isNotEmpty)
                .take(4)
                .toList(growable: false);
        return items.join(', ');
      case StructuredRecordType.matchingPairs:
        final pairs = _safeObjectList(record.fields['pairs'])
            .whereType<Map>()
            .map(
              (pair) =>
                  '${pair['left']?.toString().trim() ?? ''} -> ${pair['right']?.toString().trim() ?? ''}',
            )
            .where((value) => !value.startsWith(' ->'))
            .take(3)
            .toList(growable: false);
        return pairs.join('\n');
      default:
        return record.content.trim();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final normalizedConfidence = _safeUnitInterval(record.confidence);
    final sourceTrace = record.sourceTrace;
    final confidenceColor = normalizedConfidence >= 0.82
        ? scheme.primary
        : normalizedConfidence >= 0.64
        ? scheme.tertiary
        : scheme.error;
    final parserId = _safeTextValue(
      record.metadata['record_builder_parser_id'] ??
          sourceTrace?.metadata['record_builder_parser_id'] ??
          record.metadata['specialized_parser'] ??
          sourceTrace?.parserType,
    );
    final lineLabel = _lineRangeLabel(
      startLineIndex: sourceTrace?.startLineIndex ?? record.sourceIndex,
      endLineIndex: sourceTrace?.endLineIndex ?? record.sourceEndIndex,
    );
    final qualityHint = _recordQualityHint(record);
    final sectionLabel = _prettyTraceLabel(
      _safeTextValue(record.sectionId ?? sourceTrace?.sectionId),
      prefix: 'Section',
    );
    final topicLabel = _prettyTraceLabel(
      _safeTextValue(record.topicId ?? sourceTrace?.topicId),
      prefix: 'Topic',
    );
    final blockIndex =
        (sourceTrace?.blockIndex ??
                (record.metadata['source_block_index'] as num?))
            ?.toInt();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: confidenceColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: confidenceColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.type.label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: confidenceColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      record.title.trim().isEmpty
                          ? 'Untitled record'
                          : record.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_bodyPreview.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(_bodyPreview, style: theme.textTheme.bodyMedium),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'edit') {
                    onEdit();
                    return;
                  }
                  if (value == 'delete') {
                    onDelete();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem<String>(value: 'edit', child: Text('Edit')),
                  PopupMenuItem<String>(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(
                label: Text(lineLabel),
                visualDensity: VisualDensity.compact,
              ),
              Chip(
                label: Text(
                  '${_safeConfidencePercent(record.confidence)}% confidence',
                ),
                visualDensity: VisualDensity.compact,
              ),
              Chip(
                label: Text(qualityHint),
                visualDensity: VisualDensity.compact,
              ),
              Chip(
                label: Text(_recordEvidenceLabel(record)),
                visualDensity: VisualDensity.compact,
              ),
              if (parserId.isNotEmpty)
                Chip(
                  label: Text(_parserLabel(parserId)),
                  visualDensity: VisualDensity.compact,
                ),
              if (sectionLabel.isNotEmpty)
                Chip(
                  label: Text(sectionLabel),
                  visualDensity: VisualDensity.compact,
                ),
              if (topicLabel.isNotEmpty && topicLabel != sectionLabel)
                Chip(
                  label: Text(topicLabel),
                  visualDensity: VisualDensity.compact,
                ),
              if (blockIndex != null)
                Chip(
                  label: Text('Block ${blockIndex + 1}'),
                  visualDensity: VisualDensity.compact,
                ),
              ...record.supportedQuizTypes.map(
                (type) => Chip(
                  label: Text(quizTypeLabelBuilder(type)),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecordField extends StatelessWidget {
  const _RecordField({
    required this.controller,
    required this.label,
    required this.hint,
    this.minLines = 1,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final int minLines;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }
}

class _PreviewStatChip extends StatelessWidget {
  const _PreviewStatChip({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  ),
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewExcerptCard extends StatelessWidget {
  const _PreviewExcerptCard({
    super.key,
    required this.title,
    required this.content,
    required this.sourceLabel,
  });

  final String title;
  final String content;
  final String sourceLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.primary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            content,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(sourceLabel, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _TypeCountPill extends StatelessWidget {
  const _TypeCountPill({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label: $value',
        style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _QuizTypeFilterChip extends StatelessWidget {
  const _QuizTypeFilterChip({
    super.key,
    required this.label,
    required this.count,
    required this.isSelected,
    required this.onSelected,
  });

  final String label;
  final int count;
  final bool isSelected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text('$label ($count)'),
      selected: isSelected,
      onSelected: (_) => onSelected(),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _GeneratedQuizCandidateCard extends StatelessWidget {
  const _GeneratedQuizCandidateCard({
    super.key,
    required this.index,
    required this.candidate,
    required this.type,
    required this.typeLabel,
    required this.icon,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final SmartQuizCandidate candidate;
  final QuizType type;
  final String typeLabel;
  final IconData icon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  List<Map<String, String>> get _matchingPairs {
    final raw = candidate.answerPayload['matching_pairs'];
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

  List<int> get _correctIndices {
    final raw = candidate.answerPayload['correct_indices'];
    if (raw is! List) {
      return candidate.correctIndex >= 0 &&
              candidate.correctIndex < candidate.options.length
          ? <int>[candidate.correctIndex]
          : const <int>[];
    }
    return raw
        .map((value) => value is num ? value.toInt() : int.tryParse('$value'))
        .whereType<int>()
        .where((index) => index >= 0 && index < candidate.options.length)
        .toSet()
        .toList(growable: false)
      ..sort();
  }

  List<String> get _acceptableAnswers {
    final raw = candidate.answerPayload['acceptable_answers'];
    if (raw is! List) {
      final fallback =
          candidate.correctIndex >= 0 &&
              candidate.correctIndex < candidate.options.length
          ? candidate.options[candidate.correctIndex].trim()
          : '';
      return fallback.isEmpty ? const <String>[] : <String>[fallback];
    }
    return raw
        .map((value) => '$value'.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final confidence = _safeConfidencePercent(candidate.confidence);
    const letters = <String>['A', 'B', 'C', 'D'];

    Widget buildChoiceList({required bool allowMultiSelect}) {
      final correctIndices = allowMultiSelect
          ? _correctIndices
          : <int>[candidate.correctIndex];
      return Column(
        children: candidate.options
            .asMap()
            .entries
            .map((entry) {
              final isCorrect = correctIndices.contains(entry.key);
              return Padding(
                padding: EdgeInsets.only(top: entry.key == 0 ? 0 : 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isCorrect
                        ? scheme.primaryContainer.withValues(alpha: 0.55)
                        : scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isCorrect ? scheme.primary : scheme.surface,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          entry.key < letters.length
                              ? letters[entry.key]
                              : '${entry.key + 1}',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: isCorrect
                                ? scheme.onPrimary
                                : scheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          entry.value,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: isCorrect
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            })
            .toList(growable: false),
      );
    }

    late final Widget body;
    switch (type) {
      case QuizType.multipleChoice:
      case QuizType.identification:
      case QuizType.trueFalse:
        body = buildChoiceList(allowMultiSelect: false);
        break;
      case QuizType.multipleResponse:
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Select all that apply',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            buildChoiceList(allowMultiSelect: true),
          ],
        );
        break;
      case QuizType.fillInTheBlanks:
        final answers = _acceptableAnswers;
        body = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Accepted answer',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                answers.isEmpty
                    ? 'Answer linked to source text'
                    : answers.join(', '),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        );
        break;
      case QuizType.flashcard:
        final frontPayload = _safeTextValue(
          candidate.answerPayload['flashcard_front'],
        );
        final front = frontPayload.isEmpty
            ? candidate.question.trim()
            : frontPayload;
        final backPayload = _safeTextValue(
          candidate.answerPayload['flashcard_back'],
        );
        final back = backPayload.isEmpty
            ? (candidate.correctIndex >= 0 &&
                      candidate.correctIndex < candidate.options.length
                  ? candidate.options[candidate.correctIndex].trim()
                  : '')
            : backPayload;
        body = Row(
          children: [
            Expanded(
              child: _FlashcardPreviewFace(
                label: 'Front',
                value: front,
                isFront: true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _FlashcardPreviewFace(
                label: 'Back',
                value: back,
                isFront: false,
              ),
            ),
          ],
        );
        break;
      case QuizType.matching:
        final pairs = _matchingPairs;
        body = pairs.isEmpty
            ? Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Text('Matching pairs linked to the current topic'),
              )
            : Column(
                children: pairs
                    .asMap()
                    .entries
                    .map((entry) {
                      final pair = entry.value;
                      return Padding(
                        padding: EdgeInsets.only(top: entry.key == 0 ? 0 : 8),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  pair['left'] ?? '',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Icon(
                                  Icons.compare_arrows_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  pair['right'] ?? '',
                                  textAlign: TextAlign.right,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              );
        break;
      case QuizType.evaluation:
        final reference =
            _safeTextValue(
              candidate.answerPayload['reference_answer'],
            ).isNotEmpty
            ? _safeTextValue(candidate.answerPayload['reference_answer'])
            : _safeTextValue(
                candidate.answerPayload['expected_answer'],
              ).isNotEmpty
            ? _safeTextValue(candidate.answerPayload['expected_answer'])
            : _safeTextValue(
                candidate.answerPayload['sample_answer'],
              ).isNotEmpty
            ? _safeTextValue(candidate.answerPayload['sample_answer'])
            : (candidate.correctIndex >= 0 &&
                      candidate.correctIndex < candidate.options.length
                  ? candidate.options[candidate.correctIndex].trim()
                  : '');
        body = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Expected response',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                reference.isEmpty ? 'Long answer response' : reference,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        );
        break;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final compactActions = constraints.maxWidth < 430;

              final badges = Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(icon, size: 16, color: scheme.onPrimaryContainer),
                        Text(
                          typeLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$confidence% confidence',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              );

              final actions = Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  IconButton.outlined(
                    key: ValueKey<String>('edit-candidate-${candidate.id}'),
                    onPressed: onEdit,
                    tooltip: 'Edit quiz item',
                    icon: const Icon(Icons.edit_rounded, size: 18),
                  ),
                  IconButton.outlined(
                    key: ValueKey<String>('delete-candidate-${candidate.id}'),
                    onPressed: onDelete,
                    tooltip: 'Delete quiz item',
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  ),
                ],
              );

              final leadingIndex = Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$index',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              );

              if (!compactActions) {
                return Row(
                  children: [
                    leadingIndex,
                    const SizedBox(width: 10),
                    Expanded(child: badges),
                    const SizedBox(width: 8),
                    actions,
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      leadingIndex,
                      const SizedBox(width: 10),
                      Expanded(child: badges),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          Text(
            candidate.question,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          body,
        ],
      ),
    );
  }
}

class _FlashcardPreviewFace extends StatelessWidget {
  const _FlashcardPreviewFace({
    required this.label,
    required this.value,
    required this.isFront,
  });

  final String label;
  final String value;
  final bool isFront;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = isFront
        ? scheme.primaryContainer.withValues(alpha: 0.7)
        : scheme.secondaryContainer.withValues(alpha: 0.7);
    final foreground = isFront
        ? scheme.onPrimaryContainer
        : scheme.onSecondaryContainer;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value.isEmpty ? 'No preview answer available' : value,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceExcerptCard extends StatelessWidget {
  const _SourceExcerptCard({
    super.key,
    required this.index,
    required this.line,
  });

  final int index;
  final String line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$index',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(line, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _PreviewEmptyCard extends StatelessWidget {
  const _PreviewEmptyCard({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppLayoutTokens.cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: theme.colorScheme.secondary),
            const SizedBox(width: 12),
            Expanded(child: Text(message, style: theme.textTheme.bodyMedium)),
          ],
        ),
      ),
    );
  }
}

extension _IterablePreviewX<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T value) test) {
    for (final value in this) {
      if (test(value)) {
        return value;
      }
    }
    return null;
  }
}
