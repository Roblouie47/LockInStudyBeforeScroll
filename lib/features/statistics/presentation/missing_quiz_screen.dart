import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/services/quiz_personalization_service.dart';

class MissingQuizScreen extends StatefulWidget {
  const MissingQuizScreen({super.key, this.topicFilter});

  final String? topicFilter;

  @override
  State<MissingQuizScreen> createState() => _MissingQuizScreenState();
}

class _MissingQuizScreenState extends State<MissingQuizScreen> {
  List<MissedQuizReviewModel> _items = const [];
  bool _loading = true;
  bool _showingFallbackResults = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final filtered = await QuizPersonalizationService.getMissedQuestionReviews(
      topicFilter: widget.topicFilter,
    );
    final fallbackNeeded =
        filtered.isEmpty && (widget.topicFilter ?? '').trim().isNotEmpty;
    final items = fallbackNeeded
        ? await QuizPersonalizationService.getMissedQuestionReviews()
        : filtered;

    if (!mounted) {
      return;
    }
    setState(() {
      _items = items;
      _loading = false;
      _showingFallbackResults = fallbackNeeded && items.isNotEmpty;
    });
  }

  String _formatAttemptTime(BuildContext context, DateTime? value) {
    if (value == null) {
      return 'Recent review';
    }
    final localizations = MaterialLocalizations.of(context);
    final dateLabel = localizations.formatShortDate(value);
    final timeLabel = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(value),
    );
    return '$dateLabel at $timeLabel';
  }

  IconData _typeIcon(String typeId) {
    switch (QuizTypeX.fromId(typeId)) {
      case QuizType.flashcard:
        return Icons.style_rounded;
      case QuizType.matching:
        return Icons.hub_rounded;
      case QuizType.fillInTheBlanks:
        return Icons.keyboard_rounded;
      case QuizType.evaluation:
        return Icons.edit_note_rounded;
      case QuizType.trueFalse:
        return Icons.toggle_on_rounded;
      case QuizType.multipleResponse:
        return Icons.done_all_rounded;
      case QuizType.identification:
        return Icons.lightbulb_outline_rounded;
      case QuizType.multipleChoice:
      case null:
        return Icons.quiz_rounded;
    }
  }

  bool _showsChoiceOptions(String typeId) {
    final type = QuizTypeX.fromId(typeId);
    return type == QuizType.multipleChoice ||
        type == QuizType.identification ||
        type == QuizType.trueFalse ||
        type == QuizType.multipleResponse;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final topicLabel = widget.topicFilter?.trim() ?? '';

    return Scaffold(
      appBar: AppBar(title: const Text('Missing Quiz')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer.withValues(
                          alpha: 0.38,
                        ),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: colorScheme.primary.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: colorScheme.primary.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Icon(
                                  Icons.quiz_outlined,
                                  color: colorScheme.primary,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Review missed quiz items',
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Check the questions you missed and the correct answers in one place.',
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _MissingQuizChip(
                                icon: Icons.error_outline_rounded,
                                label: '${_items.length} item(s)',
                              ),
                              if (topicLabel.isNotEmpty)
                                _MissingQuizChip(
                                  icon: Icons.sell_rounded,
                                  label: topicLabel,
                                ),
                            ],
                          ),
                          if (_showingFallbackResults) ...[
                            const SizedBox(height: 12),
                            Text(
                              'No missed items matched "$topicLabel" yet, so recent missed questions are shown instead.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_items.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: colorScheme.outlineVariant),
                        ),
                        child: Column(
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Icon(
                                Icons.task_alt_rounded,
                                color: colorScheme.primary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'No missed quiz items yet',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Missed questions will appear here after a wrong answer.',
                              style: theme.textTheme.bodyMedium,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      )
                    else
                      ..._items.asMap().entries.map((entry) {
                        final item = entry.value;
                        final type = QuizTypeX.fromId(item.questionTypeId);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _MissingQuizCard(
                            index: entry.key + 1,
                            item: item,
                            typeLabel: type?.label ?? 'Quiz',
                            icon: _typeIcon(item.questionTypeId),
                            attemptLabel: _formatAttemptTime(
                              context,
                              item.lastMissedAt ?? item.lastAttemptAt,
                            ),
                            showOptions: _showsChoiceOptions(
                              item.questionTypeId,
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

class _MissingQuizCard extends StatelessWidget {
  const _MissingQuizCard({
    required this.index,
    required this.item,
    required this.typeLabel,
    required this.icon,
    required this.attemptLabel,
    required this.showOptions,
  });

  final int index;
  final MissedQuizReviewModel item;
  final String typeLabel;
  final IconData icon;
  final String attemptLabel;
  final bool showOptions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colorScheme.outlineVariant),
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
                  color: colorScheme.primaryContainer,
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
                    _MissingQuizChip(icon: icon, label: typeLabel),
                    if ((item.sourceFile ?? '').isNotEmpty)
                      _MissingQuizChip(
                        icon: Icons.description_outlined,
                        label: item.sourceFile!,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            item.question,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          if (showOptions && item.options.isNotEmpty) ...[
            ...item.options.asMap().entries.map((entry) {
              final label = String.fromCharCode(65 + entry.key);
              final isCorrect = item.correctAnswer.startsWith('$label.');
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isCorrect
                        ? colorScheme.primaryContainer.withValues(alpha: 0.45)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    '$label. ${entry.value}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: isCorrect ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 4),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your last answer',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  (item.lastUserAnswer ?? '').trim().isEmpty
                      ? 'Not saved'
                      : item.lastUserAnswer!,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  'Correct answer',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.correctAnswer,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Last missed: $attemptLabel',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _MissingQuizChip(
                icon: Icons.refresh_rounded,
                label: '${item.missedAttempts} miss(es)',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MissingQuizChip extends StatelessWidget {
  const _MissingQuizChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.5,
            ),
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              softWrap: true,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
