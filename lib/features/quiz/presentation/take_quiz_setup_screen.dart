import 'package:flutter/material.dart';

import '../../../core/models/quiz_type.dart';
import '../../../core/services/available_quiz_set_service.dart';
import '../../../core/services/source_file_quiz_set_config_service.dart';
import '../../../core/theme/layout_tokens.dart';
import 'quiz_unlock_screen.dart';

enum PracticeQuizOrderMode { shuffled, inOrder }

class TakeQuizSetupScreen extends StatefulWidget {
  const TakeQuizSetupScreen({super.key, this.quizSetLoader, this.onStartQuiz});

  final Future<List<AvailableQuizSet>> Function()? quizSetLoader;
  final Future<void> Function(
    BuildContext context,
    AvailableQuizSet quizSet,
    PracticeQuizOrderMode orderMode,
  )?
  onStartQuiz;

  @override
  State<TakeQuizSetupScreen> createState() => _TakeQuizSetupScreenState();
}

class _TakeQuizSetupScreenState extends State<TakeQuizSetupScreen> {
  final _quizSetService = AvailableQuizSetService();
  final _configLabels = const SourceFileQuizSetConfigService();

  bool _loading = true;
  String? _errorMessage;
  List<AvailableQuizSet> _quizSets = const <AvailableQuizSet>[];
  AvailableQuizSet? _selectedSet;
  PracticeQuizOrderMode _orderMode = PracticeQuizOrderMode.shuffled;

  @override
  void initState() {
    super.initState();
    _loadQuizSets();
  }

  Future<void> _loadQuizSets() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });
    try {
      final loader =
          widget.quizSetLoader ?? _quizSetService.loadSourceFileQuizSets;
      final quizSets = await loader();
      if (!mounted) {
        return;
      }
      setState(() {
        _quizSets = quizSets;
        _selectedSet = quizSets.isEmpty ? null : quizSets.first;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _errorMessage =
            'We could not load your quiz sets right now. Please try again.';
      });
    }
  }

  Future<void> _startQuiz() async {
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return;
    }

    final onStartQuiz = widget.onStartQuiz;
    if (onStartQuiz != null) {
      await onStartQuiz(context, selectedSet, _orderMode);
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => QuizUnlockScreen(
          packageName: 'manual.quick_action.quiz',
          requiredCorrectAnswers: 0,
          initialDifficulty: selectedSet.difficulty,
          initialSourceFile: selectedSet.file.fileName,
          initialQuizTypeIds: selectedSet.quizTypeIds,
          enforceAssignedQuiz: true,
          practiceMode: true,
          shuffleQuestions: _orderMode == PracticeQuizOrderMode.shuffled,
          practiceQuizSetTitle: selectedSet.file.fileName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Take a Quiz')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadQuizSets,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Choose a quiz set and how you want to review it.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_errorMessage != null)
                _TakeQuizEmptyState(
                  icon: Icons.error_outline_rounded,
                  title: 'Unable to load quiz sets',
                  message: _errorMessage!,
                  actionLabel: 'Try again',
                  onPressed: _loadQuizSets,
                )
              else if (_quizSets.isEmpty)
                _TakeQuizEmptyState(
                  icon: Icons.quiz_outlined,
                  title: 'No quiz sets yet',
                  message:
                      'Create a quiz set in Upload first, then come back here to start practicing.',
                  actionLabel: 'Refresh',
                  onPressed: _loadQuizSets,
                )
              else ...[
                Text('Quiz set', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                ..._quizSets.map(_buildQuizSetCard),
                const SizedBox(height: 8),
                Text('Question order', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _OrderModeChip(
                      label: 'Random / Shuffled',
                      icon: Icons.shuffle_rounded,
                      selected: _orderMode == PracticeQuizOrderMode.shuffled,
                      onTap: () => setState(
                        () => _orderMode = PracticeQuizOrderMode.shuffled,
                      ),
                    ),
                    _OrderModeChip(
                      label: 'In Order',
                      icon: Icons.format_list_numbered_rounded,
                      selected: _orderMode == PracticeQuizOrderMode.inOrder,
                      onTap: () => setState(
                        () => _orderMode = PracticeQuizOrderMode.inOrder,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _selectedSet == null ? null : _startQuiz,
                  icon: const Icon(Icons.play_circle_fill_rounded),
                  label: const Text('Start Quiz'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppLayoutTokens.buttonHeight,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuizSetCard(AvailableQuizSet quizSet) {
    final theme = Theme.of(context);
    final selected = identical(_selectedSet, quizSet);
    final difficultyLabel = _configLabels.difficultyLabel(quizSet.difficulty);
    final sortedQuizTypes = quizSet.quizTypes.toList(growable: false)
      ..sort((left, right) => left.label.compareTo(right.label));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => setState(() => _selectedSet = quizSet),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: selected
                ? theme.colorScheme.primaryContainer.withValues(alpha: 0.72)
                : theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected
                    ? Icons.task_alt_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      quizSet.file.fileName,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${quizSet.questionCount} questions - $difficultyLabel',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: sortedQuizTypes
                          .map(
                            (type) => Chip(
                              label: Text(type.label),
                              visualDensity: VisualDensity.compact,
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrderModeChip extends StatelessWidget {
  const _OrderModeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Text(label, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _TakeQuizEmptyState extends StatelessWidget {
  const _TakeQuizEmptyState({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          Icon(icon, size: 36, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}
