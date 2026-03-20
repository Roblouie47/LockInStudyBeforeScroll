import 'package:flutter/material.dart';

import '../../../core/models/quiz_type.dart';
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
  });

  final SmartQuizPreview initialPreview;
  final String difficulty;
  final Set<QuizType> quizTypes;
  final bool usesOfflineExtraction;
  final String modeLabel;

  @override
  State<SmartQuizPreviewScreen> createState() => _SmartQuizPreviewScreenState();
}

class _SmartQuizPreviewScreenState extends State<SmartQuizPreviewScreen> {
  static const _cardRadius = AppLayoutTokens.cardRadius;

  late List<ParsedContentItem> _items;
  late List<TopicGroup> _groups;

  @override
  void initState() {
    super.initState();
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
  }

  List<ParsedContentItem> get _enabledItems =>
      _items.where((item) => item.isEnabled).toList(growable: false);

  List<TopicGroup> get _confirmedGroups =>
      _groups.where((group) => group.isConfirmed).toList(growable: false);

  SmartQuizPreview get _currentPreview => widget.initialPreview.copyWith(
    items: _items,
    groups: _groups,
    estimatedQuestionCount: _estimateQuestionCount(),
    averageConfidence: _averageConfidence(),
    metadata: {
      ...widget.initialPreview.metadata,
      'difficulty': widget.difficulty,
      'quiz_type_ids': widget.quizTypes.map((type) => type.id).toList(),
      'preview_reviewed': true,
      'confirmed_group_count': _confirmedGroups.length,
      'enabled_item_count': _enabledItems.length,
    },
  );

  double _averageConfidence() {
    final enabled = _enabledItems;
    if (enabled.isEmpty) {
      return 0;
    }
    final total = enabled.fold<double>(0, (sum, item) => sum + item.confidence);
    return total / enabled.length;
  }

  int _estimateQuestionCount() {
    final enabled = _enabledItems;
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
    final matchingReady = _confirmedGroups
        .where(
          (group) =>
              _items
                  .where((item) => item.groupId == group.id && item.isEnabled)
                  .where((item) => item.isStructuredDefinition)
                  .length >=
              4,
        )
        .length;
    return structured * 2 + grouped + facts + matchingReady;
  }

  int _typeCount(ParsedContentType type) =>
      _items.where((item) => item.type == type && item.isEnabled).length;

  List<ParsedContentItem> _itemsForGroup(String groupId) {
    return _items
        .where((item) => item.groupId == groupId && item.isEnabled)
        .toList(growable: false)
      ..sort((left, right) => left.sourceIndex.compareTo(right.sourceIndex));
  }

  void _toggleItem(ParsedContentItem item, bool value) {
    final index = _items.indexWhere((candidate) => candidate.id == item.id);
    if (index == -1) {
      return;
    }
    setState(() {
      _items[index] = _items[index].copyWith(isEnabled: value);
    });
  }

  void _toggleGroup(TopicGroup group, bool value) {
    final index = _groups.indexWhere((candidate) => candidate.id == group.id);
    if (index == -1) {
      return;
    }
    setState(() {
      _groups[index] = _groups[index].copyWith(isConfirmed: value);
    });
  }

  Future<void> _editGroup(TopicGroup group) async {
    final controller = TextEditingController(text: group.title);
    final updated = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit topic group'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Group title',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (updated == null || updated.isEmpty) {
      return;
    }
    final index = _groups.indexWhere((candidate) => candidate.id == group.id);
    if (index == -1) {
      return;
    }
    setState(() {
      _groups[index] = _groups[index].copyWith(title: updated);
    });
  }

