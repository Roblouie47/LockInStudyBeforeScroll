import 'package:flutter/material.dart';

import '../../../core/models/quiz_type.dart';
import '../../../core/services/quiz_generator_service.dart';
import '../../../core/smart_quiz/smart_quiz_models.dart';
import '../../../core/theme/layout_tokens.dart';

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
  late List<SmartQuizCandidate> _generatedCandidates;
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
    _generatedCandidates = _buildGeneratedCandidates(
      _currentPreview,
      preferSerializedCandidates: true,
    );
  }

  List<ParsedContentItem> get _enabledItems =>
      _items.where((item) => item.isEnabled).toList(growable: false);

  List<QuizType> get _availableQuizTypeFilters {
    final selected = widget.quizTypes.isEmpty
        ? QuizType.values.toSet()
        : widget.quizTypes;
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
    Map<String, Object?>? metadata,
  }) {
    final nextItems = items ?? _items;
    final nextGroups = groups ?? _groups;
    final enabledItems = nextItems
        .where((item) => item.isEnabled)
        .toList(growable: false);
    final confirmedGroups = nextGroups
        .where((group) => group.isConfirmed)
        .toList(growable: false);

    return widget.initialPreview.copyWith(
      items: nextItems,
      groups: nextGroups,
      estimatedQuestionCount: _estimateQuestionCountFor(
        items: nextItems,
        groups: nextGroups,
      ),
      averageConfidence: _averageConfidenceFor(enabledItems),
      metadata: {
        ...widget.initialPreview.metadata,
        'difficulty': widget.difficulty,
        'quiz_type_ids': widget.quizTypes.map((type) => type.id).toList(),
        'preview_reviewed': true,
        'confirmed_group_count': confirmedGroups.length,
        'enabled_item_count': enabledItems.length,
        ...?metadata,
      },
    );
  }

  double _averageConfidenceFor(List<ParsedContentItem> enabledItems) {
    if (enabledItems.isEmpty) {
      return 0;
    }
    final total = enabledItems.fold<double>(
      0,
      (sum, item) => sum + item.confidence,
    );
    return total / enabledItems.length;
  }

  int _estimateQuestionCountFor({
    required List<ParsedContentItem> items,
    required List<TopicGroup> groups,
  }) {
    final enabled = items
        .where((item) => item.isEnabled)
        .toList(growable: false);
    final structured = enabled
        .where((item) => item.isStructuredDefinition)
        .length;
    final grouped = enabled
        .where(
          (item) =>
              item.type == ParsedContentType.groupedItem ||
              item.type == ParsedContentType.enumerationItem,
        )
        .length;
    final facts = enabled
        .where(
          (item) =>
              item.type == ParsedContentType.factualStatement ||
              item.type == ParsedContentType.questionAnswer ||
              item.type == ParsedContentType.compareContrast ||
              item.type == ParsedContentType.exampleBased,
        )
        .length;
    final matchingReady = groups
        .where((group) => group.isConfirmed)
        .where(
          (group) =>
              items
                  .where((item) => item.groupId == group.id && item.isEnabled)
                  .where((item) => item.isStructuredDefinition)
                  .length >=
              4,
        )
        .length;
    return structured * 2 + grouped + facts + matchingReady;
  }

  int _quizTypeCount(QuizType type) => _generatedCandidates
      .where((candidate) => candidate.questionTypeId == type.id)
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

  Future<void> _editGeneratedCandidate(SmartQuizCandidate candidate) async {
    final type = QuizTypeX.fromId(candidate.questionTypeId);
    if (type == null) {
      return;
    }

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
                        'Edit ${_quizTypeLabel(type)} item',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Save changes only when the quiz item stays accurate and complete.',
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
                                  icon: const Icon(Icons.remove_circle_outline),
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
                              label: const Text('Save changes'),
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
    final metadata = {...original.metadata, 'preview_edited': true};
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

  void _toggleGroup(TopicGroup group, bool value) {}

  void _editGroup(TopicGroup group) {}

  void _toggleItem(ParsedContentItem item, bool value) {}

  void _editItem(ParsedContentItem item) {}

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview = _currentPreview;

    return Scaffold(
      appBar: AppBar(title: const Text('Smart Quiz Preview')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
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
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSummaryCard(theme, scheme, preview),
              const SizedBox(height: 12),
              _buildGeneratedQuizCard(theme, scheme),
            ],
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
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: widget.usesOfflineExtraction
                        ? scheme.tertiaryContainer
                        : scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    widget.usesOfflineExtraction
                        ? Icons.offline_bolt_rounded
                        : Icons.auto_awesome_rounded,
                    color: widget.usesOfflineExtraction
                        ? scheme.onTertiaryContainer
                        : scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.modeLabel,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Review and refine the generated quiz items before generating.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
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
                  label: 'Enabled items',
                  value: '${_enabledItems.length}',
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
          ],
        ),
      ),
    );
  }

  Widget _buildGeneratedQuizCard(ThemeData theme, ColorScheme scheme) {
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.sort_rounded,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Generated Quiz Preview',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Filter generated questions by quiz type to review them faster.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _QuizTypeFilterChip(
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
                          index: entry.key + 1,
                          candidate: candidate,
                          type: type,
                          typeLabel: _quizTypeLabel(type),
                          icon: _iconForQuizType(type),
                          onEdit: () => _editGeneratedCandidate(candidate),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
          ],
        ),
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
    required this.index,
    required this.candidate,
    required this.type,
    required this.typeLabel,
    required this.icon,
    required this.onEdit,
  });

  final int index;
  final SmartQuizCandidate candidate;
  final QuizType type;
  final String typeLabel;
  final IconData icon;
  final VoidCallback onEdit;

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
              IconButton.outlined(
                onPressed: onEdit,
                tooltip: 'Edit quiz item',
                icon: const Icon(Icons.edit_rounded, size: 18),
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
