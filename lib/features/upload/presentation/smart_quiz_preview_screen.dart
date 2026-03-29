import 'package:flutter/material.dart';

import '../../../core/models/quiz_type.dart';
import '../../../core/services/quiz_generator_service.dart';
import '../../../core/smart_quiz/smart_quiz_models.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';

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
  late List<ParsedContentItem> _items;
  late List<TopicGroup> _groups;
  late List<StructuredQuizRecord> _records;
  late List<SmartQuizCandidate> _generatedCandidates;
  QuizType? _selectedRecordQuizTypeFilter;
  QuizType? _selectedQuizTypeFilter;

  @override
  void initState() {
    super.initState();
    _quizGeneratorService =
        widget.quizGeneratorService ?? QuizGeneratorService();
    _items =
        widget.initialPreview.items
            .map((item) => item.copyWith())
            .toList(growable: true)
          ..sort(
            (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
          );
    _groups =
        widget.initialPreview.groups
            .map((group) => group.copyWith())
            .toList(growable: true)
          ..sort((left, right) => left.title.compareTo(right.title));
    _records =
        widget.initialPreview.records
            .map((record) => record.copyWith())
            .toList(growable: true)
          ..sort(
            (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
          );
    _generatedCandidates = _buildGeneratedCandidates(
      _currentPreview,
      preferSerializedCandidates: true,
    );
  }

  List<StructuredQuizRecord> get _enabledRecords =>
      _records.where((record) => record.isEnabled).toList(growable: false);

  List<QuizType> get _availableRecordQuizTypeFilters {
    final recordTypes = _enabledRecords
        .expand((record) => record.supportedQuizTypes)
        .toSet();
    final selected = widget.quizTypes.isEmpty
        ? recordTypes
        : {...widget.quizTypes, ...recordTypes};
    final ordered = <QuizType>[
      ..._quizTypeFilterOrder.where(selected.contains),
      ...QuizType.values.where(
        (type) =>
            selected.contains(type) && !_quizTypeFilterOrder.contains(type),
      ),
    ];
    return ordered.toSet().toList(growable: false);
  }

  List<QuizType> get _availableQuizTypeFilters {
    final generatedTypes = _generatedCandidates
        .map((candidate) => QuizTypeX.fromId(candidate.questionTypeId))
        .whereType<QuizType>()
        .toSet();
    final selected = widget.quizTypes.isEmpty
        ? QuizType.values.toSet()
        : {...widget.quizTypes, ...generatedTypes};
    final ordered = <QuizType>[
      ..._quizTypeFilterOrder.where(selected.contains),
      ...QuizType.values.where(
        (type) =>
            selected.contains(type) && !_quizTypeFilterOrder.contains(type),
      ),
    ];
    return ordered.toSet().toList(growable: false);
  }

  List<SmartQuizCandidate> get _filteredCandidates {
    final selectedType = _selectedQuizTypeFilter;
    if (selectedType == null) {
      return _generatedCandidates;
    }
    return _generatedCandidates
        .where((candidate) => candidate.questionTypeId == selectedType.id)
        .toList(growable: false);
  }

  List<StructuredQuizRecord> get _filteredRecords {
    final selectedType = _selectedRecordQuizTypeFilter;
    if (selectedType == null) {
      return _enabledRecords;
    }
    return _enabledRecords
        .where((record) => record.supportedQuizTypes.contains(selectedType))
        .toList(growable: false);
  }

  SmartQuizPreview get _currentPreview => _buildPreview();

  SmartQuizPreview get _returnPreview =>
      _buildPreview(metadata: _serializedGeneratedCandidateMetadata);

  Map<String, Object?> get _serializedGeneratedCandidateMetadata => {
    ...widget.initialPreview.metadata,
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
      items: nextItems,
      groups: nextGroups,
      records: nextRecords,
      estimatedQuestionCount: _estimateQuestionCountFor(records: nextRecords),
      averageConfidence: _averageRecordConfidenceFor(enabledRecords),
      metadata: {
        ...widget.initialPreview.metadata,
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

  double _averageRecordConfidenceFor(
    List<StructuredQuizRecord> enabledRecords,
  ) {
    if (enabledRecords.isEmpty) {
      return 0;
    }
    final total = enabledRecords.fold<double>(
      0,
      (sum, record) => sum + record.confidence,
    );
    return total / enabledRecords.length;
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

  int _quizTypeCount(QuizType type) => _generatedCandidates
      .where((candidate) => candidate.questionTypeId == type.id)
      .length;

  int _recordQuizTypeCount(QuizType type) => _enabledRecords
      .where((record) => record.supportedQuizTypes.contains(type))
      .length;

  List<ParsedContentItem> _itemsForGroup(String groupId) => _items
      .where((item) => item.groupId == groupId && item.isEnabled)
      .toList(growable: false);

  List<SmartQuizCandidate> _buildGeneratedCandidates(
    SmartQuizPreview preview, {
    bool preferSerializedCandidates = false,
  }) {
    if (preferSerializedCandidates) {
      final raw =
          preview.metadata[QuizGeneratorService.previewCandidateOverrideKey];
      if (raw is List) {
        final restored = raw
            .whereType<Map>()
            .map(
              (candidate) => SmartQuizCandidate.fromMap(
                Map<String, Object?>.from(candidate),
              ),
            )
            .toList(growable: false);
        if (restored.isNotEmpty) {
          return restored;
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
      return result.candidates;
    } catch (_) {
      return const <SmartQuizCandidate>[];
    }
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
        final front =
            (candidate.answerPayload['flashcard_front'] as String?)?.trim() ??
            '';
        final back =
            (candidate.answerPayload['flashcard_back'] as String?)?.trim() ??
            '';
        return front.isEmpty && back.isEmpty && question.isEmpty;
      case QuizType.matching:
        return _matchingPairsForCandidate(candidate).isEmpty &&
            question.isEmpty;
      case QuizType.fillInTheBlanks:
        return question.isEmpty &&
            _acceptableAnswersForCandidate(candidate).isEmpty;
      case QuizType.evaluation:
        final reference =
            (candidate.answerPayload['reference_answer'] as String?)?.trim() ??
            '';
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
      text:
          (candidate.answerPayload['flashcard_front'] as String?)?.trim() ??
          candidate.question.trim(),
    );
    final flashcardBackController = TextEditingController(
      text:
          (candidate.answerPayload['flashcard_back'] as String?)?.trim() ??
          (candidate.correctIndex >= 0 &&
                  candidate.correctIndex < candidate.options.length
              ? candidate.options[candidate.correctIndex].trim()
              : ''),
    );
    final referenceAnswerController = TextEditingController(
      text:
          (candidate.answerPayload['reference_answer'] as String?)?.trim() ??
          (candidate.correctIndex >= 0 &&
                  candidate.correctIndex < candidate.options.length
              ? candidate.options[candidate.correctIndex].trim()
              : ''),
    );
    final keywordsController = TextEditingController(
      text:
          ((candidate.answerPayload['expected_keywords'] as List?) ??
                  const <Object?>[])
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
    if (value >= 0.82) {
      return 'High confidence';
    }
    if (value >= 0.64) {
      return 'Moderate confidence';
    }
    return 'Review carefully';
  }

  Color _confidenceColor(BuildContext context, double value) {
    final scheme = Theme.of(context).colorScheme;
    if (value >= 0.82) {
      return scheme.primary;
    }
    if (value >= 0.64) {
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
      case StructuredRecordType.questionAnswer:
        return Icons.live_help_rounded;
      case StructuredRecordType.conceptExplanation:
        return Icons.tips_and_updates_rounded;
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
      case StructuredRecordType.questionAnswer:
        return 'Question';
      case StructuredRecordType.conceptExplanation:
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
      case StructuredRecordType.questionAnswer:
        return 'Answer';
      case StructuredRecordType.conceptExplanation:
        return 'Explanation';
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

  void _toggleGroup(TopicGroup group, bool value) {}

  void _editGroup(TopicGroup group) {}

  void _toggleItem(ParsedContentItem item, bool value) {}

  void _editItem(ParsedContentItem item) {}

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
      _generatedCandidates = _buildGeneratedCandidates(_currentPreview);
    });
  }

  Future<void> _editStructuredRecord(StructuredQuizRecord record) async {
    final titleController = TextEditingController(text: record.title);
    final contentController = TextEditingController(text: record.content);
    final listController = TextEditingController(
      text: switch (record.type) {
        StructuredRecordType.categoryItems ||
        StructuredRecordType.processSteps =>
          (((record.fields['items'] as List?) ??
                      (record.fields['steps'] as List?)) ??
                  const <Object?>[])
              .map((value) => '$value'.trim())
              .where((value) => value.isNotEmpty)
              .join('\n'),
        StructuredRecordType.promptKeyPoints =>
          ((record.fields['key_points'] as List?) ?? const <Object?>[])
              .map((value) => '$value'.trim())
              .where((value) => value.isNotEmpty)
              .join('\n'),
        StructuredRecordType.matchingPairs =>
          ((record.fields['pairs'] as List?) ?? const <Object?>[])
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
    var truthValue = record.fields['truth_value'] as bool? ?? true;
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
      _generatedCandidates = _buildGeneratedCandidates(_currentPreview);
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
            if (original.type == StructuredRecordType.functionPurpose ||
                original.type == StructuredRecordType.compareContrast ||
                original.type == StructuredRecordType.causeEffect) ...{
              'statement': content,
              'primary_term': title,
            },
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
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Back'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.of(context).pop(_returnPreview),
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('Use these quiz items'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.zero,
          child: AppPageFrame(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSummaryCard(theme, scheme, preview),
                const SizedBox(height: 16),
                _buildStructuredRecordsCard(theme, scheme, preview),
                const SizedBox(height: 16),
                _buildGeneratedQuizCard(theme, scheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryCard(
    ThemeData theme,
    ColorScheme scheme,
    SmartQuizPreview preview,
  ) {
    return AppSectionCard(
      accentColor: widget.usesOfflineExtraction
          ? scheme.tertiary
          : scheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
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
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: preview.averageConfidence.clamp(0.0, 1.0),
                    minHeight: 10,
                    backgroundColor: scheme.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      _confidenceColor(context, preview.averageConfidence),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _confidenceLabel(preview.averageConfidence),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: _confidenceColor(context, preview.averageConfidence),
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
        ],
      ),
    );
  }

  Widget _buildStructuredRecordsCard(
    ThemeData theme,
    ColorScheme scheme,
    SmartQuizPreview preview,
  ) {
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
                    value:
                        '${preview.records.where((record) => record.type == type && record.isEnabled).length}',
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
                count: _enabledRecords.length,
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
                  count: _recordQuizTypeCount(type),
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
          else if (_filteredRecords.isEmpty &&
              _selectedRecordQuizTypeFilter != null)
            _PreviewEmptyCard(
              icon: _iconForQuizType(_selectedRecordQuizTypeFilter!),
              message:
                  'No ${_quizTypeLabel(_selectedRecordQuizTypeFilter!)} records are available.',
            )
          else
            Column(
              children: _filteredRecords
                  .asMap()
                  .entries
                  .map((entry) {
                    final record = entry.value;
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == _filteredRecords.length - 1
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

  Widget _buildGeneratedQuizCard(ThemeData theme, ColorScheme scheme) {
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
                  count: _quizTypeCount(type),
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
          if (_generatedCandidates.isEmpty)
            const _PreviewEmptyCard(
              icon: Icons.quiz_rounded,
              message:
                  'No quiz items are ready from the current structure yet. Refine or enable more reliable content first.',
            )
          else if (_filteredCandidates.isEmpty &&
              _selectedQuizTypeFilter != null)
            _PreviewEmptyCard(
              icon: _iconForQuizType(_selectedQuizTypeFilter!),
              message:
                  'No ${_quizTypeLabel(_selectedQuizTypeFilter!)} items are available from the current structure.',
            )
          else
            Column(
              children: _filteredCandidates
                  .asMap()
                  .entries
                  .map((entry) {
                    final candidate = entry.value;
                    final type =
                        QuizTypeX.fromId(candidate.questionTypeId) ??
                        QuizType.identification;
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: entry.key == _filteredCandidates.length - 1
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
      ),
    );
  }

  // ignore: unused_element
  Widget _buildGroupCard(
    ThemeData theme,
    ColorScheme scheme,
    TopicGroup group,
  ) {
    final groupItems = _itemsForGroup(group.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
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
                    '${groupItems.length} active items • ${_confidenceLabel(group.confidence)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Rename group',
              onPressed: () => _editGroup(group),
              icon: const Icon(Icons.edit_outlined),
            ),
            Switch.adaptive(
              value: group.isConfirmed,
              onChanged: (value) => _toggleGroup(group, value),
            ),
          ],
        ),
      ),
    );
  }

  // ignore: unused_element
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
                  child: Icon(_iconForType(item.type), color: confidenceColor),
                ),
                const SizedBox(width: 12),
                Expanded(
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
                      Text(
                        item.displayContent,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: item.isEnabled,
                  onChanged: (value) => _toggleItem(item, value),
                ),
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
                  label: Text('${(item.confidence * 100).round()}% confidence'),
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
            Row(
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
      case StructuredRecordType.categoryItems:
      case StructuredRecordType.processSteps:
        final items =
            (((record.fields['items'] as List?) ??
                        (record.fields['steps'] as List?)) ??
                    const <Object?>[])
                .map((value) => '$value'.trim())
                .where((value) => value.isNotEmpty)
                .take(4)
                .toList(growable: false);
        return items.join(', ');
      case StructuredRecordType.matchingPairs:
        final pairs = ((record.fields['pairs'] as List?) ?? const <Object?>[])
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
    final confidenceColor = record.confidence >= 0.82
        ? scheme.primary
        : record.confidence >= 0.64
        ? scheme.tertiary
        : scheme.error;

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
                label: Text('Line ${record.sourceIndex + 1}'),
                visualDensity: VisualDensity.compact,
              ),
              Chip(
                label: Text('${(record.confidence * 100).round()}% confidence'),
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
    return Container(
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
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value, style: theme.textTheme.labelLarge),
              Text(label, style: theme.textTheme.bodySmall),
            ],
          ),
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
    final confidence = (candidate.confidence * 100).round();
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
        final front =
            (candidate.answerPayload['flashcard_front'] as String?)?.trim() ??
            candidate.question.trim();
        final back =
            (candidate.answerPayload['flashcard_back'] as String?)?.trim() ??
            (candidate.correctIndex >= 0 &&
                    candidate.correctIndex < candidate.options.length
                ? candidate.options[candidate.correctIndex].trim()
                : '');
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
            (candidate.answerPayload['reference_answer'] as String?)?.trim() ??
            (candidate.answerPayload['expected_answer'] as String?)?.trim() ??
            (candidate.answerPayload['sample_answer'] as String?)?.trim() ??
            (candidate.correctIndex >= 0 &&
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
          Row(
            children: [
              Container(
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
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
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
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            icon,
                            size: 16,
                            color: scheme.onPrimaryContainer,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            typeLabel,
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
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.outlined(
                    key: ValueKey<String>('edit-candidate-${candidate.id}'),
                    onPressed: onEdit,
                    tooltip: 'Edit quiz item',
                    icon: const Icon(Icons.edit_rounded, size: 18),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    key: ValueKey<String>('delete-candidate-${candidate.id}'),
                    onPressed: onDelete,
                    tooltip: 'Delete quiz item',
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  ),
                ],
              ),
            ],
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
