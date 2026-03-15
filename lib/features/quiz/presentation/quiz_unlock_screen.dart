import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/services/lock_flow_service.dart';
import '../../../../core/services/sync_queue_service.dart';

class QuizUnlockScreen extends StatefulWidget {
  const QuizUnlockScreen({
    super.key,
    required this.packageName,
    this.requiredCorrectAnswers = 3,
    this.onUnlocked,
    this.initialDifficulty,
    this.initialSourceFile,
  });

  final String packageName;
  final int requiredCorrectAnswers;
  final VoidCallback? onUnlocked;
  final String? initialDifficulty;
  final String? initialSourceFile;

  @override
  State<QuizUnlockScreen> createState() => _QuizUnlockScreenState();
}

class _QuizUnlockScreenState extends State<QuizUnlockScreen> {
  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;

  List<QuestionModel> _questions = [];
  List<QuestionModel> _challengeQuestions = [];
  List<StudyFileModel> _availableFiles = [];
  int _correctCount = 0;
  int _questionIndex = 0;
  int? _selectedOption;
  bool _isSubmitting = false;
  bool _configReady = false;
  String _selectedDifficulty = 'medium';
  String? _selectedSourceFile;
  Duration? _emergencyCooldown;

  @override
  void initState() {
    super.initState();
    _loadConfigAndQuestions();
    _loadEmergencyCooldown();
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
      _selectedDifficulty = (widget.initialDifficulty ?? 'medium').toLowerCase();
      _selectedSourceFile = widget.initialSourceFile;
      _configReady = true;
    });
    await _loadQuestions();
  }

  Future<void> _loadQuestions() async {
    final difficulty = _selectedDifficulty == 'exact' ? 'exact' : _selectedDifficulty;
    final questions = await _db.getQuestions(
      difficulty: difficulty,
      sourceFile: _selectedSourceFile,
    );
    if (!mounted) {
      return;
    }

    final needed = widget.requiredCorrectAnswers <= 0
        ? 3
        : widget.requiredCorrectAnswers;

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
  }

  Future<void> _answer(int selected) async {
    if (_isSubmitting) {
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

    await Future<void>.delayed(const Duration(milliseconds: 450));

    if (isCorrect) {
      _correctCount++;
      _questionIndex++;
    }

    if (_correctCount >= widget.requiredCorrectAnswers &&
        _questionIndex >= widget.requiredCorrectAnswers) {
      await LockFlowService.completeUnlock(
        packageName: widget.packageName,
        requiredCorrectAnswers: widget.requiredCorrectAnswers,
        providedCorrectAnswers: _correctCount,
      );
      widget.onUnlocked?.call();
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
      return;
    }

    if (!mounted) {
      return;
    }
    setState(() {
      // Wrong answers require retry on the same question slot.
      _selectedOption = null;
      _isSubmitting = false;
    });

    if (!isCorrect) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Incorrect answer. Try again.')),
      );
    }
  }

  Future<void> _requestEmergencyUnlock() async {
    final cooldown = await LockFlowService.emergencyUnlockCooldownRemaining();
    if (!mounted) {
      return;
    }

    if (cooldown != null) {
      final hours = cooldown.inHours;
      final minutes = cooldown.inMinutes.remainder(60);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Emergency unlock available again in ${hours}h ${minutes}m.'),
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

    final success = await LockFlowService.useEmergencyUnlock(widget.packageName);
    if (!mounted) {
      return;
    }

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Emergency unlock granted for 5 minutes.')),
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
              availableFiles: _availableFiles,
              onDifficultyChanged: (value) async {
                setState(() => _selectedDifficulty = value);
                await _loadQuestions();
              },
              onSourceFileChanged: (value) async {
                setState(() => _selectedSourceFile = value);
                await _loadQuestions();
              },
            ),
            const Expanded(
              child: Center(child: Text('No questions found for selected source/difficulty.')),
            ),
          ],
        ),
      );
    }

    final q = _challengeQuestions[_questionIndex];

    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Unlock by Studying'),
          centerTitle: true,
          automaticallyImplyLeading: false,
          actions: [
            TextButton(
              onPressed: _requestEmergencyUnlock,
              child: const Text('Emergency'),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _QuizConfigCard(
              selectedDifficulty: _selectedDifficulty,
              selectedSourceFile: _selectedSourceFile,
              availableFiles: _availableFiles,
              onDifficultyChanged: (value) async {
                setState(() => _selectedDifficulty = value);
                await _loadQuestions();
              },
              onSourceFileChanged: (value) async {
                setState(() => _selectedSourceFile = value);
                await _loadQuestions();
              },
            ),
            const SizedBox(height: 12),
            _ProgressHeader(
              correctCount: _correctCount,
              targetCount: widget.requiredCorrectAnswers,
              currentQuestionNumber: _questionIndex + 1,
            ),
            const SizedBox(height: 16),
            _QuestionCard(
              questionText: q.question,
              difficulty: q.difficulty,
              sourceFile: q.sourceFile,
            ),
            const SizedBox(height: 16),
            ...List.generate(q.options.length, (i) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ChoiceOptionTile(
                  optionLabel: String.fromCharCode(65 + i),
                  optionText: q.options[i],
                  isSelected: _selectedOption == i,
                  isLocked: _isSubmitting,
                  onTap: () => _answer(i),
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
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              _emergencyCooldown == null
                  ? 'Emergency unlock is available (once per 24h).'
                  : 'Emergency unlock cooldown active.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({
    required this.correctCount,
    required this.targetCount,
    required this.currentQuestionNumber,
  });

  final int correctCount;
  final int targetCount;
  final int currentQuestionNumber;

  @override
  Widget build(BuildContext context) {
    final safeTarget = targetCount == 0 ? 1 : targetCount;
    final progress = (currentQuestionNumber / safeTarget).clamp(0, 1).toDouble();

    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Progress',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text('Question $currentQuestionNumber/$targetCount'),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 10,
              ),
            ),
            const SizedBox(height: 8),
            Text('Correct answers: $correctCount/$targetCount (need all correct)'),
          ],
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
            Text(
              'Study Check',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Text(
              questionText,
              style: Theme.of(context).textTheme.titleMedium,
            ),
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
    required this.availableFiles,
    required this.onDifficultyChanged,
    required this.onSourceFileChanged,
  });

  final String selectedDifficulty;
  final String? selectedSourceFile;
  final List<StudyFileModel> availableFiles;
  final Future<void> Function(String value) onDifficultyChanged;
  final Future<void> Function(String? value) onSourceFileChanged;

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
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              value: selectedSourceFile,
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

class _ChoiceOptionTile extends StatelessWidget {
  const _ChoiceOptionTile({
    required this.optionLabel,
    required this.optionText,
    required this.isSelected,
    required this.isLocked,
    required this.onTap,
  });

  final String optionLabel;
  final String optionText;
  final bool isSelected;
  final bool isLocked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderColor = isSelected ? scheme.primary : scheme.outlineVariant;
    final bgColor = isSelected ? scheme.primaryContainer : scheme.surface;

    return InkWell(
      onTap: isLocked ? null : onTap,
      borderRadius: BorderRadius.circular(14),
      child: Ink(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: isSelected ? scheme.primary : scheme.surfaceContainerHighest,
                child: Text(
                  optionLabel,
                  style: TextStyle(
                    color: isSelected ? scheme.onPrimary : scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  optionText,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
