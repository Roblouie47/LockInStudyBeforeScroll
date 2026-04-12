import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/services/available_quiz_set_service.dart';
import '../../../core/services/quiz_session_service.dart';
import '../../../core/services/source_file_quiz_set_config_service.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';
import 'quiz_unlock_screen.dart';

enum PracticeQuizOrderMode { shuffled, inOrder }

class TakeQuizSetupScreen extends StatefulWidget {
  const TakeQuizSetupScreen({super.key, this.quizSetLoader, this.onStartQuiz});

  final Future<List<AvailableQuizSet>> Function()? quizSetLoader;
  final Future<void> Function(
    BuildContext context,
    AvailableQuizSet quizSet,
    Map<QuizType, int> selectedQuestionCountByType,
    PracticeQuizOrderMode orderMode,
    int itemCount,
  )?
  onStartQuiz;

  @override
  State<TakeQuizSetupScreen> createState() => _TakeQuizSetupScreenState();
}

class _TakeQuizSetupScreenState extends State<TakeQuizSetupScreen> {
  static const int _quizSetChunkSize = 8;
  static const Duration _countAutoStepInterval = Duration(milliseconds: 90);

  final _db = DatabaseHelper.instance;
  final _quizSetService = AvailableQuizSetService();
  final _configLabels = const SourceFileQuizSetConfigService();

  bool _loading = true;
  String? _errorMessage;
  List<AvailableQuizSet> _quizSets = const <AvailableQuizSet>[];
  String? _selectedSetKey;
  Map<QuizType, int> _selectedQuestionCountByType = const <QuizType, int>{};
  PracticeQuizOrderMode _orderMode = PracticeQuizOrderMode.shuffled;
  int _visibleQuizSetCount = _quizSetChunkSize;
  bool _startingQuiz = false;
  Timer? _countAutoStepTimer;
  QuizType? _activeAutoStepType;
  bool _activeAutoStepIsIncrease = false;

  void _debugLog(String message) {
    if (!kDebugMode) {
      return;
    }
    debugPrint('TakeQuizSetupScreen: $message');
  }

  String _quizSetKey(AvailableQuizSet quizSet) {
    final id = quizSet.file.id;
    final fileName = quizSet.file.fileName.trim().toLowerCase();
    return '${id ?? 'no-id'}::$fileName';
  }

  AvailableQuizSet? get _selectedSet {
    final selectedKey = _selectedSetKey;
    if (selectedKey == null) {
      return null;
    }
    for (final quizSet in _quizSets) {
      if (_quizSetKey(quizSet) == selectedKey) {
        return quizSet;
      }
    }
    return null;
  }

  Set<QuizType> get _selectedQuizTypes => _selectedQuestionCountByType.entries
      .where((entry) => entry.value > 0)
      .map((entry) => entry.key)
      .toSet();

  int get _selectedItemCount => _selectedQuestionCountByType.values.fold<int>(
    0,
    (sum, value) => sum + value,
  );