  Future<void> _editItem(ParsedContentItem item) async {
    final titleController = TextEditingController(
      text: item.canEditTitle ? item.displayTitle : item.title,
    );
    final contentController = TextEditingController(text: item.displayContent);
    ParsedContentItem? updatedItem;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            16 + MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Refine parsed content',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'Edit only if it improves accuracy. The original line stays linked.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              if (item.canEditTitle) ...[
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(
                    labelText: 'Title or term',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (item.canEditContent)
                TextField(
                  controller: contentController,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Definition or detail',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  item.raw.trim(),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    updatedItem = _synchronizeItemEdits(
                      item,
                      title: titleController.text.trim(),
                      content: contentController.text.trim(),
                    );
                    Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Apply correction'),
                ),
              ),
            ],
          ),
        );
      },
    );

    titleController.dispose();
    contentController.dispose();

    if (updatedItem == null) {
      return;
    }
    final index = _items.indexWhere((candidate) => candidate.id == item.id);
    if (index == -1) {
      return;
    }
    setState(() {
      _items[index] = updatedItem!;
    });
  }

  ParsedContentItem _synchronizeItemEdits(
    ParsedContentItem item, {
    required String title,
    required String content,
  }) {
    final nextTitle = title.isEmpty ? item.title : title;
    final nextContent = content.isEmpty ? item.content : content;
    final nextMetadata = Map<String, Object?>.from(item.metadata);

    switch (item.type) {
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
        nextMetadata['term'] = nextTitle;
        nextMetadata['definition'] = nextContent;
        nextMetadata['primary_term'] = nextTitle;
        break;
      case ParsedContentType.exampleBased:
        nextMetadata['concept'] = nextTitle;
        nextMetadata['example'] = nextContent;
        break;
      case ParsedContentType.questionAnswer:
        nextMetadata['question'] = nextTitle;
        nextMetadata['answer'] = nextContent;
        break;
      default:
        nextMetadata['display_title'] = nextTitle;
        nextMetadata['display_content'] = nextContent;
        break;
    }

    return item.copyWith(
      title: nextTitle,
      content: nextContent,
      metadata: nextMetadata,
    );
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

  IconData _iconForType(ParsedContentType type) {
    switch (type) {
      case ParsedContentType.termDefinition:
      case ParsedContentType.bulletTermDefinition:
        return Icons.psychology_alt_rounded;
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
        return Icons.rule_rounded;
    }
  }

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
                onPressed: () => Navigator.of(context).pop(preview),
                icon: const Icon(Icons.check_circle_outline_rounded),
                label: const Text('Use this structure'),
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
              Card(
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
                                  'Review the detected structure before generating.',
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
                                value: preview.averageConfidence.clamp(
                                  0.0,
                                  1.0,
                                ),
                                minHeight: 10,
                                backgroundColor: scheme.surfaceContainerHighest,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  _confidenceColor(
                                    context,
                                    preview.averageConfidence,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            _confidenceLabel(preview.averageConfidence),
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: _confidenceColor(
                                context,
                                preview.averageConfidence,
                              ),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_cardRadius),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _TypeCountPill(
                        label: 'Terms',
                        value:
                            _typeCount(ParsedContentType.termDefinition) +
                            _typeCount(ParsedContentType.bulletTermDefinition),
                      ),
                      _TypeCountPill(
                        label: 'Facts',
                        value: _typeCount(ParsedContentType.factualStatement),
                      ),
                      _TypeCountPill(
                        label: 'Grouped items',
                        value:
                            _typeCount(ParsedContentType.groupedItem) +
                            _typeCount(ParsedContentType.enumerationItem),
                      ),
                      _TypeCountPill(
                        label: 'Examples',
                        value: _typeCount(ParsedContentType.exampleBased),
                      ),
                      _TypeCountPill(
                        label: 'Compare',
                        value: _typeCount(ParsedContentType.compareContrast),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Topic Groups',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (_groups.isEmpty)
                const _PreviewEmptyCard(
                  icon: Icons.topic_rounded,
                  message:
                      'No strong topic groups found. LockIn will use exact lines and local templates.',
                )
              else
                ..._groups.map((group) {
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
                }),
              const SizedBox(height: 12),
              Text(
                'Parsed Items',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ..._items.map((item) {
                final confidenceColor = _confidenceColor(
                  context,
                  item.confidence,
                );
                final group = item.groupId == null
                    ? null
                    : _groups.firstWhereOrNull(
                        (candidate) => candidate.id == item.groupId,
                      );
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
                              child: Icon(
                                _iconForType(item.type),
                                color: confidenceColor,
                              ),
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
                              label: Text(
                                '${(item.confidence * 100).round()}% confidence',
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
                                          onPressed: () =>
                                              Navigator.of(context).pop(),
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
              }),
            ],
          ),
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
