import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/services/lock_flow_service.dart';
import '../../../../core/services/sync_queue_service.dart';
import '../../../../core/theme/app_theme.dart';

class QuizUnlockScreen extends StatefulWidget {
  const QuizUnlockScreen({
    super.key,
    required this.packageName,
    this.requiredCorrectAnswers = 3,
    this.onUnlocked,
    this.initialDifficulty,
    this.initialSourceFile,
    this.initialQuizTypeIds,
  });

  final String packageName;
  final int requiredCorrectAnswers;
  final VoidCallback? onUnlocked;
  final String? initialDifficulty;
  final String? initialSourceFile;
  final List<String>? initialQuizTypeIds;

  @override
  State<QuizUnlockScreen> createState() => _QuizUnlockScreenState();
}

class _QuizUnlockScreenState extends State<QuizUnlockScreen>
    with SingleTickerProviderStateMixin {
  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;
  final _unlockMinutesController = TextEditingController();

  List<QuestionModel> _questions = [];
  List<QuestionModel> _challengeQuestions = [];
  List<StudyFileModel> _availableFiles = [];
  int _correctCount = 0;
  int _questionIndex = 0;
  int? _selectedOption;
  bool _isSubmitting = false;
  bool _isCompletingUnlock = false;
  bool _requestingEmergencyUnlock = false;
  bool _configReady = false;
  String _selectedDifficulty = 'medium';
  String? _selectedSourceFile;
  Set<QuizType> _selectedQuizTypes = allQuizTypes();
  bool _spacedRepetitionMode = false;
  bool _weakTopicFocus = false;
  List<WeakTopicPerformance> _weakTopics = const [];
  String _adaptiveDifficultyHint = '';
  Duration? _emergencyCooldown;
  int _unlockIntervalMinutes = 10;

  late final AnimationController _animationController;
  late final Animation<double> _fadeIn;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _fadeIn =
        CurvedAnimation(parent: _animationController, curve: Curves.easeInOut);

    _loadConfigAndQuestions();
    _loadEmergencyCooldown();
    _loadUnlockInterval();
    _refreshAdaptiveSignals();
  }

  @override
  void dispose() {
    _animationController.dispose();
    _unlockMinutesController.dispose();
    super.dispose();
  }

  Future<void> _loadUnlockInterval() async {
    final saved = await LockFlowService.getUnlockIntervalMinutes();
    if (!mounted) {
      return;
    }
    setState(() => _unlockIntervalMinutes = saved);
    _unlockMinutesController.text = saved.toString();
  }

  void _applyUnlockInterval(int minutes) {
    final normalized = minutes < 1 ? 1 : minutes;
    setState(() => _unlockIntervalMinutes = normalized);
    _unlockMinutesController.text = normalized.toString();
  }

  Future<void> _onUnlockMinutesSubmitted(String raw) async {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 1 || parsed > 240) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Enter a valid interval from 1 to 240 minutes.')),
      );
      _unlockMinutesController.text = _unlockIntervalMinutes.toString();
      return;
    }
    _applyUnlockInterval(parsed);
    await LockFlowService.setUnlockIntervalMinutes(parsed);
  }

  Future<void> _loadEmergencyCooldown() async {
    final cooldown = await LockFlowService.emergencyUnlockCooldownRemaining();
    if (!mounted) {
      return;
    }
    setState(() => _emergencyCooldown = cooldown);
  }

  Future<void> _loadConfigAndQuestions() async {
    final files = await _db.getStudyFiles();
    if (!mounted) {
      return;
    }
    setState(() {
      _availableFiles = files;
      _selectedDifficulty =
          (widget.initialDifficulty ?? 'medium').toLowerCase();
      _selectedSourceFile = widget.initialSourceFile;
      if (widget.initialQuizTypeIds != null &&
          widget.initialQuizTypeIds!.isNotEmpty) {
        final selected = widget.initialQuizTypeIds!
            .map(QuizTypeX.fromId)
            .whereType<QuizType>()
            .toSet();
        _selectedQuizTypes = selected.isEmpty ? allQuizTypes() : selected;
      }
      _configReady = true;
    });
    await _refreshAdaptiveSignals();
    await _loadQuestions();
  }

  Future<void> _refreshAdaptiveSignals() async {
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    final suggestion =
        await QuizPersonalizationService.suggestDifficultyForWeakAreas(
      _selectedDifficulty,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _weakTopics = weakTopics;
      _adaptiveDifficultyHint = suggestion;
    });
  }

  Future<void> _loadQuestions() async {
    final effectiveDifficulty = _selectedDifficulty == 'exact'
        ? 'exact'
        : (_adaptiveDifficultyHint.isEmpty
            ? _selectedDifficulty
            : _adaptiveDifficultyHint);

    final rawQuestions = await _db.getQuestions(
      difficulty: effectiveDifficulty,
      sourceFile: _selectedSourceFile,
    );

    final selectedTypes =
        _selectedQuizTypes.isEmpty ? allQuizTypes() : _selectedQuizTypes;
    var questions = rawQuestions
        .where((q) => selectedTypes.any((type) => matchesQuizType(q, type)))
        .toList();

    if (_weakTopicFocus) {
      questions = QuizPersonalizationService.filterWeakTopicQuestions(
          questions, _weakTopics);
    }
    if (_spacedRepetitionMode) {
      questions =
          await QuizPersonalizationService.sortForSpacedRepetition(questions);
    }

    if (!mounted) {
      return;
    }

    final needed =
        widget.requiredCorrectAnswers <= 0 ? 3 : widget.requiredCorrectAnswers;

    final picked = <QuestionModel>[];
    if (questions.isNotEmpty) {
      while (picked.length < needed) {
        picked.add(questions[picked.length % questions.length]);
      }
    }

    setState(() {
      _questions = questions;
      _challengeQuestions = picked;
      _correctCount = 0;
      _questionIndex = 0;
      _selectedOption = null;
      _isSubmitting = false;
    });

    _animationController.forward(from: 0);
  }

  Future<void> _answer(int selected) async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    setState(() {
      _selectedOption = selected;
      _isSubmitting = true;
    });

    final current = _challengeQuestions[_questionIndex];
    final isCorrect = selected == current.correctIndex;

    await _db.recordStudyStat(correct: isCorrect);
    await _db.recordStudyAttempt(
      correct: isCorrect,
      difficulty: current.difficulty,
      sourceFile: current.sourceFile,
    );
    await QuizPersonalizationService.recordAttempt(
      question: current,
      quizType: inferQuizType(current),
      correct: isCorrect,
    );
    await _sync.enqueueChange(
      entityType: 'study_attempt',
      action: 'create',
      payload: {
        'id': '${widget.packageName}_${DateTime.now().microsecondsSinceEpoch}',
        'package_name': widget.packageName,
        'correct': isCorrect,
        'difficulty': current.difficulty,
        'source_file': current.sourceFile,
        'created_at': DateTime.now().toIso8601String(),
      },
    );
    await _refreshAdaptiveSignals();

    await Future<void>.delayed(const Duration(milliseconds: 450));

    if (isCorrect) {
      _correctCount++;
      _questionIndex++;
    }

    if (_correctCount >= widget.requiredCorrectAnswers &&
        _questionIndex >= widget.requiredCorrectAnswers) {
      setState(() => _isCompletingUnlock = true);
      final unlocked = await LockFlowService.completeUnlock(
        packageName: widget.packageName,
        requiredCorrectAnswers: widget.requiredCorrectAnswers,
        providedCorrectAnswers: _correctCount,
        temporaryUnlockMinutes: _unlockIntervalMinutes,
      );
      if (!unlocked) {
        if (mounted) {
          setState(() {
            _isCompletingUnlock = false;
            _isSubmitting = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content:
                    Text('Unlock is already being processed. Please wait.')),
          );
        }
        return;
      }
      widget.onUnlocked?.call();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Unlocked for $_unlockIntervalMinutes minutes.')),
      );
      Navigator.of(context).pop(true);
      return;
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _selectedOption = null;
      _isSubmitting = false;
    });

    if (!isCorrect) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Incorrect answer. Try again.')),
      );
    } else {
      _animationController.forward(from: 0);
    }
  }

  Future<void> _requestEmergencyUnlock() async {
    if (_requestingEmergencyUnlock) {
      return;
    }

    final cooldown = await LockFlowService.emergencyUnlockCooldownRemaining();
    if (!mounted) {
      return;
    }

    if (cooldown != null) {
      final hours = cooldown.inHours;
      final minutes = cooldown.inMinutes.remainder(60);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Emergency unlock available again in ${hours}h ${minutes}m.'),
        ),
      );
      setState(() => _emergencyCooldown = cooldown);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Emergency unlock'),
          content: const Text(
            'Use only when you are locked out for a valid reason. This grants a 5-minute unlock and is limited to once every 24 hours.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Unlock for 5 min'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    setState(() => _requestingEmergencyUnlock = true);

    bool success = false;
    try {
      success = await LockFlowService.useEmergencyUnlock(widget.packageName);
    } finally {
      if (mounted) {
        setState(() => _requestingEmergencyUnlock = false);
      }
    }

    if (!mounted) {
      return;
    }

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Emergency unlock granted for 5 minutes.')),
      );
      Navigator.of(context).pop(true);
      return;
    }

    await _loadEmergencyCooldown();
  }

  @override
  Widget build(BuildContext context) {
    if (!_configReady) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_questions.isEmpty || _challengeQuestions.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Unlock by Studying')),
        body: Column(
          children: [
            _QuizConfigCard(
              selectedDifficulty: _selectedDifficulty,
              selectedSourceFile: _selectedSourceFile,
              selectedQuizTypes: _selectedQuizTypes,
              availableFiles: _availableFiles,
              selectedUnlockMinutes: _unlockIntervalMinutes,
              spacedRepetitionMode: _spacedRepetitionMode,
              weakTopicFocus: _weakTopicFocus,
              weakTopics: _weakTopics,
              adaptiveDifficultyHint: _adaptiveDifficultyHint,
              unlockMinutesController: _unlockMinutesController,
              onDifficultyChanged: (value) async {
                setState(() => _selectedDifficulty = value);
                await _refreshAdaptiveSignals();
                await _loadQuestions();
              },
              onSourceFileChanged: (value) async {
                setState(() => _selectedSourceFile = value);
                await _loadQuestions();
              },
              onQuizTypeToggle: (type) async {
                setState(() {
                  if (_selectedQuizTypes.contains(type)) {
                    _selectedQuizTypes = {..._selectedQuizTypes}..remove(type);
                  } else {
                    _selectedQuizTypes = {..._selectedQuizTypes, type};
                  }
                });
                await _loadQuestions();
              },
              onSpacedRepetitionChanged: (enabled) async {
                setState(() => _spacedRepetitionMode = enabled);
                await _loadQuestions();
              },
              onWeakTopicFocusChanged: (enabled) async {
                setState(() => _weakTopicFocus = enabled);
                await _loadQuestions();
              },
              onUnlockMinutesPresetTap: (value) async {
                _applyUnlockInterval(value);
                await LockFlowService.setUnlockIntervalMinutes(value);
              },
              onUnlockMinutesSubmitted: _onUnlockMinutesSubmitted,
            ),
            const Expanded(
              child: Center(
                  child: Text(
                      'No questions found for selected source, difficulty, and quiz type.')),
            ),
          ],
        ),
      );
    }

    final q = _challengeQuestions[_questionIndex];
    final progress =
        ((_questionIndex + 1) / widget.requiredCorrectAnswers).clamp(0.0, 1.0);

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: AppTheme.primaryGradient),
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: _requestEmergencyUnlock,
                      icon: const Icon(Icons.warning_amber_rounded,
                          color: Colors.white),
                      tooltip: 'Emergency unlock',
                    ),
                    const Expanded(
                      child: Text(
                        'Unlock by Studying',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Question ${_questionIndex + 1}/${widget.requiredCorrectAnswers} · Correct: $_correctCount',
                  style: const TextStyle(color: Colors.white70),
                  textAlign: TextAlign.right,
                ),
                const SizedBox(height: 16),
                _QuizConfigCard(
                  selectedDifficulty: _selectedDifficulty,
                  selectedSourceFile: _selectedSourceFile,
                  selectedQuizTypes: _selectedQuizTypes,
                  availableFiles: _availableFiles,
                  selectedUnlockMinutes: _unlockIntervalMinutes,
                  spacedRepetitionMode: _spacedRepetitionMode,
                  weakTopicFocus: _weakTopicFocus,
                  weakTopics: _weakTopics,
                  adaptiveDifficultyHint: _adaptiveDifficultyHint,
                  unlockMinutesController: _unlockMinutesController,
                  onDifficultyChanged: (value) async {
                    setState(() => _selectedDifficulty = value);
                    await _refreshAdaptiveSignals();
                    await _loadQuestions();
                  },
                  onSourceFileChanged: (value) async {
                    setState(() => _selectedSourceFile = value);
                    await _loadQuestions();
                  },
                  onQuizTypeToggle: (type) async {
                    setState(() {
                      if (_selectedQuizTypes.contains(type)) {
                        _selectedQuizTypes = {..._selectedQuizTypes}
                          ..remove(type);
                      } else {
                        _selectedQuizTypes = {..._selectedQuizTypes, type};
                      }
                    });
                    await _loadQuestions();
                  },
                  onSpacedRepetitionChanged: (enabled) async {
                    setState(() => _spacedRepetitionMode = enabled);
                    await _loadQuestions();
                  },
                  onWeakTopicFocusChanged: (enabled) async {
                    setState(() => _weakTopicFocus = enabled);
                    await _loadQuestions();
                  },
                  onUnlockMinutesPresetTap: (value) async {
                    _applyUnlockInterval(value);
                    await LockFlowService.setUnlockIntervalMinutes(value);
                  },
                  onUnlockMinutesSubmitted: _onUnlockMinutesSubmitted,
                ),
                const SizedBox(height: 12),
                FadeTransition(
                  opacity: _fadeIn,
                  child: _QuestionCard(
                    questionText: q.question,
                    difficulty: q.difficulty,
                    sourceFile: q.sourceFile,
                  ),
                ),
                const SizedBox(height: 16),
                ...List.generate(q.options.length, (i) {
                  final isSelected = _selectedOption == i;
                  final isCorrect = i == q.correctIndex;
                  final showAnswerState = _isSubmitting && isSelected;

                  Color borderColor = Colors.white24;
                  Color bgColor = Colors.white.withValues(alpha: 0.08);

                  if (showAnswerState && isCorrect) {
                    borderColor = Colors.greenAccent;
                    bgColor = Colors.green.withValues(alpha: 0.2);
                  } else if (showAnswerState && !isCorrect) {
                    borderColor = Colors.redAccent;
                    bgColor = Colors.red.withValues(alpha: 0.18);
                  }

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: InkWell(
                      onTap: _isSubmitting ? null : () => _answer(i),
                      borderRadius: BorderRadius.circular(16),
                      child: Ink(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: borderColor),
                          color: bgColor,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 14),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 13,
                                backgroundColor: Colors.white24,
                                child: Text(
                                  String.fromCharCode(65 + i),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  q.options[i],
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                              if (showAnswerState)
                                Icon(
                                  isCorrect ? Icons.check_circle : Icons.cancel,
                                  color: isCorrect
                                      ? Colors.greenAccent
                                      : Colors.redAccent,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
                if (_isSubmitting)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Center(
                      child: SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  _emergencyCooldown == null
                      ? 'Emergency unlock is available (once per 24h).'
                      : 'Emergency unlock cooldown active.',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.questionText,
    required this.difficulty,
    required this.sourceFile,
  });

  final String questionText;
  final String difficulty;
  final String? sourceFile;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Study Check', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(questionText, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Difficulty: ${difficulty.toUpperCase()} | Source: ${sourceFile ?? 'Manual note'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _QuizConfigCard extends StatelessWidget {
  const _QuizConfigCard({
    required this.selectedDifficulty,
    required this.selectedSourceFile,
    required this.selectedQuizTypes,
    required this.availableFiles,
    required this.selectedUnlockMinutes,
    required this.spacedRepetitionMode,
    required this.weakTopicFocus,
    required this.weakTopics,
    required this.adaptiveDifficultyHint,
    required this.unlockMinutesController,
    required this.onDifficultyChanged,
    required this.onSourceFileChanged,
    required this.onQuizTypeToggle,
    required this.onSpacedRepetitionChanged,
    required this.onWeakTopicFocusChanged,
    required this.onUnlockMinutesPresetTap,
    required this.onUnlockMinutesSubmitted,
  });

  final String selectedDifficulty;
  final String? selectedSourceFile;
  final Set<QuizType> selectedQuizTypes;
  final List<StudyFileModel> availableFiles;
  final int selectedUnlockMinutes;
  final bool spacedRepetitionMode;
  final bool weakTopicFocus;
  final List<WeakTopicPerformance> weakTopics;
  final String adaptiveDifficultyHint;
  final TextEditingController unlockMinutesController;
  final Future<void> Function(String value) onDifficultyChanged;
  final Future<void> Function(String? value) onSourceFileChanged;
  final Future<void> Function(QuizType type) onQuizTypeToggle;
  final Future<void> Function(bool value) onSpacedRepetitionChanged;
  final Future<void> Function(bool value) onWeakTopicFocusChanged;
  final Future<void> Function(int value) onUnlockMinutesPresetTap;
  final Future<void> Function(String value) onUnlockMinutesSubmitted;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Quiz Setup', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _DifficultyTag(
                  label: 'Easy',
                  selected: selectedDifficulty == 'easy',
                  onTap: () => onDifficultyChanged('easy'),
                ),
                _DifficultyTag(
                  label: 'Medium',
                  selected: selectedDifficulty == 'medium',
                  onTap: () => onDifficultyChanged('medium'),
                ),
                _DifficultyTag(
                  label: 'Hard',
                  selected: selectedDifficulty == 'hard',
                  onTap: () => onDifficultyChanged('hard'),
                ),
                _DifficultyTag(
                  label: 'Exact',
                  selected: selectedDifficulty == 'exact',
                  onTap: () => onDifficultyChanged('exact'),
                ),
              ],
            ),
            if (adaptiveDifficultyHint.isNotEmpty &&
                adaptiveDifficultyHint != selectedDifficulty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Adaptive suggestion: $adaptiveDifficultyHint',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 10),
            Text('Quiz types (single or mixed)',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: QuizType.values.map((type) {
                return FilterChip(
                  label: Text(type.label),
                  selected: selectedQuizTypes.contains(type),
                  onSelected: (_) {
                    onQuizTypeToggle(type);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilterChip(
                  label: const Text('Spaced repetition mode'),
                  selected: spacedRepetitionMode,
                  onSelected: (value) => onSpacedRepetitionChanged(value),
                ),
                FilterChip(
                  label: const Text('Weak-topic focus'),
                  selected: weakTopicFocus,
                  onSelected: (value) => onWeakTopicFocusChanged(value),
                ),
              ],
            ),
            if (weakTopics.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Weak topics: ${weakTopics.map((e) => e.topic).join(', ')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: selectedSourceFile,
              decoration: const InputDecoration(
                labelText: 'Source file',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('All sources'),
                ),
                ...availableFiles.map(
                  (f) => DropdownMenuItem<String?>(
                    value: f.fileName,
                    child: Text('${f.fileName} (${f.fileType})'),
                  ),
                ),
              ],
              onChanged: (value) {
                onSourceFileChanged(value);
              },
            ),
            const SizedBox(height: 10),
            Text('Re-lock interval (minutes)',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [10, 15, 20, 30, 45, 60].map((value) {
                return ChoiceChip(
                  label: Text('${value}m'),
                  selected: selectedUnlockMinutes == value,
                  onSelected: (_) {
                    onUnlockMinutesPresetTap(value);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: unlockMinutesController,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Custom interval (1-240)',
                hintText: 'Example: 25',
                border: OutlineInputBorder(),
              ),
              onFieldSubmitted: onUnlockMinutesSubmitted,
              onEditingComplete: () {
                onUnlockMinutesSubmitted(unlockMinutesController.text);
                FocusScope.of(context).unfocus();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DifficultyTag extends StatelessWidget {
  const _DifficultyTag({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}