  int get _selectedItemLimit {
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return 0;
    }
    final selectedTypes = _selectedQuizTypes;
    if (selectedTypes.isEmpty) {
      return 0;
    }
    final total = selectedTypes.fold<int>(
      0,
      (sum, type) => sum + selectedSet.countForType(type),
    );
    return total.clamp(0, 999);
  }

  List<AvailableQuizSet> get _visibleQuizSets =>
      _quizSets.take(_visibleQuizSetCount).toList(growable: false);

  List<QuizType> get _availableQuizTypes {
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return const <QuizType>[];
    }
    return studyQuizTypes()
        .where((type) => selectedSet.countForType(type) > 0)
        .toList(growable: false);
  }

  void _selectQuizSet(AvailableQuizSet quizSet) {
    _stopQuizTypeCountAutoStep();
    final nextCounts = <QuizType, int>{
      for (final type in studyQuizTypes().where(
        (type) => quizSet.countForType(type) > 0,
      ))
        type: quizSet.countForType(type),
    };
    _debugLog(
      'set_selected=${quizSet.file.fileName} '
      'generated_count_per_quiz_type=${{
        for (final entry in quizSet.questionCountByType.entries)
          entry.key.id: entry.value,
      }} '
      'selected_quiz_type_ids=${nextCounts.keys.map((type) => type.id).toList(growable: false)} '
      'active_session_item_count=${nextCounts.values.fold<int>(0, (sum, value) => sum + value)} '
      'displayed_count_source_field=available_quiz_set.questionCount '
      'displayed_count_value=${quizSet.questionCount}',
    );
    setState(() {
      _selectedSetKey = _quizSetKey(quizSet);
      _selectedQuestionCountByType = nextCounts;
    });
  }

  void _setQuizTypeCount(QuizType type, int value, {bool log = true}) {
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return;
    }
    final maxItems = selectedSet.countForType(type);
    final normalized = value.clamp(0, maxItems);
    setState(() {
      final nextCounts = Map<QuizType, int>.from(_selectedQuestionCountByType);
      if (normalized <= 0) {
        nextCounts.remove(type);
      } else {
        nextCounts[type] = normalized;
      }
      _selectedQuestionCountByType = nextCounts;
    });
    if (log) {
      _debugLog(
        'selected_quiz_type=${type.id} '
        'active_session_item_count=$_selectedItemCount '
        'generated_count_per_quiz_type=${{
          for (final entry in _selectedQuestionCountByType.entries)
            entry.key.id: entry.value,
        }} '
        'displayed_count_source_field=selected_question_count_by_type_sum '
        'displayed_count_value=$_selectedItemCount',
      );
    }
  }

  bool _canIncreaseQuizTypeCount(QuizType type) {
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return false;
    }
    final current = _selectedQuestionCountByType[type] ?? 0;
    return current < selectedSet.countForType(type);
  }

  bool _canDecreaseQuizTypeCount(QuizType type) {
    final current = _selectedQuestionCountByType[type] ?? 0;
    return current > 0;
  }

  bool _stepQuizTypeCount({required QuizType type, required bool increase}) {
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return false;
    }
    final current = _selectedQuestionCountByType[type] ?? 0;
    final maxItems = selectedSet.countForType(type);
    final next = (increase ? current + 1 : current - 1).clamp(0, maxItems);
    if (next == current) {
      return false;
    }
    _setQuizTypeCount(type, next, log: false);
    return true;
  }

  void _startQuizTypeCountAutoStep({
    required QuizType type,
    required bool increase,
  }) {
    final canStep = increase
        ? _canIncreaseQuizTypeCount(type)
        : _canDecreaseQuizTypeCount(type);
    if (!canStep) {
      _stopQuizTypeCountAutoStep();
      return;
    }

    _stopQuizTypeCountAutoStep();
    _activeAutoStepType = type;
    _activeAutoStepIsIncrease = increase;

    final stepped = _stepQuizTypeCount(type: type, increase: increase);
    if (!stepped) {
      _stopQuizTypeCountAutoStep();
      return;
    }

    _countAutoStepTimer = Timer.periodic(_countAutoStepInterval, (_) {
      if (!mounted ||
          _activeAutoStepType != type ||
          _activeAutoStepIsIncrease != increase) {
        _stopQuizTypeCountAutoStep();
        return;
      }

      final changed = _stepQuizTypeCount(type: type, increase: increase);
      if (!changed) {
        _stopQuizTypeCountAutoStep();
      }
    });
  }

  void _stopQuizTypeCountAutoStep() {
    _countAutoStepTimer?.cancel();
    _countAutoStepTimer = null;
    _activeAutoStepType = null;
    _activeAutoStepIsIncrease = false;
  }

  void _setSelectedQuizTypes(Set<QuizType> types, {bool useMaximum = true}) {
    _stopQuizTypeCountAutoStep();
    final selectedSet = _selectedSet;
    if (selectedSet == null) {
      return;
    }
    final availableTypes = _availableQuizTypes.toSet();
    final normalizedTypes = types.where(availableTypes.contains).toSet();
    final nextCounts = <QuizType, int>{
      for (final type in normalizedTypes)
        type: useMaximum
            ? selectedSet.countForType(type)
            : (_selectedQuestionCountByType[type] ?? 0).clamp(
                1,
                selectedSet.countForType(type),
              ),
    };
    setState(() {
      _selectedQuestionCountByType = nextCounts;
    });
  }

  bool _maybeLoadMoreQuizSets(ScrollNotification notification) {
    if (_loading || _visibleQuizSetCount >= _quizSets.length) {
      return false;
    }
    if (notification.metrics.extentAfter > 420) {
      return false;
    }
    setState(() {
      _visibleQuizSetCount = math.min(
        _visibleQuizSetCount + _quizSetChunkSize,
        _quizSets.length,
      );
    });
    return false;
  }

  @override
  void initState() {
    super.initState();
    _loadQuizSets();
  }

  @override
  void dispose() {
    _stopQuizTypeCountAutoStep();
    super.dispose();
  }

  Future<void> _loadQuizSets() async {
    _stopQuizTypeCountAutoStep();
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
      final initialSelectedSet = quizSets.isEmpty ? null : quizSets.first;
      setState(() {
        _quizSets = quizSets;
        _visibleQuizSetCount = math.min(quizSets.length, _quizSetChunkSize);
        _selectedSetKey = initialSelectedSet == null
            ? null
            : _quizSetKey(initialSelectedSet);
        _selectedQuestionCountByType = initialSelectedSet == null
            ? const <QuizType, int>{}
            : <QuizType, int>{
                for (final type in studyQuizTypes())
                  if (initialSelectedSet.countForType(type) > 0)
                    type: initialSelectedSet.countForType(type),
              };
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

  Future<List<int>> _freezePracticeQuestionIds({
    required AvailableQuizSet selectedSet,
    required Map<QuizType, int> selectedQuestionCountByType,
  }) async {
    final sourceFile = selectedSet.file.fileName.trim();
    if (sourceFile.isEmpty) {
      return const <int>[];
    }

    final scopedQuestions = await _db.getQuestionsBySourceFiles(<String>[
      sourceFile,
    ]);
    final selectedQuestions = QuizSessionService
        .preparePracticeQuestionsForTypeCounts(
          questions: scopedQuestions,
          questionCountByType: selectedQuestionCountByType,
          shuffleQuestions: false,
        );
    return selectedQuestions
        .map((question) => question.id)
        .whereType<int>()
        .toList(growable: false);
  }

  Future<void> _startQuiz() async {
    if (_startingQuiz) {
      return;
    }
    _startingQuiz = true;

    final selectedSet = _selectedSet;
    final selectedQuestionCountByType = <QuizType, int>{
      for (final entry in _selectedQuestionCountByType.entries)
        if (entry.value > 0) entry.key: entry.value,
    };
    final itemCount = selectedQuestionCountByType.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    try {
      if (selectedSet == null ||
          itemCount <= 0 ||
          selectedQuestionCountByType.isEmpty) {
        return;
      }

      _debugLog(
        'start_quiz '
        'selected_set=${selectedSet.file.fileName} '
        'selected_quiz_type_ids=${selectedQuestionCountByType.keys.map((type) => type.id).toList(growable: false)} '
        'active_session_item_count=$itemCount '
        'displayed_count_source_field=selected_question_count_by_type_sum '
        'displayed_count_value=$itemCount',
      );

      final onStartQuiz = widget.onStartQuiz;
      if (onStartQuiz != null) {
        await onStartQuiz(
          context,
          selectedSet,
          selectedQuestionCountByType,
          _orderMode,
          itemCount,
        );
        return;
      }

      final selectedQuestionIdsBeforeStart = await _freezePracticeQuestionIds(
        selectedSet: selectedSet,
        selectedQuestionCountByType: selectedQuestionCountByType,
      );
      if (selectedQuestionIdsBeforeStart.isEmpty) {
        _debugLog('selected_question_ids_before_start=[]; aborted_start=true');
        return;
      }
      if (selectedQuestionIdsBeforeStart.length != itemCount) {
        _debugLog(
          'selected_question_ids_before_start=$selectedQuestionIdsBeforeStart '
          'expected_item_count=$itemCount '
          'aborted_start=true',
        );
        return;
      }
      _debugLog(
        'selected_question_ids_before_start=$selectedQuestionIdsBeforeStart',
      );

      final frozenQuestionIds = List<int>.of(
        selectedQuestionIdsBeforeStart,
        growable: false,
      );
      _debugLog('frozen_question_ids=$frozenQuestionIds');

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => QuizUnlockScreen(
            packageName: 'manual.quick_action.quiz',
            requiredCorrectAnswers: 0,
            initialDifficulty: selectedSet.difficulty,
            initialSourceFile: selectedSet.file.fileName,
            initialQuizTypeIds: selectedQuestionCountByType.keys
                .map((type) => type.id)
                .toList(growable: false),
            enforceAssignedQuiz: true,
            practiceMode: true,
            shuffleQuestions: _orderMode == PracticeQuizOrderMode.shuffled,
            practiceQuizSetTitle: selectedSet.file.fileName,
            practiceQuestionCountByType: selectedQuestionCountByType,
            practiceQuestionLimit: itemCount,
            frozenPracticeQuestionIds: frozenQuestionIds,
            resetPersistedSessionOnLoad: true,
          ),
        ),
      );
    } finally {
      _startingQuiz = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    return Scaffold(
      appBar: AppBar(title: const Text('Take a Quiz')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadQuizSets,
          child: NotificationListener<ScrollNotification>(
            onNotification: _maybeLoadMoreQuizSets,
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                AppPageFrame(
                  padding: EdgeInsets.fromLTRB(
                    AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                    AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth),
                    AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                    AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth) +
                        4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppSectionCard(
                        accentColor: theme.colorScheme.primary,
                        child: AppSectionHeader(
                          eyebrow: 'Practice',
                          title: 'Choose a saved quiz set',
                          description:
                              'Pick a set, tune counts by type, and start.',
                          icon: Icons.play_circle_outline_rounded,
                          accentColor: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 16),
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
                          message: 'Create a quiz set in Upload first.',
                          actionLabel: 'Refresh',
                          onPressed: _loadQuizSets,
                        )
                      else ...[
                        AppSectionCard(
                          accentColor: theme.colorScheme.primary,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Quiz set',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 14),
                              ..._visibleQuizSets.map(_buildQuizSetCard),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        AppSectionCard(
                          accentColor: theme.colorScheme.secondary,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Quiz types',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 14),
                              _buildQuizTypeSelectionCard(),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        AppSectionCard(
                          accentColor: theme.colorScheme.secondary,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Session summary',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 14),
                              _buildItemCountCard(),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        AppSectionCard(
                          accentColor: theme.colorScheme.tertiary,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Question order',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  _OrderModeChip(
                                    label: 'Random / Shuffled',
                                    icon: Icons.shuffle_rounded,
                                    selected:
                                        _orderMode ==
                                        PracticeQuizOrderMode.shuffled,
                                    onTap: () => setState(
                                      () => _orderMode =
                                          PracticeQuizOrderMode.shuffled,
                                    ),
                                  ),
                                  _OrderModeChip(
                                    label: 'In Order',
                                    icon: Icons.format_list_numbered_rounded,
                                    selected:
                                        _orderMode ==
                                        PracticeQuizOrderMode.inOrder,
                                    onTap: () => setState(
                                      () => _orderMode =
                                          PracticeQuizOrderMode.inOrder,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed:
                              _selectedSet == null ||
                                  _selectedItemCount <= 0 ||
                                  _selectedQuizTypes.isEmpty
                              ? null
                              : _startQuiz,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuizSetCard(AvailableQuizSet quizSet) {
    final theme = Theme.of(context);
    final selected = _selectedSetKey == _quizSetKey(quizSet);
    final difficultyLabel = _configLabels.difficultyLabel(quizSet.difficulty);
    final displayedQuestionCount = selected
        ? _selectedItemCount.clamp(0, 999)
        : quizSet.questionCount;
    final sortedQuizTypes = quizSet.quizTypes.toList(growable: false)
      ..sort((left, right) => left.label.compareTo(right.label));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => _selectQuizSet(quizSet),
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
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        quizSet.file.fileName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '$displayedQuestionCount questions - $difficultyLabel',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: sortedQuizTypes
                            .map((type) => Chip(label: Text(type.label)))
                            .toList(growable: false),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildItemCountCard() {
    final theme = Theme.of(context);
    final selectedSet = _selectedSet;
    final maxItems = _selectedItemLimit;

    if (selectedSet == null) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Text(
          'Select a quiz set to review the total questions for this session.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    if (_selectedQuizTypes.isEmpty || maxItems <= 0) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Text(
          'Use the plus and minus buttons above to choose at least one quiz item.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Selected counts are used exactly when the quiz starts.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(
                avatar: const Icon(Icons.layers_rounded, size: 18),
                label: Text('Available: $maxItems'),
              ),
              Chip(
                avatar: const Icon(Icons.checklist_rounded, size: 18),
                label: Text('Selected: $_selectedItemCount'),
              ),
              const Chip(
                avatar: Icon(Icons.shuffle_rounded, size: 18),
                label: Text('Fresh selection each start'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            maxItems == 1
                ? 'This quiz set currently has 1 available item.'
                : 'This quiz set currently has $maxItems available items across the selected types.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuizTypeSelectionCard() {
    final theme = Theme.of(context);
    final selectedSet = _selectedSet;
    final availableTypes = _availableQuizTypes;

    if (selectedSet == null) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Text(
          'Select a quiz set to choose quiz types.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Use plus and minus to set how many questions each type should use from ${selectedSet.file.fileName}.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: availableTypes.isEmpty
                    ? null
                    : () => _setSelectedQuizTypes(
                        availableTypes.toSet(),
                        useMaximum: true,
                      ),
                icon: const Icon(Icons.done_all_rounded),
                label: const Text('Select All'),
              ),
              OutlinedButton.icon(
                onPressed: _selectedQuestionCountByType.isEmpty
                    ? null
                    : () => _setSelectedQuizTypes(<QuizType>{}),
                icon: const Icon(Icons.clear_all_rounded),
                label: const Text('Clear All'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...availableTypes.map(
            (type) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _QuizTypeCountCard(
                type: type,
                availableCount: selectedSet.countForType(type),
                selectedCount: _selectedQuestionCountByType[type] ?? 0,
                onDecrease: () => _setQuizTypeCount(
                  type,
                  (_selectedQuestionCountByType[type] ?? 0) - 1,
                ),
                onIncrease: () => _setQuizTypeCount(
                  type,
                  (_selectedQuestionCountByType[type] ?? 0) + 1,
                ),
                onDecreaseHoldStart: () => _startQuizTypeCountAutoStep(
                  type: type,
                  increase: false,
                ),
                onDecreaseHoldEnd: _stopQuizTypeCountAutoStep,
                onIncreaseHoldStart: () => _startQuizTypeCountAutoStep(
                  type: type,
                  increase: true,
                ),
                onIncreaseHoldEnd: _stopQuizTypeCountAutoStep,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _selectedQuestionCountByType.isEmpty
                ? 'Select at least one quiz type to continue.'
                : '${_selectedQuizTypes.length} quiz type${_selectedQuizTypes.length == 1 ? '' : 's'} active.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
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
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            Text(label, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _QuizTypeCountCard extends StatelessWidget {
  const _QuizTypeCountCard({
    required this.type,
    required this.availableCount,
    required this.selectedCount,
    required this.onDecrease,
    required this.onIncrease,
    required this.onDecreaseHoldStart,
    required this.onDecreaseHoldEnd,
    required this.onIncreaseHoldStart,
    required this.onIncreaseHoldEnd,
  });

  final QuizType type;
  final int availableCount;
  final int selectedCount;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;
  final VoidCallback onDecreaseHoldStart;
  final VoidCallback onDecreaseHoldEnd;
  final VoidCallback onIncreaseHoldStart;
  final VoidCallback onIncreaseHoldEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isActive = selectedCount > 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isActive
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.34)
            : theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive
              ? theme.colorScheme.primary.withValues(alpha: 0.55)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 360;
          final control = Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Listener(
                  onPointerUp: (_) => onDecreaseHoldEnd(),
                  onPointerCancel: (_) => onDecreaseHoldEnd(),
                  child: IconButton(
                    onPressed: selectedCount > 0 ? onDecrease : null,
                    onLongPress: selectedCount > 0
                        ? onDecreaseHoldStart
                        : null,
                    icon: const Icon(Icons.remove_rounded),
                    tooltip: 'Decrease ${type.label} count',
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                SizedBox(
                  width: 44,
                  child: Text(
                    '$selectedCount',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Listener(
                  onPointerUp: (_) => onIncreaseHoldEnd(),
                  onPointerCancel: (_) => onIncreaseHoldEnd(),
                  child: IconButton(
                    onPressed: selectedCount < availableCount
                        ? onIncrease
                        : null,
                    onLongPress: selectedCount < availableCount
                        ? onIncreaseHoldStart
                        : null,
                    icon: const Icon(Icons.add_rounded),
                    tooltip: 'Increase ${type.label} count',
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(type.label, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'Available: $availableCount',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerLeft, child: control),
              ],
            );
          }

          return Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(type.label, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      'Available: $availableCount',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              control,
            ],
          );
        },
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
